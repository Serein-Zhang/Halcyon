import Darwin
import Foundation
import Security
import os

/// Snapshot of application identities. Folder aliases are deliberately conservative: a running
/// product can own a shared vendor folder even if the folder is not named for its bundle ID.
struct SweepRunningApplications: Sendable {
    private(set) var bundleKeys: Set<SweepFileKey> = []
    private(set) var nonDirectoryBundleKeys: Set<SweepFileKey> = []
    private var bundlePaths: Set<String> = []
    private var labels: Set<String> = []
    private var identifiers: Set<String> = []
    private var groups: Set<String> = []
    private var teams: Set<String> = []
    private var groupLookupIncomplete = false

    init(paths: [String], includeDataOwners: Bool = true) {
        self.init(paths: paths, includeDataOwners: includeDataOwners, checkCancellation: {})
    }

    init(paths: [String], includeDataOwners: Bool, checkCancellation: () throws -> Void) rethrows {
        try self.init(uniquePaths: Set(paths), includeDataOwners: includeDataOwners, checkCancellation: checkCancellation)
    }

    private init(uniquePaths: some Sequence<String>, includeDataOwners: Bool,
                 checkCancellation: () throws -> Void) rethrows {
        for path in uniquePaths {
            try checkCancellation()
            autoreleasepool { addBundle(path, includeDataOwners: includeDataOwners) }
        }
    }

    private mutating func addBundle(_ path: String, includeDataOwners: Bool) {
        let url = URL(fileURLWithPath: path)
        bundlePaths.insert(Self.policyPath(url.resolvingSymlinksInPath().path))
        var s = stat()
        if stat(path, &s) == 0 {
            let key = SweepIdentity(s).key
            bundleKeys.insert(key)
            if s.st_mode & S_IFMT != S_IFDIR { nonDirectoryBundleKeys.insert(key) }
        }
        guard includeDataOwners else { return }
        addLabel(url.deletingPathExtension().lastPathComponent)
        let bundle = Bundle(url: url)
        if let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String { addLabel(name) }
        if let name = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String { addLabel(name) }
        if let identifier = bundle?.bundleIdentifier { addIdentifier(identifier) }
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any] else {
            groupLookupIncomplete = true
            return
        }
        if let identifier = values[kSecCodeInfoIdentifier as String] as? String { addIdentifier(identifier) }
        if let team = values[kSecCodeInfoTeamIdentifier as String] as? String { teams.insert(team.lowercased()) }
        if let rights = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
           let names = rights["com.apple.security.application-groups"] as? [String] {
            groups.formUnion(names.map { $0.lowercased() })
        }
    }

    /// Read the same metadata in bounded, independent batches; only the set union is shared.
    static func signingSnapshot(paths: [String], cancelled: OSAllocatedUnfairLock<Bool>) throws -> Self {
        let paths = Array(Set(paths)).sorted()
        let lanes = min(4, (paths.count + 3) / 4)
        let checkCancellation: @Sendable () throws -> Void = {
            if cancelled.withLock({ $0 }) { throw CancellationError() }
        }
        guard lanes > 1 else {
            return try Self(uniquePaths: paths, includeDataOwners: true, checkCancellation: checkCancellation)
        }
        let partials = OSAllocatedUnfairLock(initialState: [Self]())
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            let range = paths.count * lane / lanes ..< paths.count * (lane + 1) / lanes
            if let partial = try? Self(uniquePaths: paths[range], includeDataOwners: true,
                                       checkCancellation: checkCancellation) {
                partials.withLock { $0.append(partial) }
            }
        }
        try checkCancellation()
        return partials.withLock { parts in
            var result = parts.removeLast()
            for part in parts {
                result.bundleKeys.formUnion(part.bundleKeys)
                result.nonDirectoryBundleKeys.formUnion(part.nonDirectoryBundleKeys)
                result.bundlePaths.formUnion(part.bundlePaths)
                result.labels.formUnion(part.labels)
                result.identifiers.formUnion(part.identifiers)
                result.groups.formUnion(part.groups)
                result.teams.formUnion(part.teams)
                result.groupLookupIncomplete = result.groupLookupIncomplete || part.groupLookupIncomplete
            }
            return result
        }
    }

    private mutating func addLabel(_ value: String) {
        let label = Self.fold(value)
        if !label.isEmpty { labels.insert(label) }
    }

    private mutating func addIdentifier(_ value: String) {
        let id = value.lowercased()
        identifiers.insert(id)
        let parts = id.split(separator: ".")
        if let product = parts.last { addLabel(String(product)) }
        // A company such as Autodesk often shares one directory among several products.
        if parts.count >= 3, parts[1] != "apple" { addLabel(String(parts[1])) }
    }

    private static func fold(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func policyPath(_ path: String) -> String {
        "/" + SweepClassification.components(path).joined(separator: "/").lowercased()
    }

    func protectsTree(at path: String, identity: SweepIdentity) -> Bool {
        if bundleKeys.contains(identity.key) { return true }
        let target = Self.policyPath(path)
        let children = target == "/" ? "/" : target + "/"
        return bundlePaths.contains { bundle in
            bundle == target || bundle.hasPrefix(children) || target.hasPrefix(bundle + "/")
        }
    }

    /// An uncertain team/group assignment requires protection, but is not positive evidence
    /// that a particular running app owns the group.
    func hasUnverifiedGroupOwner(_ label: String) -> Bool {
        groupLookupIncomplete || label.split(separator: ".").first.map { teams.contains(String($0)) } == true
    }

    func protects(label: String, area: String, ownerID: String?) -> Bool {
        let name = label.lowercased()
        if area == "group containers", groups.contains(name) { return true }
        if area == "developer", name == "coresimulator" || name == "xcode" {
            if identifiers.contains("com.apple.dt.xcode") || identifiers.contains("com.apple.iphonesimulator") { return true }
        }
        if let ownerID, identifiers.contains(ownerID.lowercased()) { return true }
        if labels.contains(Self.fold(label)) { return true }
        return identifiers.contains { id in
            name == id || name.hasPrefix(id + ".") || id.hasPrefix(name + ".")
                || name.hasSuffix("." + id)
        }
    }
}

