import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

@Test func selectionNavigationDoesNotWrapOrRequestTheCurrentValue() {
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 0, step: -1, isEnabled: true) == nil)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 2, step: 1, isEnabled: true) == nil)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 0, step: 1, isEnabled: true) == 1)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 2, step: -1, isEnabled: true) == 1)
    #expect(SelectionNavigation.targetIndex(count: 1, selectedIndex: 0, step: 1, isEnabled: true) == nil)
}

@Test func disabledEmptyAndUnsupportedMovesNeverChangeSelection() {
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 0, step: 1, isEnabled: false) == nil)
    #expect(SelectionNavigation.targetIndex(count: 0, selectedIndex: nil, step: 1, isEnabled: true) == nil)
    #expect(SelectionNavigation.targetIndex(count: -1, selectedIndex: nil, step: 1, isEnabled: true) == nil)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 0, step: 0, isEnabled: true) == nil)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 0, step: 2, isEnabled: true) == nil)
}

@Test func aRemovedSelectionStartsAtTheAppropriateBoundary() {
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: nil, step: 1, isEnabled: true) == 0)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: nil, step: -1, isEnabled: true) == 2)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: 4, step: 1, isEnabled: true) == 0)
    #expect(SelectionNavigation.targetIndex(count: 3, selectedIndex: -1, step: -1, isEnabled: true) == 2)
}

@Test @MainActor
func categoryTabsWrapAtTheAvailableWidthWithoutDependingOnSelection() {
    let labels = [
        "General", "Appearance", "Modules", "Menu Bar",
        "Notifications", "Shortcuts", "Fans", "About",
    ]
    let options: [CategoryTabs<Int>.Option] = labels.enumerated().map {
        .init($0.element, value: $0.offset, symbol: "gearshape")
    }
    let narrowFirst = NSHostingView(rootView: CategoryTabs(
        "Settings Categories", iconOptions: options, selection: .constant(0)
    ).frame(width: 572))
    let narrowLast = NSHostingView(rootView: CategoryTabs(
        "Settings Categories", iconOptions: options, selection: .constant(7)
    ).frame(width: 572))
    let wide = NSHostingView(rootView: CategoryTabs(
        "Settings Categories", iconOptions: options, selection: .constant(0)
    ).frame(width: 800))

    #expect(narrowFirst.fittingSize.width == 572)
    #expect(narrowFirst.fittingSize.height > wide.fittingSize.height)
    #expect(narrowLast.fittingSize.height == narrowFirst.fittingSize.height)
    #expect(wide.fittingSize.height > 28 && wide.fittingSize.height < 36)
}

@Test func categoryTabsBalanceRowsInsteadOfLeavingAnOrphan() {
    let endIndices = CategoryTabsRowBalancer.endIndices(
        itemWidths: Array(repeating: 70, count: 9), availableWidth: 580, spacing: 2)

    #expect(endIndices == [4, 9])
}

@Test @MainActor
func categoryTabTallerThanOneRowKeepsItsWholeLabel() {
    let view = NSHostingView(rootView: CategoryTabs(
        "Settings Categories",
        options: [.init("An exceptionally long settings category name", value: 0)],
        selection: .constant(0)
    ).frame(width: 100))

    #expect(view.fittingSize.width == 100)
    #expect(view.fittingSize.height > 32)
}

@Test func selectionOptionPressFeedbackHonorsEnabledAndReduceMotionBoundaries() {
    #expect(
        SelectionOptionPress.scale(pressed: true, isEnabled: true, reduceMotion: false)
            == DesignTokens.Motion.pressScale(pressed: true, reduceMotion: false))
    #expect(
        SelectionOptionPress.opacity(pressed: true, isEnabled: true, reduceMotion: false) == 1)

    #expect(
        SelectionOptionPress.scale(pressed: false, isEnabled: true, reduceMotion: false) == 1)
    #expect(
        SelectionOptionPress.opacity(pressed: false, isEnabled: true, reduceMotion: false) == 1)

    #expect(
        SelectionOptionPress.scale(pressed: true, isEnabled: true, reduceMotion: true) == 1)
    #expect(
        SelectionOptionPress.opacity(pressed: true, isEnabled: true, reduceMotion: true) == 0.78)

    #expect(
        SelectionOptionPress.scale(pressed: true, isEnabled: false, reduceMotion: false) == 1)
    #expect(
        SelectionOptionPress.opacity(pressed: true, isEnabled: false, reduceMotion: false) == 1)
    #expect(
        SelectionOptionPress.scale(pressed: true, isEnabled: false, reduceMotion: true) == 1)
    #expect(
        SelectionOptionPress.opacity(pressed: true, isEnabled: false, reduceMotion: true) == 1)
    #expect(
        SelectionOptionPress.opacity(pressed: false, isEnabled: true, reduceMotion: true) == 1)
}
