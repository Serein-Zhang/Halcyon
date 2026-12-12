import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepGroupingExplorerTests {
    private func node(_ path: String) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: path)), name: URL(fileURLWithPath: path).lastPathComponent,
            kind: .file, usage: SweepUsage(allocated: 1, logical: 1), safety: .safe)
    }

    @Test @MainActor func groupSelectionSummaryCountsSelectableAndSelectedItems() {
        let selectable = node("/fixture/selectable")
        let selected = node("/fixture/selected")
        let states: [SweepNode.ID: SweepViewModel.NodeSelectionState] = [
            selectable.id: .selectable,
            selected.id: .selected
        ]

        let summary = SweepGroupRowSelectionSummary.summarize(nodes: [selectable, selected]) {
            states[$0.id] ?? .unavailable(.protected)
        }

        #expect(summary.selectableCount == 1)
        #expect(summary.selectedCount == 1)
        #expect(summary.hasSelectable)
        #expect(summary.hasSelected)
        #expect(summary.firstUnavailable?.node.id == nil)
    }

    @Test @MainActor func groupSelectionSummaryReportsAllProtectedItems() {
        let first = node("/fixture/protected-a")
        let second = node("/fixture/protected-b")
        let summary = SweepGroupRowSelectionSummary.summarize(nodes: [first, second]) { _ in
            .unavailable(.protected)
        }

        #expect(summary.selectableCount == 0)
        #expect(summary.selectedCount == 0)
        #expect(!summary.hasSelectable)
        #expect(!summary.hasSelected)
        #expect(summary.firstUnavailable?.node.id == first.id)
        #expect(summary.firstUnavailable?.state == .unavailable(.protected))
    }

    @Test @MainActor func groupSelectionSummarySeparatesSelectableAndProtectedItems() {
        let selectable = node("/fixture/selectable")
        let protected = node("/fixture/protected")
        let summary = SweepGroupRowSelectionSummary.summarize(nodes: [selectable, protected]) { item in
            item.id == selectable.id ? .selectable : .unavailable(.protected)
        }

        #expect(summary.selectableCount == 1)
        #expect(summary.selectedCount == 0)
        #expect(summary.hasSelectable)
        #expect(summary.firstUnavailable?.node.id == protected.id)
    }

    @Test @MainActor func groupSelectionSummaryForEmptyGroupHasNoItems() {
        let summary = SweepGroupRowSelectionSummary.summarize(nodes: []) { _ in
            .unavailable(.protected)
        }

        #expect(summary.selectableCount == 0)
        #expect(summary.selectedCount == 0)
        #expect(!summary.hasSelectable)
        #expect(!summary.hasSelected)
        #expect(summary.firstUnavailable?.node.id == nil)
    }

    @Test func batchSelectionPolicyBlocksPreview() {
        #expect(!SweepGroupSelectionPolicy.allowsBatchAction(
            isPreview: true, selectableCount: 2, selectedCount: 1))
        #expect(SweepGroupSelectionPolicy.allowsBatchAction(
            isPreview: false, selectableCount: 2, selectedCount: 0))
        #expect(!SweepGroupSelectionPolicy.allowsBatchAction(
            isPreview: false, selectableCount: 0, selectedCount: 0))
    }
}
