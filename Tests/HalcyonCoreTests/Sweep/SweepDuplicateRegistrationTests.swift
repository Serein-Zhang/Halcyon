import Darwin
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform

@Test func liveSweepDuplicateRegistrationAcceptsDeepFileAndSupportsTrashUndo() async throws {
    let fixture = try DuplicateRegistrationFixture()
    defer { fixture.remove() }

    let actions = duplicateRegistrationActions(trashRoot: fixture.trashRoot)
    let scanner = SweepScanner(runningBundlePaths: [])
    let service = LiveSweepService(
        scan: { scope, progress in try scanner.scan(scope, progress: progress) },
        actions: actions,
        now: { ContinuousClock().now })
    let scan = try await finishedDuplicateRegistrationScan(service, scope: .folder(fixture.scope))
    let file = try duplicateRegistrationFile(at: fixture.deepFile)

    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.registerDuplicateCandidates(scanID: UUID(), files: [file])
    }
    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.prepareSelection(scanID: scan.id, paths: [fixture.deepFile])
    }

    let accepted = try await service.registerDuplicateCandidates(scanID: scan.id, files: [file])
    #expect(accepted == [fixture.deepFile])
    let selection = try await service.prepareSelection(scanID: scan.id, paths: accepted)
    #expect(selection.paths == [fixture.deepFile])

    let cleanup = try await service.clean(selection, using: .trash).result()
    #expect(cleanup.items.map(\.outcome) == [.trashed])
    #expect(!FileManager.default.fileExists(atPath: fixture.deepFile.path))
    let receipt = try #require(cleanup.undoReceipt)

    let undo = try await service.undo(receipt).result()
    #expect(undo.items.map(\.outcome) == [.restored])
    #expect(try Data(contentsOf: fixture.deepFile) == Data("duplicate payload".utf8))
}

private struct DuplicateRegistrationFixture {
    let container: URL
    let scope: URL
    let deepFile: URL
    let trashRoot: URL

    init() throws {
        let fileManager = FileManager.default
        container = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("halcyon-duplicate-registration-\(UUID().uuidString)", isDirectory: true)
        scope = container.appendingPathComponent("scope", isDirectory: true)
        let deepDirectory = scope
            .appendingPathComponent("one", isDirectory: true)
            .appendingPathComponent("two", isDirectory: true)
            .appendingPathComponent("three", isDirectory: true)
            .appendingPathComponent("four", isDirectory: true)
            .appendingPathComponent("five", isDirectory: true)
        deepFile = deepDirectory.appendingPathComponent("deep.bin")
        trashRoot = container.appendingPathComponent("fake-trash", isDirectory: true)
        try fileManager.createDirectory(at: deepDirectory, withIntermediateDirectories: true)
        try Data("duplicate payload".utf8).write(to: deepFile)
    }

    func remove() {
        try? FileManager.default.removeItem(at: container)
    }
}

private func duplicateRegistrationActions(trashRoot: URL) -> SweepActionOperations {
    SweepActionOperations(
        trash: { candidate, checkCancellation in
            try checkCancellation()
            try FileManager.default.createDirectory(at: trashRoot, withIntermediateDirectories: true)
            let trashedURL = trashRoot.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: candidate.url, to: trashedURL)
            return SweepTrashRecord(
                originalURL: candidate.url,
                trashURL: trashedURL,
                identity: candidate.identity,
                digest: candidate.digest,
                canUndoInApp: true,
                digestVersion: candidate.digestVersion)
        },
        prepareDirectDeletion: { _, checkCancellation in
            try checkCancellation()
            throw CocoaError(.featureUnsupported)
        },
        deleteImmediately: { _, checkCancellation, _ in
            try checkCancellation()
            throw CocoaError(.featureUnsupported)
        },
        undo: { record, checkCancellation in
            try checkCancellation()
            try FileManager.default.moveItem(at: record.trashURL, to: record.originalURL)
        })
}

private func finishedDuplicateRegistrationScan(
    _ service: LiveSweepService, scope: SweepScope
) async throws -> SweepScanResult {
    var result: SweepScanResult?
    for try await event in service.scan(scope) {
        if case .finished(let finished) = event { result = finished }
    }
    guard let result else { throw SweepFailure.scanEndedWithoutResult }
    return result
}

private func duplicateRegistrationFile(at url: URL) throws -> SweepDuplicateFile {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { throw SweepFailure.changedSinceScan }
    let identity = SweepIdentity(info)
    return SweepDuplicateFile(
        url: url,
        size: identity.size,
        allocated: identity.usage.allocated,
        device: identity.device,
        inode: identity.inode,
        modified: Date(
            timeIntervalSince1970: TimeInterval(identity.modificationSeconds)
                + TimeInterval(identity.modificationNanos) / 1_000_000_000))
}
