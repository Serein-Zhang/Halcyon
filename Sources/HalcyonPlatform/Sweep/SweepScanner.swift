import CryptoKit
import Darwin
import Foundation
import SQLite3

package struct SweepScanTiming: Sendable {
    package let stage: String
    package let nanoseconds: UInt64
    package let reusedSubtrees: Int
    package let reusedItems: Int
}

/// Absolute paths in results are physical, so aliases (including /var) cannot bypass policy.
package struct SweepScanner: Sendable {
    let applications: SweepRunningApplications
    private let indexStore: SweepScanIndexStore?
    private let pendingApplicationPaths: [String]?
    private let timings: (@Sendable (SweepScanTiming) -> Void)?

    package init(runningBundlePaths: [String], indexStore: SweepScanIndexStore? = nil) {
        self.init(applications: SweepRunningApplications(paths: runningBundlePaths), indexStore: indexStore)
    }

    init(applications: SweepRunningApplications, indexStore: SweepScanIndexStore? = nil,
         pendingApplicationPaths: [String]? = nil, timings: (@Sendable (SweepScanTiming) -> Void)? = nil) {
        self.applications = applications
        self.indexStore = indexStore
        self.pendingApplicationPaths = pendingApplicationPaths
        self.timings = timings
    }

    package static func live() async -> Self {
        await live(indexStore: .live)
    }

    package static func live(indexStore: SweepScanIndexStore?,
                             timings: (@Sendable (SweepScanTiming) -> Void)? = nil) async -> Self {
        let start = timings.map { _ in DispatchTime.now().uptimeNanoseconds }
        let paths = await SweepApplications.runningBundlePaths()
        if let start { timings?(SweepScanTiming(stage: "app_snapshot", nanoseconds: DispatchTime.now().uptimeNanoseconds - start,
                                                reusedSubtrees: 0, reusedItems: 0)) }
        return Self(applications: SweepRunningApplications(paths: []), indexStore: indexStore,
                    pendingApplicationPaths: paths, timings: timings)
    }

    private func mark(_ stage: String, _ start: inout UInt64?, reusedSubtrees: Int = 0, reusedItems: Int = 0) {
        guard let timings, let previous = start else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        start = now
        timings(SweepScanTiming(stage: stage, nanoseconds: now - previous,
                                reusedSubtrees: reusedSubtrees, reusedItems: reusedItems))
    }

    package func scan(
        _ scope: SweepScope, progress: @escaping (SweepScanProgress) -> Void
    ) throws -> SweepInventory {
        try scan(scope, allowingReuse: true, progress: progress)
    }

    private func scan(
        _ scope: SweepScope, allowingReuse: Bool, target: SweepDirectoryTarget? = nil,
        publisher: SweepPreviewPublisher? = nil, deferIndexWrite: Bool = false,
        progress: @escaping (SweepScanProgress) -> Void
    ) throws -> SweepInventory {
        try Task.checkCancellation()
        var stageStart = timings.map { _ in DispatchTime.now().uptimeNanoseconds }
        let requested: URL
        switch scope {
        case .folder(let url):
            requested = url
        case .startupVolume:
            let data = SweepClassification.dataPath
            requested = URL(fileURLWithPath: access(data, F_OK) == 0 ? data : "/", isDirectory: true)
        }
        guard requested.isFileURL else { throw SweepFailure.invalidScope }
        let accessed = requested.startAccessingSecurityScopedResource()
        defer { if accessed { requested.stopAccessingSecurityScopedResource() } }
        let scanURL = target?.url ?? requested

        var requestedPath = scanURL.path
        while requestedPath.count > 1 && requestedPath.last == "/" { requestedPath.removeLast() }
        var original = stat()
        if lstat(requestedPath, &original) != 0 {
            if target != nil, errno == ENOENT || errno == ENOTDIR { throw SweepFailure.changedSinceScan }
            throw sweepErrno(errno)
        }
        guard SweepIdentity(original).isDirectory else {
            throw target == nil ? SweepFailure.invalidScope : SweepFailure.changedSinceScan
        }
        guard let resolved = realpath(requestedPath, nil) else { throw sweepErrno(errno) }
        defer { free(resolved) }
        guard let path = String(validatingCString: resolved) else { throw SweepFailure.invalidScope }
        let fd = open(resolved, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { close(fd) }
        let identity = try SweepIdentity.read(fd)
        guard identity.sameObject(as: SweepIdentity(original)) else { throw SweepFailure.changedSinceScan }
        if let target {
            guard path.utf8.elementsEqual(target.url.path.utf8), identity.sameObject(as: target.identity) else {
                throw SweepFailure.changedSinceScan
            }
        }
        let ancestorRestricted = try Self.hasProtectedAncestorFlags(path)
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0 else { throw sweepErrno(errno) }
        let physicalVolume = SweepTraversalVolume(volume)
        if let target, physicalVolume != target.volume { throw SweepFailure.changedSinceScan }
        let rootName = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
        let rootIsPackage = SweepClassification.isPackage(rootName)
        mark("open_scope", &stageStart)
        let session = indexStore?.begin(path: path, root: identity, fd: fd, allowingReuse: allowingReuse) { snapshot, date in
            progress(SweepScanProgress(usage: .zero, items: 0, partialRoot: snapshot, cachedAt: date, currentPath: path))
        }
        // A previous preview should reach the UI before potentially slow signing/owner lookups.
        mark("index_prepare", &stageStart)
        let ready: SweepScanner
        if let pendingApplicationPaths {
            let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: applications)
            let owners = policy.inspectChildren || policy.listsOwners || policy.trashOnly
            let snapshot = try SweepRunningApplications(paths: pendingApplicationPaths, includeDataOwners: owners,
                                                        checkCancellation: { try Task.checkCancellation() })
            ready = SweepScanner(applications: snapshot)
        } else { ready = self }
        try Task.checkCancellation()
        mark("policies", &stageStart)
        let walker = SweepWalker(
            scanner: ready, device: identity.device, accountSizes: true, progress: publisher == nil ? progress : nil,
            publisher: publisher, index: session,
            readOnly: ancestorRestricted || volume.f_flags & UInt32(MNT_RDONLY) != 0
                || Self.insidePackage(path) || rootIsPackage,
            traversal: .inventory(SweepTraversalIO(volume: &volume)))
        let entry = try walker.directory(
            fd, identity: identity, path: path, depth: 0, visible: true,
            name: rootName, ancestorRestricted: ancestorRestricted, volume: volume, needsDigest: target != nil)
        try Task.checkCancellation()
        mark("walk", &stageStart)
        var index: [URL: SweepCandidate] = [:]
        var directories: [URL: SweepDirectoryTarget]? = [:]
        let root = try entry.makeNode(path: path, isScopeRoot: target == nil || target?.isScopeRoot == true,
                                      index: &index, directories: &directories, volume: physicalVolume,
                                      checking: { try Task.checkCancellation() })
        if target != nil {
            let reopened = open(path, sweepAbsoluteDirectoryFlags)
            guard reopened >= 0 else { throw SweepFailure.changedSinceScan }
            defer { _ = close(reopened) }
            guard try SweepIdentity.read(reopened).sameObject(as: identity),
                  try SweepTraversalVolume(SweepTraversalVolume.read(reopened)) == physicalVolume else {
                throw SweepFailure.changedSinceScan
            }
        }
        try Task.checkCancellation()
        mark("materialize", &stageStart)
        let verified = session?.verifyRestoredSubtrees() != false
        mark("index_verify", &stageStart, reusedSubtrees: verified ? session?.reusedSubtrees ?? 0 : 0,
             reusedItems: verified ? session?.reusedItems ?? 0 : 0)
        if !verified {
            try Task.checkCancellation()
            return try SweepScanner(applications: ready.applications, indexStore: indexStore, timings: timings)
                .scan(scope, allowingReuse: false, target: target, publisher: publisher,
                      deferIndexWrite: deferIndexWrite, progress: progress)
        }
        let pendingWrite = session?.deferredWrite(root: root)
        if !deferIndexWrite { pendingWrite?() }
        try Task.checkCancellation()
        return SweepInventory(root: root, coverage: walker.coverage, candidates: index,
                              reusedSubtrees: session?.reusedSubtrees ?? 0, reusedItems: session?.reusedItems ?? 0,
                              directoryTargets: directories ?? [:], indexWrite: deferIndexWrite ? pendingWrite : nil)
    }

    /// Resolves one owner per distinct visible identifier on the main actor, outside the file walk.
    package func scanResolvingOwners(
        _ scope: SweepScope, deferIndexWrite: Bool = false,
        progress: @escaping @Sendable (SweepScanProgress) -> Void
    ) async throws -> SweepInventory {
        try Task.checkCancellation()
        let publisher = SweepPreviewPublisher(deliver: progress)
        defer { publisher.stop() }
        let inventory = try scan(scope, allowingReuse: true, publisher: publisher,
                                 deferIndexWrite: deferIndexWrite, progress: progress)
        publisher.stop()
        var start = timings.map { _ in DispatchTime.now().uptimeNanoseconds }
        let result = try await resolvingOwners(inventory)
        mark("owners", &start)
        return result
    }

    /// A retained visible target from a completed inventory; never from an index preview.
    package func expand(_ target: SweepDirectoryTarget, in scope: SweepScope) async throws -> SweepInventory {
        let inventory = try scan(scope, allowingReuse: false, target: target, progress: { _ in })
        return try await resolvingOwners(inventory)
    }

    private func resolvingOwners(_ inventory: SweepInventory) async throws -> SweepInventory {
        var pending: [SweepOwner] = []
        var unique: Set<String> = []
        func collect(_ node: SweepNode) {
            if let owner = node.owner, unique.insert(owner.identifier).inserted { pending.append(owner) }
            for child in node.children { collect(child) }
        }
        collect(inventory.root)

        var resolved: [String: SweepOwner] = [:]
        resolved.reserveCapacity(pending.count)
        for owner in pending {
            try Task.checkCancellation()
            resolved[owner.identifier] = await SweepApplications.resolve(owner)
        }
        try Task.checkCancellation()

        func replacingOwners(_ node: SweepNode) -> (SweepNode, Bool) {
            var children: [SweepNode]?
            for index in node.children.indices {
                let (child, changed) = replacingOwners(node.children[index])
                if changed {
                    if children == nil { children = Array(node.children[..<index]) }
                    children?.append(child)
                } else if children != nil {
                    children?.append(node.children[index])
                }
            }
            let owner = node.owner.flatMap { resolved[$0.identifier] } ?? node.owner
            let changed = owner != node.owner || children != nil
            guard changed else { return (node, false) }
            return (SweepNode(
                id: node.id, name: node.name, kind: node.kind, usage: node.usage,
                isComplete: node.isComplete, itemCount: node.itemCount,
                children: children ?? node.children, owner: owner,
                category: node.category, safety: node.safety, isTrashOnly: node.isTrashOnly,
                protectionReason: node.protectionReason), true)
        }

        let (root, _) = replacingOwners(inventory.root)
        try Task.checkCancellation()
        return SweepInventory(root: root, coverage: inventory.coverage, candidates: inventory.candidates,
                              reusedSubtrees: inventory.reusedSubtrees, reusedItems: inventory.reusedItems,
                              directoryTargets: inventory.directoryTargets, indexWrite: inventory.indexWrite)
    }

    private static func hasProtectedAncestorFlags(_ path: String) throws -> Bool {
        var prefix = ""
        let dataPath = SweepClassification.dataPath
        let isDataPath = path == dataPath || path.hasPrefix(dataPath + "/")
        for component in path.split(separator: "/").dropLast() {
            try Task.checkCancellation()
            prefix.append("/")
            prefix.append(contentsOf: component)
            if isDataPath && (prefix == "/System" || prefix == "/System/Volumes") { continue }
            var info = stat()
            guard lstat(prefix, &info) == 0 else { throw sweepErrno(errno) }
            let identity = SweepIdentity(info)
            guard identity.isDirectory else { throw SweepFailure.changedSinceScan }
            if identity.protectsDescendants { return true }
        }
        return false
    }

    static func insidePackage(_ path: String) -> Bool {
        SweepClassification.components(path).dropLast().contains { SweepClassification.isPackage(String($0)) }
    }
}

