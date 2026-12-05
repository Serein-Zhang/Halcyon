import Combine
import Foundation
import HalcyonCore
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct SweepDirectoryExpansionTests {
    @Test func expansionPreservesScanIdentityAndSelectionEligibility() async throws {
        let sibling = SweepExpansionFixtures.file("keep.txt")
        let initial = SweepExpansionFixtures.result(siblings: [sibling])
        let folder = try #require(initial.root.children.first)
        let expandedLeaf = SweepExpansionFixtures.file("lazy/entry.txt")
        let expandedFolder = SweepExpansionFixtures.replacing(folder, children: [expandedLeaf])
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        service.expand = { scanID, _ in
            SweepScanResult(id: scanID, root: expandedFolder, coverage: initial.coverage)
        }
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        await scan.value
        model.setSelected(true, node: sibling)
        let revisionBeforeExpansion = model.resultTreeRevision

        let expansion = try #require(model.drill(into: folder, using: service))
        await expansion.value

        #expect(service.expandCalls.count == 1)
        #expect(service.expandCalls[0].0 == initial.id)
        #expect(service.expandCalls[0].1.id == folder.id)
        #expect(model.scanResult?.id == initial.id)
        #expect(model.scanResult?.root.id == initial.root.id)
        let finalRoot = try #require(model.scanResult?.root)
        #expect(SweepExpansionFixtures.node(folder.id, in: finalRoot) == expandedFolder)
        #expect(SweepExpansionFixtures.node(expandedLeaf.id, in: finalRoot) == expandedLeaf)
        #expect(model.selectedPaths == [try #require(sibling.url)])

        model.setSelected(true, node: expandedLeaf)
        model.setSelected(true, node: expandedLeaf)
        #expect(model.selectedPaths == [try #require(sibling.url), try #require(expandedLeaf.url)])
        #expect(model.selectedItems.count == 2)
        #expect(model.canCleanSelection)
        #expect(service.cleanCalls.isEmpty)
    }

    @Test func consecutiveLazyDirectoriesCanBeExpanded() async throws {
        let first = SweepExpansionFixtures.folder("Library")
        let second = SweepExpansionFixtures.folder("Library/Containers")
        let third = SweepExpansionFixtures.folder("Library/Containers/Cache")
        let leaf = SweepExpansionFixtures.file("Library/Containers/Cache/item.bin")
        let initial = SweepExpansionFixtures.result(folder: first)
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        service.expand = { scanID, requested in
            let children: [SweepNode]
            if requested.id == first.id {
                children = [second]
            } else if requested.id == second.id {
                children = [third]
            } else if requested.id == third.id {
                children = [leaf]
            } else {
                throw SweepFailure.notScanned
            }
            return SweepScanResult(
                id: scanID,
                root: SweepExpansionFixtures.replacing(requested, children: children),
                coverage: initial.coverage)
        }
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        await scan.value

        let firstExpansion = try #require(model.drill(into: first, using: service))
        await firstExpansion.value
        let secondExpansion = try #require(model.drill(into: second, using: service))
        await secondExpansion.value
        let thirdExpansion = try #require(model.drill(into: third, using: service))
        await thirdExpansion.value

        #expect(model.path.map(\.id) == [first.id, second.id, third.id])
        #expect(service.expandCalls.count == 3)
        #expect(service.expandCalls.allSatisfy { $0.0 == initial.id })
        #expect(
            SweepExpansionFixtures.node(leaf.id, in: try #require(model.scanResult?.root)) == leaf)
        #expect(model.go(toDepth: -1) == first.id)
        let reentry = model.drill(into: first)
        #expect(reentry.map { _ in true } == nil)
        #expect(model.currentNode?.children.map(\.id) == [second.id])
        #expect(service.expandCalls.count == 3)
    }

    @Test func failedExpansionStaysInFolderAndRetryCanSucceed() async throws {
        let initial = SweepExpansionFixtures.result()
        let folder = try #require(initial.root.children.first)
        let leaf = SweepExpansionFixtures.file("lazy/recovered.txt")
        let expandedFolder = SweepExpansionFixtures.replacing(folder, children: [leaf])
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        service.expand = { _, _ in throw CocoaError(.fileReadNoPermission) }
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        await scan.value

        let failedExpansion = try #require(model.drill(into: folder, using: service))
        await failedExpansion.value
        #expect(model.currentNode?.id == folder.id)
        #expect(model.expansionError != nil)
        #expect(!model.isExpandingDirectory)

        service.expand = { scanID, _ in
            SweepScanResult(id: scanID, root: expandedFolder, coverage: initial.coverage)
        }
        let retry = try #require(model.retryDirectoryExpansion(using: service))
        await retry.value
        #expect(model.expansionError == nil)
        #expect(
            SweepExpansionFixtures.node(leaf.id, in: try #require(model.scanResult?.root)) == leaf)
        #expect(service.expandCalls.count == 2)
    }

    @Test func unsupportedExpansionReportsErrorWithoutLeavingFolder() async throws {
        let initial = SweepExpansionFixtures.result()
        let folder = try #require(initial.root.children.first)
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        await scan.value

        let expansion = try #require(model.drill(into: folder, using: service))
        await expansion.value

        #expect(model.currentNode?.id == folder.id)
        #expect(model.expansionError != nil)
        #expect(!model.isExpandingDirectory)
        #expect(service.expandCalls.count == 1)
    }

    @Test func cancellingExpansionReturnsToParentAndBlocksConcurrentWork() async throws {
        let selected = SweepExpansionFixtures.file("keep.txt")
        let initial = SweepExpansionFixtures.result(siblings: [selected])
        let folder = try #require(initial.root.children.first)
        let expandedFolder = SweepExpansionFixtures.replacing(
            folder, children: [SweepExpansionFixtures.file("lazy/late.txt")])
        let gate = SweepExpansionGate()
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        service.expand = { _, _ in
            let branch = try await gate.waitForResult()
            try Task.checkCancellation()
            return branch
        }
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        await scan.value
        model.setSelected(true, node: selected)
        let revisionBeforeExpansion = model.resultTreeRevision

        let expansion = try #require(model.drill(into: folder, using: service))
        await gate.waitUntilStarted()
        #expect(model.isExpandingDirectory)
        #expect(model.canNavigate)
        #expect(!model.canCleanSelection)

        await model.moveSelectionToTrash(using: service)
        #expect(service.prepareCalls.isEmpty)
        #expect(service.cleanCalls.isEmpty)

        model.cancelDirectoryExpansion()
        #expect(model.currentNode?.id == initial.root.id)
        #expect(model.path.isEmpty)
        #expect(model.canNavigate)
        #expect(model.isBusy)
        let repeatedExpansion = model.drill(into: folder, using: service)
        #expect(repeatedExpansion.map { _ in true } == nil)
        #expect(service.expandCalls.count == 1)

        await model.moveSelectionToTrash(using: service)
        #expect(service.prepareCalls.isEmpty)
        gate.succeed(
            with: SweepScanResult(id: initial.id, root: expandedFolder, coverage: initial.coverage))
        await expansion.value

        #expect(model.scanResult?.root == initial.root)
        #expect(model.resultTreeRevision == revisionBeforeExpansion)
        #expect(model.selectedPaths == [try #require(selected.url)])
        #expect(model.canCleanSelection)
        #expect(service.cleanCalls.isEmpty)
    }

    @Test func returningAfterServiceCommitKeepsNewBranchWithoutMovingTheUser() async throws {
        let initial = SweepExpansionFixtures.result()
        let folder = try #require(initial.root.children.first)
        let expandedFolder = SweepExpansionFixtures.replacing(
            folder, children: [SweepExpansionFixtures.file("lazy/committed.txt")])
        let gate = SweepExpansionGate()
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        // The service has committed the new credentials; cancellation cannot uncommit them.
        service.expand = { _, _ in try await gate.waitForResult() }
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value
        let expansion = try #require(model.drill(into: folder, using: service))
        await gate.waitUntilStarted()

        model.goBack()
        gate.succeed(
            with: SweepScanResult(id: initial.id, root: expandedFolder, coverage: initial.coverage))
        await expansion.value

        #expect(model.currentNode?.id == initial.root.id)
        #expect(model.currentNode?.children.first == expandedFolder)
        let repeated = model.drill(into: folder, using: service)
        #expect(repeated == nil)
        #expect(model.currentNode == expandedFolder)
        #expect(service.expandCalls.count == 1)
    }

    @Test func changingPagesKeepsTheSameSweepSessionAndItsState() async throws {
        let leaf = SweepExpansionFixtures.file("visible/item.txt")
        let folder = SweepExpansionFixtures.folder("visible", children: [leaf])
        let initial = SweepExpansionFixtures.result(folder: folder)
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        let app = AppModel(settings: AppSettings())
        app.applyModules(Set(AppModule.allCases))
        app.mainWindowIsOpen = true
        app.selection = .sweep
        let session = app.sweepModel

        let scan = session.start(.startupVolume, service: service)
        app.selection = .overview
        #expect(app.sweepModel === session)
        #expect(session.isScanning)
        await scan.value
        #expect(session.scanResult == initial)

        app.selection = .sweep
        session.drill(into: folder)
        session.setSelected(true, node: leaf)
        app.selection = .dailyTools
        #expect(app.sweepModel === session)
        #expect(session.scanResult == initial)
        #expect(session.path.map(\.id) == [folder.id])
        #expect(session.selectedPaths == [try #require(leaf.url)])
    }

    @Test func closingWindowDiscardsAnInFlightSweepSession() async throws {
        let initial = SweepExpansionFixtures.result()
        let service = FakeSweepService()
        service.holdsScanOpen = true
        service.scanEvents = [
            .progress(
                SweepScanProgress(
                    usage: SweepUsage(allocated: 4, logical: 5), items: 2, partialRoot: initial.root
                ))
        ]
        let app = AppModel(settings: AppSettings())
        app.applyModules(Set(AppModule.allCases))
        app.mainWindowIsOpen = true
        let oldSession = app.sweepModel
        let (previewEvents, previewSignal) = AsyncStream<Void>.makeStream()
        var previewCalls = previewEvents.makeAsyncIterator()
        let observation = oldSession.$scanRoot.sink { preview in
            if preview != nil { _ = previewSignal.yield(()) }
        }
        defer { observation.cancel() }
        let scan = oldSession.start(.startupVolume, service: service)
        _ = await previewCalls.next()
        #expect(oldSession.scanRoot == initial.root)
        #expect(oldSession.isScanning)

        app.mainWindowIsOpen = false
        #expect(app.sweepModel !== oldSession)
        #expect(!oldSession.isScanning)
        #expect(oldSession.scanResult == nil)
        #expect(oldSession.scanRoot == nil)
        #expect(oldSession.scanProgress == nil)
        service.finishScan()
        await scan.value
    }

    @Test func disablingSweepDiscardsTheFinishedTreeAndSelection() async throws {
        let leaf = SweepExpansionFixtures.file("visible/item.txt")
        let folder = SweepExpansionFixtures.folder("visible", children: [leaf])
        let initial = SweepExpansionFixtures.result(folder: folder)
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        let app = AppModel(settings: AppSettings())
        app.applyModules(Set(AppModule.allCases))
        app.mainWindowIsOpen = true
        app.selection = .sweep
        let oldSession = app.sweepModel
        let scan = oldSession.start(.startupVolume, service: service)
        await scan.value
        oldSession.drill(into: folder)
        oldSession.setSelected(true, node: leaf)
        #expect(oldSession.scanResult == initial)
        #expect(!oldSession.path.isEmpty)
        #expect(!oldSession.selectedPaths.isEmpty)

        app.applyModules(Set(AppModule.allCases).subtracting([.sweep]))

        #expect(app.sweepModel !== oldSession)
        #expect(oldSession.scanResult == nil)
        #expect(oldSession.path.isEmpty)
        #expect(oldSession.selectedPaths.isEmpty)
        #expect(oldSession.scanRoot == nil)
        #expect(oldSession.scanProgress == nil)
    }
    @Test func closingWindowDuringTrashBatchPreservesUndo() async throws {
        try await expectTrashBatchToSurviveLifecycleChange(.closingWindow)
    }

    @Test func disablingSweepDuringTrashBatchPreservesUndo() async throws {
        try await expectTrashBatchToSurviveLifecycleChange(.disablingSweep)
    }

    private func expectTrashBatchToSurviveLifecycleChange(
        _ interruption: SweepLifecycleInterruption
    ) async throws {
        let leaf = SweepExpansionFixtures.file("visible/item.txt")
        let folder = SweepExpansionFixtures.folder("visible", children: [leaf])
        let initial = SweepExpansionFixtures.result(folder: folder)
        let service = FakeSweepService()
        service.scanEvents = [.finished(initial)]
        let batchGate = FakeSweepBatchGate()
        service.cleanBatchGate = batchGate
        let app = AppModel(settings: AppSettings())
        app.applyModules(Set(AppModule.allCases))
        app.mainWindowIsOpen = true
        app.selection = .sweep
        let session = app.sweepModel

        let scan = session.start(.startupVolume, service: service)
        await scan.value
        session.drill(into: folder)
        session.setSelected(true, node: leaf)
        let itemURL = try #require(leaf.url)
        #expect(session.scanResult == initial)
        #expect(session.selectedPaths == [itemURL])

        #expect(session.path.map(\.id) == [folder.id])
        let trash = Task { await session.moveSelectionToTrash(using: service) }
        await batchGate.waitUntilStarted()
        #expect(session.isBusy)
        #expect(session.batchResult == nil)

        switch interruption {
        case .closingWindow:
            app.mainWindowIsOpen = false
        case .disablingSweep:
            app.applyModules(Set(AppModule.allCases).subtracting([.sweep]))
        }
        #expect(session.isBusy)

        batchGate.release()
        await trash.value

        #expect(app.sweepModel === session)
        #expect(session.scanResult == nil)
        #expect(session.scanRoot == nil)
        #expect(session.path.isEmpty)
        #expect(session.selectedPaths.isEmpty)
        #expect(session.lastBatchKind == .trash)
        #expect(session.batchResult?.items.map(\.url) == [itemURL])
        #expect(session.batchResult?.items.map(\.outcome) == [.trashed])
        let receipt = try #require(session.undoReceipt)
        #expect(session.batchResult?.undoReceipt == receipt)

        switch interruption {
        case .closingWindow:
            app.mainWindowIsOpen = true
        case .disablingSweep:
            app.applyModules(Set(AppModule.allCases))
        }
        app.selection = .sweep
        #expect(app.sweepModel === session)

        await session.undo(using: service)

        #expect(service.undoCalls == [receipt])
        #expect(session.lastBatchKind == .undo)
        #expect(session.batchResult?.items.map(\.url) == [itemURL])
        #expect(session.batchResult?.items.map(\.outcome) == [.restored])
        #expect(session.undoReceipt == nil)
        #expect(!session.removedPaths.contains(itemURL))
    }

    private enum SweepLifecycleInterruption {
        case closingWindow
        case disablingSweep
    }

}

private final class SweepExpansionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var hasStarted = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var resultWaiter: CheckedContinuation<SweepScanResult, Error>?

    func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            let shouldResume = lock.withLock {
                if hasStarted { return true }
                startWaiter = continuation
                return false
            }
            if shouldResume { continuation.resume() }
        }
    }

    func waitForResult() async throws -> SweepScanResult {
        try await withCheckedThrowingContinuation { continuation in
            let waiter = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                hasStarted = true
                resultWaiter = continuation
                defer { startWaiter = nil }
                return startWaiter
            }
            waiter?.resume()
        }
    }

    func succeed(with result: SweepScanResult) {
        let continuation = lock.withLock { () -> CheckedContinuation<SweepScanResult, Error>? in
            defer { resultWaiter = nil }
            return resultWaiter
        }
        continuation?.resume(returning: result)
    }
}

