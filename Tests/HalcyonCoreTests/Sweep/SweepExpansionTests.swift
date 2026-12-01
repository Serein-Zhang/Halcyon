import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform

@Test func liveSweepDirectoryExpansionRetainsCandidatesAndRejectsStaleTargets() async throws {
    let fixture = try makeSweepExpansionFixture()
    defer { fixture.remove() }

    let service = LiveSweepService(indexStore: nil)
    let firstScan = try await finishedSweepExpansionScan(service, scope: .folder(fixture.scope))
    let firstDirectory = try #require(findSweepExpansionNode(named: "branch", in: firstScan.root))

    let currentScan = try await finishedSweepExpansionScan(service, scope: .folder(fixture.scope))
    let staleIDFailure = await sweepExpansionFailure {
        _ = try await service.expandDirectory(scanID: firstScan.id, node: firstDirectory)
    }
    #expect(staleIDFailure == .notScanned)

    let retainedURL = try #require(findSweepExpansionNode(named: "retained.txt", in: currentScan.root)?.url)
    let directory = try #require(findSweepExpansionNode(named: "branch", in: currentScan.root))
    let originalFile = try #require(findSweepExpansionNode(named: "same.txt", in: currentScan.root)?.url)
    let originalSelection = try await service.prepareSelection(scanID: currentScan.id, paths: [originalFile])

    let fabricatedURL = fixture.scope.appendingPathComponent("fabricated", isDirectory: true)
    let fabricatedNode = SweepNode(
        id: .item(fabricatedURL), name: "fabricated", kind: .folder,
        usage: SweepUsage(allocated: 0, logical: 0), safety: .safe)
    let fabricatedFailure = await sweepExpansionFailure {
        _ = try await service.expandDirectory(scanID: currentScan.id, node: fabricatedNode)
    }
    #expect(fabricatedFailure == .notScanned)

    let newDeepURL = fixture.branch.appendingPathComponent("deep.txt")
    try Data("newly discovered".utf8).write(to: newDeepURL)
    try FileManager.default.moveItem(at: originalFile, to: fixture.branch.appendingPathComponent("moved-original.txt"))
    try Data("new".utf8).write(to: originalFile)
    let expanded = try await service.expandDirectory(scanID: currentScan.id, node: directory)
    #expect(expanded.id == currentScan.id)
    // A stale selection must be rejected before any file operation, even when
    // replacing the file did not change its size.
    await #expect(throws: SweepFailure.notScanned) { try await service.prepareDirectDeletion(originalSelection) }
    let replacementSelection = try await service.prepareSelection(scanID: expanded.id, paths: [originalFile])
    #expect(replacementSelection.usage == originalSelection.usage)

    let deepURL = try #require(findSweepExpansionNode(named: "deep.txt", in: expanded.root)?.url)
    let deepSelection = try await service.prepareSelection(scanID: expanded.id, paths: [deepURL])
    #expect(deepSelection.paths == [deepURL])

    let retainedSelection = try await service.prepareSelection(scanID: expanded.id, paths: [retainedURL])
    #expect(retainedSelection.paths == [retainedURL])

    let renamedBranch = fixture.scope.appendingPathComponent("renamed-branch", isDirectory: true)
    try FileManager.default.moveItem(at: fixture.branch, to: renamedBranch)
    try FileManager.default.createDirectory(at: fixture.branch, withIntermediateDirectories: false)
    try Data("replacement".utf8).write(to: fixture.branch.appendingPathComponent("replacement.txt"))

    let replacedDirectoryFailure = await sweepExpansionFailure {
        _ = try await service.expandDirectory(scanID: currentScan.id, node: directory)
    }
    #expect(replacedDirectoryFailure == .changedSinceScan || replacedDirectoryFailure == .notScanned)
}

private struct SweepExpansionFixture {
    let container: URL
    let scope: URL
    let branch: URL

    func remove() {
        try? FileManager.default.removeItem(at: container)
    }
}

private func makeSweepExpansionFixture() throws -> SweepExpansionFixture {
    let container = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/sweep-core-tests", isDirectory: true)
        .appendingPathComponent("halcyon-sweep-expansion-\(UUID().uuidString)", isDirectory: true)
    let scope = container.appendingPathComponent("scope", isDirectory: true)
    let branch = scope.appendingPathComponent("branch", isDirectory: true)
    try FileManager.default.createDirectory(at: branch, withIntermediateDirectories: true)
    try Data("retained".utf8).write(to: scope.appendingPathComponent("retained.txt"))
    try Data("old".utf8).write(to: branch.appendingPathComponent("same.txt"))
    return SweepExpansionFixture(container: container, scope: scope, branch: branch)
}

private func finishedSweepExpansionScan(
    _ service: LiveSweepService, scope: SweepScope
) async throws -> SweepScanResult {
    var result: SweepScanResult?
    for try await event in service.scan(scope) {
        if case .finished(let finished) = event { result = finished }
    }
    guard let result else { throw SweepFailure.scanEndedWithoutResult }
    return result
}

private func findSweepExpansionNode(named name: String, in node: SweepNode) -> SweepNode? {
    if node.name == name { return node }
    for child in node.children {
        if let match = findSweepExpansionNode(named: name, in: child) { return match }
    }
    return nil
}

private func sweepExpansionFailure(
    _ operation: () async throws -> Void
) async -> SweepFailure? {
    do {
        try await operation()
        return nil
    } catch let failure as SweepFailure {
        return failure
    } catch {
        return nil
    }
}
