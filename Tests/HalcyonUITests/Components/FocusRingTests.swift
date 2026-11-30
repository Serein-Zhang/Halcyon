import Testing

@testable import HalcyonUI

@Suite struct FocusRingTests {
    @Test func clickingAnOptionFocusesWithoutRing() {
        var ring = FocusRingState<Int>()
        ring.pointerDidChoose(2)
        ring.focusDidChange(isFocused: true)
        ring.selectionDidChange(to: 2)
        #expect(!ring.showsRing(isFocused: true, isEnabled: true))
    }

    @Test func arrowKeysAfterAClickShowTheRing() {
        var ring = FocusRingState<Int>()
        ring.pointerDidChoose(2)
        ring.focusDidChange(isFocused: true)
        ring.selectionDidChange(to: 2)
        ring.selectionDidChange(to: 3)
        #expect(ring.showsRing(isFocused: true, isEnabled: true))
    }

    @Test func tabFocusShowsTheRing() {
        var ring = FocusRingState<Int>()
        ring.focusDidChange(isFocused: true)
        #expect(ring.showsRing(isFocused: true, isEnabled: true))
    }

    @Test func losingFocusForgetsTheClick() {
        var ring = FocusRingState<Int>()
        ring.pointerDidChoose(1)
        ring.focusDidChange(isFocused: true)
        ring.focusDidChange(isFocused: false)
        #expect(!ring.showsRing(isFocused: false, isEnabled: true))
        ring.focusDidChange(isFocused: true)
        #expect(ring.showsRing(isFocused: true, isEnabled: true))
    }

    @Test func disabledControlNeverShowsTheRing() {
        var ring = FocusRingState<Int>()
        ring.focusDidChange(isFocused: true)
        #expect(!ring.showsRing(isFocused: true, isEnabled: false))
    }

    @Test func ringIsTheThinTokenWidth() {
        #expect(DesignTokens.Focus.ringWidth == 1.5)
    }

    @Test func mainSidebarMarksFocusWithSelectionInsteadOfRing() {
        #expect(!SidebarRowFocusRing.isVisible(
            isFocused: true, isSelected: true, selectionFollowsFocus: true))
        #expect(SidebarRowFocusRing.isVisible(
            isFocused: true, isSelected: false, selectionFollowsFocus: true))
        #expect(!SidebarRowFocusRing.isVisible(
            isFocused: false, isSelected: false, selectionFollowsFocus: true))
    }

    @Test func otherRowListsRingTheFocusedRow() {
        #expect(SidebarRowFocusRing.isVisible(
            isFocused: true, isSelected: true, selectionFollowsFocus: false))
    }
}
