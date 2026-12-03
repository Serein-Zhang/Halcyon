import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

struct SweepClassification {
    var category: SweepCategory = .other
    var safety: SweepSafety = .resetsApplicationState
    var owner: SweepOwner?

    static let dataPath = "/System/Volumes/Data"
    private static let protectedTrees: Set<String> = [
        "system", "library", "bin", "sbin", "etc", "dev", "cores", "var", "usr", "volumesbackup",
    ]
    private static let protectedNames: Set<String> = [
        ".trash", ".trashes", ".spotlight-v100", ".fseventsd", ".documentrevisions-v100",
        ".appledouble", ".appledesktop", ".temporaryitems", ".sweep-cleanup",
    ]
    private static let privateLibraryTrees: Set<String> = [
        "keychains", "mail", "messages", "safari", "accounts", "calendars", "cloudstorage", "mobile documents",
    ]
    private static let packages: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "prefpane", "kext", "pkg", "xcodeproj",
        "xcworkspace", "playground", "photoslibrary", "photolibrary", "rtfd", "wdgt", "vst", "component",
    ]
    private static let libraryCategories: [String: SweepCategory] = [
        "caches": .cache, "logs": .log, "containers": .applicationData,
        "group containers": .applicationData, "application support": .applicationData,
        "saved application state": .applicationData,
    ]
    private static let knownApplicationOwners: [String: (identifier: String, name: String)] = [
        "com.apple.safari": ("com.apple.Safari", "Safari"),
        "com.apple.mail": ("com.apple.mail", "Mail"),
        "com.apple.dt.xcode": ("com.apple.dt.Xcode", "Xcode"),
        "com.apple.iphonesimulator": ("com.apple.iphonesimulator", "Simulator"),
        "com.google.chrome": ("com.google.Chrome", "Google Chrome"),
        "org.mozilla.firefox": ("org.mozilla.firefox", "Firefox"),
        "com.microsoft.vscode": ("com.microsoft.VSCode", "Visual Studio Code"),
        "com.microsoft.edgemac": ("com.microsoft.edgemac", "Microsoft Edge"),
        "com.microsoft.teams2": ("com.microsoft.teams2", "Microsoft Teams"),
        "com.microsoft.onedrive": ("com.microsoft.OneDrive", "OneDrive"),
        "com.tinyspeck.slackmacgap": ("com.tinyspeck.slackmacgap", "Slack"),
        "com.hnc.discord": ("com.hnc.Discord", "Discord"),
        "com.spotify.client": ("com.spotify.client", "Spotify"),
        "com.valvesoftware.steam": ("com.valvesoftware.steam", "Steam"),
        "com.docker.docker": ("com.docker.docker", "Docker"),
        "code": ("com.microsoft.VSCode", "Visual Studio Code"),
        "slack": ("com.tinyspeck.slackmacgap", "Slack"),
        "discord": ("com.hnc.Discord", "Discord"),
        "spotify": ("com.spotify.client", "Spotify"),
        "steam": ("com.valvesoftware.steam", "Steam"),
    ]
    private static let nestedApplicationOwners: [String: (identifier: String, name: String)] = [
        "google/chrome": ("com.google.Chrome", "Google Chrome"),
        "mozilla/firefox": ("org.mozilla.firefox", "Firefox"),
        "microsoft/edge": ("com.microsoft.edgemac", "Microsoft Edge"),
        "microsoft/teams": ("com.microsoft.teams2", "Microsoft Teams"),
        "microsoft/onedrive": ("com.microsoft.OneDrive", "OneDrive"),
    ]

    static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return packages.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .package) == true
    }

    static func isProtectedName(_ name: String) -> Bool {
        protectedNames.contains { caseInsensitiveEqual(name, $0) }
            || caseInsensitivePrefix(name, ".sweep-cleanup-")
    }

    static func components(_ path: String) -> [Substring] {
        let parts = path.split(separator: "/")
        if path.hasPrefix("/"), starts(with: parts, ["System", "Volumes", "Data"]) {
            return Array(parts.dropFirst(3))
        }
        return parts
    }

    /// Returns whether this node is protected; callers decide separately whether protection
    /// propagates to descendants (for example, because of filesystem flags).
    static func protectedPath(_ originalParts: [Substring]) -> Bool {
        var parts = originalParts
        let externalVolume = starts(with: parts, ["Volumes"])
        if externalVolume {
            guard parts.count > 2 else { return true }
            parts.removeFirst(2)
            guard !parts.isEmpty else { return true }
        }
        guard let first = parts.first else { return true }
        if parts.contains(where: { isProtectedName(String($0)) }) { return true }

        let root = String(first)
        if protectedTrees.contains(where: { caseInsensitiveEqual(root, $0) }) {
            if !externalVolume, caseInsensitiveEqual(root, "usr"), parts.count > 2,
               caseInsensitiveEqual(parts[1], "local") {
                return false
            }
            return true
        }
        if caseInsensitiveEqual(root, "private") {
            // External-volume system-style trees are conservative; on the startup volume,
            // temporary items (but not the temporary directory itself) may be selected.
            if externalVolume { return true }
            return parts.count < 3 || !caseInsensitiveEqual(parts[1], "tmp")
        }
        if externalVolume, ["applications", "opt"].contains(where: { caseInsensitiveEqual(root, $0) }) {
            return true
        }
        if ["users", "volumes", "applications", "opt"].contains(where: { caseInsensitiveEqual(root, $0) }),
           parts.count == 1 {
            return true
        }
        if caseInsensitiveEqual(root, "users") {
            if parts.count == 2 { return true }
            if parts.count >= 3, caseInsensitiveEqual(parts[2], "library") {
                if parts.count == 3 { return true }
                if privateLibraryTrees.contains(where: { caseInsensitiveEqual(parts[3], $0) }) { return true }
            }
        }
        return false
    }

    static func classify(path: String, kind: SweepNode.Kind, usage: SweepUsage) -> Self {
        var parts = components(path)
        if starts(with: parts, ["Volumes"]), parts.count > 2 {
            // Preserve recognizable home folders on mounted volumes without treating the
            // mounted-volume prefix as part of the software owner or category.
            parts.removeFirst(2)
        }
        let leaf = parts.last.map(String.init) ?? ""
        if kind == .package, caseInsensitiveSuffix(leaf, ".app") {
            let name = String(leaf.dropLast(4))
            return Self(category: .application, owner: SweepOwner(
                identifier: path, name: name.isEmpty ? leaf : name, applicationURL: URL(fileURLWithPath: path)))
        }
        if starts(with: parts, ["opt", "homebrew"])
            || (starts(with: parts, ["usr", "local"]) && parts.contains(where: { caseInsensitiveEqual($0, "Cellar") })) {
            return Self(category: .developerArtifact, owner: owner("homebrew", name: "Homebrew"))
        }
        if parts.contains(where: { caseInsensitiveEqual($0, ".docker") }) {
            return Self(category: .applicationData, owner: owner("com.docker.docker"))
        }

        if let library = parts.firstIndex(where: { caseInsensitiveEqual($0, "Library") }),
           parts.count > library + 1 {
            let area = String(parts[library + 1])
            let inner = Array(parts.dropFirst(library + 2))
            let label = inner.first.map(String.init)
            if caseInsensitiveEqual(area, "Developer") {
                let isDerivedData = starts(with: inner, ["Xcode", "DerivedData"])
                if isDerivedData {
                    return Self(category: .developerArtifact, safety: .safe, owner: owner("com.apple.dt.Xcode"))
                }
                if starts(with: inner, ["Xcode"]) || starts(with: inner, ["CoreSimulator"]) {
                    return Self(category: .developerArtifact, owner: owner("com.apple.dt.Xcode"))
                }
            }
            if let category = libraryCategories[area.lowercased()] {
                if let label {
                    let lower = label.lowercased()
                    if category == .cache, lower == "homebrew" {
                        return Self(category: .cache, safety: .safe, owner: owner("homebrew", name: "Homebrew"))
                    }
                    if category == .cache, ["npm", "pnpm", "yarn"].contains(lower) {
                        return Self(category: .cache, safety: .safe, owner: owner(lower))
                    }
                    if isDockerLabel(lower) {
                        return Self(category: category, owner: owner("com.docker.docker"))
                    }
                }
                let attribution = label.map {
                    applicationOwner(area: area, label: $0, following: inner.dropFirst().first.map(String.init))
                }
                let safety: SweepSafety = category == .cache || category == .log ? .safe : .resetsApplicationState
                return Self(category: category, safety: safety, owner: attribution)
            }
        }
        if let cache = packageManagerCache(parts) {
            return Self(category: .cache, safety: .safe, owner: owner(cache.identifier, name: cache.name))
        }

        if parts.contains(where: { caseInsensitiveEqual($0, ".yarn") }) {
            return Self(category: .developerArtifact, owner: owner("yarn"))
        }
        if parts.contains(where: { caseInsensitiveEqual($0, "Downloads") }) {
            return Self(category: .download)
        }
        if kind == .file, max(usage.logical, usage.allocated) >= 512 * 1_024 * 1_024 {
            return Self(category: .largeFile)
        }
        return Self()
    }

    private static func applicationOwner(area: String, label: String, following: String?) -> SweepOwner {
        guard !caseInsensitiveEqual(area, "Group Containers") else { return owner(label) }
        if caseInsensitiveEqual(area, "Saved Application State"), caseInsensitiveSuffix(label, ".savedState") {
            return owner(String(label.dropLast(".savedState".count)))
        }
        if let following,
           let known = nestedApplicationOwners["\(label.lowercased())/\(following.lowercased())"] {
            return owner(known.identifier, name: known.name)
        }
        if let known = knownApplicationOwners[label.lowercased()] {
            return owner(known.identifier, name: known.name)
        }
        return owner(label)
    }

    private static func isDockerLabel(_ label: String) -> Bool {
        label.hasSuffix(".docker") || label == "com.docker.docker" || label == "docker desktop" || label == "docker"
    }

    private static func owner(_ identifier: String, name: String? = nil) -> SweepOwner {
        let known = knownApplicationOwners[identifier.lowercased()]
        return SweepOwner(identifier: known?.identifier ?? identifier, name: name ?? known?.name ?? identifier)
    }

    private static func starts(with parts: [Substring], _ expected: [String]) -> Bool {
        guard parts.count >= expected.count else { return false }
        return zip(parts, expected).allSatisfy { pair in caseInsensitiveEqual(pair.0, pair.1) }
    }

    private static func packageManagerCache(_ parts: [Substring]) -> (identifier: String, name: String)? {
        if isUserHomePath(parts, [".npm"])
            || isUserHomePath(parts, [".cache", "npm"])
            || isUserHomePath(parts, ["Library", "Caches", "npm"])
        {
            return ("npm", "npm")
        }
        if isUserHomePath(parts, [".cache", "pip"])
            || isUserHomePath(parts, ["Library", "Caches", "pip"])
        {
            return ("pip", "pip")
        }
        if isUserHomePath(parts, [".cache", "yarn"])
            || isUserHomePath(parts, [".yarn", "cache"])
            || isUserHomePath(parts, ["Library", "Caches", "yarn"])
        {
            return ("yarn", "Yarn")
        }
        if isUserHomePath(parts, [".cache", "pnpm"])
            || isUserHomePath(parts, [".pnpm-store"])
            || isUserHomePath(parts, ["Library", "Caches", "pnpm"])
        {
            return ("pnpm", "pnpm")
        }
        if isUserHomePath(parts, [".gradle", "caches"])
            || isUserHomePath(parts, ["Library", "Caches", "Gradle"])
        {
            return ("gradle", "Gradle")
        }
        if isUserHomePath(parts, [".cargo", "registry"])
            || isUserHomePath(parts, [".cargo", "git"])
            || isUserHomePath(parts, ["Library", "Caches", "Cargo"])
        {
            return ("cargo", "Cargo")
        }
        if isUserHomePath(parts, [".cache", "go-build"])
            || isUserHomePath(parts, ["go", "pkg", "mod"])
            || isUserHomePath(parts, ["Library", "Caches", "Go"])
            || isUserHomePath(parts, ["Library", "Caches", "go-build"])
        {
            return ("go", "Go")
        }
        if isUserHomePath(parts, ["Library", "Caches", "Homebrew"]) {
            return ("homebrew", "Homebrew")
        }
        if isUserHomePath(parts, ["Library", "Caches", "CocoaPods"]) {
            return ("cocoapods", "CocoaPods")
        }
        return nil
    }

    private static func isUserHomePath(_ parts: [Substring], _ expected: [String]) -> Bool {
        guard parts.count >= expected.count + 2, caseInsensitiveEqual(parts[0], "Users") else { return false }
        return zip(parts.dropFirst(2), expected).allSatisfy { caseInsensitiveEqual($0.0, $0.1) }
    }

    private static func caseInsensitiveEqual(_ value: some StringProtocol, _ expected: String) -> Bool {
        let lhs = value.utf8
        let rhs = expected.utf8
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { pair in asciiLower(pair.0) == asciiLower(pair.1) }
    }

    private static func caseInsensitivePrefix(_ value: String, _ prefix: String) -> Bool {
        guard value.utf8.count >= prefix.utf8.count else { return false }
        return zip(value.utf8.prefix(prefix.utf8.count), prefix.utf8)
            .allSatisfy { pair in asciiLower(pair.0) == asciiLower(pair.1) }
    }

    private static func caseInsensitiveSuffix(_ value: String, _ suffix: String) -> Bool {
        guard value.utf8.count >= suffix.utf8.count else { return false }
        return zip(value.utf8.suffix(suffix.utf8.count), suffix.utf8)
            .allSatisfy { pair in asciiLower(pair.0) == asciiLower(pair.1) }
    }

    private static func asciiLower(_ byte: UInt8) -> UInt8 {
        (65...90).contains(byte) ? byte + 32 : byte
    }
}