package struct SweepDirectoryTarget: Sendable {
    package let url: URL
    let identity: SweepIdentity
    let volume: SweepTraversalVolume
    let isScopeRoot: Bool
}

package struct SweepInventory: Sendable {
    package let root: SweepNode
    package let coverage: SweepScanCoverage
    package let candidates: [URL: SweepCandidate]
    package var reusedSubtrees = 0
    package var reusedItems = 0
    package var directoryTargets: [URL: SweepDirectoryTarget] = [:]
    fileprivate var indexWrite: (@Sendable () -> Void)?

    package init(root: SweepNode, coverage: SweepScanCoverage, candidates: [URL: SweepCandidate],
                 reusedSubtrees: Int = 0, reusedItems: Int = 0,
                 directoryTargets: [URL: SweepDirectoryTarget] = [:], indexWrite: (@Sendable () -> Void)? = nil) {
        self.root = root
        self.coverage = coverage
        self.candidates = candidates
        self.reusedSubtrees = reusedSubtrees
        self.reusedItems = reusedItems
        self.directoryTargets = directoryTargets
        self.indexWrite = indexWrite
    }

    package mutating func takeIndexWrite() -> (@Sendable () -> Void)? {
        let write = indexWrite
        indexWrite = nil
        return write
    }
}

package struct SweepCandidate: Sendable {
    package let url: URL
    package let usage: SweepUsage
    let identity: SweepIdentity
    let digest: SHA256Digest?
    package var isTrashOnly = false
    var reuseProof: SweepReuseProof? = nil
}

