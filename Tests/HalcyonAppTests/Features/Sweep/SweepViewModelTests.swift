import Foundation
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
}
