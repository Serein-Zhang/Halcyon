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
        guard lstat(build.path, &info) == 0, SweepIdentity(info).isDirectory else {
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


private final class TriggeredCancellation: @unchecked Sendable {
    private(set) var triggered = false

    func trigger() {
        triggered = true
    }

    func check() throws {
        if triggered { throw CancellationError() }
    }
}

private func fixtureActions(
    supportsTrash: Bool? = true,
    trash: FixtureTrash? = nil,
    runningBundlePaths: [String] = [],
    forcedMountPoint: @escaping @Sendable (URL) -> Bool = { _ in false },
    exclusiveRenameOverride: Bool? = nil
) -> SweepFileActions {
    SweepFileActions(
        runningBundlePaths: runningBundlePaths,
        supportsTrash: { _ in supportsTrash },
        trashItem: { url in
            guard let trash else { throw SweepFailure.trashUnavailable }
            return try trash.move(url)
        },
        forcedMountPoint: forcedMountPoint,
        exclusiveRenameOverride: exclusiveRenameOverride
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
    @Test(arguments: [true, false])
    func rejectsAddedFilesAfterConfirmationAndRestoresTheFolder(exclusive: Bool) throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        try fixture.file(folder.appendingPathComponent("before.txt"))
        let candidate = try fixture.candidate(at: folder)
        let actions = fixtureActions(exclusiveRenameOverride: exclusive)
        let plan = try actions.prepareDirectDeletion([candidate], checkCancellation: {})
        try fixture.file(folder.appendingPathComponent("added-after-confirmation.txt"))

        let outcomes = try actions.deleteImmediately(plan, checkCancellation: {}, report: { _ in })

        #expect(outcomes == [.failed(.invalidConfirmation)])
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("before.txt").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("added-after-confirmation.txt").path))
    }

    @Test(arguments: [true, false])
    func refusesDeepMutationAtTheRemovalBoundary(exclusive: Bool) throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        try fixture.file(nested.appendingPathComponent("original.txt"))
        let candidate = try fixture.candidate(at: folder)
        let manager = FileManager.default

        let failure = capturedFailure {
            _ = try fixtureActions(exclusiveRenameOverride: exclusive)
                .deleteImmediately(candidate, checkCancellation: {}, beforeValidation: {
                    do {
                        let staged = try manager.contentsOfDirectory(at: fixture.root, includingPropertiesForKeys: nil)
                            .first { $0.lastPathComponent.hasPrefix("拂尘未完成的删除-") }
                        let actual = staged?.appendingPathComponent("payload/nested", isDirectory: true) ?? nested
                        try fixture.file(actual.appendingPathComponent("new.txt"), contents: "preserve")
                    } catch {
                        Issue.record("Could not edit the fixture at the removal boundary: \(error)")
                    }
                })
        }

        #expect(failure == .changedSinceScan)
        #expect(try String(contentsOf: nested.appendingPathComponent("original.txt"), encoding: .utf8) == "fixture")
        #expect(try String(contentsOf: nested.appendingPathComponent("new.txt"), encoding: .utf8) == "preserve")
        #expect(try manager.contentsOfDirectory(atPath: fixture.root.path) == ["payload"])
    }

    @Test func refusesAReplacedParentEvenIfTheConfirmedLeafIsTheSameInode() throws {
        let fixture = try SweepFixture()
        let original = try fixture.directory("parent")
        let substitute = try fixture.directory("substitute")
        let saved = fixture.root.appendingPathComponent("saved", isDirectory: true)
        let leaf = original.appendingPathComponent("leaf.txt")
        try fixture.file(leaf)
        try #require(link(leaf.path, substitute.appendingPathComponent("leaf.txt").path) == 0)
        let candidate = try fixture.candidate(at: leaf)
        let actions = fixtureActions()
        let plan = try actions.prepareDirectDeletion([candidate], checkCancellation: {})
        try FileManager.default.moveItem(at: original, to: saved)
        try FileManager.default.moveItem(at: substitute, to: original)

        let outcomes = try actions.deleteImmediately(plan, checkCancellation: {}, report: { _ in })

        #expect(outcomes == [.failed(.invalidConfirmation)])
        #expect(try String(contentsOf: leaf, encoding: .utf8) == "fixture")
        #expect(try String(contentsOf: saved.appendingPathComponent("leaf.txt"), encoding: .utf8) == "fixture")
    }

    @Test(arguments: [true, false])
    func rejectsReplacementAndLeavesTheNewFileUntouched(exclusiveRename: Bool) throws {
        let fixture = try SweepFixture()
        let original = fixture.root.appendingPathComponent("payload.txt")
        let movedOriginal = fixture.root.appendingPathComponent("saved-original.txt")
        try fixture.file(original, contents: "scanned")
        let candidate = try fixture.candidate(at: original)
        try FileManager.default.moveItem(at: original, to: movedOriginal)
        try fixture.file(original, contents: "replacement")

        let failure = capturedFailure {
            _ = try fixtureActions(exclusiveRenameOverride: exclusiveRename).deleteImmediately(candidate, checkCancellation: {})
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

    @Test(arguments: [true, false])
    func refusesNewlyRunningNestedBundleAtTheFirstUnlink(exclusive: Bool) throws {
        let fixture = try SweepFixture()
        let root = try fixture.directory("payload")
        let app = try fixture.directory("payload/Editor.app")
        let body = app.appendingPathComponent("contents")
        try fixture.file(body)
        let candidate = try fixture.candidate(at: root)
        let started = TriggeredCancellation()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in throw SweepFailure.trashUnavailable }, exclusiveRenameOverride: exclusive,
            refreshApplications: { _ in SweepRunningApplications(paths: started.triggered ? [app.path] : []) })
        let failure = capturedFailure {
            _ = try actions.deleteImmediately(candidate, checkCancellation: {}, beforeRemoval: { started.trigger() })
        }
        #expect(failure == .protectedLocation)
        #expect(try String(contentsOf: body, encoding: .utf8) == "fixture")
    }

    @Test func refusesTrashWhenAContainedBundleStartedSinceScanning() throws {
        let fixture = try SweepFixture()
        let root = try fixture.directory("payload")
        let app = try fixture.directory("payload/Editor.app")
        let candidate = try fixture.candidate(at: root)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable },
            refreshApplications: { _ in SweepRunningApplications(paths: [app.path]) })
        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .protectedLocation)
        #expect(calls.calls == 0)
        #expect(FileManager.default.fileExists(atPath: app.path))
    }

    @Test func deletesCurrentDescendantsOfVerifiedRootWithoutTouchingSavedCopy() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let original = nested.appendingPathComponent("item.txt")
        let savedOriginal = fixture.root.appendingPathComponent("saved-original.txt")
        try fixture.file(original, contents: "scanned")
        let candidate = try fixture.candidate(at: folder)
        try FileManager.default.moveItem(at: original, to: savedOriginal)
        try fixture.file(original, contents: "replacement")

        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})

        #expect(result.failure == nil)
        #expect(result.deletedCount == 3)
        #expect(try String(contentsOf: savedOriginal, encoding: .utf8) == "scanned")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func preservesVisibleScannableRecoveryWhenOriginalNameIsOccupied() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("target")
        try fixture.file(folder.appendingPathComponent("original.txt"), contents: "keep the scanned data")
        let candidate = try fixture.candidate(at: folder)
        let cancellation = TriggeredCancellation()
        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {
            try cancellation.check()
        }, beforeRemoval: {
            // Cause a no-overwrite restore conflict after the root is safely staged.
            try? Data("new occupant".utf8).write(to: folder)
            cancellation.trigger()
        })

        guard case .recoveryRequired(let location) = result.failure else {
            Issue.record("Expected a discoverable recovery location without overwriting the original name")
            return
        }
        #expect(result.deletedCount == 0)
        #expect(try String(contentsOf: folder, encoding: .utf8) == "new occupant")
        #expect(location.lastPathComponent == folder.lastPathComponent)
        #expect(location.deletingLastPathComponent().lastPathComponent.hasPrefix("拂尘未完成的删除-"))
        #expect(try String(contentsOf: location.appendingPathComponent("original.txt"), encoding: .utf8) == "keep the scanned data")
        #expect(try fixture.candidate(at: location).url == location)
    }

    @Test func removesFourSubtreesAndCountsRemainingRootFiles() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("tree")
        let outside = fixture.root.appendingPathComponent("outside.txt")
        try fixture.file(outside, contents: "retain")
        for index in 0..<4 {
            let branch = try fixture.directory("tree/branch-\(index)")
            try fixture.file(branch.appendingPathComponent("scanned.txt"))
            try FileManager.default.createSymbolicLink(at: branch.appendingPathComponent("link"), withDestinationURL: outside)
        }
        try fixture.file(folder.appendingPathComponent("root.txt"))
        let candidate = try fixture.candidate(at: folder)

        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})

        #expect(result.failure == nil)
        #expect(result.deletedCount == 14)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(try String(contentsOf: outside, encoding: .utf8) == "retain")
    }

    @Test func rejectsNestedMountPointWithoutDeletingItsContents() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let file = nested.appendingPathComponent("inside.txt")
        try fixture.file(file)
        let candidate = try fixture.candidate(at: folder)
        let actions = fixtureActions(forcedMountPoint: { $0.path == nested.path })

        let failure = capturedFailure {
            _ = try actions.deleteImmediately(candidate, checkCancellation: {})
        }

        #expect(failure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func preservesExternalHardLinkWhenDeletingScannedHardLinkGroup() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let first = folder.appendingPathComponent("first.txt")
        let second = folder.appendingPathComponent("second.txt")
        let external = fixture.root.appendingPathComponent("external.txt")
        try fixture.file(first, contents: "shared bytes")
        #expect(link(first.path, second.path) == 0)
        #expect(link(first.path, external.path) == 0)
        var before = stat()
        #expect(lstat(external.path, &before) == 0)
        let candidate = try fixture.candidate(at: folder)

        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: {})

        var after = stat()
        #expect(lstat(external.path, &after) == 0)
        #expect(result.failure == nil)
        #expect(try String(contentsOf: external, encoding: .utf8) == "shared bytes")
        #expect(before.st_dev == after.st_dev)
        #expect(before.st_ino == after.st_ino)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func refusesAnUnknownLinkCountChangeAfterRemovingAnotherSelectedAlias() throws {
        let fixture = try SweepFixture()
        let first = fixture.root.appendingPathComponent("first.txt")
        let second = fixture.root.appendingPathComponent("second.txt")
        let newLink = fixture.root.appendingPathComponent("unconfirmed.txt")
        try fixture.file(first, contents: "shared bytes")
        try #require(link(first.path, second.path) == 0)
        let candidates = [try fixture.candidate(at: first), try fixture.candidate(at: second)]
        let actions = fixtureActions()
        let plan = try actions.prepareDirectDeletion(candidates, checkCancellation: {})

        let outcomes = try actions.deleteImmediately(plan, checkCancellation: {}, report: { completed in
            if completed == 1 { #expect(link(second.path, newLink.path) == 0) }
        })

        #expect(outcomes == [.deleted, .failed(.invalidConfirmation)])
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try String(contentsOf: second, encoding: .utf8) == "shared bytes")
        #expect(try String(contentsOf: newLink, encoding: .utf8) == "shared bytes")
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

    @Test func rejectsReplacementBetweenTrashAvailabilityCheckAndMove() throws {
        let fixture = try SweepFixture()
        let file = fixture.root.appendingPathComponent("payload.txt")
        let original = fixture.root.appendingPathComponent("original.txt")
        try fixture.file(file, contents: "scanned")
        let candidate = try fixture.candidate(at: file)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(
            runningBundlePaths: [],
            supportsTrash: { path in
                try FileManager.default.moveItem(at: path, to: original)
                try Data("unscanned".utf8).write(to: path)
                return true
            },
            trashItem: { _ in
                calls.increment()
                throw SweepFailure.trashUnavailable
            }
        )

        let failure = capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) }

        #expect(failure == .changedSinceScan)
        #expect(calls.calls == 0)
        #expect(try String(contentsOf: file, encoding: .utf8) == "unscanned")
        #expect(try String(contentsOf: original, encoding: .utf8) == "scanned")
    }

    @Test(arguments: [false, true])
    func unverifiedTrashMoveDoesNotIssueAnUndoRecordOrReportSuccess(hardLinked: Bool) throws {
        let fixture = try SweepFixture()
        let file = fixture.root.appendingPathComponent("original")
        let wrong = fixture.root.appendingPathComponent("different-name")
        try fixture.file(file)
        if hardLinked {
            try #require(link(file.path, wrong.path) == 0)
        } else {
            try fixture.file(wrong)
        }
        let candidate = try fixture.candidate(at: file)
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true }, trashItem: { _ in wrong })
        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .recoveryRequired(location: wrong))
        #expect(FileManager.default.fileExists(atPath: file.path))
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

    @Test func coldTrashRefusesChangedDescendantsEvenWhenRootIdentityMatches() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let file = nested.appendingPathComponent("retain.txt")
        try fixture.file(file)
        let candidate = try fixture.candidate(at: folder)
        try fixture.file(file, contents: "changed after scan")
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable })

        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .changedSinceScan)
        #expect(calls.calls == 0)
        #expect(try String(contentsOf: file, encoding: .utf8) == "changed after scan")
    }

    @Test(arguments: ["insert", "remove", "rename", "resize", "replace", "move", "empty-directory"])
    func parallelDigestRejectsMutatedDescendantsBeforeCallingTrash(mutation: String) throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let source = try fixture.directory("payload/source")
        let destination = try fixture.directory("payload/destination")
        let leaf = source.appendingPathComponent("leaf")
        let held = destination.appendingPathComponent("distinct-inode")
        try fixture.file(leaf)
        try fixture.file(held)
        let original = try fixture.candidate(at: folder)
        let expected = try #require(original.digest)
        #expect(original.digestVersion == .directoryV1)

        let manager = FileManager.default
        switch mutation {
        case "insert": try fixture.file(source.appendingPathComponent("another"))
        case "remove": try manager.removeItem(at: leaf)
        case "rename": try manager.moveItem(at: leaf, to: source.appendingPathComponent("renamed"))
        case "resize": try fixture.file(leaf, contents: "longer contents")
        case "replace":
            try manager.removeItem(at: leaf)
            try manager.moveItem(at: held, to: leaf)
        case "move": try manager.moveItem(at: leaf, to: destination.appendingPathComponent("leaf"))
        case "empty-directory": _ = try fixture.directory("payload/source/empty")
        default: Issue.record("Unknown fixture mutation: \(mutation)")
        }
        let updated = try fixture.candidate(at: folder)
        #expect(updated.identity == original.identity)
        #expect(try #require(updated.digest) != expected)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable })
        #expect(capturedFailure { _ = try actions.trash(original, checkCancellation: {}) } == .changedSinceScan)
        #expect(calls.calls == 0)
    }

    @Test func refusesHotTrashWithoutAProof() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let file = folder.appendingPathComponent("retain.txt")
        try fixture.file(file)
        let scanned = try fixture.candidate(at: folder)
        let candidate = SweepCandidate(url: scanned.url, usage: scanned.usage, identity: scanned.identity, digest: nil)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable })

        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .changedSinceScan)
        #expect(calls.calls == 0)
        #expect(try String(contentsOf: file, encoding: .utf8) == "fixture")
    }

    @Test(arguments: [1, 2])
    func refusesHotTrashWhenProofValidationFails(failingCheck: Int) throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let file = folder.appendingPathComponent("retain.txt")
        try fixture.file(file)
        let scanned = try fixture.candidate(at: folder)
        var candidate = SweepCandidate(url: scanned.url, usage: scanned.usage, identity: scanned.identity, digest: nil)
        let checks = TrashCallCounter()
        candidate.reuseProof = SweepReuseProof { path in
            #expect(path == folder.path)
            checks.increment()
            if checks.calls == failingCheck { throw SweepFailure.changedSinceScan }
        }
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable })

        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .changedSinceScan)
        #expect(checks.calls == failingCheck)
        #expect(calls.calls == 0)
        #expect(try String(contentsOf: file, encoding: .utf8) == "fixture")
    }

    @Test func hotTrashKeepsTheLiveDigestForUndo() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let file = nested.appendingPathComponent("retain.txt")
        try fixture.file(file)
        let scanned = try fixture.candidate(at: folder)
        var candidate = SweepCandidate(url: scanned.url, usage: scanned.usage, identity: scanned.identity, digest: nil)
        let checks = TrashCallCounter()
        candidate.reuseProof = SweepReuseProof { path in
            #expect(path == folder.path)
            checks.increment()
        }
        let trash = try FixtureTrash(in: fixture)
        let actions = fixtureActions(trash: trash)

        let record = try actions.trash(candidate, checkCancellation: {})
        #expect(checks.calls == 2)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try actions.undo(record, checkCancellation: {})
        #expect(try String(contentsOf: file, encoding: .utf8) == "fixture")
    }

    @Test func hotTrashProofDoesNotOverrideLiveDescendantProtection() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        try fixture.file(nested.appendingPathComponent("regular.txt"))
        let scanned = try fixture.candidate(at: folder)
        var candidate = SweepCandidate(url: scanned.url, usage: scanned.usage, identity: scanned.identity, digest: nil)
        candidate.reuseProof = SweepReuseProof { _ in }
        let protected = try fixture.directory("payload/nested/.Trashes")
        let retained = protected.appendingPathComponent("retain.txt")
        try fixture.file(retained)
        let calls = TrashCallCounter()
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in calls.increment(); throw SweepFailure.trashUnavailable })

        #expect(capturedFailure { _ = try actions.trash(candidate, checkCancellation: {}) } == .protectedLocation)
        #expect(calls.calls == 0)
        #expect(try String(contentsOf: retained, encoding: .utf8) == "fixture")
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

    @Test func undoChecksNewlyRunningBundleAtItsCurrentTrashLocation() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let app = try fixture.directory("payload/Editor.app")
        let trash = try FixtureTrash(in: fixture)
        let record = try fixtureActions(trash: trash).trash(fixture.candidate(at: folder), checkCancellation: {})
        let moved = record.trashURL.appendingPathComponent(app.lastPathComponent, isDirectory: true)
        let restoring = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in true },
            trashItem: { _ in throw SweepFailure.trashUnavailable },
            refreshApplications: { _ in SweepRunningApplications(paths: [moved.path]) })

        #expect(capturedFailure { try restoring.undo(record, checkCancellation: {}) } == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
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
        let parent = fixture.root
        let folderName = folder.lastPathComponent
        let checkAfterFirstRemoval: @Sendable () throws -> Void = {
            let entries = try FileManager.default.contentsOfDirectory(atPath: parent.path)
            guard let quarantine = entries.first(where: { $0.hasPrefix("拂尘未完成的删除-") }) else { return }
            let stagedPayload = parent.appendingPathComponent(quarantine).appendingPathComponent(folderName)
            guard FileManager.default.fileExists(atPath: stagedPayload.path) else { return }
            if try FileManager.default.contentsOfDirectory(atPath: stagedPayload.path).count == 1 {
                throw CancellationError()
            }
        }
        let result = try fixtureActions().deleteImmediately(candidate, checkCancellation: checkAfterFirstRemoval)

        #expect(result.deletedCount == 1)
        if case .partialRemoval(let recoveryLocation) = result.failure {
            #expect(recoveryLocation == nil)
        } else {
            Issue.record("Expected a structured partial-removal result")
        }
        let survivors = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(survivors.count == 1)
    }

    @Test func cancelsDuringLargeTreeValidationBeforeDeletingAnyContents() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("large-tree")
        for index in 0..<128 {
            let branch = try fixture.directory("large-tree/branch-\(index)")
            try fixture.file(branch.appendingPathComponent("item.txt"), contents: "preserve-\(index)")
        }
        let candidate = try fixture.candidate(at: folder)
        let gate = TriggeredCancellation()
        let actions = fixtureActions(forcedMountPoint: { url in
            if url.path.hasPrefix(folder.path + "/") { gate.trigger() }
            return false
        })

        do {
            _ = try actions.deleteImmediately(candidate, checkCancellation: { try gate.check() })
            Issue.record("Expected cancellation after the validation gate was reached")
        } catch is CancellationError {
        } catch {
            Issue.record("Unexpected cancellation error: \(error)")
        }

        #expect(gate.triggered)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("branch-0/item.txt").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("branch-127/item.txt").path))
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

    @Test func deletesVerifiedRootInPlaceWithoutFollowingSymlinks() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let outside = fixture.root.appendingPathComponent("outside.txt")
        try fixture.file(outside, contents: "retain me")
        try fixture.file(nested.appendingPathComponent("scanned.txt"))
        let candidate = try fixture.candidate(at: folder)
        try FileManager.default.createSymbolicLink(at: nested.appendingPathComponent("link"), withDestinationURL: outside)

        let actions = fixtureActions(exclusiveRenameOverride: false)
        let result = try actions.deleteImmediately(candidate, checkCancellation: {})

        #expect(result.failure == nil)
        #expect(result.deletedCount == 4)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(try String(contentsOf: outside, encoding: .utf8) == "retain me")
        let rootLink = fixture.root.appendingPathComponent("root-link")
        try FileManager.default.createSymbolicLink(at: rootLink, withDestinationURL: outside)
        let link = try fixture.candidate(at: rootLink)
        #expect(try actions.deleteImmediately(link, checkCancellation: {}).deletedCount == 1)
        #expect(!FileManager.default.fileExists(atPath: rootLink.path))
        #expect(try String(contentsOf: outside, encoding: .utf8) == "retain me")
    }

    @Test func refusesNewProtectedDescendantBeforeInPlaceDeletion() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        let nested = try fixture.directory("payload/nested")
        let regular = nested.appendingPathComponent("scanned.txt")
        try fixture.file(regular)
        let candidate = try fixture.candidate(at: folder)
        let protected = try fixture.directory("payload/nested/.Trashes")
        let retained = protected.appendingPathComponent("retain.txt")
        try fixture.file(retained, contents: "retain")

        let failure = capturedFailure {
            _ = try fixtureActions(exclusiveRenameOverride: false).deleteImmediately(candidate, checkCancellation: {})
        }

        #expect(failure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: regular.path))
        #expect(try String(contentsOf: retained, encoding: .utf8) == "retain")
    }

    @Test func leavesOriginalLocationOnPartialInPlaceDeletion() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        try fixture.file(folder.appendingPathComponent("first.txt"))
        try fixture.file(folder.appendingPathComponent("second.txt"))
        let candidate = try fixture.candidate(at: folder)
        let actions = fixtureActions(exclusiveRenameOverride: false)

        let result = try actions.deleteImmediately(candidate, checkCancellation: {
            if try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1 {
                throw CancellationError()
            }
        })

        #expect(result.deletedCount == 1)
        #expect(result.failure == .partialRemoval(recoveryLocation: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test func doesNotDeleteAnEntryAddedDuringRemoval() throws {
        let fixture = try SweepFixture()
        let folder = try fixture.directory("payload")
        try fixture.file(folder.appendingPathComponent("first.txt"))
        try fixture.file(folder.appendingPathComponent("second.txt"))
        let candidate = try fixture.candidate(at: folder)
        let actions = fixtureActions(exclusiveRenameOverride: false)
        let added = folder.appendingPathComponent("unconfirmed.txt")

        let result = try actions.deleteImmediately(candidate, checkCancellation: {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            if names.count == 1, !names.contains(added.lastPathComponent) {
                try Data("must survive".utf8).write(to: added)
            }
        })

        #expect(result.deletedCount == 2)
        #expect(result.failure == .partialRemoval(recoveryLocation: folder))
        #expect(try String(contentsOf: added, encoding: .utf8) == "must survive")
    }

    @Test func preservesTrashRecordWhenOnlyFinderCanRestoreIt() throws {
        let fixture = try SweepFixture()
        let file = fixture.root.appendingPathComponent("payload.txt")
        try fixture.file(file)
        let candidate = try fixture.candidate(at: file)
        let trash = try FixtureTrash(in: fixture)
        let actions = fixtureActions(trash: trash, exclusiveRenameOverride: false)

        let record = try actions.trash(candidate, checkCancellation: {})

        #expect(!record.canUndoInApp)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(capturedFailure { try actions.undo(record, checkCancellation: {}) } == .undoUnavailable)
        #expect(FileManager.default.fileExists(atPath: record.trashURL.path))
    }
}