struct SweepFileKey: Hashable, Sendable {
    let device: Int64
    let inode: Int64
}

// Uniform-width fields also allow hashing/writing the bytes with no per-entry encoding allocation.
struct SweepIdentity: Equatable, Sendable {
    let device, inode, generation, mode, flags, size, blocks, links: Int64
    let modificationSeconds, modificationNanos, changeSeconds, changeNanos, birthSeconds, birthNanos: Int64

    init(_ info: stat) {
        device = Int64(info.st_dev)
        inode = Int64(bitPattern: info.st_ino)
        generation = Int64(info.st_gen)
        mode = Int64(info.st_mode)
        flags = Int64(info.st_flags)
        size = info.st_size
        blocks = info.st_blocks
        links = Int64(info.st_nlink)
        modificationSeconds = Int64(info.st_mtimespec.tv_sec)
        modificationNanos = Int64(info.st_mtimespec.tv_nsec)
        changeSeconds = Int64(info.st_ctimespec.tv_sec)
        changeNanos = Int64(info.st_ctimespec.tv_nsec)
        birthSeconds = Int64(info.st_birthtimespec.tv_sec)
        birthNanos = Int64(info.st_birthtimespec.tv_nsec)
    }
    init(
        device: Int64, inode: Int64, generation: Int64, mode: Int64, flags: Int64,
        size: Int64, blocks: Int64, links: Int64,
        modificationSeconds: Int64, modificationNanos: Int64,
        changeSeconds: Int64, changeNanos: Int64, birthSeconds: Int64, birthNanos: Int64
    ) {
        self.device = device
        self.inode = inode
        self.generation = generation
        self.mode = mode
        self.flags = flags
        self.size = size
        self.blocks = blocks
        self.links = links
        self.modificationSeconds = modificationSeconds
        self.modificationNanos = modificationNanos
        self.changeSeconds = changeSeconds
        self.changeNanos = changeNanos
        self.birthSeconds = birthSeconds
        self.birthNanos = birthNanos
    }


    var key: SweepFileKey { SweepFileKey(device: device, inode: inode) }
    var type: Int64 { mode & Int64(S_IFMT) }
    var isDirectory: Bool { type == S_IFDIR }
    var isLink: Bool { type == S_IFLNK }
    var isRegular: Bool { type == S_IFREG }
    var hasProtectedFlags: Bool {
        flags & Int64(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK) != 0
    }
    var protectsDescendants: Bool {
        flags & Int64(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED) != 0
    }
    var isRestricted: Bool { hasProtectedFlags || (!isDirectory && !isRegular && !isLink) }
    var usage: SweepUsage {
        SweepUsage(allocated: min(max(0, blocks), .max / 512) * 512, logical: isDirectory ? 0 : max(0, size))
    }

    func sameObject(as other: Self) -> Bool {
        device == other.device && inode == other.inode && generation == other.generation && type == other.type
            && birthSeconds == other.birthSeconds && birthNanos == other.birthNanos
    }

    func sameContents(as other: Self) -> Bool {
        sameObject(as: other) && size == other.size && mode == other.mode && flags == other.flags
            && links == other.links && modificationSeconds == other.modificationSeconds
            && modificationNanos == other.modificationNanos
    }

    static func read(_ fd: Int32) throws -> Self {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw sweepErrno(errno) }
        return Self(info)
    }

    static func read(_ fd: Int32, _ name: UnsafePointer<CChar>) throws -> Self {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw sweepErrno(errno) }
        return Self(info)
    }
}

let sweepDirectoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
let sweepAbsoluteDirectoryFlags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY

func sweepErrno(_ code: Int32) -> SweepFailure {
    code == EACCES || code == EPERM ? .permissionDenied : .fileSystem(code: code)
}

/// Descriptor-relative walk: no symlink traversal, cross-volume descent or trusted cleanup
/// credentials from disk. Only visible nodes and the currently open directory stack are retained.
final class SweepWalker {
    enum Traversal {
        case verification
        case inventory(SweepTraversalIO)
    }

    static let maxDepth = 96
    static let visibleDepth = 3
    static let childrenLimit = 20

    let scanner: SweepScanner
    private var packageTypes: [String: Bool] = [:]
    let device: Int64
    let readOnly: Bool
    let manifest: SweepManifest?
    private let index: SweepIndexSession?
    private let indexReader: SweepIndexSession.Reader?
    private var restoredShards: [SweepIndexHit] = []
    private let traversal: Traversal
    private let links: SweepHardLinks?
    private let linkQuota: SweepLinkQuota
    private var speculativeShards: SweepParallelShards?
    private let progress: ((SweepScanProgress) -> Void)?
    private let publisher: SweepPreviewPublisher?
    private let checkCancellation: @Sendable () throws -> Void
    private var items = 0
    private var lastProgressPoll = 0
    private var usage = SweepUsage.zero
    private var publishAfter = ContinuousClock.now
    private var progressRoot: (path: String, name: String)?
    private var progressRows: [SweepPreviewSnapshot.Row] = []
    private var previewItems = 0
    private var previewUsage = SweepUsage.zero
    private var lastCompletedPath: String?
    private var activityPool: SweepPrefetch?
    private var permissionDenied = 0
    private var otherUnreadable = 0
    private var skippedMounts = 0
    private var examples: [URL] = []