private enum SweepExpansionFixtures {
    static let base = URL(fileURLWithPath: "/sweep-expansion", isDirectory: true)

    static func folder(_ relativePath: String, children: [SweepNode] = []) -> SweepNode {
        let url = URL(fileURLWithPath: base.path + "/" + relativePath, isDirectory: true)
        return SweepNode(
            id: .item(url), name: url.lastPathComponent, kind: .folder,
            usage: SweepUsage(allocated: 100, logical: 100), children: children,
            category: .cache, safety: .safe)
    }

    static func file(_ relativePath: String) -> SweepNode {
        let url = URL(fileURLWithPath: base.path + "/" + relativePath)
        return SweepNode(
            id: .item(url), name: url.lastPathComponent,
            usage: SweepUsage(allocated: 10, logical: 10), category: .cache, safety: .safe)
    }

    static func result(folder: SweepNode? = nil, siblings: [SweepNode] = []) -> SweepScanResult {
        let selectedFolder = folder ?? Self.folder("lazy")
        let root = SweepNode(
            id: .item(base), name: "Fixture", kind: .folder, usage: nil, isComplete: false,
            children: [selectedFolder] + siblings, category: .other, safety: .protectedReadOnly)
        return SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
    }

    static func replacing(_ node: SweepNode, children: [SweepNode]) -> SweepNode {
        SweepNode(
            id: node.id, name: node.name, kind: node.kind, usage: node.usage,
            isComplete: node.isComplete, itemCount: node.itemCount, children: children,
            owner: node.owner, category: node.category, safety: node.safety,
            isTrashOnly: node.isTrashOnly, protectionReason: node.protectionReason)
    }

    static func node(_ id: SweepNode.ID, in root: SweepNode) -> SweepNode? {
        if root.id == id { return root }
        for child in root.children {
            if let match = node(id, in: child) { return match }
        }
        return nil
    }
}
