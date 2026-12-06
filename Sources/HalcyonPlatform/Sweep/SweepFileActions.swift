import CryptoKit
import Darwin
import Foundation
import os

package struct SweepTrashRecord: Sendable {
    package let originalURL: URL
    package let trashURL: URL
    package let canUndoInApp: Bool
    let identity: SweepIdentity
    let digest: SHA256Digest?
    let digestVersion: SweepDigestVersion

    init(originalURL: URL, trashURL: URL, identity: SweepIdentity, digest: SHA256Digest?,
         canUndoInApp: Bool = true, digestVersion: SweepDigestVersion = .legacy) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.identity = identity
        self.digest = digest
        self.canUndoInApp = canUndoInApp
        self.digestVersion = digestVersion
    }
}

package struct SweepDirectDeletionResult: Sendable {
    package let deletedCount: Int
    package let failure: SweepFailure?

    init(deletedCount: Int, failure: SweepFailure?) {
        self.deletedCount = deletedCount
        self.failure = failure
    }
}

package struct SweepDirectDeletionPlan: Sendable {
    package let itemCount: Int
    package let usage: SweepUsage
    fileprivate let roots: [Root]

    var snapshotDigests: [SHA256Digest?] { roots.map(\.digest) }

    fileprivate struct Root: Sendable {
        let url: URL
        let identity: SweepIdentity
        let parentIdentity: SweepIdentity
        let volume: fsid_t
        let digest: SHA256Digest?
    }
}

package enum SweepDirectDeletionOutcome: Equatable, Sendable {
    case deleted
    case failed(SweepFailure)
    case partialFailure(deletedCount: Int, failure: SweepFailure)
    case notStarted
}