    init(
        scanner: SweepScanner, device: Int64, accountSizes: Bool = false,
        manifest: SweepManifest? = nil, progress: ((SweepScanProgress) -> Void)? = nil,
        publisher: SweepPreviewPublisher? = nil,
        index: SweepIndexSession? = nil, readOnly: Bool = false,
        traversal: Traversal = .verification,
        speculativeShards: SweepParallelShards? = nil,
        indexReader: SweepIndexSession.Reader? = nil,
        linkQuota: SweepLinkQuota = .shared,
        checkCancellation: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() }
    ) {
        self.scanner = scanner
        self.device = device
        self.manifest = manifest
        if case .inventory = traversal, manifest == nil {
            self.traversal = traversal
            self.index = index
            self.indexReader = index?.reader ?? indexReader
        } else {
            self.traversal = .verification
            self.index = nil
            self.indexReader = nil
        }
        self.progress = progress
        self.publisher = publisher
        self.readOnly = readOnly
        self.checkCancellation = checkCancellation
        self.speculativeShards = speculativeShards
        self.linkQuota = linkQuota
        links = accountSizes ? SweepHardLinks(checkCancellation: checkCancellation) : nil
    }

    var coverage: SweepScanCoverage {
        SweepScanCoverage(permissionDenied: permissionDenied, otherUnreadable: otherUnreadable,
                          skippedMounts: skippedMounts, unreadableExamples: examples)
    }

    private func publish(_ frames: [Frame]) throws {
        guard progress != nil || publisher != nil || activityPool != nil, items - lastProgressPoll >= 128 else { return }
        lastProgressPoll = items
        let now = ContinuousClock.now
        guard now >= publishAfter, let root = frames.first else { return }
        publishAfter = now + .milliseconds(350)
        let currentPath = frames.count > 1 ? frames.last?.path : lastCompletedPath ?? root.path
        if let activityPool {
            activityPool.report(SweepWalkActivity(path: currentPath ?? root.path, items: items, usage: usage))
        }
        guard progress != nil || publisher != nil else { return }
        // Provisional rows are deliberately shallow and have no cleanup authority. Include
        // the active branch, so one very large first directory does not leave the page empty.
        var rows = root.entry.children.prefix(Self.childrenLimit).map { entry in
            SweepPreviewSnapshot.Row(name: entry.name, kind: entry.kind, usage: entry.usage,
                                     complete: entry.complete, items: entry.items)
        }
        if frames.count > 1 {
            let active = frames[1]
            let base = root.entry.usage ?? .zero
            let measured = SweepUsage(allocated: usage.allocated - base.allocated, logical: usage.logical - base.logical)
            rows.append(SweepPreviewSnapshot.Row(name: active.name, kind: active.entry.kind, usage: measured,
                                                 complete: false, items: max(0, items - root.entry.items)))
        } else {
            progressRows = rows
        }
        try emitPreview(rootPath: root.path, rootName: root.name, rootKind: root.entry.kind,
                        measured: usage, count: items, rows: rows, currentPath: currentPath)
    }

    private func publishWhileWaiting(_ pool: SweepPrefetch) throws {
        guard progress != nil || publisher != nil, let root = progressRoot, ContinuousClock.now >= publishAfter,
              let activity = pool.activity, activity.items >= 128 else { return }
        let count = max(items, activity.items)
        let measured = SweepUsage(allocated: max(usage.allocated, activity.usage.allocated),
                                  logical: max(usage.logical, activity.usage.logical))
        var rows = progressRows
        let prefix = root.path == "/" ? "/" : root.path + "/"
        if activity.path.hasPrefix(prefix),
           let name = activity.path.dropFirst(prefix.count).split(separator: "/", maxSplits: 1).first {
            if !rows.contains(where: { $0.name.utf8.elementsEqual(name.utf8) }) {
                rows.append(SweepPreviewSnapshot.Row(name: String(name), kind: .folder, usage: activity.usage,
                                                     complete: false, items: activity.items))
            }
        }
        publishAfter = .now + .milliseconds(350)
        try emitPreview(rootPath: root.path, rootName: root.name, rootKind: .folder, measured: measured,
                        count: count, rows: rows, currentPath: activity.path)
    }

    private func emitPreview(rootPath: String, rootName: String, rootKind: SweepNode.Kind, measured: SweepUsage,
                             count: Int, rows: [SweepPreviewSnapshot.Row], currentPath: String?) throws {
        // Worker activity is a provisional lower bound. Do not sum overlapping
        // branches or make the visible counter walk backwards during hand-off.
        previewItems = max(previewItems, count)
        previewUsage = SweepUsage(allocated: max(previewUsage.allocated, measured.allocated),
                                  logical: max(previewUsage.logical, measured.logical))
        let snapshot = SweepPreviewSnapshot(rootPath: rootPath, rootName: rootName, rootKind: rootKind,
                                            usage: previewUsage, items: previewItems, rows: rows, currentPath: currentPath)
        if let publisher { publisher.offer(snapshot) }
        else { progress?(snapshot.event()) }
        try checkCancellation()
    }

    private func includeDirectory(_ child: Entry, visible: Bool, in frame: inout Frame) {
        appendDigest(child.digest, to: &frame)
        frame.entry.include(child, visible: visible)
    }

    private func count(_ size: SweepUsage, items additionalItems: Int = 1) {
        let total = items.addingReportingOverflow(additionalItems)
        items = total.overflow ? .max : total.partialValue
        usage.add(size)
    }

    private func record(_ error: SweepFailure, path: @autoclosure () -> String) {
        if error == .permissionDenied {
            if permissionDenied < .max { permissionDenied += 1 }
        } else if otherUnreadable < .max {
            otherUnreadable += 1
        }
        if examples.count < 64 { examples.append(URL(fileURLWithPath: path())) }
    }

    private struct DirectoryRequest {
        let fd: Int32
        // The caller owns this descriptor until a directory listing consumes it.
        let retainedOwner: SweepOwnedDirectory?
        let identity: SweepIdentity
        let path: String
        let depth: Int
        let visible: Bool
        let name: String
        let ancestorRestricted: Bool
        let needsDigest: Bool
        let mayParallelize: Bool
        let policy: SweepPathPolicy
    }

    private struct Frame {
        var fd: Int32 { directory.fd }
        let directory: SweepDirectoryListing
        let metadataWindow: SweepMetadataWindow?
        let mayParallelize: Bool
        let identity: SweepIdentity
        let path: String
        let depth: Int
        let name: String
        let ancestorRestricted: Bool
        let showChildren: Bool
        let policy: SweepPathPolicy
        var entry: Entry
        var hash: SHA256?
        var pendingVisibility: Bool?
        var childDirectories: [String] = []
        var childDirectoryBytes = 0

        mutating func rememberDirectory(_ name: String, length: UInt16) {
            guard entry.cacheable else { return }
            let bytes = childDirectoryBytes + Int(length)
            guard childDirectories.count < 256, bytes <= 32 * 1024 else {
                childDirectories = []
                entry.cacheable = false
                return
            }
            childDirectoryBytes = bytes
            childDirectories.append(name)
        }
    }

    private enum FrameStart {
        case active(Frame)
        case completed(Entry)
    }

    private enum Step {
        case keepGoing
        case child(Entry)
        case completedDirectory(Entry, visible: Bool)
        case descend(DirectoryRequest)
        case end
    }

    func directory(
        _ fd: Int32, identity: SweepIdentity, path: String, depth: Int, visible: Bool,
        name: String = "", ancestorRestricted: Bool = false, volume suppliedVolume: statfs? = nil,
        inheritedPolicy: SweepPathPolicy? = nil, needsDigest: Bool = true,
        sharedPrefetch: SweepPrefetch? = nil, sharedOwner: SweepOwnedDirectory? = nil
    ) throws -> Entry {
        let volumeID: SweepTraversalVolume
        let useBulk: Bool
        let prefetch: SweepPrefetch?
        if let sharedPrefetch {
            volumeID = sharedPrefetch.walkVolume
            useBulk = true
            prefetch = sharedPrefetch
            activityPool = sharedPrefetch
        } else {
            var volume = try suppliedVolume ?? SweepTraversalVolume.read(fd)
            volumeID = SweepTraversalVolume(volume)
            let localAPFS = SweepTraversalIO.isLocalAPFS(&volume)
            switch traversal {
            case .inventory(let io):
                useBulk = localAPFS && io != .readdir
                prefetch = useBulk && io == .prefetchedBulk
                    ? SweepPrefetch(device: device, volume: volumeID) : nil
            case .verification:
                // Action verification still takes identities exclusively from live stat.
                useBulk = localAPFS
                prefetch = nil
            }
        }
        if progress != nil || publisher != nil { progressRoot = (path, name) }
        defer {
            if sharedPrefetch == nil { prefetch?.drain() }
        }
        var frames: [Frame] = []
        if sharedPrefetch == nil { frames.reserveCapacity(Self.maxDepth + 1) }
        switch try startFrame(
            fd: fd, ownsFD: false, sharedOwner: sharedOwner, identity: identity, path: path, depth: depth,
            visible: visible, name: name, ancestorRestricted: ancestorRestricted,
            policy: inheritedPolicy ?? SweepPathPolicy.evaluate(path: path, isDirectory: true, running: scanner.applications),
            needsDigest: needsDigest, useBulk: useBulk, prefetch: prefetch)
        {
        case .completed(let entry):
            return entry
        case .active(let frame):
            frames.append(frame)
        }

        var cancellationPhase = 0
        while !frames.isEmpty {
            if sharedPrefetch == nil || cancellationPhase == 0 { try checkCancellation() }
            cancellationPhase = (cancellationPhase + 1) & 31
            try publish(frames)
            let index = frames.count - 1
            switch try nextStep(&frames[index], volume: volumeID) {
            case .keepGoing:
                continue
            case .child(let child):
                frames[index].entry.include(child, visible: true)
            case .completedDirectory(let child, let visible):
                includeDirectory(child, visible: visible, in: &frames[index])
            case .descend(let request):
                // This local DFS can coexist with workers handling sibling subtrees.
                switch try startFrame(
                    fd: request.fd, ownsFD: request.retainedOwner == nil, sharedOwner: request.retainedOwner,
                    identity: request.identity,
                    path: request.path, depth: request.depth, visible: request.visible, name: request.name,
                    ancestorRestricted: request.ancestorRestricted, policy: request.policy,
                    needsDigest: request.needsDigest, useBulk: useBulk,
                    prefetch: request.mayParallelize ? prefetch : nil)
                {
                case .active(let childFrame):
                    frames[index].pendingVisibility = request.visible
                    frames.append(childFrame)
                case .completed(let child):
                    includeDirectory(child, visible: request.visible, in: &frames[index])
                }
            case .end:
                try finish(&frames[index])
                let completed = frames.removeLast()
                guard !frames.isEmpty else { return completed.entry }
                let parentIndex = frames.count - 1
                guard let visible = frames[parentIndex].pendingVisibility else {
                    throw SweepFailure.fileSystem(code: EIO)
                }
                frames[parentIndex].pendingVisibility = nil
                includeDirectory(completed.entry, visible: visible, in: &frames[parentIndex])
            }
        }
        throw SweepFailure.scanEndedWithoutResult
    }

    private func startFrame(
        fd: Int32, ownsFD: Bool, sharedOwner: SweepOwnedDirectory? = nil, identity: SweepIdentity, path: String,
        depth: Int, visible: Bool, name: String, ancestorRestricted: Bool, policy: SweepPathPolicy,
        needsDigest: Bool, useBulk: Bool, prefetch: SweepPrefetch?
    ) throws -> FrameStart {
        var transferred = false
        defer {
            if ownsFD && !transferred { _ = close(fd) }
        }
        try checkCancellation()
        let kind: SweepNode.Kind = visible && isPackage(name) ? .package : .folder
        let activeBundle = scanner.applications.bundleKeys.contains(identity.key)
        var entry = Entry(
            name: name, kind: kind, identity: identity, usage: identity.usage,
            protected: readOnly || ancestorRestricted || identity.isRestricted || activeBundle || policy.blocked,
            reason: activeBundle ? .runningApplication : policy.reason, trashOnly: policy.trashOnly,
            listsOwners: policy.listsOwners && visible)
        let showChildren = visible && kind == .folder
            && (depth < Self.visibleDepth || policy.listsOwners || policy.inspectChildren)
        entry.cacheable = (index?.cachesSubtrees ?? speculativeShards?.enabled ?? false) && !showChildren
            && !entry.protected && !policy.inspectChildren && !policy.listsOwners
        guard depth < Self.maxDepth else {
            record(.fileSystem(code: ELOOP), path: path)
            count(identity.usage)
            entry.complete = false
            entry.cacheable = false
            return .completed(entry)
        }

        // Reuse only invisible descendants. The session checks live identity, journal
        // coverage and current protection; a hit carries a proof, never a cleanup digest.
        if entry.cacheable,
           let hit = try indexReader?(path, fd, identity, scanner.applications, checkCancellation, activityPool) {
            if let index { index.accept(hit) }
            else { restoredShards.append(hit) }
            entry.usage = hit.usage
            entry.items = hit.items
            entry.reuseProof = hit.proof
            count(hit.usage, items: hit.items)
            return .completed(entry)
        }
        count(identity.usage)
        let directory: SweepDirectoryListing
        do {
            if let sharedOwner {
                directory = try SweepDirectoryListing(streamingBorrowed: sharedOwner, verifiedAPFSDevice: identity.device)
            } else if ownsFD {
                transferred = true
                directory = try SweepDirectoryListing(taking: fd, useBulk: useBulk,
                                                      verifiedAPFSDevice: useBulk ? identity.device : nil,
                                                      nativeSizes: prefetch != nil)
            } else {
                directory = try SweepDirectoryListing(borrowing: fd, useBulk: useBulk, nativeSizes: prefetch != nil)
            }
        } catch let error as SweepFailure {
            record(error, path: path)
            entry.complete = false
            entry.cacheable = false
            return .completed(entry)
        }
        try manifest?.write(.enter, name: name, identity: identity)
        let restrictions = ancestorRestricted || identity.protectsDescendants || activeBundle
        let hash = !entry.protected && (needsDigest || (visible && depth > 0)) ? SHA256() : nil
        let work: SweepPrefetch.Work?
        if directory.usesBulk, let prefetch, prefetch.hasWorkers {
            let cache = index?.cachesSubtrees ?? speculativeShards?.enabled ?? false
            let hashChildren = hash != nil
            work = { [scanner, device, readOnly, indexReader, linkQuota] owner, childIdentity, child, check in
                let walker = SweepWalker(scanner: scanner, device: device, readOnly: readOnly,
                                         traversal: .inventory(.bulk), speculativeShards: .init(enabled: cache),
                                         indexReader: indexReader, linkQuota: linkQuota, checkCancellation: check)
                let entry = try walker.directory(
                    owner.fd, identity: childIdentity, path: Self.join(path, child), depth: depth + 1, visible: showChildren,
                    name: child, ancestorRestricted: restrictions,
                    inheritedPolicy: policy.child(child, parent: path, isDirectory: true, running: scanner.applications),
                    needsDigest: hashChildren, sharedPrefetch: prefetch, sharedOwner: owner)
                return SweepParallelResult(entry: entry, coverage: walker.coverage,
                                           shards: walker.speculativeShards?.records ?? [], restored: walker.restoredShards)
            }
        } else {
            work = nil
        }
        let frame = Frame(
            directory: directory,
            metadataWindow: work.flatMap { work in
                prefetch.map { pool in
                    SweepMetadataWindow(listing: directory, prefetch: pool, work: work, checkCancellation: checkCancellation,
                                        waiting: { [weak self, weak pool] in
                        if let self, let pool { try self.publishWhileWaiting(pool) }
                    })
                }
            },
            mayParallelize: prefetch != nil,
            identity: identity, path: path, depth: depth, name: name, ancestorRestricted: restrictions,
            showChildren: showChildren, policy: policy, entry: entry,
            hash: hash)
        return .active(frame)
    }

    private func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        if let cached = packageTypes[ext] { return cached }
        let result = SweepClassification.isPackage(name)
        if packageTypes.count < 512 { packageTypes[ext] = result }
        return result
    }

    private func nextStep(_ frame: inout Frame, volume: SweepTraversalVolume) throws -> Step {
        let listing = frame.directory
        let result: Result<Step, Error>?
        do {
            if let window = frame.metadataWindow {
                result = try window.next { filename, length, metadata, hint, prepared in
                    Result { try step(filename, length: length, metadata: metadata, hint: hint,
                                      prepared: prepared, frame: &frame, volume: volume) }
                }
            } else {
                result = try listing.next { filename, length, metadata, _ in
                    Result { try step(filename, length: length, metadata: metadata, hint: listing.currentDirectoryHint,
                                      prepared: nil, frame: &frame, volume: volume) }
                }
            }
        } catch let error as SweepFailure {
            record(error, path: frame.path)
            frame.entry.complete = false
            frame.entry.cacheable = false
            if error == .fileSystem(code: EILSEQ) {
                count(.zero)
                frame.entry.addItems(1)
                return .keepGoing
            }
            return .end
        }
        return try result?.get() ?? .end
    }

    private func step(
        _ filename: UnsafePointer<CChar>, length: UInt16,
        metadata: SweepIdentity?, hint: SweepDirectoryHint?, prepared: SweepParallelOutcome?,
        frame: inout Frame, volume: SweepTraversalVolume
    ) throws -> Step {
        if prepared == nil, let hint,
           let descended = try openHintedDirectory(filename, length: length, hint: hint, frame: &frame, volume: volume) {
            return descended
        }
        let info: SweepIdentity
        do {
            if case .inventory = traversal, let metadata, !metadata.isDirectory {
                info = metadata
            } else {
                info = try SweepIdentity.read(frame.fd, filename)
            }
        } catch let error as SweepFailure {
            record(error, path: Self.join(frame.path, String(cString: filename)))
            return unavailable(filename, in: &frame)
        }
        if info.device != device {
            return skippedMount(filename, in: &frame)
        }
        if info.isDirectory {
            let childName = String(cString: filename)
            let childPath = Self.join(frame.path, childName)
            let childFD: Int32
            appendEntryToHash(&frame, filename: filename, length: length, identity: info)
            let mayParallelize: Bool
            if case .orderedOnly(let exhausted)? = prepared {
                if speculativeShards != nil { throw exhausted }
                mayParallelize = false
            } else {
                mayParallelize = frame.mayParallelize
            }
            if case .ready(let completed)? = prepared, completed.entry.identity == info {
                var child = completed.entry
                var savedRoot = false
                if let index {
                    for hit in completed.restored { index.accept(hit) }
                    for shard in completed.shards {
                        let saved = index.recordSubtree(path: shard.path, usage: shard.usage, items: shard.items,
                                                        directories: shard.directories)
                        if shard.path.utf8.elementsEqual(childPath.utf8) { savedRoot = saved }
                    }
                }
                if speculativeShards != nil {
                    restoredShards.append(contentsOf: completed.restored)
                    savedRoot = speculativeShards?.include(completed.shards, root: childPath) == true
                } else if !child.linkEffects.isEmpty {
                    _ = try child.resolveLinks { [links] inode in try links?.insert(inode) ?? true }
                }
                child.cacheable = child.cacheable && (savedRoot || child.reuseProof != nil)
                frame.rememberDirectory(childName, length: length)
                count(child.usage ?? .zero, items: child.items)
                if progress != nil || publisher != nil || activityPool != nil { lastCompletedPath = childPath }
                permissionDenied += min(Int.max - permissionDenied, completed.coverage.permissionDenied)
                otherUnreadable += min(Int.max - otherUnreadable, completed.coverage.otherUnreadable)
                skippedMounts += min(Int.max - skippedMounts, completed.coverage.skippedMounts)
                examples.append(contentsOf: completed.coverage.unreadableExamples.prefix(64 - examples.count))
                return .completedDirectory(child, visible: frame.showChildren)
            }
            let permit = try activityPool?.reserveDescriptor()
            childFD = openat(frame.fd, filename, sweepDirectoryFlags)
            guard childFD >= 0 else {
                if activityPool != nil, errno == EMFILE || errno == ENFILE { throw SweepParallelBudget.descriptors }
                record(sweepErrno(errno), path: childPath)
                return unavailable(filename, in: &frame, identity: info)
            }
            let opened: SweepIdentity
            let openedVolume: statfs
            do {
                opened = try SweepIdentity.read(childFD)
                openedVolume = try SweepTraversalVolume.read(childFD)
            } catch let error as SweepFailure {
                _ = close(childFD)
                record(error, path: childPath)
                return unavailable(filename, in: &frame, identity: info)
            } catch {
                _ = close(childFD)
                throw error
            }
            guard SweepTraversalVolume(openedVolume) == volume else {
                _ = close(childFD)
                return skippedMount(filename, in: &frame)
            }
            guard info == opened else {
                _ = close(childFD)
                record(.changedSinceScan, path: childPath)
                return unavailable(filename, in: &frame)
            }
            return descend(childFD, permit: permit, identity: info, name: childName, length: length,
                           path: childPath, mayParallelize: mayParallelize, frame: &frame)
        }

        let deferredLink = info.links > 1 && speculativeShards != nil ? try linkQuota.reserve() : nil
        let duplicate = try info.links > 1 && deferredLink == nil && !(links?.insert(info.inode) ?? true)
        let size = duplicate || deferredLink != nil ? .zero : info.usage
        count(size)
        // Outside structural policy roots, ordinary invisible leaves need no Swift name/Entry.
        let needsName = frame.showChildren || manifest != nil || (!frame.policy.blocksDescendants
            && (frame.policy.inspectChildren || filename[0] == 46))
        let name = needsName ? String(cString: filename) : nil
        let policy: SweepPathPolicy
        if let name {
            policy = frame.policy.child(name, parent: frame.path, isDirectory: false, running: scanner.applications)
        } else {
            policy = frame.policy.blocksDescendants ? frame.policy : SweepPathPolicy(trashOnly: frame.policy.trashOnly)
        }
        let activeBundle = scanner.applications.bundleKeys.contains(info.key)
        let blocked = readOnly || frame.ancestorRestricted || info.isRestricted || activeBundle || policy.blocked
        let reason = activeBundle ? .runningApplication : policy.reason
        let cacheable = info.isRegular && info.links == 1 && !blocked
        if let manifest, let name { try manifest.write(.file, name: name, identity: info) }
        appendEntryToHash(&frame, filename: filename, length: length, identity: info)
        if frame.showChildren, let name {
            if let deferredLink {
                frame.entry.include(Entry(
                    name: name, kind: info.isLink ? .symbolicLink : .file, identity: info, usage: size,
                    protected: blocked, reason: reason, trashOnly: policy.trashOnly, cacheable: false),
                    visible: true, deferringLeafLink: deferredLink)
                return .keepGoing
            }
            return .child(Entry(
                name: name, kind: info.isLink ? .symbolicLink : .file, identity: info, usage: size,
                protected: blocked, reason: reason, trashOnly: policy.trashOnly, cacheable: cacheable))
        }
        frame.entry.includeUsage(size, protected: blocked, reason: reason, trashOnly: policy.trashOnly, cacheable: cacheable)
        if let deferredLink { frame.entry.linkEffects.append(.file(info.inode, info.usage, deferredLink)) }
        return .keepGoing
    }

    private func openHintedDirectory(
        _ filename: UnsafePointer<CChar>, length: UInt16, hint: SweepDirectoryHint,
        frame: inout Frame, volume: SweepTraversalVolume
    ) throws -> Step? {
        let permit = try activityPool?.reserveDescriptor()
        let fd = openat(frame.fd, filename, sweepDirectoryFlags)
        guard fd >= 0 else {
            if activityPool != nil, errno == EMFILE || errno == ENFILE { throw SweepParallelBudget.descriptors }
            return nil // Recover actual lookup/error and known size by the ordinary path.
        }
        var transferred = false
        defer { if !transferred { _ = close(fd) } }
        // A denied or otherwise inaccessible fd follows the normal error path,
        // which preserves partial accounting with the original no-follow lookup.
        guard let identity = try? SweepIdentity.read(fd),
              let physical = try? SweepTraversalVolume.read(fd) else { return nil }
        let mounted = SweepTraversalVolume(physical)
        guard identity.device == device, mounted == volume else { return skippedMount(filename, in: &frame) }
        let name = String(cString: filename)
        let path = Self.join(frame.path, name)
        guard hint.matches(identity) else {
            record(.changedSinceScan, path: path)
            return unavailable(filename, in: &frame)
        }
        appendEntryToHash(&frame, filename: filename, length: length, identity: identity)
        transferred = true
        return descend(fd, permit: permit, identity: identity, name: name, length: length,
                       path: path, mayParallelize: frame.mayParallelize, frame: &frame)
    }

    private func descend(
        _ fd: Int32, permit: SweepPrefetch.DescriptorPermit?, identity: SweepIdentity, name: String, length: UInt16,
        path: String, mayParallelize: Bool, frame: inout Frame
    ) -> Step {
        frame.rememberDirectory(name, length: length)
        return .descend(DirectoryRequest(
            fd: fd, retainedOwner: permit.map { SweepOwnedDirectory(fd, permit: $0) },
            identity: identity, path: path, depth: frame.depth + 1,
            visible: frame.showChildren, name: name, ancestorRestricted: frame.ancestorRestricted,
            needsDigest: frame.hash != nil && frame.entry.complete && !frame.entry.protected && frame.entry.reuseProof == nil,
            mayParallelize: mayParallelize,
            policy: frame.policy.child(name, parent: frame.path, isDirectory: true, running: scanner.applications)))
    }

    private func skippedMount(_ filename: UnsafePointer<CChar>, in frame: inout Frame) -> Step {
        if skippedMounts < .max { skippedMounts += 1 }
        return unavailable(filename, in: &frame)
    }

    private func unavailable(
        _ filename: UnsafePointer<CChar>, in frame: inout Frame, identity: SweepIdentity? = nil
    ) -> Step {
        let size = identity?.usage
        count(size ?? .zero)
        if frame.showChildren {
            return .child(Entry(
                name: String(cString: filename), kind: identity == nil ? .unavailable : .folder,
                identity: identity, usage: size, complete: false, protected: true, cacheable: false))
        }
        frame.entry.includeUsage(size, complete: false, protected: true, cacheable: false)
        return .keepGoing
    }

    private static func join(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    private func appendEntryToHash(
        _ frame: inout Frame, filename: UnsafePointer<CChar>, length: UInt16, identity: SweepIdentity
    ) {
        guard frame.hash != nil, frame.entry.complete, !frame.entry.protected, frame.entry.reuseProof == nil else { return }
        withUnsafeBytes(of: length) { frame.hash?.update(bufferPointer: $0) }
        frame.hash?.update(bufferPointer: UnsafeRawBufferPointer(start: filename, count: Int(length)))
        withUnsafeBytes(of: identity) { frame.hash?.update(bufferPointer: $0) }
    }

    private func appendDigest(_ digest: SHA256Digest?, to frame: inout Frame) {
        guard frame.entry.complete, !frame.entry.protected, frame.entry.reuseProof == nil else { return }
        digest?.withUnsafeBytes { frame.hash?.update(bufferPointer: $0) }
    }

    private func finish(_ frame: inout Frame) throws {
        if try SweepIdentity.read(frame.fd) != frame.identity {
            record(.changedSinceScan, path: frame.path)
            frame.entry.complete = false
        }
        try manifest?.write(.leave, name: frame.name, identity: frame.identity)
        if frame.entry.listsOwners { frame.entry.children.sort(by: Entry.larger) }
        // Only a complete ordered walk can contribute a directory summary. A failed
        // record (including the index's own budget) propagates to all enclosing entries.
        if frame.entry.cacheable, !frame.entry.protected, frame.entry.complete, let size = frame.entry.usage {
            if let index {
                frame.entry.cacheable = index.recordSubtree(
                    path: frame.path, usage: size, items: frame.entry.items, directories: frame.childDirectories)
            } else {
                frame.entry.cacheable = speculativeShards?.record(
                    path: frame.path, usage: size, items: frame.entry.items, directories: frame.childDirectories) == true
            }
        } else {
            frame.entry.cacheable = false
        }
        if frame.entry.complete, !frame.entry.protected, frame.entry.reuseProof == nil {
            frame.entry.digest = frame.hash?.finalize()
        }
    }

}

