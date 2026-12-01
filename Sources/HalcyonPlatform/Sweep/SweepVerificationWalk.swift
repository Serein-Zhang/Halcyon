import CryptoKit
import Darwin
import Foundation

/// Descriptor-relative manifest verifier. Inventory scans use SweepScanKernel;
/// actions still obtain every identity from live stat and validate the manifest.
final class SweepWalker {
    static let maxDepth = SweepScanKernel.directoryDepth
    static let childrenLimit = SweepScanKernel.childrenLimit

    let scanner: SweepScanner
    let device: Int64
    private let manifest: SweepManifest?
    private let digestVersion: SweepDigestVersion
    private let links: SweepHardLinks?
    private let progress: ((SweepScanProgress) -> Void)?
    private let checking: @Sendable () throws -> Void
    private var items = 0
    private var usage = SweepUsage.zero
    private var nextProgress = ContinuousClock.now
    private var permissionDenied = 0
    private var otherUnreadable = 0
    private var skippedMounts = 0
    private var examples: [URL] = []

    init(scanner: SweepScanner, device: Int64, accountSizes: Bool = false,
         manifest: SweepManifest? = nil, progress: ((SweepScanProgress) -> Void)? = nil,
         digestVersion: SweepDigestVersion = .legacy,
         checkCancellation: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() }) {
        self.scanner = scanner
        self.device = device
        self.manifest = manifest
        self.progress = progress
        self.digestVersion = digestVersion
        self.checking = checkCancellation
        links = accountSizes ? SweepHardLinks(checkCancellation: checkCancellation) : nil
    }

    var coverage: SweepScanCoverage {
        SweepScanCoverage(permissionDenied: permissionDenied, otherUnreadable: otherUnreadable,
                          skippedMounts: skippedMounts, unreadableExamples: examples)
    }

    private struct Frame {
        let listing: SweepDirectoryListing
        let path: String
        let depth: Int
        let identity: SweepIdentity
        let ancestorRestricted: Bool
        let showChildren: Bool
        let policy: SweepPathPolicy
        var entry: Entry
        var ordered: SHA256?
        var leaves: SweepTreeDigest.Leaves?
        var childHashes: [SweepTreeDigest.Child] = []

        mutating func row(_ name: UnsafePointer<CChar>, length: UInt16, identity: SweepIdentity) {
            guard !entry.protected, entry.complete else { return }
            if ordered != nil {
                withUnsafeBytes(of: length) { ordered?.update(bufferPointer: $0) }
                ordered?.update(bufferPointer: UnsafeRawBufferPointer(start: name, count: Int(length)))
                withUnsafeBytes(of: identity) { ordered?.update(bufferPointer: $0) }
            }
            if !identity.isDirectory { leaves?.append(name, length: Int(length), identity: identity) }
        }
        mutating func include(_ child: Entry) {
            if !entry.protected, entry.complete, child.kind == .folder || child.kind == .package,
               let digest = child.digest {
                digest.withUnsafeBytes { ordered?.update(bufferPointer: $0) }
                if leaves != nil, let identity = child.identity {
                    let name = Array(child.name.utf8CString)
                    let metadata = SweepTreeDigest.directoryMetadata(name: name, identity: identity)
                    childHashes.append(SweepTreeDigest.Child(name: name, metadata: metadata, digest: digest))
                }
            }
            entry.include(child, visible: showChildren)
        }
    }

    private func record(_ failure: SweepFailure, at path: String) {
        if failure == .permissionDenied { permissionDenied += 1 } else { otherUnreadable += 1 }
        if examples.count < 64 { examples.append(URL(fileURLWithPath: path)) }
    }

    private func count(_ size: SweepUsage) {
        if items < .max { items += 1 }
        usage.add(size)
    }

    private func frame(_ fd: Int32, ownsFD: Bool, path: String, name: String, identity: SweepIdentity,
                       depth: Int, visible: Bool, ancestorRestricted: Bool, policy: SweepPathPolicy,
                       useBulk: Bool) throws -> Result<Frame, SweepFailure> {
        let active = scanner.applications.bundleKeys.contains(identity.key)
        let kind: SweepNode.Kind = visible && SweepClassification.isPackage(name) ? .package : .folder
        let show = visible && kind == .folder && (depth < SweepScanKernel.visibleDepth || policy.listsOwners || policy.inspectChildren)
        let blocked = ancestorRestricted || identity.isRestricted || active || policy.blocked
        let entry = Entry(name: name, kind: kind, identity: identity, usage: identity.usage,
                          protected: blocked, reason: active ? .runningApplication : policy.reason,
                          trashOnly: policy.trashOnly, listsOwners: policy.listsOwners && visible)
        let listing: SweepDirectoryListing
        do {
            listing = try ownsFD
                ? SweepDirectoryListing(taking: fd, useBulk: useBulk, verifiedAPFSDevice: useBulk ? device : nil)
                : SweepDirectoryListing(borrowing: fd, useBulk: useBulk)
        } catch let failure as SweepFailure { return .failure(failure) }
        try manifest?.write(.enter, name: name, identity: identity)
        return .success(Frame(listing: listing, path: path, depth: depth, identity: identity,
                              ancestorRestricted: ancestorRestricted || identity.protectsDescendants || active,
                              showChildren: show, policy: policy, entry: entry,
                              ordered: !blocked && digestVersion == .legacy ? SHA256() : nil,
                              leaves: !blocked && digestVersion == .directoryV1 ? .init() : nil))
    }

    private enum Next {
        case missing(Entry)
        case leaf(Entry)
        case directory(Frame)
    }

    private func step(_ name: UnsafePointer<CChar>, length: UInt16, frame: inout Frame,
                      volume: SweepTraversalVolume, useBulk: Bool) throws -> Next {
        let component = String(cString: name)
        let path = frame.path == "/" ? "/" + component : frame.path + "/" + component
        func unavailable(_ identity: SweepIdentity? = nil) -> Next {
            count(identity?.usage ?? .zero)
            return .missing(Entry(name: component, kind: identity == nil ? .unavailable : .folder,
                                  identity: identity, usage: identity?.usage, complete: false, protected: true))
        }
        let identity: SweepIdentity
        do { identity = try SweepIdentity.read(frame.listing.fd, name) }
        catch let failure as SweepFailure { record(failure, at: path); return unavailable() }
        guard identity.device == device else { skippedMounts += 1; return unavailable() }
        let policy = frame.policy.child(component, parent: frame.path, isDirectory: identity.isDirectory,
                                        running: scanner.applications)
        if identity.isDirectory {
            frame.row(name, length: length, identity: identity)
            guard frame.depth + 1 < Self.maxDepth else {
                record(.fileSystem(code: ELOOP), at: path)
                return unavailable(identity)
            }
            let fd = openat(frame.listing.fd, name, sweepDirectoryFlags)
            guard fd >= 0 else { record(sweepErrno(errno), at: path); return unavailable(identity) }
            let current: SweepIdentity
            let info: statfs
            do {
                current = try SweepIdentity.read(fd)
                info = try SweepTraversalVolume.read(fd)
            } catch let failure as SweepFailure {
                _ = close(fd)
                record(failure, at: path)
                return unavailable(identity)
            } catch {
                _ = close(fd)
                throw error
            }
            guard SweepTraversalVolume(info) == volume else { _ = close(fd); skippedMounts += 1; return unavailable() }
            guard current == identity else { _ = close(fd); record(.changedSinceScan, at: path); return unavailable() }
            switch try self.frame(fd, ownsFD: true, path: path, name: component, identity: identity,
                                  depth: frame.depth + 1, visible: frame.showChildren,
                                  ancestorRestricted: frame.ancestorRestricted, policy: policy, useBulk: useBulk) {
            case .success(let child): count(identity.usage); return .directory(child)
            case .failure(let failure): record(failure, at: path); return unavailable(identity)
            }
        }
        let size = try identity.links > 1 && !(links?.insert(identity.inode) ?? true) ? .zero : identity.usage
        let active = scanner.applications.bundleKeys.contains(identity.key)
        let blocked = frame.ancestorRestricted || identity.isRestricted || active || policy.blocked
        count(size)
        try manifest?.write(.file, name: component, identity: identity)
        frame.row(name, length: length, identity: identity)
        return .leaf(Entry(name: component, kind: identity.isLink ? .symbolicLink : .file, identity: identity,
                           usage: size, protected: blocked, reason: active ? .runningApplication : policy.reason,
                           trashOnly: policy.trashOnly))
    }

    func directory(_ fd: Int32, identity: SweepIdentity, path: String, depth: Int, visible: Bool,
                   name: String = "", ancestorRestricted: Bool = false) throws -> Entry {
        var physical = try SweepTraversalVolume.read(fd)
        let useBulk = SweepTraversalIO.isLocalAPFS(&physical)
        let volume = SweepTraversalVolume(physical)
        let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: scanner.applications)
        count(identity.usage)
        let first = try frame(fd, ownsFD: false, path: path, name: name, identity: identity, depth: depth,
                              visible: visible, ancestorRestricted: ancestorRestricted, policy: policy, useBulk: useBulk)
        let root: Frame
        switch first {
        case .success(let found): root = found
        case .failure(let failure):
            record(failure, at: path)
            return Entry(name: name, kind: .folder, identity: identity, usage: identity.usage, complete: false)
        }
        var stack = [root]
        while !stack.isEmpty {
            try checking()
            if let progress, items >= 128, .now >= nextProgress {
                nextProgress = .now + .milliseconds(350)
                let rows = stack[0].entry.children.prefix(Self.childrenLimit).map { node in
                    SweepPreviewSnapshot.Row(name: node.name, kind: node.kind, usage: node.usage,
                                             complete: node.complete, items: node.items)
                }
                progress(SweepPreviewSnapshot(rootPath: path, rootName: name, rootKind: root.entry.kind,
                                              usage: usage, items: items, rows: rows, currentPath: stack.last?.path).event())
                try checking()
            }
            let last = stack.count - 1
            let listing = stack[last].listing
            let result: Result<Next, Error>?
            do {
                result = try listing.next { name, length, _, _ in
                    Result { try step(name, length: length, frame: &stack[last], volume: volume, useBulk: useBulk) }
                }
            } catch let failure as SweepFailure {
                record(failure, at: stack[last].path)
                stack[last].entry.complete = false
                if failure == .fileSystem(code: EILSEQ) { count(.zero); stack[last].entry.addItems(1); continue }
                result = nil
            }
            if let result {
                switch try result.get() {
                case .missing(let entry), .leaf(let entry): stack[last].include(entry)
                case .directory(let next): stack.append(next)
                }
                continue
            }
            var completed = stack.removeLast()
            if try SweepIdentity.read(completed.listing.fd) != completed.identity {
                record(.changedSinceScan, at: completed.path)
                completed.entry.complete = false
            }
            try manifest?.write(.leave, name: completed.entry.name, identity: completed.identity)
            if completed.entry.listsOwners { completed.entry.children.sort(by: Entry.larger) }
            if completed.entry.complete && !completed.entry.protected {
                if let ordered = completed.ordered { completed.entry.digest = ordered.finalize() }
                else if let leaves = try completed.leaves?.finalize(checking: checking) {
                    completed.entry.digest = try SweepTreeDigest.directory(leaves, children: &completed.childHashes, checking: checking)
                    completed.entry.digestVersion = .directoryV1
                }
            }
            if stack.isEmpty { return completed.entry }
            stack[stack.count - 1].include(completed.entry)
        }
        throw SweepFailure.scanEndedWithoutResult
    }
}
