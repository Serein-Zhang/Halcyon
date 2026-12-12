import CoreGraphics
import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform

@Suite struct SweepTreemapTileTests {
    private func node(_ name: String) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: "/treemap-tests/\(name)")), name: name,
            usage: SweepUsage(allocated: 100, logical: 100), safety: .safe)
    }

    private func tile(_ node: SweepNode, x: CGFloat) -> SweepMapTile {
        SweepMapTile(node: node, rect: CGRect(x: x, y: 0, width: 40, height: 40))
    }

    @Test @MainActor func protectedHoverShowsLockInsteadOfSelectionCircle() {
        let indicator = SweepTreemapSelectionIndicator.forTile(
            state: .unavailable(.protected), isPointed: true, showsStatus: true)

        #expect(indicator == .lock)
        #expect(indicator != .selectionCircle)
    }

    @Test @MainActor func previewAndUnpointedSelectableTilesHaveNoSelectionCircle() {
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .unavailable(.preview), isPointed: true, showsStatus: true) == .none)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .selectable, isPointed: false, showsStatus: true) == .none)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .selectable, isPointed: true, showsStatus: true) == .selectionCircle)
    }

    @Test @MainActor func badgeChoicesCoverSelectedIncludedAndIncompleteStates() {
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .selected, isPointed: false, showsStatus: true) == .checkmark)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .coveredByAncestor, isPointed: false, showsStatus: true) == .covered)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .unavailable(.incomplete), isPointed: false, showsStatus: true) == .incomplete)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .unavailable(.protected), isPointed: true, showsStatus: false) == .none)
        #expect(SweepTreemapSelectionIndicator.forTile(
            state: .limitReached, isPointed: true, showsStatus: true) == .none)
    }

    @Test @MainActor func keyboardPointerDoesNotFocusAnUnfocusedMap() throws {
        let item = node("keyboard")
        let values = SweepTreemapLevelValues.make(
            tiles: [tile(item, x: 0)],
            pointer: SweepMapPointer(node: item.id, source: .keyboard),
            keyboardFocused: false, isBusy: false,
            state: { _ in .selectable })
        let value = try #require(values[item.id])

        #expect(value.isPointed)
        #expect(!value.hasKeyboardFocus)
        #expect(value.selectionState == .selectable)
    }

    @Test @MainActor func pointerChildIsOnlyAttachedToThePointedTile() throws {
        let first = node("first")
        let second = node("second")
        let child = node("preview-child")
        let values = SweepTreemapLevelValues.make(
            tiles: [tile(first, x: 0), tile(second, x: 40)],
            pointer: SweepMapPointer(node: first.id, child: child.id, source: .pointer),
            keyboardFocused: false, isBusy: false,
            state: { _ in .selectable })
        let firstValue = try #require(values[first.id])
        let secondValue = try #require(values[second.id])

        #expect(firstValue.isPointed)
        #expect(firstValue.pointedChild == child.id)
        #expect(!secondValue.isPointed)
        #expect(secondValue.pointedChild == nil)
    }

    @Test @MainActor func movingPointerChangesOnlyTheOldAndNewTileValues() throws {
        let first = node("first")
        let second = node("second")
        let third = node("third")
        let tiles = [tile(first, x: 0), tile(second, x: 40), tile(third, x: 80)]
        let firstValues = SweepTreemapLevelValues.make(
            tiles: tiles,
            pointer: SweepMapPointer(node: first.id, source: .pointer),
            keyboardFocused: false, isBusy: false,
            state: { _ in .selectable })
        let secondValues = SweepTreemapLevelValues.make(
            tiles: tiles,
            pointer: SweepMapPointer(node: second.id, source: .pointer),
            keyboardFocused: false, isBusy: false,
            state: { _ in .selectable })
        let changed = tiles.compactMap { tile in
            firstValues[tile.id] == secondValues[tile.id] ? nil : tile.id
        }

        #expect(changed.count == 2)
        #expect(changed.contains(first.id))
        #expect(changed.contains(second.id))
        #expect(firstValues[third.id] == secondValues[third.id])
    }

    @Test @MainActor func previewStateCalculationIncludesNestedTiles() throws {
        let direct = node("preview-child")
        let nested = node("nested-child")
        let nestedPreview = SweepMapSnapshot.Preview(
            rect: CGRect(x: 0, y: 0, width: 20, height: 20),
            tiles: [tile(nested, x: 0)], nested: [:])
        let preview = SweepMapSnapshot.Preview(
            rect: CGRect(x: 0, y: 0, width: 40, height: 40),
            tiles: [tile(direct, x: 0)], nested: [direct.id: nestedPreview])

        let states = SweepTreemapLevelValues.previewStates(in: preview) {
            $0.name == direct.name ? .selected : .unavailable(.preview)
        }

        #expect(try #require(states[direct.id]) == .selected)
        #expect(try #require(states[nested.id]) == .unavailable(.preview))
    }
}