struct Entry: Sendable {
    let name: String
    let kind: SweepNode.Kind
    let identity: SweepIdentity?
    var usage: SweepUsage?
    var complete = true
    var protected = false
    var reason: SweepProtectionReason?
    var trashOnly = false
    var listsOwners = false
    var items = 1
    var digest: SHA256Digest?
    var reuseProof: SweepReuseProof? = nil
    var cacheable = true
    var children: [Entry] = []
    var otherUsage = SweepUsage.zero
    var otherItems = 0
    var otherIncomplete = false
    var otherHasSize = false
    var linkEffects: [SweepLinkEffect] = []

    mutating func addItems(_ count: Int) {
        let sum = items.addingReportingOverflow(max(0, count))
        items = sum.overflow ? .max : max(0, sum.partialValue)
    }

    mutating func includeUsage(
        _ childUsage: SweepUsage?, items count: Int = 1, complete isComplete: Bool = true,
        protected isProtected: Bool = false, reason childReason: SweepProtectionReason? = nil,
        trashOnly isTrashOnly: Bool = false, cacheable canCache: Bool = true
    ) {
        if let childUsage { usage?.add(childUsage) }
        complete = complete && isComplete
        protected = protected || isProtected
        reason = reason ?? childReason
        trashOnly = trashOnly || isTrashOnly
        cacheable = cacheable && canCache
        addItems(count)
    }

