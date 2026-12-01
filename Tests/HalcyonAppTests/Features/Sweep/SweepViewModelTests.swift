import Foundation
import Combine
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite @MainActor struct SweepViewModelTests {
    private func scanned(_ model: SweepViewModel, service: FakeSweepService, result: SweepScanResult? = nil) async {
        let value = result ?? SweepFixtures.result()
        service.scanEvents = [.progress(SweepFixtures.progress), .finished(value)]
        await model.start(.startupVolume, service: service).value
    }
    private func progress(root: SweepNode, cachedAt: Date? = nil) -> SweepScanProgress {
        SweepScanProgress(usage: SweepUsage(allocated: 1, logical: 1), items: 1,
                          partialRoot: root, cachedAt: cachedAt)
    }
    private func expectShallowPreview(_ previewRoot: SweepNode?, matches source: SweepNode) throws {
        let root = try #require(previewRoot)
        #expect(root.id == source.id)
        #expect(root.usage == source.usage)
        #expect(root.children.map(\.id) == source.children.map(\.id))
        #expect(root.children.map(\.usage) == source.children.map(\.usage))
        #expect(root.children.map { $0.children.map(\.id) } == source.children.map { $0.children.map(\.id) })
        #expect(root.children.map { $0.children.map(\.usage) } == source.children.map { $0.children.map(\.usage) })
        #expect(root.children.allSatisfy { $0.children.allSatisfy { $0.children.isEmpty } })
    }

    @Test func explorerDrillBackAndBreadcrumbDepth() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let root = try #require(model.currentNode)
        let users = try #require(SweepFixtures.node("Users/serein", in: root))
        model.drill(into: users)
        #expect(model.path.map(\.name) == ["serein"])
        let library = try #require(SweepFixtures.node("Users/serein/Library", in: root))
        model.drill(into: library)
        #expect(model.currentNode == library)
        model.goBack()
        #expect(model.currentNode == users)
        model.drill(into: library)
        model.go(toDepth: -1)
        #expect(model.path.isEmpty)
        #expect(model.currentNode == root)
    }

    @Test func selectingAncestorReplacesDescendantAndCoveredStateIsReported() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let root = try #require(model.scanResult?.root)
        let derived = try #require(SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData", in: root))
        let build = try #require(SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData/Build", in: root))
        model.setSelected(true, node: build)
        model.setSelected(true, node: derived)
        #expect(model.selectedPaths == [try #require(derived.url)])
        #expect(model.selectedItems.map(\.name) == ["DerivedData"])
        #expect(model.selectionState(for: build) == .coveredByAncestor)
    }

    @Test func protectedIncompleteAndAggregateNodesCannotBeSelected() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let root = try #require(model.scanResult?.root)
        let mail = try #require(SweepFixtures.node("Users/serein/Library/Mail", in: root))
        let system = try #require(SweepFixtures.node("System", in: root))
        let aggregate = try #require(root.children.first { if case .aggregate = $0.id { true } else { false } })
        let incomplete = SweepNode(id: .item(SweepFixtures.url("test/incomplete")), name: "partial",
                                  usage: SweepUsage(allocated: 10, logical: 20), isComplete: false,
                                  category: .cache, safety: .safe)
        let unknown = SweepNode(id: .item(SweepFixtures.url("test/unknown")), name: "unknown",
                                usage: nil, isComplete: true, category: .cache, safety: .safe)
        #expect(model.selectionState(for: mail) == .unavailable(.protected))
        #expect(model.selectionState(for: system) == .unavailable(.protected))
        #expect(model.selectionState(for: aggregate) == .unavailable(.aggregate))
        #expect(model.selectionState(for: incomplete) == .unavailable(.incomplete))
        model.setSelected(true, node: mail)
        model.setSelected(true, node: aggregate)
        model.setSelected(true, node: incomplete)
        #expect(model.selectedPaths.isEmpty)
        model.setSelected(true, node: unknown)
        #expect(model.selectionSummary.isLowerBound)
    }

    @Test func selectionLimitIsEnforced() async {
        let model = SweepViewModel()
        let service = FakeSweepService()
        let root = SweepFixtures.result()
        service.scanEvents = [.finished(root)]
        await model.start(.startupVolume, service: service).value
        for index in 0..<(SweepViewModel.selectionLimit + 1) {
            let url = SweepFixtures.url("many/item-\(index)")
            let node = SweepNode(id: .item(url), name: "item-\(index)", usage: SweepUsage(allocated: 1, logical: 1),
                                 category: .cache, safety: .safe)
            model.setSelected(true, node: node)
        }
        #expect(model.selectedPaths.count == SweepViewModel.selectionLimit)
        let extra = SweepNode(id: .item(SweepFixtures.url("many/item-1024")), name: "extra",
                              usage: SweepUsage(allocated: 1, logical: 1), category: .cache, safety: .safe)
        #expect(model.selectionState(for: extra) == .limitReached)
    }

    @Test func trashAndUndoUpdateRemovedPaths() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let node = try #require(SweepFixtures.node("Users/serein/Downloads/notes.txt", in: model.scanResult!.root))
        model.setSelected(true, node: node)
        await model.moveSelectionToTrash(using: service)
        let url = try #require(node.url)
        #expect(model.removedPaths.contains(url))
        #expect(model.lastBatchKind == .trash)
        await model.undo(using: service)
        #expect(!model.removedPaths.contains(url))
        #expect(model.lastBatchKind == .undo)
    }

    @Test func dismissingDirectDeletionPromptNeverCleans() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let node = try #require(SweepFixtures.node("Users/serein/Downloads/notes.txt", in: model.scanResult!.root))
        model.setSelected(true, node: node)
        await model.requestDirectDeletion(using: service)
        #expect(model.pendingDirectDeletion?.items.map(\.id) == [try #require(node.url)])
        model.dismissDirectDeletion()
        #expect(service.cleanCalls.isEmpty)
        #expect(model.pendingDirectDeletion == nil)
    }

    @Test func trashRecoverySummaryDistinguishesAllFinderOnlyAndMixedBatches() async throws {
        let taggedModel = SweepViewModel()
        let taggedService = FakeSweepService()
        await scanned(taggedModel, service: taggedService, result: SweepFixtures.realisticResult())
        let taggedRoot = try #require(taggedModel.scanResult?.root)
        let notes = try #require(SweepFixtures.node("Users/serein/Downloads/Notes", in: taggedRoot))
        let installer = try #require(SweepFixtures.node("Users/serein/Downloads/Installer.pkg", in: taggedRoot))
        let taggedURLs: Set<URL> = [try #require(notes.url), try #require(installer.url)]
        taggedService.finderOnlyRestore = { taggedURLs.contains($0) }
        taggedModel.setSelected(true, nodes: [notes, installer])
        await taggedModel.moveSelectionToTrash(using: taggedService)

        let taggedSummary = taggedModel.trashRecoverySummary
        #expect(taggedSummary.trashedItemCount == 2)
        #expect(taggedSummary.finderOnlyRestoreCount == 2)
        #expect(taggedSummary.allTrashedItemsRequireFinderRestore)

        let mixedModel = SweepViewModel()
        let mixedService = FakeSweepService()
        await scanned(mixedModel, service: mixedService, result: SweepFixtures.realisticResult())
        let mixedRoot = try #require(mixedModel.scanResult?.root)
        let finderOnly = try #require(SweepFixtures.node("Users/serein/Downloads/Project.tar.gz", in: mixedRoot))
        let undoable = try #require(SweepFixtures.node("Users/serein/Downloads/macOS Tahoe Installer.dmg", in: mixedRoot))
        let finderOnlyURL = try #require(finderOnly.url)
        mixedService.finderOnlyRestore = { $0 == finderOnlyURL }
        mixedModel.setSelected(true, nodes: [finderOnly, undoable])
        await mixedModel.moveSelectionToTrash(using: mixedService)

        let mixedSummary = mixedModel.trashRecoverySummary
        #expect(mixedSummary.trashedItemCount == 2)
        #expect(mixedSummary.finderOnlyRestoreCount == 1)
        #expect(!mixedSummary.allTrashedItemsRequireFinderRestore)
        #expect(mixedModel.batchResult?.undoReceipt != nil)
    }

    @Test func newScanResetsSelectionAndExplorer() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let root = try #require(model.scanResult?.root)
        model.drill(into: try #require(SweepFixtures.node("Users/serein", in: root)))
        model.setSelected(true, node: try #require(SweepFixtures.node("Users/serein/Downloads/notes.txt", in: root)))
        let newer = SweepFixtures.result()
        await scanned(model, service: service, result: newer)
        #expect(model.path.isEmpty)
        #expect(model.selectedPaths.isEmpty)
        #expect(model.selectedItems.isEmpty)
        #expect(model.scanResult?.id == newer.id)
    }

    @Test func goBackReturnsExitedFolderAndStopsAtRoot() async throws {
        let model = SweepViewModel()
        await scanned(model, service: FakeSweepService(), result: SweepFixtures.realisticResult())
        let root = try #require(model.currentNode)
        let users = try #require(SweepFixtures.node("Users", in: root))
        let home = try #require(SweepFixtures.node("Users/serein", in: root))
        model.drill(into: users)
        model.drill(into: home)

        let exitedHome = model.goBack()
        #expect(exitedHome == home.id)
        #expect(model.currentNode == users)
        let exitedUsers = model.goBack()
        #expect(exitedUsers == users.id)
        #expect(model.currentNode == root)
        #expect(model.goBack() == nil)
    }

    @Test func breadcrumbReturnsChildThatLeadsBackToOriginalLocation() async throws {
        let model = SweepViewModel()
        await scanned(model, service: FakeSweepService(), result: SweepFixtures.realisticResult())
        let root = try #require(model.currentNode)
        let users = try #require(SweepFixtures.node("Users", in: root))
        let home = try #require(SweepFixtures.node("Users/serein", in: root))
        let library = try #require(SweepFixtures.node("Users/serein/Library", in: root))
        model.drill(into: users)
        model.drill(into: home)
        model.drill(into: library)

        #expect(model.go(toDepth: 2) == nil)
        #expect(model.currentNode == library)
        let fromUsers = model.go(toDepth: 0)
        #expect(fromUsers == home.id)
        #expect(model.currentNode == users)
        let fromRoot = model.go(toDepth: -1)
        #expect(fromRoot == users.id)
        #expect(model.currentNode == root)
    }

    @Test func scanTimestampsBracketTheCompletedResult() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        let result = SweepFixtures.realisticResult()
        service.scanEvents = [.finished(result)]
        let scan = model.start(.startupVolume, service: service)
        let started = try #require(model.scanStartedAt)
        #expect(model.resultDate == nil)

        await scan.value

        #expect(model.scanResult?.id == result.id)
        #expect(model.scanStartedAt == started)
        let finished = try #require(model.resultDate)
        #expect(finished >= started)
    }
    @Test func scanPreviewIsReadOnlyUntilScanCompletes() async throws {
        let result = SweepFixtures.result()
        let node = try #require(SweepFixtures.node("Users/serein/Downloads/notes.txt", in: result.root))
        let service = ControlledSweepService()
        let (clockEvents, clockSignal) = AsyncStream<Void>.makeStream()
        var clockCalls = clockEvents.makeAsyncIterator()
        let model = SweepViewModel(now: {
            _ = clockSignal.yield(())
            return ContinuousClock.now
        })
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: result.root)))
        _ = await clockCalls.next()
        try expectShallowPreview(model.scanPreview?.root, matches: result.root)
        #expect(model.scanProgress?.partialRoot == nil)
        #expect(model.selectionState(for: node) == .unavailable(.preview))
        model.setSelected(true, node: node)
        #expect(model.selectedPaths.isEmpty)

        service.send(.finished(result))
        service.finish()
        await scan.value
        #expect(model.scanPreview == nil)
        #expect(model.selectionState(for: node) == .selectable)
        model.setSelected(true, node: node)
        #expect(model.selectedPaths == [try #require(node.url)])
    }

    @Test func cachedScanPreviewIsReplacedByLiveTreeAndLatestResult() async throws {
        let cachedResult = SweepFixtures.result()
        let cachedRoot = cachedResult.root
        let liveRoot = SweepNode(
            id: .item(URL(fileURLWithPath: "/preview/live", isDirectory: true)),
            name: "Live", kind: .folder, usage: SweepUsage(allocated: 2, logical: 2), safety: .safe)
        let latestResult = SweepFixtures.result()
        let cachedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let scan = model.start(.startupVolume, service: service)
        let (progressEvents, progressSignal) = AsyncStream<Void>.makeStream()
        var progressCalls = progressEvents.makeAsyncIterator()
        let progressObservation = model.$scanProgress.sink { progress in
            if progress != nil { _ = progressSignal.yield(()) }
        }
        defer { progressObservation.cancel() }
        let (previewEvents, previewSignal) = AsyncStream<(SweepNode.ID?, Date?, Int?)>.makeStream()
        var previewCalls = previewEvents.makeAsyncIterator()
        let previewObservation = model.$scanPreview.sink { preview in
            _ = previewSignal.yield((preview?.root.id, preview?.cachedAt, preview?.generation))
        }
        defer { previewObservation.cancel() }
        let initialPreview = await previewCalls.next()
        #expect(initialPreview?.0 == nil)

        service.send(.progress(progress(root: cachedRoot, cachedAt: cachedAt)))
        _ = await progressCalls.next()
        let cachedSnapshot = await previewCalls.next()
        let cachedGeneration = try #require(model.scanPreview?.generation)
        try expectShallowPreview(model.scanPreview?.root, matches: cachedRoot)
        #expect(model.scanProgress?.partialRoot == nil)
        #expect(cachedSnapshot?.0 == cachedRoot.id)
        #expect(cachedSnapshot?.1 == cachedAt)
        #expect(cachedSnapshot?.2 == cachedGeneration)
        #expect(model.isShowingCachedPreview)

        service.send(.progress(SweepScanProgress(
            usage: SweepUsage(allocated: 3, logical: 4), items: 2, partialRoot: nil,
            currentPath: "/preview/live")))
        _ = await progressCalls.next()
        #expect(model.scanProgress?.items == 2)
        #expect(model.scanProgress?.partialRoot == nil)
        try expectShallowPreview(model.scanPreview?.root, matches: cachedRoot)
        #expect(model.scanPreview?.generation == cachedGeneration)
        #expect(model.scanPreview?.cachedAt == cachedAt)

        service.send(.progress(SweepScanProgress(
            usage: SweepUsage(allocated: 5, logical: 6), items: 3, partialRoot: liveRoot,
            currentPath: "/preview/live")))
        _ = await progressCalls.next()
        let liveSnapshot = await previewCalls.next()
        #expect(model.scanProgress?.partialRoot == nil)
        #expect(model.scanPreview?.root == liveRoot)
        #expect(liveSnapshot?.0 == liveRoot.id)
        #expect(liveSnapshot?.1 == nil)
        #expect(liveSnapshot?.2 == cachedGeneration + 1)
        #expect(!model.isShowingCachedPreview)

        service.send(.finished(latestResult))
        service.finish()
        await scan.value
        let clearedSnapshot = await previewCalls.next()
        #expect(clearedSnapshot?.0 == nil)
        #expect(model.scanPreview == nil)
        #expect(model.scanResult == latestResult)
        #expect(model.scanProgress?.partialRoot == nil)
    }

    @Test func liveScanPreviewIsThrottledByInjectedClock() async throws {
        let result = SweepFixtures.result()
        let firstRoot = SweepNode(
            id: .item(URL(fileURLWithPath: "/preview/first", isDirectory: true)),
            name: "First", kind: .folder, usage: SweepUsage(allocated: 1, logical: 1), safety: .safe)
        let secondRoot = SweepNode(
            id: .item(URL(fileURLWithPath: "/preview/second", isDirectory: true)),
            name: "Second", kind: .folder, usage: SweepUsage(allocated: 2, logical: 2), safety: .safe)
        let service = ControlledSweepService()
        let (clockEvents, clockSignal) = AsyncStream<Void>.makeStream()
        var clockCalls = clockEvents.makeAsyncIterator()
        let initialInstant = ContinuousClock.now
        var instantIndex = 0
        let model = SweepViewModel(now: {
            _ = clockSignal.yield(())
            defer { instantIndex += 1 }
            return initialInstant.advanced(by: instantIndex == 0 ? .seconds(0) : .milliseconds(500))
        })
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: firstRoot)))
        _ = await clockCalls.next()
        let firstGeneration = try #require(model.scanPreview?.generation)
        #expect(model.scanPreview?.root == firstRoot)

        service.send(.progress(progress(root: secondRoot)))
        _ = await clockCalls.next()
        #expect(model.scanPreview?.root == firstRoot)
        #expect(model.scanPreview?.generation == firstGeneration)

        service.send(.finished(result))
        service.finish()
        await scan.value
    }

    @Test func trashOnlySelectionBlocksDirectDeletionButOrdinarySelectionPrompts() async throws {
        let rootURL = URL(fileURLWithPath: "/sweep-selection-fixture", isDirectory: true)
        let trashOnly = SweepNode(
            id: .item(rootURL.appendingPathComponent("app-data")), name: "App Data",
            usage: SweepUsage(allocated: 10, logical: 10), safety: .safe, isTrashOnly: true)
        let ordinary = SweepNode(
            id: .item(rootURL.appendingPathComponent("cache")), name: "Cache",
            usage: SweepUsage(allocated: 20, logical: 20), safety: .safe)
        let root = SweepNode(id: .item(rootURL), name: "Fixture", kind: .folder, usage: nil,
                             children: [trashOnly, ordinary], safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value

        model.setSelected(true, node: trashOnly)
        #expect(!model.canDeleteDirectly)
        #expect(model.selectionSummary.trashOnlyCount == 1)
        await model.requestDirectDeletion(using: service)
        #expect(model.pendingDirectDeletion == nil)

        model.clearSelection()
        model.setSelected(true, node: ordinary)
        #expect(model.canDeleteDirectly)
        await model.requestDirectDeletion(using: service)
        #expect(model.pendingDirectDeletion != nil)
    }

    @Test func directDeletionPromptListsFiveRootsAndMarksUnknownSize() async throws {
        let rootURL = URL(fileURLWithPath: "/sweep-deletion-prompt-fixture", isDirectory: true)
        let descendants = (0..<3).map { index in
            SweepNode(id: .item(rootURL.appendingPathComponent("folder/child-\(index)")),
                      name: "Child \(index)", usage: nil, safety: .safe)
        }
        let folder = SweepNode(id: .item(rootURL.appendingPathComponent("folder", isDirectory: true)),
                               name: "Folder", kind: .folder, usage: nil, children: descendants, safety: .safe)
        let otherRoots = (0..<6).map { index in
            SweepNode(id: .item(rootURL.appendingPathComponent("item-\(index)")),
                      name: "Item \(index)", usage: nil, safety: .safe)
        }
        let roots = [folder] + otherRoots
        let root = SweepNode(id: .item(rootURL), name: "Fixture", kind: .folder, usage: nil,
                             children: roots, safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value

        model.setSelected(true, nodes: roots)
        await model.requestDirectDeletion(using: service)
        let prompt = try #require(model.pendingDirectDeletion)
        #expect(prompt.count == 7)
        #expect(prompt.unlistedRootCount == 2)
        #expect(prompt.listedItems.count == 5)
        #expect(!prompt.isSizeKnown)
    }
}

private final class ControlledSweepService: SweepService, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<SweepScanEvent, Error>.Continuation?
    private var pendingEvents: [SweepScanEvent] = []

    var availability: ModuleBackendAvailability = .ready

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        AsyncThrowingStream { continuation in
            let buffered = lock.withLock { () -> [SweepScanEvent] in
                self.continuation = continuation
                defer { pendingEvents = [] }
                return pendingEvents
            }
            for event in buffered { _ = continuation.yield(event) }
        }
    }

    func send(_ event: SweepScanEvent) {
        let continuation = lock.withLock { () -> AsyncThrowingStream<SweepScanEvent, Error>.Continuation? in
            guard let continuation else {
                pendingEvents.append(event)
                return nil
            }
            return continuation
        }
        if let continuation { _ = continuation.yield(event) }
    }

    func finish() {
        let continuation = lock.withLock { () -> AsyncThrowingStream<SweepScanEvent, Error>.Continuation? in
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.finish()
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        throw SweepFailure.notScanned
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        throw SweepFailure.notScanned
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        throw SweepFailure.notScanned
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        throw SweepFailure.notScanned
    }
}
