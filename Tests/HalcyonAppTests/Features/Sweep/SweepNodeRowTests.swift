import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite struct SweepNodeRowTests {
    private typealias State = SweepViewModel.NodeSelectionState

    @Test @MainActor func selectionControlsActionsAndStatusIconsCoverEveryState() {
        let cases: [(name: String, state: State, showsCheckbox: Bool, canSelect: Bool, canDeselect: Bool, symbol: String?)] = [
            ("selectable", .selectable, true, true, false, nil),
            ("selected", .selected, true, false, true, nil),
            ("covered", .coveredByAncestor, false, false, false, "checkmark.circle.fill"),
            ("removed", .removed, false, false, false, "checkmark.circle"),
            ("limit", .limitReached, false, false, false, "exclamationmark.circle"),
            ("aggregate", .unavailable(.aggregate), false, false, false, "square.grid.2x2"),
            ("incomplete", .unavailable(.incomplete), false, false, false, "circle.dashed"),
            ("protected", .unavailable(.protected), false, false, false, "lock.fill"),
            ("preview", .unavailable(.preview), false, false, false, "hourglass"),
        ]

        for item in cases {
            #expect(
                SweepNodeRowSelectionRules.showsCheckbox(for: item.state) == item.showsCheckbox,
                "\(item.name)")
            #expect(
                SweepNodeRowSelectionRules.canChangeSelection(
                    to: true, state: item.state, isBusy: false,
                    allowsSelection: true) == item.canSelect,
                "\(item.name) add")
            #expect(
                SweepNodeRowSelectionRules.canChangeSelection(
                    to: false, state: item.state, isBusy: false,
                    allowsSelection: true) == item.canDeselect,
                "\(item.name) remove")
            #expect(SweepNodeRowSelectionRules.statusSymbol(for: item.state) == item.symbol, "\(item.name)")
        }
    }

    @Test @MainActor func selectionActionsRespectBusyAndSelectionPermission() {
        #expect(!SweepNodeRowSelectionRules.canChangeSelection(
            to: true, state: .selectable, isBusy: true, allowsSelection: true))
        #expect(!SweepNodeRowSelectionRules.canChangeSelection(
            to: true, state: .selectable, isBusy: false, allowsSelection: false))
        #expect(SweepNodeRowSelectionRules.canChangeSelection(
            to: false, state: .selected, isBusy: false, allowsSelection: true))
    }

    @Test @MainActor func trashOnlySelectableNodeCanBeAddedToCleanup() {
        let url = URL(fileURLWithPath: "/sweep-row-trash-only/app-data")
        let node = SweepNode(
            id: .item(url), name: "App Data",
            usage: SweepUsage(allocated: 10, logical: 10),
            safety: .safe, isTrashOnly: true)

        #expect(node.isTrashOnly)
        #expect(SweepNodeRowSelectionRules.canChangeSelection(
            to: true, state: .selectable, isBusy: false, allowsSelection: true))
    }
}
