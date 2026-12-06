import CryptoKit
import Darwin
import Foundation
import os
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
    private let workerCount: Int?
    private let directoryOpened: (@Sendable (String) -> Void)?
    private let hardLinkLimit: Int
    private let scanPrivacy: SweepScanPrivacy?

    package init(runningBundlePaths: [String], indexStore: SweepScanIndexStore? = nil) {
        self.init(applications: SweepRunningApplications(paths: runningBundlePaths), indexStore: indexStore)
    }

    init(applications: SweepRunningApplications, indexStore: SweepScanIndexStore? = nil,
         pendingApplicationPaths: [String]? = nil, timings: (@Sendable (SweepScanTiming) -> Void)? = nil,
         workerCount: Int? = nil, directoryOpened: (@Sendable (String) -> Void)? = nil,
         hardLinkLimit: Int = 65_536, scanPrivacy: SweepScanPrivacy? = nil) {
        self.applications = applications
        self.indexStore = indexStore
        self.pendingApplicationPaths = pendingApplicationPaths
        self.timings = timings
        self.workerCount = workerCount
        self.directoryOpened = directoryOpened
        self.hardLinkLimit = hardLinkLimit
        self.scanPrivacy = scanPrivacy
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
        cancellation: OSAllocatedUnfairLock<Bool>? = nil,
        progress: @escaping (SweepScanProgress) -> Void
    ) throws -> SweepInventory {
        try Task.checkCancellation()
        let scanPrivacy = self.scanPrivacy ?? .live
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
        let scanURL = target?.url ?? requested
        var requestedPath = scanURL.standardizedFileURL.path
        while requestedPath.count > 1 && requestedPath.last == "/" { requestedPath.removeLast() }
        guard !scanPrivacy.blocks(requestedPath) else { throw SweepFailure.permissionDenied }
        let accessed = requested.startAccessingSecurityScopedResource()
        defer { if accessed { requested.stopAccessingSecurityScopedResource() } }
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
        guard !scanPrivacy.blocks(path) else { throw SweepFailure.permissionDenied }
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
        let session = (target == nil ? indexStore : nil)?.begin(
            path: path, root: identity, fd: fd, allowingReuse: allowingReuse,
            collectingShards: path != "/" && path != SweepClassification.dataPath,
            hasFullDiskAccess: scanPrivacy.hasFullDiskAccess
        ) { snapshot, date in
            progress(SweepScanProgress(usage: .zero, items: 0, partialRoot: snapshot, cachedAt: date, currentPath: path))
        }
        // A previous preview should reach the UI before potentially slow signing/owner lookups.
        mark("index_prepare", &stageStart)
        let ready: SweepScanner
        if let pendingApplicationPaths {
            let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: applications)
            let owners = policy.inspectChildren || policy.listsOwners || policy.trashOnly
            let snapshot = if owners, let cancellation {
                try SweepRunningApplications.signingSnapshot(paths: pendingApplicationPaths, cancelled: cancellation)
            } else {
                try SweepRunningApplications(paths: pendingApplicationPaths, includeDataOwners: owners,
                                             checkCancellation: { try Task.checkCancellation() })
            }
            ready = SweepScanner(applications: snapshot)
        } else { ready = self }
        try Task.checkCancellation()
        mark("policies", &stageStart)
        let localAPFS = SweepTraversalIO.isLocalAPFS(&volume)
        let requestedWorkers = workerCount ?? (localAPFS && SweepTraversalIO.hasEmbeddedSolidStateStorage(&volume) ? 15 : 1)
        let workers = max(1, min(requestedWorkers, (SweepScanKernel.DescriptorBudget.softLimit - 8) / 4))
        let kernel = SweepScanKernel(
            applications: ready.applications, workerCount: workers,
            bulkDevice: localAPFS ? Int32(identity.device) : nil, device: Int32(identity.device),
            volume: physicalVolume, rootFD: fd, rootPath: path, rootIdentity: identity,
            readOnly: ancestorRestricted || volume.f_flags & UInt32(MNT_RDONLY) != 0
                || Self.insidePackage(path) || rootIsPackage,
            indexReader: session?.reader, collectShards: session?.cachesSubtrees == true,
            digestRoot: target != nil, directoryOpened: directoryOpened,
            control: target == nil ? SweepScanControl.current : nil, hardLinkLimit: hardLinkLimit,
            privacy: scanPrivacy)
        var kernelStart = timings == nil ? nil : DispatchTime.now().uptimeNanoseconds
        let walked = try kernel.walk(name: rootName, ancestorRestricted: ancestorRestricted,
                                     checking: { try Task.checkCancellation() }, report: { snapshot in
            if let publisher { publisher.offer(snapshot) }
            else { progress(snapshot.event()) }
        }, index: session, timing: timings == nil ? nil : { mark($0, &kernelStart) })
        let entry = walked.root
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
            return try SweepScanner(applications: ready.applications, indexStore: indexStore, timings: timings,
                                    workerCount: workerCount, directoryOpened: directoryOpened,
                                    hardLinkLimit: hardLinkLimit, scanPrivacy: scanPrivacy)
                .scan(scope, allowingReuse: false, target: target, publisher: publisher,
                      deferIndexWrite: deferIndexWrite, progress: progress)
        }
        let pendingWrite = session?.deferredWrite(root: root)
        if !deferIndexWrite { pendingWrite?() }
        try Task.checkCancellation()
        return SweepInventory(root: root, coverage: walked.coverage, candidates: index,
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
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let inventory = try await withTaskCancellationHandler {
            try scan(scope, allowingReuse: true, publisher: publisher, deferIndexWrite: deferIndexWrite,
                     cancellation: cancelled, progress: progress)
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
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
    var digestVersion: SweepDigestVersion = .legacy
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
    var otherEntries = 0
    var otherIncomplete = false
    var otherHasSize = false
    var digestVersion: SweepDigestVersion = .legacy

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

    mutating func include(_ child: Self, visible: Bool) {
        includeUsage(child.usage, items: child.items, complete: child.complete, protected: child.protected,
                     reason: child.reason, trashOnly: child.trashOnly, cacheable: child.cacheable)
        reuseProof = reuseProof ?? child.reuseProof
        if visible { rank(child) }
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
        let entries = otherEntries.addingReportingOverflow(max(0, entry.kind == .aggregate ? entry.otherEntries : 1))
        otherEntries = entries.overflow ? .max : max(0, entries.partialValue)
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
                url: url, usage: usage, identity: identity, digest: digest, isTrashOnly: trashOnly,
                reuseProof: reuseProof, digestVersion: digestVersion)
        }
        var nodes = try children.map { child in
            try child.makeNode(path: path == "/" ? "/" + child.name : path + "/" + child.name, index: &index,
                               directories: &directories, volume: volume, checking: checking)
        }
        if otherItems > 0 {
            nodes.append(SweepNode(id: .aggregate(parent: url), name: "", kind: .aggregate,
                                   usage: otherHasSize ? otherUsage : nil, isComplete: !otherIncomplete,
                                   itemCount: otherItems, directItemCount: otherEntries))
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
final class SweepHardLinks {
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
