import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

@Suite struct SweepGroupMapTests {
    @Test @MainActor func protectedGroupCollectsNothingAndShowsLock() throws {
        let root = SweepFixtures.result().root
        let protected = try #require(SweepFixtures.node("System", in: root))
        let batch = SweepGroupMap.selectionBatch(
            nodes: [protected], selectionState: { _ in .unavailable(.protected) }, isBusy: false)

        #expect(batch.nodes.isEmpty)
        #expect(SweepGroupMap.isProtectedReadOnlyGroup(nodes: [protected]))
    }

    @Test @MainActor func mixedGroupCollectsOnlySelectableAndSelectedNodes() throws {
        let root = SweepFixtures.result().root
        let selectable = try #require(SweepFixtures.node("Users/serein/Library/Logs", in: root))
        let selected = try #require(SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData", in: root))
        let protected = try #require(SweepFixtures.node("Users/serein/Library/Mail", in: root))
        let states: [SweepNode.ID: SweepViewModel.NodeSelectionState] = [
            selectable.id: .selectable,
            selected.id: .selected,
            protected.id: .unavailable(.protected),
        ]
        let batch = SweepGroupMap.selectionBatch(
            nodes: [selectable, selected, protected],
            selectionState: { states[$0.id] ?? .unavailable(.protected) },
            isBusy: false)

        #expect(batch.nodes.map(\.id) == [selectable.id, selected.id])
        #expect(!batch.allSelected)
    }

    @Test @MainActor func allSelectedGroupIsMarkedForDeselection() throws {
        let root = SweepFixtures.result().root
        let first = try #require(SweepFixtures.node("Users/serein/Library/Logs", in: root))
        let second = try #require(SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData", in: root))
        let batch = SweepGroupMap.selectionBatch(
            nodes: [first, second], selectionState: { _ in .selected }, isBusy: false)

        #expect(batch.nodes.map(\.id) == [first.id, second.id])
        #expect(batch.allSelected)
    }

    @Test @MainActor func emptyGroupDoesNotShowLockOrCollectNodes() {
        let batch = SweepGroupMap.selectionBatch(
            nodes: [], selectionState: { _ in .unavailable(.protected) }, isBusy: false)

        #expect(batch.nodes.isEmpty)
        #expect(!SweepGroupMap.isProtectedReadOnlyGroup(nodes: []))
    }

    @Test @MainActor func busyGroupDoesNotCollectNodes() throws {
        let root = SweepFixtures.result().root
        let selectable = try #require(SweepFixtures.node("Users/serein/Library/Logs", in: root))
        let batch = SweepGroupMap.selectionBatch(
            nodes: [selectable], selectionState: { _ in .selectable }, isBusy: true)

        #expect(batch.nodes.isEmpty)
    }

    @Test @MainActor func limitReachedAndCoveredByAncestorNodesAreNotCollected() throws {
        let root = SweepFixtures.result().root
        let selectable = try #require(SweepFixtures.node("Users/serein/Library/Logs", in: root))
        let limitReached = try #require(SweepFixtures.node("Users/serein/Downloads/notes.txt", in: root))
        let coveredByAncestor = try #require(SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData/Build", in: root))
        let states: [SweepNode.ID: SweepViewModel.NodeSelectionState] = [
            selectable.id: .selectable,
            limitReached.id: .limitReached,
            coveredByAncestor.id: .coveredByAncestor,
        ]
        let batch = SweepGroupMap.selectionBatch(
            nodes: [selectable, limitReached, coveredByAncestor],
            selectionState: { states[$0.id] ?? .unavailable(.protected) },
            isBusy: false)

        #expect(batch.nodes.map(\.id) == [selectable.id])
    }
}