    mutating func include(_ child: Self, visible: Bool, deferringLeafLink: SweepLinkToken? = nil) {
        includeUsage(child.usage, items: child.items, complete: child.complete, protected: child.protected,
                     reason: child.reason, trashOnly: child.trashOnly, cacheable: child.cacheable)
        reuseProof = reuseProof ?? child.reuseProof
        if deferringLeafLink != nil || !child.linkEffects.isEmpty {
            if visible { linkEffects.append(.visible(child, deferringLeafLink)) }
            else if child.linkEffects.count == 1 { linkEffects.append(child.linkEffects[0]) }
            else { linkEffects.append(.branch(child.linkEffects)) }
            return
        }
        if visible { rank(child) }
    }

    mutating func resolveLinks(_ choose: (Int64) throws -> Bool) rethrows -> SweepUsage {
        let effects = linkEffects
        linkEffects = []
        var added = SweepUsage.zero
        for effect in effects { added.add(try effect.apply(choose, to: &self)) }
        usage?.add(added)
        if listsOwners { children.sort(by: Self.larger) }
        return added
    }

    mutating func rank(_ child: Self) {
        if listsOwners {
            children.append(child)
            return
        }
        if children.count == SweepWalker.childrenLimit, let last = children.last {
            if Self.larger(child, last) {
                aggregate(children.removeLast())
            } else {
                aggregate(child)
                return
            }
        }
        // Binary insertion into a short, bounded list. Discarded subtrees are freed here.
        var lower = 0
        var upper = children.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if Self.larger(child, children[middle]) { upper = middle } else { lower = middle + 1 }
        }
        children.insert(child, at: lower)
    }

    private mutating func aggregate(_ entry: Self) {
        let sum = otherItems.addingReportingOverflow(max(0, entry.items))
        otherItems = sum.overflow ? .max : max(0, sum.partialValue)
        otherIncomplete = otherIncomplete || !entry.complete
        if let size = entry.usage {
            otherHasSize = true
            otherUsage.add(size)
        }
    }

    static func larger(_ left: Self, _ right: Self) -> Bool {
        let lhs = left.usage?.allocated ?? -1
        let rhs = right.usage?.allocated ?? -1
        return lhs == rhs ? left.name < right.name : lhs > rhs
    }

    func makeNode(path: String, isScopeRoot: Bool = false, index: inout [URL: SweepCandidate]) -> SweepNode {
        makeNode(path: path, isScopeRoot: isScopeRoot, index: &index, checking: {})
    }

    func makeNode(path: String, isScopeRoot: Bool = false, index: inout [URL: SweepCandidate],
                  checking: () throws -> Void) rethrows -> SweepNode {
        var directories: [URL: SweepDirectoryTarget]?
        return try makeNode(path: path, isScopeRoot: isScopeRoot, index: &index,
                            directories: &directories, volume: nil, checking: checking)
    }

    fileprivate func makeNode(path: String, isScopeRoot: Bool = false, index: inout [URL: SweepCandidate],
                              directories: inout [URL: SweepDirectoryTarget]?, volume: SweepTraversalVolume?,
                              checking: () throws -> Void) rethrows -> SweepNode {
        try checking()
        let url = URL(fileURLWithPath: path, isDirectory: kind == .folder || kind == .package)
        if kind == .folder, let identity, let volume {
            directories?[url] = SweepDirectoryTarget(url: url, identity: identity, volume: volume, isScopeRoot: isScopeRoot)
        }
        let classification = SweepClassification.classify(path: path, kind: kind, usage: usage ?? .zero)
        let blocked = protected || !complete || isScopeRoot
        if !blocked, let identity, let usage {
            index[url] = SweepCandidate(
                url: url, usage: usage, identity: identity, digest: digest, isTrashOnly: trashOnly, reuseProof: reuseProof)
        }
        var nodes = try children.map { child in
            try child.makeNode(path: path == "/" ? "/" + child.name : path + "/" + child.name, index: &index,
                               directories: &directories, volume: volume, checking: checking)
        }
        if otherItems > 0 {
            nodes.append(SweepNode(id: .aggregate(parent: url), name: "", kind: .aggregate,
                                   usage: otherHasSize ? otherUsage : nil, isComplete: !otherIncomplete, itemCount: otherItems))
        }
        return SweepNode(id: .item(url), name: isScopeRoot ? (url.lastPathComponent.isEmpty ? path : url.lastPathComponent) : name,
                         kind: kind, usage: usage, isComplete: complete, itemCount: items,
                         children: nodes, owner: classification.owner, category: classification.category,
                         safety: blocked ? .protectedReadOnly : classification.safety,
                         isTrashOnly: trashOnly, protectionReason: reason)
    }
}