/// Executes the filesystem side of cleanup. Core owns selection, confirmation,
/// batch state, and persistence of returned trash records.
package struct SweepFileActions: Sendable {
    private struct Volume {
        let fsid: fsid_t
        let readOnly: Bool
    }

    private struct VolumeCapabilities {
        var length: UInt32 = 0
        var value = vol_capabilities_attr_t()
    }

    private struct OpenedCandidate: Sendable {
        let parent: Int32
        let name: String
        let identity: SweepIdentity
        let parentIdentity: SweepIdentity
        let parentVolume: Volume
        let directory: Int32?
    }

    private struct ManifestLeaf: Sendable {
        let name: String
        let original: SweepIdentity
        let expected: SweepIdentity
    }

    // Only isCancelled crosses threads, and only within withUnsafeCurrentTask's
    // synchronous lifetime. Swift exposes that property for cross-task access.
    private struct SynchronousTaskCancellation: @unchecked Sendable {
        let task: UnsafeCurrentTask?
        var isCancelled: Bool { task?.isCancelled == true }
    }

    private struct ParallelRemovalOutcome: Sendable {
        var nextIndex = 0
        var deletedCount = 0
        var failure: (any Error)?
    }

    private struct DirectoryFrame {
        let descriptor: Int32
        let name: String
        let identity: SweepIdentity
        let policyURL: URL
        let ownsDescriptor: Bool
        var pendingLeaves: [ManifestLeaf] = []
    }

    private struct DeletionTotals: Sendable {
        var itemCount = 0
        var usage = SweepUsage.zero
        private var hardLinks: [SweepFileKey: SweepIdentity] = [:]

        mutating func include(_ identity: SweepIdentity) throws {
            guard itemCount < .max else { throw sweepErrno(EOVERFLOW) }
            itemCount += 1
            if !identity.isDirectory, identity.links > 1 || !hardLinks.isEmpty {
                if let first = hardLinks[identity.key] {
                    guard first == identity else { throw SweepFailure.changedSinceScan }
                    return
                }
                if identity.links > 1 { hardLinks[identity.key] = identity }
            }
            // Confirmation must not present saturated or unknown sizes as exact.
            guard identity.blocks >= 0, identity.isDirectory || identity.size >= 0 else {
                throw sweepErrno(EIO)
            }
            let (bytes, blockOverflow) = identity.blocks.multipliedReportingOverflow(by: 512)
            let (allocated, allocatedOverflow) = usage.allocated.addingReportingOverflow(bytes)
            let (logical, logicalOverflow) = usage.logical.addingReportingOverflow(identity.isDirectory ? 0 : identity.size)
            guard !blockOverflow, !allocatedOverflow, !logicalOverflow else { throw sweepErrno(EOVERFLOW) }
            usage = SweepUsage(allocated: allocated, logical: logical)
        }

        mutating func includeIndependent(_ identity: SweepIdentity) throws {
            if !identity.isDirectory, identity.links > 1 { throw OrderedRecountRequired() }
            try include(identity)
        }

        mutating func mergeIndependent(_ child: Self) throws {
            let (items, itemsOverflow) = itemCount.addingReportingOverflow(child.itemCount)
            let (allocated, allocatedOverflow) = usage.allocated.addingReportingOverflow(child.usage.allocated)
            let (logical, logicalOverflow) = usage.logical.addingReportingOverflow(child.usage.logical)
            guard !itemsOverflow, !allocatedOverflow, !logicalOverflow else { throw sweepErrno(EOVERFLOW) }
            itemCount = items
            usage = SweepUsage(allocated: allocated, logical: logical)
        }
    }

    private struct OrderedRecountRequired: Error {
        static func permitsRetry(_ error: any Error) -> Bool {
            switch error {
            case is OrderedRecountRequired, SweepFailure.fileSystem(code: EMFILE), SweepFailure.fileSystem(code: ENFILE):
                true
            default:
                false
            }
        }
    }

    private struct DirectInspection: Sendable {
        var totals: DeletionTotals
        let digest: SHA256Digest
    }

    /// A single confirmation can use at most eight lanes (including its caller).
    /// A busy lane descends inline if it cannot reserve another lane without waiting.
    private final class DirectInspectionPool: Sendable {
        static let admission = DispatchSemaphore(value: 1)
        private let lanes: DispatchSemaphore
        private let directorySlots: DispatchSemaphore
        private let allJobs = DispatchGroup()
        private let stopped = OSAllocatedUnfairLock(initialState: false)
        private let rejection = OSAllocatedUnfairLock<(any Error)?>(initialState: nil)

        init(workers: Int, directorySlots: Int) {
            lanes = DispatchSemaphore(value: workers)
            self.directorySlots = DispatchSemaphore(value: directorySlots)
        }

        func reserveDirectory() throws {
            guard directorySlots.wait(timeout: .now()) == .success else { throw OrderedRecountRequired() }
        }

        func releaseDirectory() { directorySlots.signal() }

        final class Job: Sendable {
            let ready = DispatchGroup()
            let result = OSAllocatedUnfairLock<Result<DirectInspection, any Error>?>(initialState: nil)

            init() { ready.enter() }

            func value(checking: () throws -> Void) throws -> DirectInspection {
                while ready.wait(timeout: .now() + .milliseconds(10)) != .success { try checking() }
                try checking()
                return try result.withLockUnchecked { try $0!.get() }
            }
        }

        func start(_ read: @escaping @Sendable () throws -> DirectInspection) -> Job? {
            guard lanes.wait(timeout: .now()) == .success else { return nil }
            let job = Job()
            allJobs.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try read() }
                if case .failure(let error) = result,
                   !(error is CancellationError), !OrderedRecountRequired.permitsRetry(error) {
                    self.rejection.withLock { if $0 == nil { $0 = error } }
                }
                job.result.withLock { $0 = result }
                self.lanes.signal()
                job.ready.leave()
                self.allJobs.leave()
            }
            return job
        }

        func checkWorker() throws {
            if stopped.withLock({ $0 }) { throw CancellationError() }
        }

        func stopAndJoin() -> (any Error)? {
            stopped.withLock { $0 = true }
            allJobs.wait()
            return rejection.withLock { $0 }
        }
    }

    /// Feed the original readdir byte stream to SHA-256, waiting for child hashes
    /// in listing order. Only data behind an outstanding child needs buffering.
    private struct DirectDigest {
        private var hash = SHA256()
        private var tail: [UInt8] = []
        private var pending: [(prefix: [UInt8], job: DirectInspectionPool.Job)] = []

        var needsDrain: Bool { pending.count >= 8 || tail.count >= 64 * 1024 }

        mutating func append(_ bytes: UnsafeRawBufferPointer) {
            if pending.isEmpty { hash.update(bufferPointer: bytes) }
            else { tail.append(contentsOf: bytes) }
        }

        mutating func append(_ job: DirectInspectionPool.Job) {
            pending.append((tail, job))
            tail = []
        }

        mutating func drain(checking: () throws -> Void, merge: ((DeletionTotals) throws -> Void)?) throws {
            guard !pending.isEmpty else { return }
            for (prefix, job) in pending {
                let child = try job.value(checking: checking)
                try merge?(child.totals)
                if !prefix.isEmpty { prefix.withUnsafeBytes { hash.update(bufferPointer: $0) } }
                child.digest.withUnsafeBytes { hash.update(bufferPointer: $0) }
            }
            if !tail.isEmpty { tail.withUnsafeBytes { hash.update(bufferPointer: $0) } }
            pending.removeAll(keepingCapacity: true)
            tail.removeAll(keepingCapacity: true)
        }

        mutating func finalize() -> SHA256Digest { hash.finalize() }
    }

    /// Only exact post-unlink identities observed through the descriptor we held may
    /// stand in for the original identity of another name of the same inode.
    private struct DeletedLinks {
        private struct Update {
            let original: SweepIdentity
            let current: SweepIdentity
        }

        private var updates: [SweepFileKey: Update] = [:]

        func current(for original: SweepIdentity) -> SweepIdentity {
            guard let update = updates[original.key], update.original == original else { return original }
            return update.current
        }

        func original(for current: SweepIdentity) throws -> SweepIdentity {
            guard let update = updates[current.key] else { return current }
            guard update.current == current else { throw SweepFailure.changedSinceScan }
            return update.original
        }

        mutating func didUnlink(_ original: SweepIdentity, before: SweepIdentity, descriptor: Int32) throws {
            let after = try SweepIdentity.read(descriptor)
            guard Self.unchanged(before, after, links: before.links - 1) else {
                throw SweepFailure.changedSinceScan
            }
            updates[original.key] = Update(original: original, current: after)
        }

        static func unchanged(_ before: SweepIdentity, _ after: SweepIdentity, links: Int64) -> Bool {
            before.sameObject(as: after) && before.mode == after.mode && before.flags == after.flags
                && before.size == after.size && before.blocks == after.blocks && after.links == links
                && before.modificationSeconds == after.modificationSeconds
                && before.modificationNanos == after.modificationNanos
        }
    }

    private struct RemovalHooks {
        let beforeValidation: () -> Void
        let beforeRemoval: () -> Void
    }

    private let applications: SweepRunningApplications
    private var running: Set<SweepFileKey> { applications.bundleKeys }
    private let refreshApplications: (@Sendable (Bool) -> SweepRunningApplications)?
    private let supportsTrash: @Sendable (URL) throws -> Bool?
    private let trashItem: @Sendable (URL) throws -> URL
    private let forcedMountPoint: @Sendable (URL) -> Bool
    private let parallelDirectRecount: Bool
    private let exclusiveRenameOverride: Bool?

    /// Internal injection is used only by tests with fixtures under the worktree's `.build`.
    init(
        runningBundlePaths: [String],
        supportsTrash: @escaping @Sendable (URL) throws -> Bool?,
        trashItem: @escaping @Sendable (URL) throws -> URL,
        forcedMountPoint: @escaping @Sendable (URL) -> Bool = { _ in false },
        exclusiveRenameOverride: Bool? = nil,
        refreshApplications: (@Sendable (Bool) -> SweepRunningApplications)? = nil,
        parallelDirectRecount: Bool = true
    ) {
        applications = SweepRunningApplications(paths: runningBundlePaths)
        self.refreshApplications = refreshApplications
        self.supportsTrash = supportsTrash
        self.trashItem = trashItem
        self.forcedMountPoint = forcedMountPoint
        self.exclusiveRenameOverride = exclusiveRenameOverride
        self.parallelDirectRecount = parallelDirectRecount
    }

    package static func live() async -> Self {
        let paths = await SweepApplications.runningBundlePaths()
        return Self(
            runningBundlePaths: paths,
            supportsTrash: { _ in nil },
            trashItem: { url in
                var resultingURL: NSURL?
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
                } catch {
                    throw Self.failure(for: error)
                }
                guard let resultingURL else {
                    throw SweepFailure.recoveryRequired(location: url)
                }
                return resultingURL as URL
            },
            refreshApplications: { includeDataOwners in
                let paths = Thread.isMainThread
                    ? MainActor.assumeIsolated { SweepApplications.runningBundlePaths() }
                    : DispatchQueue.main.sync { SweepApplications.runningBundlePaths() }
                return SweepRunningApplications(paths: paths, includeDataOwners: includeDataOwners)
            }
        )
    }

    package func trash(
        _ candidate: SweepCandidate,
        checkCancellation: @Sendable () throws -> Void
    ) throws -> SweepTrashRecord {
        try checkCancellation()
        let opened = try openCandidate(candidate.url, matching: candidate.identity)
        defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
        try checkCancellation()
        let reuseProof = candidate.reuseProof
        if opened.directory != nil, candidate.digest == nil, reuseProof == nil {
            throw SweepFailure.changedSinceScan
        }
        try reuseProof?.validate(path: candidate.url.path)
        if try supportsTrash(candidate.url) == false { throw SweepFailure.trashUnavailable }
        let canUndoInApp = supportsExclusiveRename(opened.parent) == true

        let digest = try validateCandidateTree(candidate, opened: opened, checkCancellation: checkCancellation)
        try reuseProof?.validate(path: candidate.url.path)
        try requireInactive(at: candidate.url.path, identity: opened.identity, directory: opened.directory)
        // The platform trash operation takes a path, not the descriptor checked above.
        // Reopen the current name immediately before calling it; the remaining race
        // between this check and the system move is not atomic.
        let verified = try openCandidate(candidate.url, matching: candidate.identity)
        defer { close(verified.parent); if let directory = verified.directory { close(directory) } }
        guard verified.parentIdentity.sameObject(as: opened.parentIdentity),
              Self.sameFileSystem(verified.parentVolume.fsid, opened.parentVolume.fsid)
        else { throw SweepFailure.changedSinceScan }
        // Do not put a potentially slow workspace/signature query between the final
        // path identity check and the Foundation move.
        try checkCancellation()

        let trashedURL: URL
        do {
            trashedURL = try trashItem(candidate.url)
        } catch {
            throw Self.failure(for: error)
        }

        var moved = stat()
        guard trashedURL.isFileURL, trashedURL.path != candidate.url.path, lstat(trashedURL.path, &moved) == 0,
              SweepIdentity(moved).sameObject(as: opened.identity),
              noLongerNames(opened.parent, opened.name, identity: opened.identity) else {
            throw SweepFailure.recoveryRequired(location: trashedURL)
        }
        // Register the undo record immediately; a late cancellation must not lose a successful move.
        return SweepTrashRecord(
            originalURL: candidate.url, trashURL: trashedURL,
            identity: opened.identity, digest: digest, canUndoInApp: canUndoInApp,
            digestVersion: candidate.digestVersion
        )
    }

    package func undo(
        _ record: SweepTrashRecord,
        checkCancellation: @escaping @Sendable () throws -> Void
    ) throws {
        try checkCancellation()
        guard record.canUndoInApp else { throw SweepFailure.undoUnavailable }
        let destinationPath = record.originalURL.path
        guard record.originalURL.isFileURL, destinationPath.hasPrefix("/"),
              !SweepPathPolicy.evaluate(path: destinationPath, isDirectory: record.identity.isDirectory, running: applications).blocked,
              !SweepClassification.isProtectedName(record.originalURL.lastPathComponent),
              !SweepScanner.insidePackage(destinationPath)
        else { throw SweepFailure.protectedLocation }
        let destinationName = record.originalURL.lastPathComponent
        let sourceName = record.trashURL.lastPathComponent

        let source: (descriptor: Int32, identity: SweepIdentity, volume: Volume)
        do {
            source = try openParent(record.trashURL)
        } catch SweepFailure.permissionDenied {
            throw SweepFailure.trashAccessDenied(location: record.trashURL)
        }
        defer { close(source.descriptor) }
        let destination = try openParent(record.originalURL)
        defer { close(destination.descriptor) }
        guard !source.volume.readOnly, !destination.volume.readOnly else {
            throw SweepFailure.fileSystem(code: EROFS)
        }
        guard Self.sameFileSystem(source.volume.fsid, destination.volume.fsid) else {
            throw SweepFailure.protectedLocation
        }

        let current = try readUndoSourceIdentity(source.descriptor, sourceName)
        guard current.sameContents(as: record.identity), !current.isRestricted,
              current.device == source.identity.device, current.device == destination.identity.device
        else { throw SweepFailure.undoUnavailable }
        try checkCancellation()
        let directory = current.isDirectory
            ? try openVerifiedDirectory(source.descriptor, sourceName, identity: current, volume: source.volume) : nil
        defer { if let directory { close(directory) } }
        if let directory {
            try validateTrashTree(record, directory: directory, identity: current, volume: source.volume,
                                  checkCancellation: checkCancellation)
        }
        try requireInactive(at: destinationPath, identity: current, directory: directory)
        try verifyParent(of: record.trashURL, identity: source.identity, volume: source.volume)
        try verifyParent(of: record.originalURL, identity: destination.identity, volume: destination.volume)
        try requireAbsent(destination.descriptor, destinationName)
        try checkCancellation()
        guard try readUndoSourceIdentity(source.descriptor, sourceName) == current else {
            throw SweepFailure.undoUnavailable
        }

        let result = sourceName.withCString { sourceName in
            destinationName.withCString { destinationName in
                renameatx_np(source.descriptor, sourceName, destination.descriptor, destinationName, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else {
            if errno == EEXIST { throw SweepFailure.destinationOccupied }
            if errno == ENOENT {
                let renameError = errno
                var sourceInfo = stat()
                let sourceStatus = sourceName.withCString {
                    fstatat(source.descriptor, $0, &sourceInfo, AT_SYMLINK_NOFOLLOW)
                }
                if sourceStatus != 0 {
                    let verificationError = errno
                    if verificationError == ENOENT { throw SweepFailure.trashItemGone }
                    throw sweepErrno(verificationError)
                }
                throw sweepErrno(renameError)
            }
            if errno == EXDEV || errno == ENOTSUP { throw SweepFailure.undoUnavailable }
            throw sweepErrno(errno)
        }

        // An unverified result may be a concurrent replacement. Do not rename it again.
        guard let restored = try? readIdentity(destination.descriptor, destinationName),
              restored.sameContents(as: current),
              noLongerNames(source.descriptor, sourceName, identity: current)
        else { throw SweepFailure.recoveryRequired(location: record.originalURL) }
    }

    package func prepareDirectDeletion(
        _ candidates: [SweepCandidate], checkCancellation: @Sendable () throws -> Void
    ) throws -> SweepDirectDeletionPlan {
        guard !candidates.isEmpty else { throw SweepFailure.emptySelection }
        var totals = DeletionTotals()
        var roots: [SweepDirectDeletionPlan.Root] = []
        roots.reserveCapacity(candidates.count)
        for candidate in candidates {
            try checkCancellation()
            guard !candidate.isTrashOnly else { throw SweepFailure.protectedLocation }
            let opened = try openCandidate(candidate.url, matching: candidate.identity, allowRootChange: true)
            defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
            try ensureDirectPolicy(candidate.url, opened.identity)
            var inspected: DirectInspection?
            var rejectedParallelRead: (any Error)?
            if parallelDirectRecount, candidates.count == 1, let directory = opened.directory {
                let path = candidate.url.path
                let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: applications)
                do {
                    inspected = try inspectParallelDirectRecount(
                        directory, identity: opened.identity, path: path, policy: policy,
                        volume: opened.parentVolume, checkCancellation: checkCancellation
                    )
                } catch let error where OrderedRecountRequired.permitsRetry(error) {
                    // Hard links need ordered accounting. Descriptor pressure can race the reserve.
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Retry with the ordered walker, but never issue a plan if the
                    // first read definitively observed an error or filesystem mutation.
                    rejectedParallelRead = error
                }
            }
            let digest: SHA256Digest?
            if let inspected {
                totals = inspected.totals
                digest = inspected.digest
            } else {
                digest = try inspectDirectRoot(
                    opened, at: candidate.url, identity: opened.identity, checkCancellation: checkCancellation,
                    count: { try totals.include($0) }
                )
                if let rejectedParallelRead { throw rejectedParallelRead }
            }
            try requireInactive(at: candidate.url.path, identity: opened.identity, directory: opened.directory)
            try verifyParent(of: candidate.url, identity: opened.parentIdentity, volume: opened.parentVolume)
            guard try readIdentity(opened.parent, opened.name) == opened.identity else {
                throw SweepFailure.changedSinceScan
            }
            roots.append(.init(url: candidate.url, identity: opened.identity, parentIdentity: opened.parentIdentity,
                               volume: opened.parentVolume.fsid, digest: digest))
        }
        try checkCancellation()
        return SweepDirectDeletionPlan(itemCount: totals.itemCount, usage: totals.usage, roots: roots)
    }

    package func deleteImmediately(
        _ plan: SweepDirectDeletionPlan, checkCancellation: @Sendable () throws -> Void,
        report: @Sendable (Int) -> Void
    ) throws -> [SweepDirectDeletionOutcome] {
        // A changed root anywhere in the selection must not cause another one to
        // be irreversibly removed first. Recheck again when each root is opened for deletion.
        if plan.roots.count > 1 {
            do {
                for root in plan.roots {
                    try checkCancellation()
                    let opened = try openConfirmedRoot(root, identity: root.identity)
                    defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
                    try requireInactive(at: root.url.path, identity: opened.identity, directory: opened.directory)
                    let digest = try inspectDirectRoot(
                        opened, at: root.url, identity: opened.identity, checkCancellation: checkCancellation
                    )
                    guard digest == root.digest,
                          try readIdentity(opened.parent, opened.name) == opened.identity
                    else { throw SweepFailure.changedSinceScan }
                    try verifyParent(of: root.url, identity: opened.parentIdentity, volume: opened.parentVolume)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw Self.confirmationFailure(for: error)
            }
        }
        var links = DeletedLinks()
        var outcomes: [SweepDirectDeletionOutcome] = []
        outcomes.reserveCapacity(plan.roots.count)
        var stop = false
        for root in plan.roots {
            if stop {
                outcomes.append(.notStarted)
            } else {
                do {
                    let result = try deleteConfirmedRoot(
                        root, links: &links, checkCancellation: checkCancellation
                    )
                    if let failure = result.failure {
                        if result.deletedCount > 0 {
                            outcomes.append(.partialFailure(deletedCount: result.deletedCount, failure: failure))
                        } else {
                            outcomes.append(.failed(failure))
                        }
                        stop = true
                    } else {
                        outcomes.append(.deleted)
                    }
                } catch is CancellationError {
                    outcomes.append(.notStarted)
                    stop = true
                } catch {
                    let failure = Self.confirmationFailure(for: error)
                    outcomes.append(.failed(failure))
                    stop = failure == .invalidConfirmation || failure == .protectedLocation
                }
            }
            report(outcomes.count)
        }
        return outcomes
    }

    // Fixture and benchmark entry: take a current one-root snapshot and execute
    // the same confirmed path.
    func deleteImmediately(
        _ candidate: SweepCandidate, checkCancellation: @Sendable () throws -> Void,
        beforeValidation: @escaping () -> Void = {}, beforeRemoval: @escaping () -> Void = {}
    ) throws -> SweepDirectDeletionResult {
        let plan = try prepareDirectDeletion([candidate], checkCancellation: checkCancellation)
        var links = DeletedLinks()
        return try deleteConfirmedRoot(
            plan.roots[0], links: &links, checkCancellation: checkCancellation,
            hooks: RemovalHooks(beforeValidation: beforeValidation, beforeRemoval: beforeRemoval)
        )
    }

    private func deleteConfirmedRoot(
        _ root: SweepDirectDeletionPlan.Root, links: inout DeletedLinks,
        checkCancellation: @Sendable () throws -> Void, hooks: RemovalHooks? = nil
    ) throws -> SweepDirectDeletionResult {
        try checkCancellation()
        let url = root.url
        let opened = try openConfirmedRoot(root, identity: links.current(for: root.identity))
        defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
        let fileFD: Int32?
        if opened.directory == nil {
            fileFD = try openLeaf(opened.parent, opened.name, identity: opened.identity)
        } else {
            fileFD = nil
        }
        defer { if let fileFD { close(fileFD) } }
        guard let rootFD = opened.directory ?? fileFD,
              try SweepIdentity.read(rootFD) == opened.identity
        else { throw SweepFailure.changedSinceScan }
        try requireInactive(at: url.path, identity: opened.identity, directory: opened.directory)
        try checkCancellation()
        if supportsExclusiveRename(opened.parent) == false {
            return try deleteInPlace(root, opened: opened, rootFD: rootFD, links: &links,
                                     checkCancellation: checkCancellation, hooks: hooks)
        }

        let quarantineName = "拂尘未完成的删除-\(UUID().uuidString.lowercased())"
        let quarantineURL = url.deletingLastPathComponent()
            .appendingPathComponent(quarantineName, isDirectory: true)
        guard mkdirat(opened.parent, quarantineName, S_IRWXU) == 0 else { throw sweepErrno(errno) }
        let quarantineFD = quarantineName.withCString { openat(opened.parent, $0, sweepAbsoluteDirectoryFlags) }
        guard quarantineFD >= 0 else {
            let code = errno
            guard unlinkat(opened.parent, quarantineName, AT_REMOVEDIR) == 0 else {
                throw SweepFailure.recoveryRequired(location: quarantineURL)
            }
            throw sweepErrno(code)
        }
        defer { close(quarantineFD) }

        do {
            try verifyParent(of: url, identity: opened.parentIdentity, volume: opened.parentVolume)
            try checkCancellation()
            guard try readIdentity(opened.parent, opened.name) == opened.identity else {
                throw SweepFailure.changedSinceScan
            }
        } catch {
            guard unlinkat(opened.parent, quarantineName, AT_REMOVEDIR) == 0 else {
                throw SweepFailure.recoveryRequired(location: quarantineURL)
            }
            throw error
        }
        let movedName = opened.name
        let movedURL = quarantineURL.appendingPathComponent(movedName, isDirectory: opened.identity.isDirectory)
        let renameResult = opened.name.withCString { sourceName in
            movedName.withCString { destinationName in
                renameatx_np(opened.parent, sourceName, quarantineFD, destinationName, UInt32(RENAME_EXCL))
            }
        }
        guard renameResult == 0 else {
            let code = errno
            do {
                try removeEmptyQuarantine(parentFD: opened.parent, name: quarantineName)
            } catch {
                throw SweepFailure.recoveryRequired(location: quarantineURL)
            }
            if code == ENOTSUP {
                return try deleteInPlace(root, opened: opened, rootFD: rootFD, links: &links,
                                         checkCancellation: checkCancellation, hooks: hooks)
            }
            throw Self.failure(forErrno: code)
        }

        var deletedCount = 0
        do {
            let movedIdentity = try readIdentity(quarantineFD, movedName)
            guard DeletedLinks.unchanged(opened.identity, movedIdentity, links: opened.identity.links),
                  try SweepIdentity.read(rootFD) == movedIdentity
            else { throw SweepFailure.changedSinceScan }
            try ensureSameVolume(opened.parent, quarantineFD)
            try ensureWritableDirectory(quarantineFD)
            try checkCancellation()

            try removeVerifiedRoot(
                root, opened: opened, parentFD: quarantineFD, rootFD: rootFD, identity: movedIdentity,
                links: &links, checkCancellation: checkCancellation, hooks: hooks,
                deletedCount: &deletedCount
            )
            try removeEmptyQuarantine(parentFD: opened.parent, name: quarantineName)
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: nil)
        } catch {
            let failure = Self.failure(for: error)
            let recovery = restoreQuarantined(
                parentFD: opened.parent, quarantineFD: quarantineFD, originalName: opened.name,
                quarantineName: quarantineName, movedName: movedName, expected: opened.identity, movedURL: movedURL
            )
            if deletedCount == 0, recovery == nil, error is CancellationError { throw error }
            if deletedCount == 0, recovery == nil { throw failure }
            if deletedCount > 0 {
                return SweepDirectDeletionResult(
                    deletedCount: deletedCount,
                    failure: .partialRemoval(recoveryLocation: Self.recoveryLocation(for: failure) ?? recovery)
                )
            }
            return SweepDirectDeletionResult(
                deletedCount: 0,
                failure: .recoveryRequired(location: Self.recoveryLocation(for: failure) ?? recovery ?? quarantineURL)
            )
        }
    }

    private func deleteInPlace(
        _ root: SweepDirectDeletionPlan.Root, opened: OpenedCandidate, rootFD: Int32, links: inout DeletedLinks,
        checkCancellation: @Sendable () throws -> Void, hooks: RemovalHooks?
    ) throws -> SweepDirectDeletionResult {
        try checkCancellation()
        try verifyParent(of: root.url, identity: opened.parentIdentity, volume: opened.parentVolume)
        var deletedCount = 0
        do {
            try removeVerifiedRoot(
                root, opened: opened, parentFD: opened.parent, rootFD: rootFD, identity: opened.identity,
                links: &links, checkCancellation: checkCancellation, hooks: hooks,
                deletedCount: &deletedCount
            )
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: nil)
        } catch where deletedCount > 0 {
            var recovery: URL?
            if let parent = try? openParent(root.url) {
                defer { close(parent.descriptor) }
                if let current = try? readIdentity(parent.descriptor, opened.name), current.sameObject(as: opened.identity) {
                    recovery = root.url
                }
            }
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: .partialRemoval(recoveryLocation: recovery))
        }
    }

    private func openCandidate(
        _ url: URL, matching expected: SweepIdentity, allowRootChange: Bool = false
    ) throws -> OpenedCandidate {
        let path = url.path
        let name = url.lastPathComponent
        guard url.isFileURL, path.hasPrefix("/"), !path.hasSuffix("/"), !name.isEmpty, name != ".", name != "..",
              path == url.standardizedFileURL.path
        else { throw SweepFailure.notScanned }
        guard !SweepPathPolicy.evaluate(path: path, isDirectory: expected.isDirectory, running: applications).blocked,
              !SweepClassification.isProtectedName(name), !SweepScanner.insidePackage(path)
        else { throw SweepFailure.protectedLocation }
        let (parent, parentIdentity, parentVolume) = try openParent(url)
        do {
            guard !parentVolume.readOnly else { throw SweepFailure.fileSystem(code: EROFS) }
            let identity = try readIdentity(parent, name)
            guard allowRootChange ? identity.sameObject(as: expected) : identity == expected else {
                throw SweepFailure.changedSinceScan
            }
            guard identity.device == parentIdentity.device, !identity.isRestricted,
                  !running.contains(identity.key), !forcedMountPoint(url)
            else { throw SweepFailure.protectedLocation }
            let directory = identity.isDirectory
                ? try openVerifiedDirectory(parent, name, identity: identity, volume: parentVolume) : nil
            return OpenedCandidate(parent: parent, name: name, identity: identity, parentIdentity: parentIdentity,
                                   parentVolume: parentVolume, directory: directory)
        } catch {
            close(parent)
            throw error
        }
    }

    private func openVerifiedDirectory(
        _ parent: Int32, _ name: String, identity: SweepIdentity, volume: Volume
    ) throws -> Int32 {
        let descriptor = name.withCString { openat(parent, $0, sweepAbsoluteDirectoryFlags) }
        guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
        do {
            guard try SweepIdentity.read(descriptor) == identity else { throw SweepFailure.changedSinceScan }
            try ensureSameFilesystem(descriptor, identity: identity, rootVolume: volume, rootDevice: identity.device)
            return descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    private func validateCandidateTree(
        _ candidate: SweepCandidate, opened: OpenedCandidate,
        checkCancellation: @Sendable () throws -> Void
    ) throws -> SHA256Digest? {
        guard let directory = opened.directory else { return nil }
        let (manifest, entry) = try checkedManifest(
            directory: directory, identity: opened.identity, originalURL: candidate.url,
            digestVersion: candidate.digestVersion,
            checkCancellation: checkCancellation
        )
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        guard entry.complete, let digest = entry.digest else { throw SweepFailure.changedSinceScan }
        if let expected = candidate.digest, digest != expected { throw SweepFailure.changedSinceScan }
        try validateManifestVolumes(
            manifest, rootFD: directory, rootIdentity: opened.identity,
            rootURL: candidate.url, rootVolume: opened.parentVolume,
            checkCancellation: checkCancellation
        )
        return digest
    }

    private func validateTrashTree(
        _ record: SweepTrashRecord, directory: Int32, identity: SweepIdentity, volume: Volume,
        checkCancellation: @Sendable () throws -> Void
    ) throws {
        guard let expectedDigest = record.digest else { throw SweepFailure.undoUnavailable }
        let (manifest, entry) = try checkedManifest(
            directory: directory, identity: identity, originalURL: record.originalURL, digestVersion: record.digestVersion,
            checkCancellation: checkCancellation
        )
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        guard entry.complete, entry.digest == expectedDigest else { throw SweepFailure.undoUnavailable }
        try validateManifestVolumes(manifest, rootFD: directory, rootIdentity: identity,
                                    rootURL: record.originalURL, rootVolume: volume,
                                    checkCancellation: checkCancellation)
    }

    private func checkedManifest(
        directory: Int32, identity: SweepIdentity, originalURL: URL,
        digestVersion: SweepDigestVersion,
        checkCancellation: @Sendable () throws -> Void
    ) throws -> (SweepManifest, Entry) {
        try withoutActuallyEscaping(checkCancellation) { checkCancellation in
            let manifest = try SweepManifest()
            let scanner = SweepScanner(applications: applications)
            let walker = SweepWalker(
                scanner: scanner, device: identity.device, manifest: manifest, digestVersion: digestVersion,
                checkCancellation: checkCancellation
            )
            let entry = try walker.directory(
                directory, identity: identity, path: originalURL.path, depth: 0,
                visible: false, name: originalURL.lastPathComponent
            )
            return (manifest, entry)
        }
    }

    private func validateManifestVolumes(
        _ manifest: SweepManifest, rootFD: Int32, rootIdentity: SweepIdentity,
        rootURL: URL, rootVolume: Volume, checkCancellation: @Sendable () throws -> Void
    ) throws {
        try manifest.rewindForReading()
        var stack: [DirectoryFrame] = []
        defer { for frame in stack where frame.ownsDescriptor { close(frame.descriptor) } }
        while let record = try manifest.next() {
            try checkCancellation()
            switch record.event {
            case .enter:
                let descriptor: Int32
                let policyURL: URL
                let owns: Bool
                if stack.isEmpty {
                    guard record.name == rootURL.lastPathComponent,
                          record.identity.sameObject(as: rootIdentity)
                    else { throw SweepFailure.changedSinceScan }
                    descriptor = rootFD
                    policyURL = rootURL
                    owns = false
                } else {
                    let parent = stack[stack.count - 1]
                    policyURL = parent.policyURL.appendingPathComponent(record.name, isDirectory: true)
                    guard !SweepClassification.isProtectedName(record.name),
                          !SweepClassification.protectedPath(SweepClassification.components(policyURL.path)),
                          !forcedMountPoint(policyURL)
                    else { throw SweepFailure.protectedLocation }
                    let child = record.name.withCString { openat(parent.descriptor, $0, sweepAbsoluteDirectoryFlags) }
                    guard child >= 0 else { throw Self.failure(forErrno: errno) }
                    do {
                        let opened = try SweepIdentity.read(child)
                        guard opened == record.identity else { throw SweepFailure.changedSinceScan }
                        guard !opened.isRestricted, !running.contains(opened.key) else {
                            throw SweepFailure.protectedLocation
                        }
                        try ensureSameFilesystem(child, identity: opened, rootVolume: rootVolume, rootDevice: rootIdentity.device)
                        descriptor = child
                        owns = true
                    } catch {
                        close(child)
                        throw error
                    }
                }
                stack.append(DirectoryFrame(
                    descriptor: descriptor, name: record.name, identity: record.identity,
                    policyURL: policyURL, ownsDescriptor: owns
                ))
            case .file:
                guard let parent = stack.last else { throw SweepFailure.changedSinceScan }
                // These parents already passed the full path policy. Below them a
                // non-directory leaf can only add a protected name, not a protected root.
                guard !SweepClassification.isProtectedName(record.name) else {
                    throw SweepFailure.protectedLocation
                }
                let current = try readIdentity(parent.descriptor, record.name)
                guard current == record.identity, !current.isRestricted, !running.contains(current.key) else {
                    throw current.isRestricted || running.contains(current.key)
                        ? SweepFailure.protectedLocation : SweepFailure.changedSinceScan
                }
            case .leave:
                guard let frame = stack.last, frame.name == record.name,
                      frame.identity.sameObject(as: record.identity),
                      try SweepIdentity.read(frame.descriptor) == record.identity
                else { throw SweepFailure.changedSinceScan }
                stack.removeLast()
                if frame.ownsDescriptor { close(frame.descriptor) }
            }
        }
        guard stack.isEmpty else { throw SweepFailure.changedSinceScan }
    }

    /// The original name and the fd's current physical location can differ after quarantine.
    /// Check both for a newly launched package or owner, also when selecting its parent.
    private func requireInactive(at path: String, identity: SweepIdentity, directory: Int32?) throws {
        let policy = SweepPathPolicy.evaluate(path: path, isDirectory: identity.isDirectory, running: applications)
        guard !policy.blocked else { throw SweepFailure.protectedLocation }
        let current = refreshApplications?(policy.trashOnly) ?? applications
        guard !current.protectsTree(at: path, identity: identity),
              !policy.trashOnly || !SweepPathPolicy.evaluate(path: path, isDirectory: identity.isDirectory, running: current).blocked
        else { throw SweepFailure.protectedLocation }
        if let directory {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(directory, F_GETPATH, &buffer) == 0 else { throw sweepErrno(errno) }
            guard let physical = buffer.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) })
            else { throw SweepFailure.changedSinceScan }
            if physical != path && current.protectsTree(at: physical, identity: identity) {
                throw SweepFailure.protectedLocation
            }
        }
    }

    private func ensureDirectPolicy(_ url: URL, _ identity: SweepIdentity) throws {
        let policy = SweepPathPolicy.evaluate(path: url.path, isDirectory: identity.isDirectory, running: applications)
        guard !policy.blocked, !policy.trashOnly else { throw SweepFailure.protectedLocation }
    }

    private func openConfirmedRoot(_ root: SweepDirectDeletionPlan.Root, identity: SweepIdentity) throws -> OpenedCandidate {
        try ensureDirectPolicy(root.url, identity)
        let opened = try openCandidate(root.url, matching: identity)
        guard opened.parentIdentity.sameObject(as: root.parentIdentity),
              Self.sameFileSystem(opened.parentVolume.fsid, root.volume)
        else {
            close(opened.parent)
            if let directory = opened.directory { close(directory) }
            throw SweepFailure.changedSinceScan
        }
        return opened
    }

    private func verifyParent(of url: URL, identity: SweepIdentity, volume: Volume) throws {
        let (descriptor, current, currentVolume) = try openParent(url)
        defer { close(descriptor) }
        guard current.sameObject(as: identity), Self.sameFileSystem(currentVolume.fsid, volume.fsid) else {
            throw SweepFailure.changedSinceScan
        }
        guard !currentVolume.readOnly else { throw SweepFailure.fileSystem(code: EROFS) }
    }

    private func inspectDirectRoot(
        _ opened: OpenedCandidate, at url: URL, identity: SweepIdentity, links: DeletedLinks = DeletedLinks(),
        manifest: SweepManifest? = nil, checkCancellation: @Sendable () throws -> Void,
        count: ((SweepIdentity) throws -> Void)? = nil
    ) throws -> SHA256Digest? {
        try count?(identity)
        guard let directory = opened.directory else { return nil }
        let path = url.path
        let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: applications)
        return try inspectDirectTree(
            directory, name: opened.name, identity: identity, path: path, depth: 0, policy: policy,
            volume: opened.parentVolume, links: links, manifest: manifest, checkCancellation: checkCancellation, count: count
        )
    }

    private func inspectParallelDirectRecount(
        _ directory: Int32, identity: SweepIdentity, path: String, policy: SweepPathPolicy,
        volume: Volume, checkCancellation: @Sendable () throws -> Void
    ) throws -> DirectInspection? {
        guard identity.size >= 128 else { return nil }
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return nil }
        let available = Int(clamping: limit.rlim_cur)
        // Each depth can hold two descriptors. Budget actual opens, leaving
        // half of a small limit (up to 4096) for the app and other scans.
        let reserve = min(4096, max(128, available / 2))
        let directorySlots = max(0, (available - reserve - 3) / 2)
        let workers = min(7, ProcessInfo.processInfo.activeProcessorCount - 1, directorySlots / 8)
        guard workers > 0, var physical = try? SweepTraversalVolume.read(directory),
              SweepTraversalIO.isLocalAPFS(&physical), DirectInspectionPool.admission.wait(timeout: .now()) == .success
        else { return nil }
        let pool = DirectInspectionPool(workers: workers, directorySlots: directorySlots)
        defer { DirectInspectionPool.admission.signal() }
        let inspection = Result {
            try inspectIndependentDirectory(
                directory, name: "", identity: identity, path: path, depth: 0, policy: policy,
                volume: volume, pool: pool, checkCancellation: checkCancellation
            )
        }
        let rejection = pool.stopAndJoin()
        try checkCancellation()
        if case .failure(let error) = inspection, OrderedRecountRequired.permitsRetry(error), let rejection {
            // A different lane may have found a definite error before the ordered
            // retry was requested. Starting over must not discard that observation.
            throw rejection
        }
        var result = try inspection.get()
        try result.totals.includeIndependent(identity)
        return result
    }

    private func inspectIndependentDirectory(
        _ descriptor: Int32, name: String, identity: SweepIdentity, path: String, depth: Int,
        policy: SweepPathPolicy, volume: Volume, pool: DirectInspectionPool, checkCancellation: @Sendable () throws -> Void
    ) throws -> DirectInspection {
        var totals = DeletionTotals()
        let digest = try inspectDirectTree(
            descriptor, name: name, identity: identity, path: path, depth: depth, policy: policy,
            volume: volume, links: .init(), manifest: nil, checkCancellation: checkCancellation,
            count: { try totals.includeIndependent($0) }, pool: pool, merge: { try totals.mergeIndependent($0) }
        )
        return .init(totals: totals, digest: digest)
    }

    private func inspectDirectTree(
        _ descriptor: Int32, name: String, identity: SweepIdentity, path: String, depth: Int, policy: SweepPathPolicy,
        volume: Volume, links: DeletedLinks, manifest: SweepManifest?,
        checkCancellation: @Sendable () throws -> Void, count: ((SweepIdentity) throws -> Void)?,
        pool: DirectInspectionPool? = nil, merge: ((DeletionTotals) throws -> Void)? = nil
    ) throws -> SHA256Digest {
        try checkCancellation()
        guard depth < SweepWalker.maxDepth else { throw sweepErrno(ELOOP) }
        let listing = try SweepDirectoryListing(borrowing: descriptor)
        try manifest?.write(.enter, name: name, identity: identity)
        var hash = DirectDigest()
        while try listing.next({ filename, length, _, _ -> Void in
            try checkCancellation()
            let current = try SweepIdentity.read(descriptor, filename)
            guard current.device == identity.device, !current.isRestricted, !running.contains(current.key) else {
                throw SweepFailure.protectedLocation
            }
            // Counting and comparing ordinary leaves need names only for policy-sensitive paths.
            let childName = current.isDirectory || manifest != nil || policy.inspectChildren || filename[0] == 46
                ? String(cString: filename) : nil
            let childPolicy = childName.map {
                policy.child($0, parent: path, isDirectory: current.isDirectory, running: applications)
            } ?? policy
            guard !childPolicy.blocked, !childPolicy.trashOnly else { throw SweepFailure.protectedLocation }
            let original = try links.original(for: current)
            try count?(current)
            var encodedLength = length.littleEndian
            withUnsafeBytes(of: &encodedLength) { hash.append($0) }
            hash.append(UnsafeRawBufferPointer(start: filename, count: Int(length)))
            withUnsafeBytes(of: original) { hash.append($0) }
            if current.isDirectory, let childName {
                let childPath = path + "/" + childName
                guard !forcedMountPoint(URL(fileURLWithPath: childPath, isDirectory: true)) else {
                    throw SweepFailure.protectedLocation
                }
                try pool?.reserveDirectory()
                var transferred = false
                defer { if !transferred { pool?.releaseDirectory() } }
                let child = openat(descriptor, filename, sweepDirectoryFlags)
                guard child >= 0 else { throw Self.failure(forErrno: errno) }
                defer { if !transferred { close(child) } }
                guard try SweepIdentity.read(child) == current else { throw SweepFailure.changedSinceScan }
                try ensureSameFilesystem(child, identity: current, rootVolume: volume, rootDevice: identity.device)
                // On local APFS the directory's size is a fan-out hint only.
                // Do not dispatch empty directories or every level of a narrow chain.
                if let pool, identity.size >= 128, current.size > 64,
                   let job = pool.start({
                       defer { close(child); pool.releaseDirectory() }
                       return try inspectIndependentDirectory(
                           child, name: childName, identity: current, path: childPath, depth: depth + 1,
                           policy: childPolicy, volume: volume, pool: pool,
                           checkCancellation: { try pool.checkWorker() }
                       )
                   }) {
                    transferred = true
                    hash.append(job)
                    if hash.needsDrain { try hash.drain(checking: checkCancellation, merge: merge) }
                    return
                }
                let digest = try inspectDirectTree(
                    child, name: childName, identity: current, path: childPath, depth: depth + 1, policy: childPolicy,
                    volume: volume, links: links, manifest: manifest, checkCancellation: checkCancellation,
                    count: count, pool: pool, merge: merge
                )
                digest.withUnsafeBytes { hash.append($0) }
            } else if let childName {
                try manifest?.write(.file, name: childName, identity: original)
            }
            if hash.needsDrain { try hash.drain(checking: checkCancellation, merge: merge) }
        }) != nil {}
        try hash.drain(checking: checkCancellation, merge: merge)
        try checkCancellation()
        guard try SweepIdentity.read(descriptor) == identity else { throw SweepFailure.changedSinceScan }
        try manifest?.write(.leave, name: name, identity: identity)
        return hash.finalize()
    }

    private func removeVerifiedRoot(
        _ root: SweepDirectDeletionPlan.Root, opened: OpenedCandidate, parentFD: Int32, rootFD: Int32,
        identity: SweepIdentity, links: inout DeletedLinks, checkCancellation: @Sendable () throws -> Void,
        hooks: RemovalHooks?, deletedCount: inout Int
    ) throws {
        hooks?.beforeValidation()
        try checkCancellation()
        let manifest = try opened.directory.map { _ in try SweepManifest() }
        let digest = try inspectDirectRoot(
            opened, at: root.url, identity: identity, links: links, manifest: manifest, checkCancellation: checkCancellation
        )
        guard digest == root.digest else { throw SweepFailure.changedSinceScan }
        hooks?.beforeRemoval()
        try requireInactive(at: root.url.path, identity: identity, directory: opened.directory)
        try verifyParent(of: root.url, identity: opened.parentIdentity, volume: opened.parentVolume)
        try checkCancellation()
        guard try readIdentity(parentFD, opened.name) == identity,
              try SweepIdentity.read(rootFD) == identity
        else { throw SweepFailure.changedSinceScan }

        if let manifest, let directory = opened.directory {
            let nextRefresh = OSAllocatedUnfairLock(initialState: ContinuousClock.now + .milliseconds(250))
            @Sendable func checkDuringRemoval() throws {
                try checkCancellation()
                guard refreshApplications != nil else { return }
                try nextRefresh.withLock { deadline in
                    let now = ContinuousClock.now
                    if now >= deadline {
                        deadline = now + .milliseconds(250)
                        try requireInactive(at: root.url.path, identity: identity, directory: directory)
                    }
                }
            }
            let parallelRemoval: Bool
            if var physical = try? SweepTraversalVolume.read(directory) {
                // A live application refresh may synchronously use the main queue.
                // Do not block that queue while workers can request a refresh.
                parallelRemoval = SweepTraversalIO.isLocalAPFS(&physical)
                    && !(Thread.isMainThread && refreshApplications != nil)
            } else {
                parallelRemoval = false
            }
            try removeManifest(
                manifest, rootFD: directory, rootIdentity: identity, rootURL: root.url, volume: opened.parentVolume,
                links: &links, checkWhileRemoving: checkDuringRemoval,
                parallelRemoval: parallelRemoval, deletedCount: &deletedCount
            )
            try checkDuringRemoval()
            let current = try readIdentity(parentFD, opened.name)
            guard current.sameObject(as: identity), current.mode == identity.mode, current.flags == identity.flags else {
                throw SweepFailure.changedSinceScan
            }
            try opened.name.withCString { try unlinkEntry(parentFD, $0, directory: true) }
            deletedCount += 1
        } else {
            try unlinkConfirmedLeaf(
                parentFD, name: opened.name, original: root.identity, expected: identity, rootFD: rootFD,
                links: &links, deletedCount: &deletedCount
            )
        }
    }

    /// Use only entries from the freshly verified snapshot; additions stay untouched.
    /// Local APFS may unlink independent single-link leaves in bounded batches.
    private func removeManifest(
        _ manifest: SweepManifest, rootFD: Int32, rootIdentity: SweepIdentity, rootURL: URL, volume: Volume,
        links: inout DeletedLinks, checkWhileRemoving: @Sendable () throws -> Void,
        parallelRemoval: Bool, deletedCount: inout Int
    ) throws {
        try manifest.rewindForReading()
        var stack: [DirectoryFrame] = []
        defer { for frame in stack where frame.ownsDescriptor { close(frame.descriptor) } }

        func flushPending(_ frameIndex: Int) throws {
            guard !stack[frameIndex].pendingLeaves.isEmpty else { return }
            let leaves = stack[frameIndex].pendingLeaves
            stack[frameIndex].pendingLeaves.removeAll(keepingCapacity: true)
            guard parallelRemoval, leaves.count >= 8 else {
                for leaf in leaves {
                    try checkWhileRemoving()
                    try unlinkConfirmedLeaf(
                        stack[frameIndex].descriptor, name: leaf.name, original: leaf.original,
                        expected: leaf.expected, links: &links, deletedCount: &deletedCount
                    )
                }
                return
            }

            let directoryDescriptor = stack[frameIndex].descriptor
            let outcome = OSAllocatedUnfairLock(initialState: ParallelRemovalOutcome())
            // Dispatch workers have no current Swift task. Keep the caller's
            // task reference within this synchronous scope so cancellation is
            // also observed when the caller is waiting for the workers.
            withUnsafeCurrentTask { currentTask in
                let cancellation = SynchronousTaskCancellation(task: currentTask)
                DispatchQueue.concurrentPerform(iterations: 4) { _ in
                    while true {
                        let index: Int? = outcome.withLock { state in
                            guard state.failure == nil, state.nextIndex < leaves.count else { return nil }
                            do {
                                if cancellation.isCancelled { throw CancellationError() }
                                try checkWhileRemoving()
                                if cancellation.isCancelled { throw CancellationError() }
                            } catch {
                                state.failure = error
                                return nil
                            }
                            let index = state.nextIndex
                            state.nextIndex += 1
                            return index
                        }
                        guard let index else { return }
                        let leaf = leaves[index]
                        // Only original single-link leaves are queued; their
                        // unlink never records an update in DeletedLinks.
                        var workerLinks = DeletedLinks()
                        var workerDeletedCount = 0
                        var failure: (any Error)?
                        do {
                            try unlinkConfirmedLeaf(
                                directoryDescriptor, name: leaf.name, original: leaf.original,
                                expected: leaf.expected, links: &workerLinks, deletedCount: &workerDeletedCount
                            )
                        } catch {
                            failure = error
                        }
                        let completedDeletedCount = workerDeletedCount
                        let workerFailure = failure
                        outcome.withLock {
                            $0.deletedCount += completedDeletedCount
                            if $0.failure == nil { $0.failure = workerFailure }
                        }
                    }
                }
            }
            let completed = outcome.withLock { $0 }
            deletedCount += completed.deletedCount
            if let failure = completed.failure { throw failure }
            try checkWhileRemoving()
        }

        while let record = try manifest.next() {
            try checkWhileRemoving()
            switch record.event {
            case .enter:
                if let parent = stack.last {
                    let url = parent.policyURL.appendingPathComponent(record.name, isDirectory: true)
                    guard !forcedMountPoint(url) else { throw SweepFailure.protectedLocation }
                    let descriptor = record.name.withCString { openat(parent.descriptor, $0, sweepDirectoryFlags) }
                    guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
                    do {
                        let current = try SweepIdentity.read(descriptor)
                        guard current == record.identity else { throw SweepFailure.changedSinceScan }
                        try ensureSameFilesystem(descriptor, identity: current, rootVolume: volume, rootDevice: rootIdentity.device)
                    } catch {
                        close(descriptor)
                        throw error
                    }
                    stack.append(.init(descriptor: descriptor, name: record.name, identity: record.identity,
                                       policyURL: url, ownsDescriptor: true))
                } else {
                    guard record.name == rootURL.lastPathComponent, record.identity == rootIdentity,
                          try SweepIdentity.read(rootFD) == rootIdentity
                    else { throw SweepFailure.changedSinceScan }
                    stack.append(.init(descriptor: rootFD, name: record.name, identity: rootIdentity,
                                       policyURL: rootURL, ownsDescriptor: false))
                }
            case .file:
                guard let parent = stack.last else { throw SweepFailure.changedSinceScan }
                let frameIndex = stack.count - 1
                let expected = links.current(for: record.identity)
                if parallelRemoval, record.identity.links == 1 {
                    stack[frameIndex].pendingLeaves.append(
                        .init(name: record.name, original: record.identity, expected: expected)
                    )
                    if stack[frameIndex].pendingLeaves.count >= 64 { try flushPending(frameIndex) }
                } else {
                    try flushPending(frameIndex)
                    try unlinkConfirmedLeaf(
                        parent.descriptor, name: record.name, original: record.identity,
                        expected: expected, links: &links, deletedCount: &deletedCount
                    )
                }
            case .leave:
                guard let top = stack.last, top.name == record.name, top.identity == record.identity else {
                    throw SweepFailure.changedSinceScan
                }
                let frameIndex = stack.count - 1
                try flushPending(frameIndex)
                let directory = stack.removeLast()
                defer { if directory.ownsDescriptor { close(directory.descriptor) } }
                try checkWhileRemoving()
                if let parent = stack.last {
                    let current = try readIdentity(parent.descriptor, record.name)
                    guard current.sameObject(as: record.identity), current.mode == record.identity.mode,
                          current.flags == record.identity.flags
                    else { throw SweepFailure.changedSinceScan }
                    try record.name.withCString { try unlinkEntry(parent.descriptor, $0, directory: true) }
                    deletedCount += 1
                }
            }
        }
        guard stack.isEmpty else { throw SweepFailure.changedSinceScan }
    }

    private func openLeaf(_ parent: Int32, _ name: String, identity: SweepIdentity) throws -> Int32 {
        let flags = O_EVTONLY | O_CLOEXEC | (identity.isLink ? O_SYMLINK : O_NOFOLLOW)
        let descriptor = name.withCString { openat(parent, $0, flags) }
        guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
        return descriptor
    }

    private func unlinkConfirmedLeaf(
        _ parent: Int32, name: String, original: SweepIdentity, expected: SweepIdentity, rootFD: Int32? = nil,
        links: inout DeletedLinks, deletedCount: inout Int
    ) throws {
        // Hold multiply-linked leaves to observe the precise metadata of our own unlink.
        let descriptor: Int32?
        if expected.links > 1 {
            if let rootFD {
                descriptor = rootFD
            } else {
                descriptor = try openLeaf(parent, name, identity: expected)
            }
        } else {
            descriptor = nil
        }
        defer { if rootFD == nil, let descriptor { close(descriptor) } }
        if let descriptor, try SweepIdentity.read(descriptor) != expected { throw SweepFailure.changedSinceScan }
        guard try readIdentity(parent, name) == expected else { throw SweepFailure.changedSinceScan }
        try name.withCString { try unlinkEntry(parent, $0, directory: false) }
        deletedCount += 1
        if let descriptor { try links.didUnlink(original, before: expected, descriptor: descriptor) }
    }

    private static func confirmationFailure(for error: any Error) -> SweepFailure {
        switch failure(for: error) {
        case .changedSinceScan, .fileSystem(code: ENOENT): .invalidConfirmation
        case let failure: failure
        }
    }

    private func unlinkEntry(_ parent: Int32, _ name: UnsafePointer<CChar>, directory: Bool) throws {
        guard unlinkat(parent, name, directory ? AT_REMOVEDIR : 0) == 0 else {
            let code = errno
            if directory && (code == ENOTEMPTY || code == EEXIST) { throw SweepFailure.changedSinceScan }
            throw Self.failure(forErrno: code)
        }
    }

    private func restoreQuarantined(
        parentFD: Int32, quarantineFD: Int32, originalName: String,
        quarantineName: String, movedName: String, expected: SweepIdentity, movedURL: URL
    ) -> URL? {
        var current = stat()
        let exists = movedName.withCString { fstatat(quarantineFD, $0, &current, AT_SYMLINK_NOFOLLOW) == 0 }
        guard exists else {
            if unlinkat(parentFD, quarantineName, AT_REMOVEDIR) == 0 { return nil }
            return movedURL.deletingLastPathComponent()
        }
        guard let identity = try? readIdentity(quarantineFD, movedName),
              identity.sameObject(as: expected)
        else { return movedURL }
        let restored = movedName.withCString { source in
            originalName.withCString { destination in
                renameatx_np(quarantineFD, source, parentFD, destination, UInt32(RENAME_EXCL))
            }
        }
        guard restored == 0 else { return movedURL }
        if unlinkat(parentFD, quarantineName, AT_REMOVEDIR) == 0 { return nil }
        return movedURL.deletingLastPathComponent()
    }


    private func openParent(_ url: URL) throws -> (descriptor: Int32, identity: SweepIdentity, volume: Volume) {
        guard url.isFileURL, url.path.hasPrefix("/"), url.path == url.standardizedFileURL.path,
              !url.lastPathComponent.isEmpty
        else { throw SweepFailure.invalidScope }
        let path = url.deletingLastPathComponent().path
        let isDataVolumePath = path == SweepClassification.dataPath
            || path.hasPrefix(SweepClassification.dataPath + "/")
        let root = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw sweepErrno(errno) }
        var current = root
        var identity: SweepIdentity?
        var prefix = ""
        var transferred = false
        defer { if !transferred { close(current) } }
        for component in path.split(separator: "/") {
            if isDataVolumePath {
                prefix.append("/")
                prefix.append(contentsOf: component)
            }
            let name = String(component)
            let child = name.withCString { openat(current, $0, sweepDirectoryFlags) }
            guard child >= 0 else { throw Self.failure(forErrno: errno) }
            do {
                if !(isDataVolumePath && (prefix == "/System" || prefix == "/System/Volumes")) {
                    let opened = try SweepIdentity.read(child)
                    guard !opened.protectsDescendants else { throw SweepFailure.protectedLocation }
                    identity = opened
                }
            } catch {
                close(child)
                throw error
            }
            close(current)
            current = child
        }
        let parent = try identity ?? SweepIdentity.read(current)
        let volume = try readVolume(current)
        transferred = true
        return (current, parent, volume)
    }
    private func readIdentity(_ parent: Int32, _ name: String) throws -> SweepIdentity {
        try name.withCString { try SweepIdentity.read(parent, $0) }
    }
    private func readUndoSourceIdentity(_ parent: Int32, _ name: String) throws -> SweepIdentity {
        do {
            return try readIdentity(parent, name)
        } catch let failure as SweepFailure {
            guard failure == .fileSystem(code: ENOENT) else { throw failure }
            throw SweepFailure.trashItemGone
        }
    }

    private func requireAbsent(_ parent: Int32, _ name: String) throws {
        var info = stat()
        let result = name.withCString { fstatat(parent, $0, &info, AT_SYMLINK_NOFOLLOW) }
        if result == 0 { throw SweepFailure.destinationOccupied }
        guard errno == ENOENT else { throw sweepErrno(errno) }
    }

    /// A hard link at the destination does not prove a move if the source still names the object.
    private func noLongerNames(_ parent: Int32, _ name: String, identity: SweepIdentity) -> Bool {
        var remaining = stat()
        let status = name.withCString { fstatat(parent, $0, &remaining, AT_SYMLINK_NOFOLLOW) }
        return status == 0 ? !SweepIdentity(remaining).sameObject(as: identity) : errno == ENOENT
    }

    @inline(never)
    private func readVolume(_ descriptor: Int32) throws -> Volume {
        var info = statfs()
        guard fstatfs(descriptor, &info) == 0 else { throw sweepErrno(errno) }
        return Volume(fsid: info.f_fsid, readOnly: info.f_flags & UInt32(MNT_RDONLY) != 0)
    }

    private func supportsExclusiveRename(_ descriptor: Int32) -> Bool? {
        if let exclusiveRenameOverride { return exclusiveRenameOverride }
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.volattr = ATTR_VOL_INFO | UInt32(ATTR_VOL_CAPABILITIES)
        var result = VolumeCapabilities()
        guard fgetattrlist(descriptor, &attributes, &result, MemoryLayout<VolumeCapabilities>.size, 0) == 0,
              result.length == MemoryLayout<VolumeCapabilities>.size
        else { return nil }
        let bit = UInt32(VOL_CAP_INT_RENAME_EXCL)
        guard result.value.valid.1 & bit != 0 else { return nil }
        return result.value.capabilities.1 & bit != 0
    }

    private func ensureWritableDirectory(_ descriptor: Int32) throws {
        if try readVolume(descriptor).readOnly { throw SweepFailure.fileSystem(code: EROFS) }
    }

    private func ensureSameVolume(_ parent: Int32, _ directory: Int32) throws {
        let parentVolume = try readVolume(parent)
        let directoryVolume = try readVolume(directory)
        guard Self.sameFileSystem(parentVolume.fsid, directoryVolume.fsid) else {
            throw SweepFailure.protectedLocation
        }
    }

    private func ensureSameFilesystem(
        _ descriptor: Int32, identity: SweepIdentity, rootVolume: Volume, rootDevice: Int64
    ) throws {
        let volume = try readVolume(descriptor)
        guard Self.sameFileSystem(volume.fsid, rootVolume.fsid),
              identity.device == rootDevice
        else { throw SweepFailure.protectedLocation }
        if volume.readOnly { throw SweepFailure.fileSystem(code: EROFS) }
    }

    private static func sameFileSystem(_ left: fsid_t, _ right: fsid_t) -> Bool {
        var left = left
        var right = right
        return withUnsafeBytes(of: &left) { lhs in
            withUnsafeBytes(of: &right) { rhs in lhs.elementsEqual(rhs) }
        }
    }

    private func removeEmptyQuarantine(parentFD: Int32, name: String) throws {
        if unlinkat(parentFD, name, AT_REMOVEDIR) != 0 { throw sweepErrno(errno) }
    }

    private static func recoveryLocation(for failure: SweepFailure) -> URL? {
        switch failure {
        case .partialRemoval(let location): return location
        case .recoveryRequired(let location): return location
        default: return nil
        }
    }
    private static func failure(for error: Error) -> SweepFailure {
        if let failure = error as? SweepFailure { return failure }
        if error is CancellationError { return .fileSystem(code: ECANCELED) }
        let cocoa = error as NSError
        if let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain {
            let code = Int32(underlying.code)
            if code == ENOTSUP || code == EOPNOTSUPP { return .trashUnavailable }
            return sweepErrno(code)
        }
        if cocoa.domain == NSPOSIXErrorDomain {
            let code = Int32(cocoa.code)
            if code == ENOTSUP || code == EOPNOTSUPP { return .trashUnavailable }
            return sweepErrno(code)
        }
        if cocoa.code == CocoaError.Code.featureUnsupported.rawValue { return .trashUnavailable }
        return .fileSystem(code: Int32(clamping: cocoa.code))
    }

    private static func failure(forErrno code: Int32) -> SweepFailure {
        if code == ELOOP || code == ENOTDIR { return .changedSinceScan }
        return sweepErrno(code)
    }
}
