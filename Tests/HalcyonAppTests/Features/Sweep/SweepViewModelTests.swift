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

    @Test func workspaceUndoWaitsForFullDiskAccessAfterDeniedRestore() async throws {
        var fullDiskAccessAllowed = false
        let model = SweepViewModel(fullDiskAccessProbe: { fullDiskAccessAllowed })
        let service = FakeSweepService()
        await scanned(model, service: service)
        let node = try #require(SweepFixtures.node(
            "Users/serein/Downloads/notes.txt", in: model.scanResult!.root))
        let url = try #require(node.url)
        let receipt = SweepUndoReceipt(id: UUID())
        model.setSelected(true, node: node)
        service.cleanBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: url, outcome: .trashed)],
            undoReceipt: receipt)
        await model.moveSelectionToTrash(using: service)

        let deniedLocation = URL(fileURLWithPath: "/Users/test/.Trash")
        service.undoBatchResult = SweepBatchResult(
            items: [
                SweepBatchItemResult(
                    url: url, outcome: .failed(.trashAccessDenied(location: deniedLocation))),
            ],
            undoReceipt: receipt)
        await model.undo(using: service)
        #expect(service.undoCalls.count == 1)
        #expect(model.batchResult?.trashAccessDeniedLocations == [deniedLocation])

        let outcome = SweepWorkspaceOutcome(
            trashedCount: 1, failedCount: 1, skippedCount: 0, reclaimedBytes: 1,
            errorMessage: nil, undoReceipt: receipt,
            trashAccessDeniedLocations: [deniedLocation])
        #expect(!model.features.canUndo(outcome, model: model))
        service.undoBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: url, outcome: .restored)],
            undoReceipt: nil)
        await model.undo(using: service)
        #expect(service.undoCalls.count == 1)
        #expect(model.batchResult?.trashAccessDeniedLocations == [deniedLocation])

        fullDiskAccessAllowed = true
        #expect(model.features.canUndo(outcome, model: model))
        await model.undo(using: service)
        #expect(service.undoCalls.count == 2)
        #expect(model.batchResult?.items.first?.outcome == .restored)
    }


    @Test func finderOnlyTrashBatchClearsPreviousUndoReceipt() async throws {
        let result = SweepFixtures.realisticResult()
        let first = try #require(SweepFixtures.node(
            "Users/serein/Downloads/macOS Tahoe Installer.dmg", in: result.root))
        let second = try #require(SweepFixtures.node(
            "Users/serein/Downloads/Project.tar.gz", in: result.root))
        let firstURL = try #require(first.url)
        let secondURL = try #require(second.url)
        let previousReceipt = SweepUndoReceipt(id: UUID())
        let base = FakeSweepService()
        base.root = result.root
        base.scanEvents = [.finished(result)]
        let service = SweepReceiptSequenceService(base: base, results: [
            SweepBatchResult(
                items: [SweepBatchItemResult(url: firstURL, outcome: .trashed)],
                undoReceipt: previousReceipt),
            SweepBatchResult(
                items: [SweepBatchItemResult(
                    url: secondURL, outcome: .trashed, canRestoreInFinderOnly: true)],
                undoReceipt: nil),
        ])
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value

        model.setSelected(true, node: first)
        await model.moveSelectionToTrash(using: service)
        #expect(model.undoReceipt == previousReceipt)

        model.setSelected(true, node: second)
        await model.moveSelectionToTrash(using: service)
        #expect(model.batchResult?.items.map(\.canRestoreInFinderOnly) == [true])
        #expect(model.undoReceipt == nil)
    }

    @Test func actionErrorsCanBeDismissedAndClearedByTheNextOperation() async throws {
        let model = SweepViewModel()
        let service = FakeSweepService()
        await scanned(model, service: service)
        let node = try #require(SweepFixtures.node(
            "Users/serein/Downloads/notes.txt", in: model.scanResult!.root))
        model.setSelected(true, node: node)
        let failingService = ControlledSweepService()

        await model.moveSelectionToTrash(using: failingService)
        #expect(model.actionError == SweepFailure.notScanned.userMessage)
        model.dismissActionError()
        #expect(model.actionError == nil)

        await model.moveSelectionToTrash(using: failingService)
        #expect(model.actionError == SweepFailure.notScanned.userMessage)
        await model.moveSelectionToTrash(using: service)
        #expect(model.actionError == nil)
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
        #expect(!model.canGoBack)
        let users = try #require(SweepFixtures.node("Users", in: root))
        let home = try #require(SweepFixtures.node("Users/serein", in: root))
        model.drill(into: users)
        model.drill(into: home)
        #expect(model.canGoBack)

        let exitedHome = model.goBack()
        #expect(exitedHome == home.id)
        #expect(model.currentNode == users)
        let exitedUsers = model.goBack()
        #expect(exitedUsers == users.id)
        #expect(model.currentNode == root)
        #expect(!model.canGoBack)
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
    @Test func scanningSpaceNavigationCallsFocusAndStaysReadOnly() async throws {
        let result = SweepFixtures.realisticResult()
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let rootObservation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        defer { rootObservation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: result.root)))
        let root = await roots.next()
        #expect(root?.id == result.root.id)
        #expect(model.canNavigate)
        let installer = try #require(
            SweepFixtures.node("Users/serein/Downloads/macOS Tahoe Installer.dmg", in: result.root))
        #expect(model.selectionState(for: installer) == .unavailable(.preview))
        model.setSelected(true, node: installer)
        #expect(model.selectedPaths.isEmpty)

        let users = try #require(SweepFixtures.node("Users", in: result.root))
        model.drill(into: users)
        #expect(model.path.map(\.id) == [users.id])
        #expect(model.scanFocusURL == users.url)
        #expect(service.focusCalls == [nil, users.url])
        #expect(model.canGoBack)
        #expect(model.goBack() == users.id)
        #expect(model.scanFocusURL == nil)
        #expect(service.focusCalls == [nil, users.url, nil])
        #expect(!model.canGoBack)

        service.send(.finished(result))
        service.finish()
        await scan.value
        #expect(model.scanResult == result)
    }

    @Test func partialTreeRefreshAndCompletionPreserveTheCurrentPath() async throws {
        let initial = SweepFixtures.realisticResult()
        func refreshed(_ node: SweepNode) -> SweepNode {
            let children = node.children.map(refreshed)
            let usage = node.usage.map {
                SweepUsage(allocated: $0.allocated + 1, logical: $0.logical + 1)
            }
            return SweepNode(
                id: node.id, name: node.name, kind: node.kind, usage: usage,
                isComplete: node.isComplete, itemCount: node.itemCount, children: children,
                owner: node.owner, category: node.category, safety: node.safety,
                isTrashOnly: node.isTrashOnly, protectionReason: node.protectionReason)
        }
        let updatedRoot = refreshed(initial.root)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let observation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        defer { observation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: initial.root)))
        _ = await roots.next()
        let users = try #require(SweepFixtures.node("Users", in: initial.root))
        let home = try #require(SweepFixtures.node("Users/serein", in: initial.root))
        model.drill(into: users)
        model.drill(into: home)
        #expect(model.path.map(\.id) == [users.id, home.id])

        service.send(.progress(progress(root: updatedRoot)))
        let refreshedRootEvent = await roots.next()
        #expect(refreshedRootEvent == updatedRoot)
        #expect(model.path.map(\.id) == [users.id, home.id])
        let updatedHome = try #require(SweepFixtures.node("Users/serein", in: updatedRoot))
        #expect(model.currentNode == updatedHome)

        let finalResult = SweepScanResult(
            id: initial.id, root: updatedRoot, coverage: initial.coverage)
        service.send(.finished(finalResult))
        service.finish()
        await scan.value
        #expect(model.path.map(\.id) == [users.id, home.id])
        #expect(model.currentNode == updatedHome)
        #expect(model.canGoBack)
    }
    @Test func scanningIntoUnmaterializedFolderExpandsAfterCompletion() async throws {
        let rootURL = URL(fileURLWithPath: "/progressive-auto", isDirectory: true)
        let directoryURL = rootURL.appendingPathComponent("Deferred", isDirectory: true)
        let fileURL = directoryURL.appendingPathComponent("item.txt")
        let item = SweepNode(
            id: .item(fileURL), name: "item.txt", kind: .file,
            usage: SweepUsage(allocated: 1, logical: 1), isComplete: true, safety: .safe)
        let directory = SweepNode(
            id: .item(directoryURL), name: "Deferred", kind: .folder,
            usage: SweepUsage(allocated: 2, logical: 2), isComplete: false,
            itemCount: 2, children: [], safety: .safe)
        let root = SweepNode(
            id: .item(rootURL), name: "Root", kind: .folder,
            usage: SweepUsage(allocated: 3, logical: 3), isComplete: false,
            itemCount: 3, children: [directory], safety: .protectedReadOnly)
        let resultID = UUID()
        let coverage = SweepFixtures.result().coverage
        let finishedResult = SweepScanResult(id: resultID, root: root, coverage: coverage)
        let expandedDirectory = SweepNode(
            id: directory.id, name: directory.name, kind: directory.kind, usage: directory.usage,
            isComplete: true, itemCount: 2, children: [item], safety: directory.safety)
        let expansionResult = SweepScanResult(
            id: resultID, root: expandedDirectory, coverage: coverage)
        let service = ControlledSweepService()
        service.expansion = expansionResult
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let rootObservation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        let (expandedResults, expandedSignal) = AsyncStream<SweepScanResult>.makeStream()
        var results = expandedResults.makeAsyncIterator()
        let phaseObservation = model.$phase.sink { phase in
            guard case .finished(let result) = phase,
                  result.root.children.first(where: { $0.id == directory.id })?.children.isEmpty == false
            else { return }
            _ = expandedSignal.yield(result)
        }
        defer {
            phaseObservation.cancel()
            rootObservation.cancel()
        }

        let scan = model.start(.startupVolume, service: service)
        service.send(.progress(progress(root: root)))
        _ = await roots.next()
        model.drill(into: directory)
        #expect(model.isScanning)
        #expect(model.path.map(\.id) == [directory.id])
        #expect(service.expandCalls.isEmpty)

        service.send(.finished(finishedResult))
        service.finish()
        await scan.value
        let expanded = await results.next()

        #expect(service.expandCalls == [directory.id])
        #expect(expanded?.root.children.first?.children.map(\.id) == [item.id])
        #expect(model.scanResult?.root.children.first?.children.map(\.id) == [item.id])
    }

    private func pathReconciliationFixture(parentIsComplete: Bool) -> (
        root: SweepNode,
        users: SweepNode,
        home: SweepNode,
        refreshedRoot: SweepNode,
        remainingUsers: SweepNode,
        usersURL: URL,
        homeURL: URL
    ) {
        let rootURL = URL(fileURLWithPath: "/progressive", isDirectory: true)
        let usersURL = rootURL.appendingPathComponent("Users", isDirectory: true)
        let homeURL = usersURL.appendingPathComponent("Home", isDirectory: true)
        let home = SweepNode(
            id: .item(homeURL), name: "Home", kind: .folder,
            usage: SweepUsage(allocated: 2, logical: 2), isComplete: false, safety: .safe)
        let users = SweepNode(
            id: .item(usersURL), name: "Users", kind: .folder,
            usage: SweepUsage(allocated: 3, logical: 3), isComplete: parentIsComplete,
            children: [home], safety: .safe)
        let root = SweepNode(
            id: .item(rootURL), name: "Root", kind: .folder,
            usage: SweepUsage(allocated: 4, logical: 4), isComplete: false,
            children: [users], safety: .protectedReadOnly)
        let remainingUsers = SweepNode(
            id: users.id, name: users.name, kind: users.kind, usage: users.usage,
            isComplete: parentIsComplete, children: [], owner: users.owner,
            category: users.category, safety: users.safety, isTrashOnly: users.isTrashOnly,
            protectionReason: users.protectionReason)
        let refreshedRoot = SweepNode(
            id: root.id, name: root.name, kind: root.kind, usage: root.usage,
            isComplete: false, children: [remainingUsers], owner: root.owner,
            category: root.category, safety: root.safety, isTrashOnly: root.isTrashOnly,
            protectionReason: root.protectionReason)
        return (root, users, home, refreshedRoot, remainingUsers, usersURL, homeURL)
    }

    @Test func disappearingPartialNodeFallsBackToNearestAncestorAndRefocuses() async throws {
        let fixture = pathReconciliationFixture(parentIsComplete: true)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let observation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        defer { observation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: fixture.root)))
        _ = await roots.next()
        model.drill(into: fixture.users)
        model.drill(into: fixture.home)
        #expect(model.path.map(\.id) == [fixture.users.id, fixture.home.id])

        service.send(.progress(progress(root: fixture.refreshedRoot)))
        _ = await roots.next()
        #expect(model.path.map(\.id) == [fixture.users.id])
        #expect(model.currentNode == fixture.remainingUsers)
        #expect(model.scanFocusURL == fixture.usersURL)
        #expect(service.focusCalls.last == fixture.usersURL)

        model.cancelScan()
        #expect(model.path.isEmpty)
        service.finish()
        await scan.value
    }

    @Test func incompleteParentPreservesMissingPathUntilFinalTree() async throws {
        let fixture = pathReconciliationFixture(parentIsComplete: false)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let observation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        defer { observation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: fixture.root)))
        _ = await roots.next()
        model.drill(into: fixture.users)
        model.drill(into: fixture.home)
        service.send(.progress(progress(root: fixture.refreshedRoot)))
        _ = await roots.next()

        #expect(model.path.map(\.id) == [fixture.users.id, fixture.home.id])
        #expect(model.currentNode == fixture.home)
        #expect(model.scanFocusURL == fixture.homeURL)
        #expect(service.focusCalls.last == fixture.homeURL)

        let finalResult = SweepScanResult(
            id: UUID(), root: fixture.refreshedRoot, coverage: SweepScanCoverage())
        service.send(.finished(finalResult))
        service.finish()
        await scan.value
        #expect(model.path.map(\.id) == [fixture.users.id])
        #expect(model.currentNode == fixture.remainingUsers)
        #expect(model.scanFocusURL == nil)
    }

    @Test func streamEndingWithoutResultClearsPathAndFocus() async throws {
        let rootURL = URL(fileURLWithPath: "/progressive-no-result", isDirectory: true)
        let folderURL = rootURL.appendingPathComponent("Users", isDirectory: true)
        let folder = SweepNode(
            id: .item(folderURL), name: "Users", kind: .folder, usage: nil,
            isComplete: false, safety: .safe)
        let root = SweepNode(
            id: .item(rootURL), name: "Root", kind: .folder, usage: nil,
            isComplete: false, children: [folder], safety: .protectedReadOnly)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<SweepNode>.makeStream()
        var roots = rootEvents.makeAsyncIterator()
        let observation = model.$scanRoot.sink { if let root = $0 { _ = rootSignal.yield(root) } }
        defer { observation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: root)))
        _ = await roots.next()
        model.drill(into: folder)
        #expect(model.path.map(\.id) == [folder.id])

        service.finish()
        await scan.value
        #expect(model.path.isEmpty)
        #expect(model.scanFocusURL == nil)
    }


    @Test func cachedScanRootRemainsUntilLiveTreeArrives() async throws {
        let cachedRoot = SweepFixtures.result().root
        let liveRoot = SweepNode(
            id: .item(URL(fileURLWithPath: "/preview/live", isDirectory: true)),
            name: "Live", kind: .folder, usage: SweepUsage(allocated: 2, logical: 2), safety: .safe)
        let latestResult = SweepFixtures.result()
        let cachedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let service = ControlledSweepService()
        let model = SweepViewModel()
        let (progressEvents, progressSignal) = AsyncStream<SweepScanProgress>.makeStream()
        var progresses = progressEvents.makeAsyncIterator()
        let observation = model.$scanProgress.sink { if let progress = $0 { _ = progressSignal.yield(progress) } }
        defer { observation.cancel() }
        let scan = model.start(.startupVolume, service: service)

        service.send(.progress(progress(root: cachedRoot, cachedAt: cachedAt)))
        let cachedProgress = await progresses.next()
        #expect(cachedProgress?.partialRoot == cachedRoot)
        #expect(model.scanRoot == cachedRoot)
        #expect(model.scanRootCachedAt == cachedAt)

        service.send(.progress(SweepScanProgress(
            usage: SweepUsage(allocated: 3, logical: 4), items: 2, partialRoot: nil,
            currentPath: "/preview/live")))
        let metricsProgress = await progresses.next()
        #expect(metricsProgress?.items == 2)
        #expect(model.scanRoot == cachedRoot)
        #expect(model.scanRootCachedAt == cachedAt)

        service.send(.progress(SweepScanProgress(
            usage: SweepUsage(allocated: 5, logical: 6), items: 3, partialRoot: liveRoot,
            currentPath: "/preview/live")))
        _ = await progresses.next()
        #expect(model.scanRoot == liveRoot)
        #expect(model.scanRootCachedAt == nil)

        service.send(.finished(latestResult))
        service.finish()
        await scan.value
        #expect(model.scanRoot == nil)
        #expect(model.scanResult == latestResult)
        #expect(model.scanProgress == nil)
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
    private var _focusCalls: [URL?] = []

    var availability: ModuleBackendAvailability = .ready
    var focusCalls: [URL?] { lock.withLock { _focusCalls } }
    var expansion: SweepScanResult?
    private var _expandCalls: [SweepNode.ID] = []
    var expandCalls: [SweepNode.ID] { lock.withLock { _expandCalls } }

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
    func focusScan(on directory: URL?) {
        lock.withLock { _focusCalls.append(directory) }
    }
    func expandDirectory(scanID: UUID, node: SweepNode) async throws -> SweepScanResult {
        lock.withLock { _expandCalls.append(node.id) }
        guard let expansion else { throw CocoaError(.featureUnsupported) }
        return expansion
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
private final class SweepReceiptSequenceService: SweepService, @unchecked Sendable {
    private let base: FakeSweepService
    private let lock = NSLock()
    private var results: [SweepBatchResult]

    var availability: ModuleBackendAvailability { base.availability }

    init(base: FakeSweepService, results: [SweepBatchResult]) {
        self.base = base
        self.results = results
    }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        base.scan(scope)
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        try await base.prepareSelection(scanID: scanID, paths: paths)
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        try await base.prepareDirectDeletion(selection)
    }

    func clean(_ selection: SweepSelection, using _: SweepCleanupMethod) throws -> SweepBatch {
        let result = lock.withLock { () -> SweepBatchResult? in
            guard !results.isEmpty else { return nil }
            return results.removeFirst()
        }
        guard let result else { throw SweepFailure.notScanned }
        return SweepBatch(total: result.items.count) { report in
            for index in result.items.indices {
                report(index + 1)
            }
            return result
        }
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        try base.undo(receipt)
    }
}
