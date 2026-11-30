import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

@Test @MainActor
func selectionAXReportsNativeRadioRolesAndOneGroupName() throws {
    let fixture = SelectionAXFixture()
    let group = fixture.group
    #expect(group.isAccessibilityElement())
    #expect(group.accessibilityRole() == .radioGroup)
    #expect(group.accessibilityLabel() == "风扇模式")
    #expect(group.accessibilityTitle() == nil)
    let children = try #require(group.accessibilityChildren() as? [SelectionRadioButton])
    #expect(children.count == 3)
    for (index, child) in children.enumerated() {
        #expect(child.isAccessibilityElement())
        #expect(child.accessibilityRole() == .radioButton)
        #expect(child.accessibilityLabel() == fixture.labels[index])
        #expect(child.accessibilityTitle() == nil)
        #expect((child.accessibilityParent() as? SelectionRadioGroup) === group)
        #expect(child.isAccessibilityEnabled())
        #expect(child.isAccessibilitySelected() == (index == 0))
        #expect((child.accessibilityValue() as? NSNumber)?.intValue == (index == 0 ? 1 : 0))
    }
    let selected = try #require(group.accessibilitySelectedChildren() as? [SelectionRadioButton])
    #expect(selected.count == 1 && selected.first === children[0])
}

@Test @MainActor
func selectionAXPressNeverOptimisticallySelectsARejectedOrPendingRequest() {
    let fixture = SelectionAXFixture()
    let buttons = fixture.group.radioButtons
    fixture.acceptsRequests = false
    #expect(buttons[2].accessibilityPerformPress())
    #expect(fixture.requests == [2])
    #expect(fixture.selected == 0)
    #expect(buttons[0].isAccessibilitySelected())
    #expect(!buttons[2].isAccessibilitySelected())
    #expect((buttons[2].accessibilityValue() as? NSNumber)?.intValue == 0)

    // No render/update is needed for the AX values to follow a confirmed model change.
    fixture.selected = 2
    #expect(!buttons[0].isAccessibilitySelected())
    #expect(buttons[2].isAccessibilitySelected())
    #expect((buttons[2].accessibilityValue() as? NSNumber)?.intValue == 1)
    #expect(buttons[2].accessibilityPerformPress())
    #expect(fixture.requests == [2]) // Pressing the current option is not another request.

    fixture.acceptsRequests = true
    #expect(buttons[1].accessibilityPerformPress())
    #expect(fixture.requests == [2, 1])
    #expect(fixture.selected == 1)
    #expect(buttons[1].isAccessibilitySelected())
    #expect(!buttons[2].isAccessibilitySelected())
}

@Test @MainActor
func selectionAXDisabledGroupAndChildrenRejectEveryPress() {
    let fixture = SelectionAXFixture()
    fixture.update(isEnabled: false)
    #expect(!fixture.group.isAccessibilityEnabled())
    #expect(!fixture.group.acceptsFirstResponder)
    for child in fixture.group.radioButtons {
        #expect(!child.isAccessibilityEnabled())
        #expect(!child.accessibilityPerformPress())
    }
    #expect(fixture.requests.isEmpty)
    #expect(fixture.selected == 0)
    fixture.update()
    #expect(fixture.group.isAccessibilityEnabled())
    #expect(fixture.group.radioButtons[1].isAccessibilityEnabled())
    #expect(fixture.group.radioButtons[1].accessibilityPerformPress())
    #expect(fixture.selected == 1)
}

@Test @MainActor
func selectionAXArrowKeysUseBindingIncludingRTLAndRejectedRequests() throws {
    let fixture = SelectionAXFixture()
    let right = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, characters: "\u{F703}",
        charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
    let left = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, characters: "\u{F702}",
        charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123))
    fixture.acceptsRequests = false
    fixture.group.keyDown(with: right)
    fixture.group.keyDown(with: right)
    #expect(fixture.requests == [1, 1])
    #expect(fixture.selected == 0)
    fixture.acceptsRequests = true
    fixture.group.keyDown(with: right)
    #expect(fixture.selected == 1)
    fixture.update(isRightToLeft: true)
    fixture.group.keyDown(with: right)
    #expect(fixture.selected == 0)
    fixture.group.keyDown(with: left)
    #expect(fixture.selected == 1)
    let previousRequests = fixture.requests
    fixture.update(isEnabled: false)
    fixture.group.keyDown(with: left)
    #expect(fixture.requests == previousRequests)
}