/// Distinguishes a protected item from a protected *subtree*. Library area roots are the
/// former; treating them as inherited protection would hide otherwise recoverable app data.
struct SweepPathPolicy: Sendable {
    var blocked = false
    var blocksDescendants = false
    var inspectChildren = false
    var trashOnly = false
    var listsOwners = false
    var reason: SweepProtectionReason?

    private static let areas: Set<String> = [
        "application support", "caches", "containers", "group containers", "developer", "logs", "saved application state",
    ]
    private static let sensitiveSupport: Set<String> = [
        "com.apple.tcc", "com.apple.knowledge", "com.apple.sharedfilelist", "com.apple.backgroundtaskmanagementagent",
        "cloud docs", "clouddocs", "fileprovider", "com.apple.fileprovider", "mobilesync", "halcyon", "com.serein.halcyon",
    ]

    static func evaluate(path: String, isDirectory: Bool, running: SweepRunningApplications) -> Self {
        let original = SweepClassification.components(path)
        var parts = original[...]
        if parts.first?.lowercased() == "volumes", parts.count >= 2 { parts = parts.dropFirst(2) }
        let names = parts.prefix(5).map { $0.lowercased() }
        if names.first == "users", names.count >= 3, names[2] == "library", names.count >= 4, areas.contains(names[3]) {
            let area = names[3]
            // Do not relax an enclosing system/trash path. A protected filesystem flag is
            // handled independently by the descriptor walker, including for a scoped subfolder.
            if SweepClassification.protectedPath(original) { return Self(blocked: true, blocksDescendants: true) }
            if names.count == 4 { return Self(blocked: true, inspectChildren: true, listsOwners: true) }
            let label = names[4]
            if area == "application support", sensitiveSupport.contains(label) {
                return Self(blocked: true, blocksDescendants: true)
            }
            if parts.count == 5, !isDirectory { return Self(blocked: true, blocksDescendants: true) }
            if (area == "containers" || area == "group containers"), UUID(uuidString: label) != nil {
                // Opaque containers cannot be identified safely from their directory names.
                return Self(blocked: true, blocksDescendants: true)
            }
            let owner = SweepClassification.classify(path: path, kind: .folder, usage: .zero).owner
            if running.protects(label: label, area: area, ownerID: owner?.identifier) {
                return Self(blocked: true, blocksDescendants: true, reason: .runningApplication)
            }
            if area == "group containers", running.hasUnverifiedGroupOwner(label) {
                return Self(blocked: true, blocksDescendants: true)
            }
            return Self(trashOnly: true)
        }
        let blocked = SweepClassification.protectedPath(original)
        // Only these prefixes can change from a structural root into an ordinary or protected
        // location at the next component. Elsewhere only a reserved basename can add protection.
        let structural: Bool
        switch names.first {
        case nil: structural = true
        case "users": structural = parts.count <= 2 || (parts.count == 3 && names[2] == "library")
        case "private", "usr": structural = parts.count == 1 || (parts.count == 2 && (names[1] == "tmp" || names[1] == "local"))
        case "applications", "opt", "volumes": structural = parts.count == 1
        default: structural = false
        }
        return Self(blocked: blocked, blocksDescendants: blocked && !structural, inspectChildren: structural)
    }

    func child(_ name: String, parent: String, isDirectory: Bool, running: SweepRunningApplications) -> Self {
        if blocksDescendants { return self }
        if name.utf8.first == 46 && SweepClassification.isProtectedName(name) {
            return Self(blocked: true, blocksDescendants: true)
        }
        if inspectChildren { return Self.evaluate(path: parent == "/" ? "/" + name : parent + "/" + name,
                                                  isDirectory: isDirectory, running: running) }
        return Self(trashOnly: trashOnly)
    }
}