/// Only multiply linked inodes need tracking. Pathological scans spill to a private SQLite
/// temporary database instead of growing memory; the result remains exact on all supported volumes.
private final class SweepHardLinks {
    private var seen: Set<Int64> = []
    private var db: OpaquePointer?
    private var stmt: OpaquePointer?

    private let checkCancellation: @Sendable () throws -> Void

    init(checkCancellation: @escaping @Sendable () throws -> Void) {
        self.checkCancellation = checkCancellation
    }

    deinit {
        sqlite3_finalize(stmt)
        sqlite3_close(db)
    }

    func insert(_ inode: Int64) throws -> Bool {
        try checkCancellation()
        if db == nil {
            if seen.count < 65_536 { return seen.insert(inode).inserted }
            guard sqlite3_open("", &db) == SQLITE_OK,
                  sqlite3_exec(db, "PRAGMA cache_size=-1024; PRAGMA journal_mode=OFF; CREATE TABLE links (inode INTEGER PRIMARY KEY); BEGIN", nil, nil, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO links VALUES (?)", -1, &stmt, nil) == SQLITE_OK
            else { throw SweepFailure.fileSystem(code: EIO) }
            for key in seen {
                try checkCancellation()
                _ = try insert(key)
            }
            seen.removeAll(keepingCapacity: false)
        }
        sqlite3_reset(stmt)
        sqlite3_bind_int64(stmt, 1, inode)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw SweepFailure.fileSystem(code: EIO) }
        return sqlite3_changes(db) != 0
    }
}