@Test @MainActor
func selectionAXFocusIsNativeAndDoesNotSelectTheFocusedOption() {
    let fixture = SelectionAXFixture()
    let window = fixture.attachToWindow()
    let group = fixture.group
    group.setAccessibilityFocused(true)
    #expect(window.firstResponder === group)
    #expect(group.isAccessibilityFocused())
    #expect(group.radioButtons[0].isAccessibilityFocused())
    group.radioButtons[2].setAccessibilityFocused(true)
    #expect(group.radioButtons[2].isAccessibilityFocused())
    #expect(!group.radioButtons[0].isAccessibilityFocused())
    #expect(fixture.selected == 0)
    #expect(fixture.requests.isEmpty)
    group.radioButtons[2].setAccessibilityFocused(false)
    #expect(!group.isAccessibilityFocused())
    group.setAccessibilityFocused(true)
    fixture.update(isEnabled: false)
    #expect(window.firstResponder !== group)
    #expect(!group.isAccessibilityFocused())
}

@Test @MainActor
func selectionAXFramesFollowActualLabelGeometryAndCategoryViewport() throws {
    let fixture = SelectionAXFixture()
    let window = fixture.attachToWindow()
    let group = fixture.group
    fixture.frames = [
        0: CGRect(x: 2, y: 2, width: 45, height: 28),
        1: CGRect(x: 47, y: 2, width: 120, height: 28),
        2: CGRect(x: 167, y: 2, width: 71, height: 28),
    ]
    fixture.viewport = CGRect(x: 35, y: 0, width: 120, height: 32)
    fixture.update()
    let firstFrame = window.convertToScreen(group.convert(try #require(fixture.frames[0]), to: nil))
    #expect(group.radioButtons[0].accessibilityFrame() == firstFrame)
    #expect(group.radioButtons[1].accessibilityFrame().width == 120)
    let visible = try #require(group.accessibilityVisibleChildren() as? [SelectionRadioButton])
    #expect(visible.map(\.index) == [0, 1])
    #expect(group.accessibilityChildren()?.count == 3) // Offscreen items remain navigable.
    #expect(group.hitTest(NSPoint(x: 80, y: 12)) == nil) // Never steals a visible button's mouse.
    #expect(group.accessibilityHitTest(NSPoint(x: firstFrame.minX + 1, y: firstFrame.midY)) == nil)

    group.frame.size.width = 420
    fixture.frames[1] = CGRect(x: 47, y: 2, width: 230, height: 28)
    fixture.frames[2] = CGRect(x: 277, y: 2, width: 141, height: 28)
    fixture.viewport = CGRect(x: 200, y: 0, width: 220, height: 32)
    fixture.update()
    #expect(group.radioButtons[1].accessibilityFrame().width == 230)
    #expect(group.radioButtons[2].accessibilityFrame().width == 141)
    let resizedVisible = try #require(group.accessibilityVisibleChildren() as? [SelectionRadioButton])
    #expect(resizedVisible.map(\.index) == [1, 2])
}

@Test @MainActor
func selectionAXRemovedElementsCannotRequestTheReplacementOption() {
    let fixture = SelectionAXFixture()
    let removed = fixture.group.radioButtons[1]
    fixture.labels = ["全部", "温度"]
    fixture.update()
    #expect(!removed.isAccessibilityEnabled())
    #expect(!removed.accessibilityPerformPress())
    #expect(removed.accessibilityParent() == nil)
    #expect(fixture.requests.isEmpty)
    #expect(fixture.group.radioButtons[1].accessibilityLabel() == "温度")
    #expect(fixture.group.radioButtons[1].accessibilityPerformPress())
    #expect(fixture.requests == [1])
}

@MainActor
private final class SelectionAXFixture {
    let group = SelectionRadioGroup(frame: CGRect(x: 0, y: 0, width: 240, height: 32))
    var selected: Int? = 0
    var acceptsRequests = true
    var requests: [Int?] = []
    var labels = ["系统自动", "均衡", "强劲"]
    var frames = [
        0: CGRect(x: 2, y: 2, width: 78, height: 28),
        1: CGRect(x: 80, y: 2, width: 80, height: 28),
        2: CGRect(x: 160, y: 2, width: 78, height: 28),
    ]
    var viewport: CGRect?

    init() { update() }

    func update(isEnabled: Bool = true, isRightToLeft: Bool = false) {
        group.update(
            title: "风扇模式", optionCount: labels.count, labelAt: { self.labels[$0] },
            selection: Binding(
                get: { [weak self] in self?.selected },
                set: { [weak self] value in
                    guard let self else { return }
                    self.requests.append(value)
                    if self.acceptsRequests { self.selected = value }
                }),
            optionFrames: frames, visibleBounds: viewport,
            isEnabled: isEnabled, isRightToLeft: isRightToLeft)
    }

    func attachToWindow() -> NSWindow {
        // An unshown local window gives real screen-coordinate conversion without touching the app.
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: group.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = group
        return window
    }
}
