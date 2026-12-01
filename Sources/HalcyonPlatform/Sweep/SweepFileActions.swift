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

    init(originalURL: URL, trashURL: URL, identity: SweepIdentity, digest: SHA256Digest?, canUndoInApp: Bool = true) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.identity = identity
        self.digest = digest
        self.canUndoInApp = canUndoInApp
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

/// Executes one already-authorized scan candidate. Core owns selection, confirmation, batches,
/// progress, cancellation state, and persistence of returned trash records.
package struct SweepFileActions: Sendable {
    private struct Volume {
        let fsid: fsid_t
        let readOnly: Bool
        let isExFAT: Bool
    }

    private struct VolumeCapabilities {
        var length: UInt32 = 0
        var value = vol_capabilities_attr_t()
    }

    private struct OpenedCandidate: Sendable {
        let parent: Int32
        let name: String
        let identity: SweepIdentity
        let parentVolume: Volume
        let directory: Int32?
    }

    private struct DirectoryFrame {
        let descriptor: Int32
        let name: String
        let identity: SweepIdentity
        let policyURL: URL
        let ownsDescriptor: Bool
    }

    private struct ParallelRemovalState: Sendable {
        var count = 0
        var failure: (any Error)?
    }

    private let applications: SweepRunningApplications
    private var running: Set<SweepFileKey> { applications.bundleKeys }
    private let refreshApplications: (@Sendable (Bool) -> SweepRunningApplications)?
    private let supportsTrash: @Sendable (URL) throws -> Bool?
    private let trashItem: @Sendable (URL) throws -> URL
    private let forcedMountPoint: @Sendable (URL) -> Bool
    private let exclusiveRenameOverride: Bool?

    /// Internal injection is used only by tests with fixtures under the worktree's `.build`.
    init(
        runningBundlePaths: [String],
        supportsTrash: @escaping @Sendable (URL) throws -> Bool?,
        trashItem: @escaping @Sendable (URL) throws -> URL,
        forcedMountPoint: @escaping @Sendable (URL) -> Bool = { _ in false },
        exclusiveRenameOverride: Bool? = nil,
        refreshApplications: (@Sendable (Bool) -> SweepRunningApplications)? = nil
    ) {
        applications = SweepRunningApplications(paths: runningBundlePaths)
        self.refreshApplications = refreshApplications
        self.supportsTrash = supportsTrash
        self.trashItem = trashItem
        self.forcedMountPoint = forcedMountPoint
        self.exclusiveRenameOverride = exclusiveRenameOverride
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
        let opened = try openCandidate(candidate)
        defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
        try checkCancellation()
        try validateCandidateTree(candidate, opened: opened, checkCancellation: checkCancellation)
        try checkCancellation()

        if try supportsTrash(candidate.url) == false { throw SweepFailure.trashUnavailable }

        try requireInactive(at: candidate.url.path, identity: opened.identity, directory: opened.directory)
        // The platform trash operation takes a path, not the descriptor checked above.
        // Reopen the current name immediately before calling it; the remaining race
        // between this check and the system move is not atomic.
        let verified = try openCandidate(candidate)
        defer { close(verified.parent); if let directory = verified.directory { close(directory) } }
        let canUndoInApp = supportsExclusiveRename(verified.parent) == true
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
        guard trashedURL.isFileURL, trashedURL != candidate.url, lstat(trashedURL.path, &moved) == 0,
              SweepIdentity(moved).sameObject(as: opened.identity) else {
            throw SweepFailure.recoveryRequired(location: trashedURL)
        }
        // Register the undo record immediately; a late cancellation must not lose a successful move.
        return SweepTrashRecord(
            originalURL: candidate.url, trashURL: trashedURL,
            identity: opened.identity, digest: candidate.digest, canUndoInApp: canUndoInApp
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
        try ensureSafeAncestorFlags(for: record.originalURL.deletingLastPathComponent())

        let source = try openParent(record.trashURL)
        defer { close(source.descriptor) }
        let destination = try openParent(record.originalURL)
        defer { close(destination.descriptor) }
        try ensureWritableDirectory(destination.descriptor)
        try ensureSameVolume(source.descriptor, destination.descriptor)

        let current = try readIdentity(source.descriptor, record.trashURL.lastPathComponent)
        guard current.sameContents(as: record.identity) else { throw SweepFailure.undoUnavailable }
        try checkCancellation()
        try validateTrashTree(record, checkCancellation: checkCancellation)
        try ensureSafeAncestorFlags(for: record.originalURL.deletingLastPathComponent())
        try requireAbsent(destination.descriptor, record.originalURL.lastPathComponent)
        try checkCancellation()

        let result = record.trashURL.lastPathComponent.withCString { sourceName in
            record.originalURL.lastPathComponent.withCString { destinationName in
                renameatx_np(source.descriptor, sourceName, destination.descriptor, destinationName, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else {
            if errno == EEXIST { throw SweepFailure.destinationOccupied }
            if errno == EXDEV || errno == ENOTSUP { throw SweepFailure.undoUnavailable }
            throw sweepErrno(errno)
        }

        let restored = try readIdentity(destination.descriptor, record.originalURL.lastPathComponent)
        guard restored.sameContents(as: record.identity) else {
            let movedBack = record.originalURL.lastPathComponent.withCString { destinationName in
                record.trashURL.lastPathComponent.withCString { sourceName in
                    renameatx_np(destination.descriptor, destinationName, source.descriptor, sourceName, UInt32(RENAME_EXCL))
                }
            }
            if movedBack != 0 { throw SweepFailure.recoveryRequired(location: record.originalURL) }
            throw SweepFailure.undoUnavailable
        }
    }

    package func deleteImmediately(
        _ candidate: SweepCandidate,
        checkCancellation: @Sendable () throws -> Void
    ) throws -> SweepDirectDeletionResult {
        try deleteImmediately(candidate, checkCancellation: checkCancellation, beforeRemoval: {})
    }

    // The release benchmark uses this boundary to time preflight independently.
    func deleteImmediately(
        _ candidate: SweepCandidate, checkCancellation: @Sendable () throws -> Void,
        beforeRemoval: () -> Void
    ) throws -> SweepDirectDeletionResult {
        try checkCancellation()
        let policy = SweepPathPolicy.evaluate(path: candidate.url.path, isDirectory: candidate.identity.isDirectory, running: applications)
        guard !candidate.isTrashOnly, !policy.blocked, !policy.trashOnly else { throw SweepFailure.protectedLocation }
        let opened = try openCandidate(candidate)
        defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
        let fileFD: Int32?
        if opened.directory == nil {
            // Darwin O_SYMLINK opens the link itself; adding O_NOFOLLOW
            // instead rejects links. Neither route follows the leaf.
            let flags = O_EVTONLY | O_CLOEXEC | (opened.identity.isLink ? O_SYMLINK : O_NOFOLLOW)
            let descriptor = openat(opened.parent, opened.name, flags)
            guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
            fileFD = descriptor
        } else {
            fileFD = nil
        }
        defer { if let fileFD { close(fileFD) } }
        guard let rootFD = opened.directory ?? fileFD,
              try SweepIdentity.read(rootFD) == opened.identity
        else { throw SweepFailure.changedSinceScan }
        try requireInactive(at: candidate.url.path, identity: opened.identity, directory: opened.directory)
        try checkCancellation()
        if supportsExclusiveRename(opened.parent) == false {
            return try deleteInPlace(candidate, opened: opened, rootFD: rootFD, checkCancellation: checkCancellation,
                                     beforeRemoval: beforeRemoval)
        }

        let quarantineName = "拂尘未完成的删除-\(UUID().uuidString.lowercased())"
        let quarantineURL = candidate.url.deletingLastPathComponent()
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
                return try deleteInPlace(candidate, opened: opened, rootFD: rootFD, checkCancellation: checkCancellation,
                                         beforeRemoval: beforeRemoval)
            }
            throw Self.failure(forErrno: code)
        }

        var deletedCount = 0
        do {
            let movedIdentity = try readIdentity(quarantineFD, movedName)
            guard movedIdentity.sameContents(as: opened.identity) else { throw SweepFailure.changedSinceScan }
            try ensureSameVolume(opened.parent, quarantineFD)
            try ensureWritableDirectory(quarantineFD)
            try checkCancellation()

            try removeVerifiedRoot(
                opened, parentFD: quarantineFD, name: movedName, originalURL: candidate.url, isolated: true,
                checkCancellation: checkCancellation, beforeRemoval: beforeRemoval, deletedCount: &deletedCount
            )
            try removeEmptyQuarantine(parentFD: opened.parent, name: quarantineName)
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: nil)
        } catch {
            let failure = Self.failure(for: error)
            let recovery = restoreQuarantined(
                parentFD: opened.parent, quarantineFD: quarantineFD, originalName: candidate.url.lastPathComponent,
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
        _ candidate: SweepCandidate, opened: OpenedCandidate, rootFD: Int32,
        checkCancellation: @Sendable () throws -> Void, beforeRemoval: () -> Void
    ) throws -> SweepDirectDeletionResult {
        try checkCancellation()
        let verified = try openCandidate(candidate)
        defer { close(verified.parent); if let directory = verified.directory { close(directory) } }
        guard try SweepIdentity.read(rootFD) == verified.identity else { throw SweepFailure.changedSinceScan }
        var deletedCount = 0
        do {
            try removeVerifiedRoot(
                opened, parentFD: verified.parent, name: opened.name, originalURL: candidate.url, isolated: false,
                checkCancellation: checkCancellation, beforeRemoval: beforeRemoval, deletedCount: &deletedCount
            )
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: nil)
        } catch where deletedCount > 0 {
            var recovery: URL?
            if let parent = try? openParent(candidate.url) {
                defer { close(parent.descriptor) }
                if let current = try? readIdentity(parent.descriptor, opened.name), current.sameObject(as: opened.identity) {
                    recovery = candidate.url
                }
            }
            return SweepDirectDeletionResult(deletedCount: deletedCount, failure: .partialRemoval(recoveryLocation: recovery))
        }
    }

    private func openCandidate(_ candidate: SweepCandidate) throws -> OpenedCandidate {
        let url = candidate.url
        let path = url.path
        let name = url.lastPathComponent
        guard url.isFileURL, path.hasPrefix("/"), !path.hasSuffix("/"), !name.isEmpty, name != ".", name != "..",
              path == url.standardizedFileURL.path
        else { throw SweepFailure.notScanned }
        guard !SweepPathPolicy.evaluate(path: path, isDirectory: candidate.identity.isDirectory, running: applications).blocked,
              !SweepClassification.isProtectedName(name), !SweepScanner.insidePackage(path)
        else { throw SweepFailure.protectedLocation }
        let parentURL = url.deletingLastPathComponent()
        try ensureSafeAncestorFlags(for: parentURL)
        let parent = parentURL.path.withCString { open($0, sweepAbsoluteDirectoryFlags) }
        guard parent >= 0 else { throw Self.failure(forErrno: errno) }
        var parentInfo = stat()
        guard fstat(parent, &parentInfo) == 0 else {
            let code = errno
            close(parent)
            throw sweepErrno(code)
        }
        let parentVolume: Volume
        do { parentVolume = try readVolume(parent) }
        catch {
            close(parent)
            throw error
        }
        if parentVolume.readOnly {
            close(parent)
            throw SweepFailure.protectedLocation
        }
        let identity: SweepIdentity
        do { identity = try readIdentity(parent, name) }
        catch {
            close(parent)
            throw error
        }
        guard identity == candidate.identity else {
            close(parent)
            throw SweepFailure.changedSinceScan
        }
        guard identity.device == Int64(parentInfo.st_dev), !identity.isRestricted,
              identity.isDirectory || identity.isRegular || identity.isLink,
              !running.contains(identity.key)
        else {
            close(parent)
            throw SweepFailure.protectedLocation
        }

        var directory: Int32?
        if identity.isDirectory {
            let descriptor = name.withCString { openat(parent, $0, sweepAbsoluteDirectoryFlags) }
            guard descriptor >= 0 else {
                let code = errno
                close(parent)
                throw Self.failure(forErrno: code)
            }
            do {
                let opened = try SweepIdentity.read(descriptor)
                guard opened == identity else { throw SweepFailure.changedSinceScan }
                try ensureSameFilesystem(descriptor, identity: opened, rootVolume: parentVolume, rootDevice: identity.device)
                let targetURL = url
                guard !forcedMountPoint(targetURL) else { throw SweepFailure.protectedLocation }
                directory = descriptor
            } catch {
                close(descriptor)
                close(parent)
                throw error
            }
        } else if forcedMountPoint(url) {
            close(parent)
            throw SweepFailure.protectedLocation
        }
        return OpenedCandidate(parent: parent, name: name, identity: identity, parentVolume: parentVolume, directory: directory)
    }

    private func validateCandidateTree(
        _ candidate: SweepCandidate, opened: OpenedCandidate,
        checkCancellation: @Sendable () throws -> Void
    ) throws {
        guard let directory = opened.directory else { return }
        let (manifest, entry) = try checkedManifest(
            directory: directory, identity: opened.identity, originalURL: candidate.url,
            checkCancellation: checkCancellation
        )
        guard entry.complete else { throw SweepFailure.changedSinceScan }
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        guard entry.digest == candidate.digest else { throw SweepFailure.changedSinceScan }
        try validateManifestVolumes(
            manifest, rootFD: directory, rootIdentity: opened.identity,
            rootURL: candidate.url, rootVolume: opened.parentVolume,
            checkCancellation: checkCancellation
        )
    }

    private func validateTrashTree(
        _ record: SweepTrashRecord, checkCancellation: @escaping @Sendable () throws -> Void
    ) throws {
        let source = try openParent(record.trashURL)
        defer { close(source.descriptor) }
        let current = try readIdentity(source.descriptor, record.trashURL.lastPathComponent)
        guard current.sameContents(as: record.identity) else { throw SweepFailure.undoUnavailable }
        guard record.identity.isDirectory else { return }
        guard let expectedDigest = record.digest else { throw SweepFailure.undoUnavailable }

        let descriptor = record.trashURL.lastPathComponent.withCString {
            openat(source.descriptor, $0, sweepAbsoluteDirectoryFlags)
        }
        guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
        defer { close(descriptor) }
        let identity = try SweepIdentity.read(descriptor)
        guard identity.sameContents(as: record.identity) else { throw SweepFailure.undoUnavailable }
        try ensureWritableDirectory(descriptor)
        try ensureSameVolume(source.descriptor, descriptor)
        let (manifest, entry) = try checkedManifest(
            directory: descriptor, identity: identity, originalURL: record.originalURL,
            checkCancellation: checkCancellation
        )
        guard entry.complete, entry.digest == expectedDigest else { throw SweepFailure.undoUnavailable }
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        try validateManifestVolumes(manifest, rootFD: descriptor, rootIdentity: identity,
                                    rootURL: record.originalURL, rootVolume: source.volume,
                                    checkCancellation: checkCancellation)
    }

    private func checkedManifest(
        directory: Int32, identity: SweepIdentity, originalURL: URL,
        checkCancellation: @Sendable () throws -> Void
    ) throws -> (SweepManifest, Entry) {
        try withoutActuallyEscaping(checkCancellation) { checkCancellation in
            let manifest = try SweepManifest()
            let scanner = SweepScanner(applications: applications)
            let walker = SweepWalker(
                scanner: scanner, device: identity.device, manifest: manifest,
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
                guard let frame = stack.popLast(), frame.name == record.name,
                      frame.identity.sameObject(as: record.identity)
                else { throw SweepFailure.changedSinceScan }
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

    private func removeVerifiedRoot(
        _ opened: OpenedCandidate, parentFD: Int32, name: String, originalURL: URL, isolated: Bool,
        checkCancellation: @Sendable () throws -> Void, beforeRemoval: () -> Void, deletedCount: inout Int
    ) throws {
        if let directory = opened.directory {
            // Reject already-protected trees before the first unlink.
            try visitDeletionTree(
                directory, path: originalURL.path, depth: 0, root: opened, deleting: false, isolated: false,
                checkCancellation: checkCancellation, deletedCount: &deletedCount
            )
        }
        try ensureSafeAncestorFlags(for: originalURL.deletingLastPathComponent())
        try checkCancellation()
        let current = try readIdentity(parentFD, name)
        guard current.sameContents(as: opened.identity) else { throw SweepFailure.changedSinceScan }
        beforeRemoval()
        try requireInactive(at: originalURL.path, identity: opened.identity, directory: opened.directory)
        let nextRefresh = OSAllocatedUnfairLock(initialState: ContinuousClock.now + .milliseconds(250))
        @Sendable func checkDuringRemoval() throws {
            try checkCancellation()
            guard refreshApplications != nil else { return }
            let due = nextRefresh.withLock { deadline in
                let now = ContinuousClock.now
                guard now >= deadline else { return false }
                deadline = now + .milliseconds(250)
                return true
            }
            if due { try requireInactive(at: originalURL.path, identity: opened.identity, directory: opened.directory) }
        }
        try checkCancellation()
        if let directory = opened.directory {
            let path = originalURL.path
            if isolated || opened.parentVolume.isExFAT {
                try removeParallelSubtrees(directory, path: path, root: opened, isolated: isolated,
                                           checkCancellation: checkDuringRemoval, deletedCount: &deletedCount)
            }
            // A final walk handles root files and any unassigned top-level directories.
            try visitDeletionTree(directory, path: path, depth: 0, root: opened, deleting: true, isolated: isolated,
                                  checkCancellation: checkDuringRemoval, deletedCount: &deletedCount)
            try checkCancellation()
            let current = try readIdentity(parentFD, name)
            guard current.sameObject(as: opened.identity), !current.isRestricted else {
                throw SweepFailure.changedSinceScan
            }
        }
        try name.withCString { try unlinkEntry(parentFD, $0, directory: opened.identity.isDirectory) }
        deletedCount += 1
    }

    private func visitDeletionTree(
        _ descriptor: Int32, path: String, depth: Int, root: OpenedCandidate, deleting: Bool, isolated: Bool,
        checkCancellation: @Sendable () throws -> Void, deletedCount: inout Int
    ) throws {
        try checkCancellation()
        guard depth < SweepWalker.maxDepth else { throw SweepFailure.fileSystem(code: ELOOP) }
        guard try !SweepIdentity.read(descriptor).isRestricted else { throw SweepFailure.protectedLocation }
        let listing = openat(descriptor, ".", sweepDirectoryFlags)
        guard listing >= 0 else { throw Self.failure(forErrno: errno) }
        guard let stream = fdopendir(listing) else {
            let code = errno
            close(listing)
            throw sweepErrno(code)
        }
        defer { closedir(stream) }

        while true {
            try checkCancellation()
            errno = 0
            guard let raw = readdir(stream) else {
                if errno != 0 { throw sweepErrno(errno) }
                return
            }
            let type = Int32(raw.pointee.d_type)
            let capacity = Int(raw.pointee.d_namlen) + 1
            try withUnsafePointer(to: &raw.pointee.d_name) { tuple in
                try tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { filename in
                    try visitDeletionEntry(
                        descriptor, filename, type: type, path: path, depth: depth, root: root,
                        deleting: deleting, isolated: isolated, checkCancellation: checkCancellation,
                        deletedCount: &deletedCount
                    )
                }
            }
        }
    }

    private func visitDeletionEntry(
        _ descriptor: Int32, _ filename: UnsafePointer<CChar>, type: Int32,
        path: String, depth: Int, root: OpenedCandidate, deleting: Bool, isolated: Bool,
        checkCancellation: @Sendable () throws -> Void, deletedCount: inout Int
    ) throws {
        if filename[0] == 46 {
            if filename[1] == 0 || (filename[1] == 46 && filename[2] == 0) { return }
            guard !SweepClassification.isProtectedName(String(cString: filename)) else {
                throw SweepFailure.protectedLocation
            }
        }
        if isolated && (type == DT_REG || type == DT_LNK) {
            // These leaves were preflighted. unlinkat does not follow a replacement
            // symlink, and cannot remove a directory without AT_REMOVEDIR.
            try unlinkEntry(descriptor, filename, directory: false)
            deletedCount += 1
            return
        }
        let identity = try SweepIdentity.read(descriptor, filename)
        guard identity.device == root.identity.device, !identity.isRestricted, !running.contains(identity.key)
        else { throw SweepFailure.protectedLocation }
        if identity.isDirectory {
            let childPath = path + "/" + String(cString: filename)
            let policy = SweepPathPolicy.evaluate(path: childPath, isDirectory: true, running: applications)
            guard !policy.blocked, !policy.trashOnly,
                  !forcedMountPoint(URL(fileURLWithPath: childPath, isDirectory: true))
            else { throw SweepFailure.protectedLocation }
            let child = openat(descriptor, filename, sweepDirectoryFlags)
            guard child >= 0 else { throw Self.failure(forErrno: errno) }
            defer { close(child) }
            let current = try SweepIdentity.read(child)
            guard current.sameObject(as: identity), !current.isRestricted else { throw SweepFailure.changedSinceScan }
            try ensureSameFilesystem(child, identity: current, rootVolume: root.parentVolume, rootDevice: root.identity.device)
            try visitDeletionTree(
                child, path: childPath, depth: depth + 1, root: root, deleting: deleting, isolated: isolated,
                checkCancellation: checkCancellation, deletedCount: &deletedCount
            )
            if deleting {
                try checkCancellation()
                guard try SweepIdentity.read(descriptor, filename).sameObject(as: current) else {
                    throw SweepFailure.changedSinceScan
                }
            }
        }
        if deleting {
            try unlinkEntry(descriptor, filename, directory: identity.isDirectory)
            deletedCount += 1
        }
    }

    private func removeParallelSubtrees(
        _ descriptor: Int32, path: String, root: OpenedCandidate, isolated: Bool,
        checkCancellation: @Sendable () throws -> Void, deletedCount: inout Int
    ) throws {
        let listing = openat(descriptor, ".", sweepDirectoryFlags)
        guard listing >= 0 else { throw Self.failure(forErrno: errno) }
        guard let stream = fdopendir(listing) else {
            let code = errno
            close(listing)
            throw sweepErrno(code)
        }
        defer { closedir(stream) }
        var branchNames: [String] = []
        while true {
            try checkCancellation()
            errno = 0
            guard let raw = readdir(stream) else {
                if errno != 0 { throw sweepErrno(errno) }
                break
            }
            guard Int32(raw.pointee.d_type) == DT_DIR else { continue }
            let capacity = Int(raw.pointee.d_namlen) + 1
            let name = withUnsafePointer(to: &raw.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingCString: $0) }
            }
            guard let name else { return } // Keep raw directory names on the streaming path.
            if name == "." || name == ".." { continue }
            // Very wide roots stay streaming instead of allocating one task per child.
            guard branchNames.count < 64 else { return }
            branchNames.append(name)
        }
        let workers = 4
        guard branchNames.count >= workers else { return }
        try checkCancellation()
        let branches = branchNames
        let state = OSAllocatedUnfairLock(initialState: ParallelRemovalState())
        let group = DispatchGroup()
        let queue = DispatchQueue.global(qos: .userInitiated)
        for worker in 0..<workers {
            queue.async(group: group) {
                var count = 0
                do {
                    let checkStop: @Sendable () throws -> Void = {
                        if state.withLock({ $0.failure != nil }) { throw CancellationError() }
                    }
                    for index in stride(from: worker, to: branches.count, by: workers) {
                        try checkStop()
                        try branches[index].withCString { name in
                            try visitDeletionEntry(
                                descriptor, name, type: DT_DIR, path: path, depth: 0, root: root,
                                deleting: true, isolated: isolated, checkCancellation: checkStop, deletedCount: &count
                            )
                        }
                    }
                } catch {
                    state.withLock { if $0.failure == nil { $0.failure = error } }
                }
                state.withLock { [count] in $0.count += count }
            }
        }
        // Task cancellation belongs to the caller, not to dispatch workers.
        // Keep the descriptors alive until every worker stops, even on failure.
        while group.wait(timeout: .now() + .milliseconds(10)) == .timedOut {
            do { try checkCancellation() }
            catch { state.withLock { if $0.failure == nil { $0.failure = error } } }
        }
        let result = state.withLock { $0 }
        deletedCount += result.count
        if let failure = result.failure { throw failure }
        try checkCancellation()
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


    private func ensureSafeAncestorFlags(for url: URL) throws {
        let path = url.standardizedFileURL.path
        guard url.isFileURL, path.hasPrefix("/") else { throw SweepFailure.invalidScope }
        let isDataVolumePath = path == SweepClassification.dataPath
            || path.hasPrefix(SweepClassification.dataPath + "/")
        let root = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw sweepErrno(errno) }
        var current = root
        var prefix = ""
        defer { close(current) }
        for component in path.split(separator: "/") {
            prefix.append("/")
            prefix.append(contentsOf: component)
            let name = String(component)
            let child = name.withCString { openat(current, $0, sweepDirectoryFlags) }
            guard child >= 0 else { throw Self.failure(forErrno: errno) }
            do {
                if !(isDataVolumePath && (prefix == "/System" || prefix == "/System/Volumes")) {
                    let identity = try SweepIdentity.read(child)
                    guard !Self.protectsDescendants(identity) else { throw SweepFailure.protectedLocation }
                }
            } catch {
                close(child)
                throw error
            }
            close(current)
            current = child
        }
    }
    private func readIdentity(_ parent: Int32, _ name: String) throws -> SweepIdentity {
        try name.withCString { try SweepIdentity.read(parent, $0) }
    }
    private func openParent(_ url: URL) throws -> (descriptor: Int32, volume: Volume) {
        guard url.isFileURL, url.path.hasPrefix("/"), url.path == url.standardizedFileURL.path,
              !url.lastPathComponent.isEmpty
        else { throw SweepFailure.invalidScope }
        try ensureSafeAncestorFlags(for: url.deletingLastPathComponent())
        let descriptor = url.deletingLastPathComponent().path.withCString {
            open($0, sweepAbsoluteDirectoryFlags)
        }
        guard descriptor >= 0 else { throw Self.failure(forErrno: errno) }
        let volume: Volume
        do { volume = try readVolume(descriptor) }
        catch {
            close(descriptor)
            throw error
        }
        return (descriptor, volume)
    }

    private func requireAbsent(_ parent: Int32, _ name: String) throws {
        var info = stat()
        let result = name.withCString { fstatat(parent, $0, &info, AT_SYMLINK_NOFOLLOW) }
        if result == 0 { throw SweepFailure.destinationOccupied }
        guard errno == ENOENT else { throw sweepErrno(errno) }
    }

    @inline(never)
    private func readVolume(_ descriptor: Int32) throws -> Volume {
        var info = statfs()
        guard fstatfs(descriptor, &info) == 0 else { throw sweepErrno(errno) }
        let isExFAT = withUnsafeBytes(of: &info.f_fstypename) { name in
            strncmp(name.baseAddress!.assumingMemoryBound(to: CChar.self), "exfat", 6) == 0
        }
        return Volume(fsid: info.f_fsid, readOnly: info.f_flags & UInt32(MNT_RDONLY) != 0, isExFAT: isExFAT)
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
        if try readVolume(descriptor).readOnly { throw SweepFailure.protectedLocation }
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
        if volume.readOnly { throw SweepFailure.protectedLocation }
    }

    private static func protectsDescendants(_ identity: SweepIdentity) -> Bool {
        identity.protectsDescendants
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
