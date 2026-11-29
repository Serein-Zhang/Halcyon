import CoreGraphics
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

@Test func categoryFadesOnlyTheClippedPhysicalEdges() {
    let fits = CategoryTabOverflow(contentFrame: CGRect(x: 0, y: 0, width: 180, height: 32), viewportWidth: 400)
    #expect(!fits.clippedLeft && !fits.clippedRight)
    let start = CategoryTabOverflow(contentFrame: CGRect(x: 0, y: 0, width: 900, height: 32), viewportWidth: 400)
    #expect(!start.clippedLeft && start.clippedRight)
    let middle = CategoryTabOverflow(contentFrame: CGRect(x: -200, y: 0, width: 900, height: 32), viewportWidth: 400)
    #expect(middle.clippedLeft && middle.clippedRight)
    let end = CategoryTabOverflow(contentFrame: CGRect(x: -500, y: 0, width: 900, height: 32), viewportWidth: 400)
    #expect(end.clippedLeft && !end.clippedRight)
    #expect(middle.fadeFraction == 0.04)
}

@Test func categoryFadeToleratesPixelRoundingAndUnlaidOutViews() {
    let rounding = CategoryTabOverflow(contentFrame: CGRect(x: -0.25, y: 0, width: 400.5, height: 32), viewportWidth: 400)
    #expect(!rounding.clippedLeft && !rounding.clippedRight)
    for width: CGFloat in [0, -1, .infinity, .nan] {
        let empty = CategoryTabOverflow(contentFrame: .zero, viewportWidth: width)
        #expect(!empty.clippedLeft && !empty.clippedRight)
        #expect(empty.fadeFraction == 0)
    }
    let narrow = CategoryTabOverflow(contentFrame: CGRect(x: 0, y: 0, width: 100, height: 32), viewportWidth: 20)
    #expect(narrow.fadeFraction == 0.5)
}
