import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

private enum FixtureError: Error {
    case invalidBuildDirectory
    case candidateNotFound
}

private final class SweepFixture {
    let root: URL

    init() throws {
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = project.appendingPathComponent(".build", isDirectory: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        var info = stat()
        if lstat(build.path, &info) == 0, !SweepIdentity(info).isDirectory {
            throw FixtureError.invalidBuildDirectory
        }
        let createdRoot = build.appendingPathComponent("sweep-actions-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: createdRoot, withIntermediateDirectories: false)
        guard let physicalPath = createdRoot.path.withCString({ realpath($0, nil) }) else {
            throw FixtureError.invalidBuildDirectory
        }
        defer { free(physicalPath) }
        root = URL(fileURLWithPath: String(cString: physicalPath), isDirectory: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func directory(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func file(_ url: URL, contents: String = "fixture") throws {
        try Data(contents.utf8).write(to: url)
    }

    func candidate(at url: URL) throws -> SweepCandidate {
        let inventory = try SweepScanner(runningBundlePaths: []).scan(.folder(root), progress: { _ in })
        guard let candidate = inventory.candidates.values.first(where: { $0.url.path == url.path }) else {
            throw FixtureError.candidateNotFound
        }
        return candidate
    }
}

private final class FixtureTrash: @unchecked Sendable {
    let directory: URL
    var cancellationRequested = false

    init(in fixture: SweepFixture) throws {
        directory = fixture.root.appendingPathComponent("fixture-trash", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func move(_ url: URL) throws -> URL {
        let destination = directory.appendingPathComponent(
            "\(UUID().uuidString.lowercased())-\(url.lastPathComponent)",
            isDirectory: url.hasDirectoryPath
        )
        try FileManager.default.moveItem(at: url, to: destination)
        cancellationRequested = true
        return destination
    }
}
private final class TrashCallCounter: @unchecked Sendable {
    private(set) var calls = 0

    func increment() {
        calls += 1
    }
}

private final class CancellationGate: @unchecked Sendable {
    private(set) var calls = 0
    let cancelAt: Int

    init(cancelAt: Int) {
        self.cancelAt = cancelAt
    }

    func check() throws {
        calls += 1
        if calls == cancelAt { throw CancellationError() }
    }
}

private func fixtureActions(
    supportsTrash: Bool? = true,
    trash: FixtureTrash? = nil,
    runningBundlePaths: [String] = [],
    forcedMountPoint: @escaping @Sendable (URL) -> Bool = { _ in false }
) -> SweepFileActions {
    SweepFileActions(
        runningBundlePaths: runningBundlePaths,
        supportsTrash: { _ in supportsTrash },
        trashItem: { url in
            guard let trash else { throw SweepFailure.trashUnavailable }
            return try trash.move(url)
        },
        forcedMountPoint: forcedMountPoint
    )
}

private func capturedFailure(_ operation: () throws -> Void) -> SweepFailure? {
    do {
        try operation()
        return nil
    } catch let failure as SweepFailure {
        return failure
    } catch {
        Issue.record("Unexpected error: \(error)")
        return nil
    }
}

@Suite struct SweepFileActionsTests {
    @Test func rejectsAddedFilesAfterScanAndRestoresTheFolder() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        try fixture.file(folder.appendingPathComponent("before.txt"))
        let candidate = try fixture.candidate(at: folder)
        try fixture.file(folder.appendingPathComponent("added-after-scan.txt"))

        let failure = capturedFailure {
            _ = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})
        }

        #expect(failure == .changedSinceScan)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("before.txt").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("added-after-scan.txt").path))
    }

    @Test func rejectsReplacementAndLeavesTheNewFileUntouched() throws {
        let fixture = try SweepFixture()
        let original = fixture.root.appendingPathComponent("payload.txt")
        let movedOriginal = fixture.root.appendingPathComponent("saved-original.txt")
        try fixture.file(original, contents: "scanned")
        let candidate = try fixture.candidate(at: original)
        try FileManager.default.moveItem(at: original, to: movedOriginal)
        try fixture.file(original, contents: "replacement")

        let failure = capturedFailure {
            _ = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})
        }

        #expect(failure == .changedSinceScan)
        #expect(try String(contentsOf: original, encoding: .utf8) == "replacement")
        #expect(try String(contentsOf: movedOriginal, encoding: .utf8) == "scanned")
    }

    @Test func rejectsAnUnscannedPathForgedFromAnotherCandidate() throws {
        let fixture = try SweepFixture()
        let scannedFile = fixture.root.appendingPathComponent("scanned.txt")
        let unscannedFile = fixture.root.appendingPathComponent("created-later.txt")
        try fixture.file(scannedFile)
        let candidate = try fixture.candidate(at: scannedFile)
        try fixture.file(unscannedFile)
        let forged = SweepCandidate(url: unscannedFile, usage: candidate.usage,
                                    identity: candidate.identity, digest: candidate.digest)

        let failure = capturedFailure {
            _ = try fixtureActions().deleteImmediately(forged, checkCancellation: {})
        }

        #expect(failure == .changedSinceScan)
        #expect(FileManager.default.fileExists(atPath: unscannedFile.path))
    }

    @Test func rejectsMountedAndProtectedCandidatesBeforeMovingThem() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        try fixture.file(folder.appendingPathComponent("inside.txt"))
        let candidate = try fixture.candidate(at: folder)
        let mountedActions = fixtureActions(forcedMountPoint: { $0.path == folder.path })
        let mountFailure = capturedFailure {
            _ = try mountedActions.deleteImmediately(candidate, checkCancellation: {})
        }
        #expect(mountFailure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: folder.path))

        let reserved = fixture.root.appendingPathComponent(".sweep-cleanup-forged", isDirectory: true)
        let protected = SweepCandidate(url: reserved, usage: candidate.usage,
                                       identity: candidate.identity, digest: candidate.digest)
        let protectedFailure = capturedFailure {
            _ = try fixtureActions().deleteImmediately(protected, checkCancellation: {})
        }
        #expect(protectedFailure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        let bundle = try fixture.directory("Sample.app")
        try fixture.file(bundle.appendingPathComponent("Contents"))
        let runningCandidate = try fixture.candidate(at: bundle)
        let runningFailure = capturedFailure {
            _ = try fixtureActions(runningBundlePaths: [bundle.path])
                .deleteImmediately(runningCandidate, checkCancellation: {})
        }
        #expect(runningFailure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: bundle.path))
    }

    @Test func reportsNoTrashWithoutCallingTheTrashOperation() throws {
        let fixture = try SweepFixture()
        let file = fixture.root.appendingPathComponent("payload.txt")
        try fixture.file(file)
        let candidate = try fixture.candidate(at: file)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(
            runningBundlePaths: [],
            supportsTrash: { _ in false },
            trashItem: { url in
                calls.increment()
                throw SweepFailure.changedSinceScan
            }
        )

        let failure = capturedFailure {
            _ = try actions.trash(candidate, checkCancellation: {})
        }

        #expect(failure == .trashUnavailable)
        #expect(calls.calls == 0)
        #expect(FileManager.default.fileExists(atPath: file.path))
        let unknownActions = SweepFileActions(
            runningBundlePaths: [],
            supportsTrash: { _ in true },
            trashItem: { _ in throw CocoaError(.fileWriteNoPermission) }
        )
        let unknownFailure = capturedFailure {
            _ = try unknownActions.trash(candidate, checkCancellation: {})
        }
        #expect(unknownFailure != .trashUnavailable)
    }

    @Test func trashAndUndoNonemptyFolderWithoutLosingTheRecordOnLateCancellation() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = folder.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try fixture.file(folder.appendingPathComponent("first.txt"))
        try fixture.file(nested.appendingPathComponent("second.txt"))
        let candidate = try fixture.candidate(at: folder)
        let trash = try FixtureTrash(in: fixture)
        let actions = fixtureActions(trash: trash)

        let record = try actions.trash(candidate, checkCancellation: {
            if trash.cancellationRequested { throw CancellationError() }
        })

        #expect(record.originalURL.path == folder.path)
        #expect(FileManager.default.fileExists(atPath: record.trashURL.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try actions.undo(record, checkCancellation: {})
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("first.txt").path))
        #expect(FileManager.default.fileExists(atPath: nested.appendingPathComponent("second.txt").path))
    }

    @Test func undoConflictNeverOverwritesTheNewDestination() throws {
        let fixture = try SweepFixture()
        let file = fixture.root.appendingPathComponent("payload.txt")
        try fixture.file(file, contents: "original")
        let candidate = try fixture.candidate(at: file)
        let trash = try FixtureTrash(in: fixture)
        let actions = fixtureActions(trash: trash)
        let record = try actions.trash(candidate, checkCancellation: {})
        try fixture.file(file, contents: "replacement")

        let failure = capturedFailure { try actions.undo(record, checkCancellation: {}) }

        #expect(failure == .destinationOccupied)
        #expect(try String(contentsOf: file, encoding: .utf8) == "replacement")
        #expect(FileManager.default.fileExists(atPath: record.trashURL.path))
    }

    @Test func cancellationBeforeAndDuringDirectDeletionKeepsAccuratePartialResults() throws {
        let fixture = try SweepFixture()
        let emptyFolder = try fixture.directory("empty")
        let emptyCandidate = try fixture.candidate(at: emptyFolder)
        do {
            _ = try fixtureActions().deleteImmediately(emptyCandidate, checkCancellation: { throw CancellationError() })
            Issue.record("Expected cancellation before any file action")
        } catch is CancellationError {
        } catch {
            Issue.record("Unexpected cancellation error")
        }
        #expect(FileManager.default.fileExists(atPath: emptyFolder.path))

        let folder = try fixture.directory("partial")
        try fixture.file(folder.appendingPathComponent("a.txt"))
        try fixture.file(folder.appendingPathComponent("b.txt"))
        let candidate = try fixture.candidate(at: folder)
        let gate = CancellationGate(cancelAt: 7)
        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: { try gate.check() })

        #expect(result.deletedCount == 1)
        if case .partialRemoval(let recoveryLocation) = result.failure {
            #expect(recoveryLocation == nil)
        } else {
            Issue.record("Expected a structured partial-removal result")
        }
        let survivors = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(survivors.count == 1)
    }

    @Test func emptyAndNonemptyDirectoriesUseTheValidatedDirectPath() throws {
        let fixture = try SweepFixture()
        let empty = try fixture.directory("empty")
        let emptyCandidate = try fixture.candidate(at: empty)
        let emptyResult = try fixtureActions().deleteImmediately(emptyCandidate, checkCancellation: {})
        #expect(emptyResult.failure == nil)
        #expect(emptyResult.deletedCount == 1)
        #expect(!FileManager.default.fileExists(atPath: empty.path))

        let folder = try fixture.directory("nonempty")
        let nested = folder.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try fixture.file(folder.appendingPathComponent("top.txt"))
        try fixture.file(nested.appendingPathComponent("inner.txt"))
        let candidate = try fixture.candidate(at: folder)
        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})
        #expect(result.failure == nil)
        #expect(result.deletedCount == 4)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_PERFORMANCE"] == "1"))
    func sweepDirectRemovalMeasuresFullValidationAgainstFileManagerRemoval() throws {
        let fixture = try SweepFixture()
        let validated = try fixture.directory("validated")
        let baseline = try fixture.directory("baseline")
        let data = Data(repeating: 0x5a, count: 128)
        for index in 0..<64 {
            try data.write(to: validated.appendingPathComponent("item-\(index).dat"))
            try data.write(to: baseline.appendingPathComponent("item-\(index).dat"))
        }
        let candidate = try fixture.candidate(at: validated)
        let startValidated = ContinuousClock.now
        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})
        let validatedDuration = startValidated.duration(to: .now)
        #expect(result.failure == nil)

        let startBaseline = ContinuousClock.now
        try FileManager.default.removeItem(at: baseline)
        let baselineDuration = startBaseline.duration(to: .now)
        print("Sweep direct delete (including validation): \(validatedDuration); FileManager.removeItem: \(baselineDuration)")
    }
}
