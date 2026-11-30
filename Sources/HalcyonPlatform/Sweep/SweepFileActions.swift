import CryptoKit
import Darwin
import Foundation

package struct SweepTrashRecord: Sendable {
    package let originalURL: URL
    package let trashURL: URL
    let identity: SweepIdentity
    let digest: SHA256Digest?

    init(originalURL: URL, trashURL: URL, identity: SweepIdentity, digest: SHA256Digest?) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.identity = identity
        self.digest = digest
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
    }

    private struct OpenedCandidate {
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
        let recoveryURL: URL
        let ownsDescriptor: Bool
    }

    private let running: Set<SweepFileKey>
    private let runningBundlePaths: [String]
    private let supportsTrash: @Sendable (URL) throws -> Bool?
    private let trashItem: @Sendable (URL) throws -> URL
    private let forcedMountPoint: @Sendable (URL) -> Bool

    /// Internal injection is used only by tests with fixtures under the worktree's `.build`.
    init(
        runningBundlePaths: [String],
        supportsTrash: @escaping @Sendable (URL) throws -> Bool?,
        trashItem: @escaping @Sendable (URL) throws -> URL,
        forcedMountPoint: @escaping @Sendable (URL) -> Bool = { _ in false }
    ) {
        var keys: Set<SweepFileKey> = []
        for path in runningBundlePaths {
            var info = stat()
            if stat(path, &info) == 0 { keys.insert(SweepIdentity(info).key) }
        }
        running = keys
        self.runningBundlePaths = runningBundlePaths
        self.supportsTrash = supportsTrash
        self.trashItem = trashItem
        self.forcedMountPoint = forcedMountPoint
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
        try validateCandidateTree(candidate, opened: opened)
        try checkCancellation()
        try ensureSafeAncestorFlags(for: candidate.url.deletingLastPathComponent())
        try checkCancellation()

        if try supportsTrash(candidate.url) == false { throw SweepFailure.trashUnavailable }

        let trashedURL: URL
        do {
            trashedURL = try trashItem(candidate.url)
        } catch {
            throw Self.failure(for: error)
        }

        // Register the undo record immediately; a late cancellation must not lose a successful move.
        return SweepTrashRecord(
            originalURL: candidate.url, trashURL: trashedURL,
            identity: opened.identity, digest: candidate.digest
        )
    }

    package func undo(
        _ record: SweepTrashRecord,
        checkCancellation: @escaping @Sendable () throws -> Void
    ) throws {
        try checkCancellation()
        let destinationPath = record.originalURL.path
        guard record.originalURL.isFileURL, destinationPath.hasPrefix("/"),
              !SweepClassification.protectedPath(SweepClassification.components(destinationPath)),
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
            if errno == EXDEV { throw SweepFailure.undoUnavailable }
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
        try checkCancellation()
        let opened = try openCandidate(candidate)
        defer { close(opened.parent); if let directory = opened.directory { close(directory) } }
        try checkCancellation()

        let quarantineName = ".sweep-cleanup-\(UUID().uuidString.lowercased())"
        let quarantineURL = recordURL(parent: candidate.url.deletingLastPathComponent(), name: quarantineName, directory: true)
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

        let movedName = "payload"
        let movedURL = quarantineURL.appendingPathComponent(movedName, isDirectory: opened.identity.isDirectory)
        let renameResult = candidate.url.lastPathComponent.withCString { sourceName in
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
            throw Self.failure(forErrno: code)
        }

        var deletedCount = 0
        do {
            let movedIdentity = try readIdentity(quarantineFD, movedName)
            guard movedIdentity.sameContents(as: opened.identity) else { throw SweepFailure.changedSinceScan }
            try ensureSameVolume(opened.parent, quarantineFD)
            try ensureWritableDirectory(quarantineFD)
            try checkCancellation()

            if movedIdentity.isDirectory {
                let movedFD = movedName.withCString { openat(quarantineFD, $0, sweepAbsoluteDirectoryFlags) }
                guard movedFD >= 0 else { throw sweepErrno(errno) }
                defer { close(movedFD) }
                let openedIdentity = try SweepIdentity.read(movedFD)
                guard openedIdentity.sameContents(as: opened.identity) else { throw SweepFailure.changedSinceScan }

                let freshManifest = try SweepManifest()
                let scanner = SweepScanner(runningBundlePaths: runningBundlePaths)
                let walker = SweepWalker(scanner: scanner, device: openedIdentity.device, manifest: freshManifest)
                let entry = try walker.directory(
                    movedFD, identity: openedIdentity, path: candidate.url.path, depth: 0,
                    visible: false, name: candidate.url.lastPathComponent
                )
                guard entry.complete else { throw SweepFailure.changedSinceScan }
                guard !entry.protected else { throw SweepFailure.protectedLocation }
                guard entry.digest == candidate.digest else { throw SweepFailure.changedSinceScan }
                try validateManifestVolumes(
                    freshManifest, rootFD: movedFD, rootIdentity: openedIdentity,
                    rootURL: candidate.url, rootVolume: opened.parentVolume
                )
                try ensureSafeAncestorFlags(for: candidate.url.deletingLastPathComponent())
                try checkCancellation()
                try deleteManifestContents(
                    freshManifest, rootFD: movedFD, rootName: candidate.url.lastPathComponent,
                    rootIdentity: openedIdentity, rootURL: candidate.url, rootRecoveryURL: movedURL,
                    rootVolume: opened.parentVolume, checkCancellation: checkCancellation,
                    deletedCount: &deletedCount
                )
                try checkCancellation()
                try removeStaged(
                    parentFD: quarantineFD, name: movedName, stagedName: ".sweep-root-\(UUID().uuidString.lowercased())",
                    expected: openedIdentity, directory: true, path: movedURL
                )
                deletedCount += 1
            } else {
                try checkCancellation()
                try ensureSafeAncestorFlags(for: candidate.url.deletingLastPathComponent())
                try checkCancellation()
                try removeStaged(
                    parentFD: quarantineFD, name: movedName, stagedName: ".sweep-root-\(UUID().uuidString.lowercased())",
                    expected: opened.identity, directory: false, path: movedURL
                )
                deletedCount = 1
            }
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

    private func openCandidate(_ candidate: SweepCandidate) throws -> OpenedCandidate {
        let url = candidate.url
        let path = url.path
        let name = url.lastPathComponent
        guard url.isFileURL, path.hasPrefix("/"), !path.hasSuffix("/"), !name.isEmpty, name != ".", name != "..",
              path == url.standardizedFileURL.path
        else { throw SweepFailure.notScanned }
        guard !SweepClassification.protectedPath(SweepClassification.components(path)),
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
                try ensureSameVolume(parent, descriptor)
                try ensureWritableDirectory(descriptor)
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

    private func validateCandidateTree(_ candidate: SweepCandidate, opened: OpenedCandidate) throws {
        guard let directory = opened.directory else { return }
        let manifest = try SweepManifest()
        let scanner = SweepScanner(runningBundlePaths: runningBundlePaths)
        let walker = SweepWalker(scanner: scanner, device: opened.identity.device, manifest: manifest)
        let entry = try walker.directory(
            directory, identity: opened.identity, path: candidate.url.path, depth: 0,
            visible: false, name: candidate.url.lastPathComponent
        )
        guard entry.complete else { throw SweepFailure.changedSinceScan }
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        guard entry.digest == candidate.digest else { throw SweepFailure.changedSinceScan }
        try validateManifestVolumes(
            manifest, rootFD: directory, rootIdentity: opened.identity,
            rootURL: candidate.url, rootVolume: opened.parentVolume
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
        let manifest = try SweepManifest()
        let scanner = SweepScanner(runningBundlePaths: runningBundlePaths)
        let walker = SweepWalker(
            scanner: scanner, device: identity.device, manifest: manifest,
            checkCancellation: checkCancellation
        )
        let entry = try walker.directory(
            descriptor, identity: identity, path: record.originalURL.path, depth: 0,
            visible: false, name: record.originalURL.lastPathComponent
        )
        guard entry.complete, entry.digest == expectedDigest else { throw SweepFailure.undoUnavailable }
        guard !entry.protected else { throw SweepFailure.protectedLocation }
        try validateManifestVolumes(manifest, rootFD: descriptor, rootIdentity: identity,
                                    rootURL: record.originalURL, rootVolume: source.volume)
    }

    private func validateManifestVolumes(
        _ manifest: SweepManifest, rootFD: Int32, rootIdentity: SweepIdentity,
        rootURL: URL, rootVolume: Volume
    ) throws {
        try manifest.rewindForReading()
        var stack: [DirectoryFrame] = []
        defer { for frame in stack where frame.ownsDescriptor { close(frame.descriptor) } }
        while let record = try manifest.next() {
            switch record.event {
            case .enter:
                let descriptor: Int32
                let policyURL: URL
                let recoveryURL: URL
                let owns: Bool
                if stack.isEmpty {
                    guard record.name == rootURL.lastPathComponent,
                          record.identity.sameObject(as: rootIdentity)
                    else { throw SweepFailure.changedSinceScan }
                    descriptor = rootFD
                    policyURL = rootURL
                    recoveryURL = rootURL
                    owns = false
                } else {
                    let parent = stack[stack.count - 1]
                    policyURL = parent.policyURL.appendingPathComponent(record.name, isDirectory: true)
                    recoveryURL = parent.recoveryURL.appendingPathComponent(record.name, isDirectory: true)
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
                        try ensureSameFilesystem(child, rootVolume: rootVolume, rootDevice: rootIdentity.device)
                        try ensureWritableDirectory(child)
                        descriptor = child
                        owns = true
                    } catch {
                        close(child)
                        throw error
                    }
                }
                stack.append(DirectoryFrame(
                    descriptor: descriptor, name: record.name, identity: record.identity,
                    policyURL: policyURL, recoveryURL: recoveryURL, ownsDescriptor: owns
                ))
            case .file:
                guard let parent = stack.last else { throw SweepFailure.changedSinceScan }
                let fileURL = parent.policyURL.appendingPathComponent(record.name)
                guard !SweepClassification.isProtectedName(record.name),
                      !SweepClassification.protectedPath(SweepClassification.components(fileURL.path))
                else { throw SweepFailure.protectedLocation }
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
        try manifest.rewindForReading()
    }

    private func deleteManifestContents(
        _ manifest: SweepManifest, rootFD: Int32, rootName: String,
        rootIdentity: SweepIdentity, rootURL: URL, rootRecoveryURL: URL, rootVolume: Volume,
        checkCancellation: @Sendable () throws -> Void, deletedCount: inout Int
    ) throws {
        try manifest.rewindForReading()
        var stack: [DirectoryFrame] = []
        var removedLinks: [SweepFileKey: Int64] = [:]
        defer { for frame in stack where frame.ownsDescriptor { close(frame.descriptor) } }
        while let record = try manifest.next() {
            switch record.event {
            case .enter:
                try checkCancellation()
                let descriptor: Int32
                let policyURL: URL
                let recoveryURL: URL
                let owns: Bool
                if stack.isEmpty {
                    guard record.name == rootName, record.identity.sameObject(as: rootIdentity) else {
                        throw SweepFailure.changedSinceScan
                    }
                    descriptor = rootFD
                    policyURL = rootURL
                    recoveryURL = rootRecoveryURL
                    owns = false
                } else {
                    let parent = stack[stack.count - 1]
                    policyURL = parent.policyURL.appendingPathComponent(record.name, isDirectory: true)
                    recoveryURL = parent.recoveryURL.appendingPathComponent(record.name, isDirectory: true)
                    guard !SweepClassification.isProtectedName(record.name),
                          !SweepClassification.protectedPath(SweepClassification.components(policyURL.path)),
                          !forcedMountPoint(policyURL)
                    else { throw SweepFailure.protectedLocation }
                    let child = record.name.withCString { openat(parent.descriptor, $0, sweepAbsoluteDirectoryFlags) }
                    guard child >= 0 else { throw Self.failure(forErrno: errno) }
                    do {
                        let identity = try SweepIdentity.read(child)
                        guard identity.sameObject(as: record.identity), !identity.isRestricted,
                              !running.contains(identity.key)
                        else { throw identity.isRestricted || running.contains(identity.key)
                            ? SweepFailure.protectedLocation : SweepFailure.changedSinceScan }
                        try ensureSameFilesystem(child, rootVolume: rootVolume, rootDevice: rootIdentity.device)
                        try ensureWritableDirectory(child)
                        descriptor = child
                        owns = true
                    } catch {
                        close(child)
                        throw error
                    }
                }
                stack.append(DirectoryFrame(
                    descriptor: descriptor, name: record.name, identity: record.identity,
                    policyURL: policyURL, recoveryURL: recoveryURL, ownsDescriptor: owns
                ))
            case .file:
                try checkCancellation()
                guard let parent = stack.last else { throw SweepFailure.changedSinceScan }
                let fileURL = parent.policyURL.appendingPathComponent(record.name)
                guard !SweepClassification.isProtectedName(record.name),
                      !SweepClassification.protectedPath(SweepClassification.components(fileURL.path))
                else { throw SweepFailure.protectedLocation }
                let parentIdentity = try SweepIdentity.read(parent.descriptor)
                guard !Self.protectsDescendants(parentIdentity) else { throw SweepFailure.protectedLocation }
                let alreadyRemoved = record.identity.links > 1 ? removedLinks[record.identity.key, default: 0] : 0
                try removeFile(
                    parentFD: parent.descriptor, name: record.name, expected: record.identity,
                    alreadyRemovedLinks: alreadyRemoved, recoveryURL: parent.recoveryURL
                )
                if record.identity.links > 1 {
                    removedLinks[record.identity.key] = alreadyRemoved + 1
                }
                deletedCount += 1
            case .leave:
                try checkCancellation()
                guard let frame = stack.popLast(), frame.name == record.name,
                      frame.identity.sameObject(as: record.identity)
                else { throw SweepFailure.changedSinceScan }
                if frame.ownsDescriptor {
                    defer { close(frame.descriptor) }
                    guard let parent = stack.last else { throw SweepFailure.changedSinceScan }
                    try removeStaged(
                        parentFD: parent.descriptor, name: frame.name,
                        stagedName: ".sweep-dir-\(UUID().uuidString.lowercased())",
                        expected: frame.identity, directory: true, path: frame.recoveryURL
                    )
                    deletedCount += 1
                }
            }
        }
        guard stack.isEmpty else { throw SweepFailure.changedSinceScan }
    }

    private func removeFile(
        parentFD: Int32, name: String, expected: SweepIdentity,
        alreadyRemovedLinks: Int64, recoveryURL: URL
    ) throws {
        let before = try readIdentity(parentFD, name)
        guard sameFileForRemoval(before, expected, alreadyRemovedLinks: alreadyRemovedLinks) else {
            throw SweepFailure.changedSinceScan
        }
        let stagedName = ".sweep-file-\(UUID().uuidString.lowercased())"
        let moved = name.withCString { source in
            stagedName.withCString { destination in
                renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL))
            }
        }
        guard moved == 0 else { throw Self.failure(forErrno: errno) }
        let staged: SweepIdentity
        do {
            staged = try readIdentity(parentFD, stagedName)
        } catch {
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: recoveryURL) }
            throw error
        }
        guard sameFileForRemoval(staged, expected, alreadyRemovedLinks: alreadyRemovedLinks) else {
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: recoveryURL) }
            throw SweepFailure.changedSinceScan
        }
        guard unlinkat(parentFD, stagedName, 0) == 0 else {
            let code = errno
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: recoveryURL) }
            throw sweepErrno(code)
        }
    }

    private func removeStaged(
        parentFD: Int32, name: String, stagedName: String,
        expected: SweepIdentity, directory: Bool, path: URL
    ) throws {
        let moved = name.withCString { source in
            stagedName.withCString { destination in
                renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL))
            }
        }
        guard moved == 0 else { throw Self.failure(forErrno: errno) }
        let staged: SweepIdentity
        do {
            staged = try readIdentity(parentFD, stagedName)
        } catch {
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: path) }
            throw error
        }
        guard staged.sameObject(as: expected), staged.isDirectory == directory else {
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: path) }
            throw SweepFailure.changedSinceScan
        }
        let flags = directory ? AT_REMOVEDIR : 0
        guard unlinkat(parentFD, stagedName, flags) == 0 else {
            let code = errno
            let restored = stagedName.withCString { source in
                name.withCString { destination in renameatx_np(parentFD, source, parentFD, destination, UInt32(RENAME_EXCL)) }
            }
            if restored != 0 { throw SweepFailure.recoveryRequired(location: path) }
            if directory && (code == ENOTEMPTY || code == EEXIST) { throw SweepFailure.changedSinceScan }
            throw sweepErrno(code)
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
        return Volume(fsid: info.f_fsid, readOnly: info.f_flags & UInt32(MNT_RDONLY) != 0)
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

    private func ensureSameFilesystem(_ descriptor: Int32, rootVolume: Volume, rootDevice: Int64) throws {
        let volume = try readVolume(descriptor)
        let identity = try SweepIdentity.read(descriptor)
        guard Self.sameFileSystem(volume.fsid, rootVolume.fsid),
              identity.device == rootDevice
        else { throw SweepFailure.protectedLocation }
        if volume.readOnly { throw SweepFailure.protectedLocation }
    }

    private func sameFileForRemoval(
        _ current: SweepIdentity, _ expected: SweepIdentity, alreadyRemovedLinks: Int64
    ) -> Bool {
        current.sameObject(as: expected) && current.isRegular == expected.isRegular && current.isLink == expected.isLink
            && current.mode == expected.mode && current.flags == expected.flags
            && current.size == expected.size && current.blocks == expected.blocks
            && current.links == expected.links - alreadyRemovedLinks
            && current.modificationSeconds == expected.modificationSeconds
            && current.modificationNanos == expected.modificationNanos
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

    private func recordURL(parent: URL, name: String, directory: Bool) -> URL {
        parent.appendingPathComponent(name, isDirectory: directory)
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
