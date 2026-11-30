import CoreGraphics
import Testing

@testable import HalcyonUI

@Test func keyboardHighlightCrossesSectionBoundariesAndSkipsEmptySections() {
    let sections: [SelectMenu<String>.Section] = [
        .init("空分组", id: 0, options: []),
        .init("芯片", id: 1, options: [
            .init("A", value: "a"), .init("B", value: "b"),
        ]),
        .init("空分组", id: 2, options: []),
        .init("存储", id: 3, options: [.init("C", value: "c")]),
    ]

    #expect(SelectMenuLogic.movedHighlight(from: "a", step: 1, in: sections) == "b")
    #expect(SelectMenuLogic.movedHighlight(from: "b", step: 1, in: sections) == "c")
    #expect(SelectMenuLogic.movedHighlight(from: "c", step: -1, in: sections) == "b")
}

@Test func keyboardHighlightClampsAtEndsAndStartsAtTheRelevantBoundary() {
    let sections: [SelectMenu<String>.Section] = [
        .init(id: 0, options: [.init("A", value: "a"), .init("B", value: "b")]),
    ]

    #expect(SelectMenuLogic.movedHighlight(from: "a", step: -1, in: sections) == "a")
    #expect(SelectMenuLogic.movedHighlight(from: "b", step: 1, in: sections) == "b")
    #expect(SelectMenuLogic.movedHighlight(from: nil, step: 1, in: sections) == "a")
    #expect(SelectMenuLogic.movedHighlight(from: "missing", step: -1, in: sections) == "b")
    #expect(SelectMenuLogic.movedHighlight(from: "a", step: 2, in: sections) == nil)
}

@Test func returnChoosesOnlyAnExistingHighlightedOption() {
    let sections: [SelectMenu<String>.Section] = [
        .init(id: 0, options: [.init("A", value: "a")]),
        .init("空分组", id: 1, options: []),
        .init(id: 2, options: [.init("B", value: "b")]),
    ]

    #expect(SelectMenuLogic.selectionForReturn(highlighted: "b", in: sections) == "b")
    #expect(SelectMenuLogic.selectionForReturn(highlighted: nil, in: sections) == nil)
    #expect(SelectMenuLogic.selectionForReturn(highlighted: "missing", in: sections) == nil)
}

@Test func selectionTitleUsesPlaceholderWhenTheCurrentValueIsMissing() {
    let sections: [SelectMenu<String>.Section] = [
        .init("空分组", id: 0, options: []),
        .init(id: 1, options: [.init("A", value: "a")]),
    ]

    #expect(SelectMenuLogic.selectedTitle(selection: "missing", sections: sections, placeholder: "请选择") == "请选择")
    #expect(SelectMenuLogic.selectedTitle(selection: "missing", sections: sections, placeholder: nil) == "—")
    #expect(SelectMenuLogic.initialHighlight(selection: "missing", requested: nil, sections: sections) == nil)
}

@Test func emptySectionsHaveNoNavigationOrReturnSelection() {
    let sections: [SelectMenu<String>.Section] = [
        .init("空分组一", id: 0, options: []),
        .init("空分组二", id: 1, options: []),
    ]

    #expect(SelectMenuLogic.movedHighlight(from: nil, step: 1, in: sections) == nil)
    #expect(SelectMenuLogic.selectionForReturn(highlighted: "missing", in: sections) == nil)
    #expect(SelectMenuLogic.selectedTitle(selection: "missing", sections: sections, placeholder: nil) == "—")
}

@Test func panelPlacementKeepsTheTriggerEdgeAndOpensBelowWhenSpaceAllows() {
    let anchor = CGRect(x: 100, y: 420, width: 180, height: 26)
    let visible = CGRect(x: 0, y: 0, width: 800, height: 600)

    let frame = SelectMenuPanelPlacement.frame(
        anchor: anchor, visibleFrame: visible, width: 220, idealHeight: 200)

    #expect(frame == CGRect(x: 100, y: 216, width: 220, height: 200))
}

@Test func panelPlacementFlipsAboveAndFitsAvailableSpace() {
    let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
    let anchor = CGRect(x: 100, y: 40, width: 180, height: 26)
    let above = SelectMenuPanelPlacement.frame(
        anchor: anchor, visibleFrame: visible, width: 220, idealHeight: 200)
    #expect(above == CGRect(x: 100, y: 70, width: 220, height: 200))

    let shortVisible = CGRect(x: 0, y: 0, width: 800, height: 140)
    let constrained = SelectMenuPanelPlacement.frame(
        anchor: anchor, visibleFrame: shortVisible, width: 220, idealHeight: 200)
    #expect(constrained == CGRect(x: 100, y: 70, width: 220, height: 70))
}