/// AppKit lookups stay on the platform side; Core uses only the owner value object.
@MainActor
package enum SweepApplications {
    /// Returns an optional workspace icon; callers should use their generic app symbol on nil.
    package static func icon(for owner: SweepOwner) -> NSImage? {
        guard let url = owner.applicationURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner.identifier)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// Enriches a bundle-ID owner with its display name and app URL when Launch Services knows it.
    package static func resolve(_ owner: SweepOwner) -> SweepOwner {
        resolve(owner) { identifier in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return nil }
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first?.localizedName
                ?? FileManager.default.displayName(atPath: url.deletingPathExtension().path)
            return (url: url, name: name)
        }
    }

    /// Injectable lookup for deterministic snapshots and tests; it performs no workspace lookup itself.
    package static func resolve(
        _ owner: SweepOwner, lookup: (String) -> (url: URL, name: String?)?
    ) -> SweepOwner {
        guard owner.applicationURL == nil, owner.identifier.contains("."), let application = lookup(owner.identifier)
        else { return owner }
        return SweepOwner(
            identifier: owner.identifier, name: application.name ?? owner.identifier, applicationURL: application.url)
    }

    /// Converts a single running-application snapshot to paths; nil bundle URLs are omitted.
    package static func runningBundlePaths(snapshot: [URL?]) -> [String] {
        snapshot.compactMap { $0?.path }
    }

    /// Captures one current AppKit snapshot for the scanner to inject into its immutable instance.
    package static func runningBundlePaths() -> [String] {
        runningBundlePaths(snapshot: NSWorkspace.shared.runningApplications.map(\.bundleURL))
    }
}
