import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

@Test @MainActor
func userInitiatedFocusEventsAreScopedToTheFieldWindow() {
    let fieldWindow = makeOffscreenWindow()
    let otherWindow = makeOffscreenWindow()
    defer {
        fieldWindow.close()
        otherWindow.close()
    }

    #expect(
        DraftNSTextField.isUserInitiatedFocusEvent(
            type: .leftMouseDown,
            eventWindow: fieldWindow,
            fieldWindow: fieldWindow
        ))
    #expect(
        DraftNSTextField.isUserInitiatedFocusEvent(
            type: .keyDown,
            eventWindow: fieldWindow,
            fieldWindow: fieldWindow
        ))
    #expect(
        !DraftNSTextField.isUserInitiatedFocusEvent(
            type: .leftMouseDown,
            eventWindow: otherWindow,
            fieldWindow: fieldWindow
        ))
    #expect(
        !DraftNSTextField.isUserInitiatedFocusEvent(
            type: .leftMouseUp,
            eventWindow: fieldWindow,
            fieldWindow: fieldWindow
        ))
    #expect(
        !DraftNSTextField.isUserInitiatedFocusEvent(
            type: nil,
            eventWindow: nil,
            fieldWindow: fieldWindow
        ))
}

@Test @MainActor
func fieldWithoutInitialFocusRejectsProgrammaticFocusUntilAccessibilityEnters() {
    let window = makeOffscreenWindow()
    defer { window.close() }
    let field = DraftNSTextField(text: .constant("曲线 1"), takesInitialFocus: false)
    place(field, in: window)

    // When the field declines, AppKit makes the window itself first responder.
    _ = window.makeFirstResponder(field)
    #expect(field.currentEditor() == nil)
    #expect(window.firstResponder !== field)

    field.setAccessibilityFocused(true)
    #expect(window.makeFirstResponder(field))
    #expect(field.currentEditor() != nil)
}

@Test @MainActor
func defaultFieldAcceptsProgrammaticFocus() {
    let window = makeOffscreenWindow()
    defer { window.close() }
    let field = DraftNSTextField(text: .constant("曲线 1"))
    place(field, in: window)

    #expect(window.makeFirstResponder(field))
}

@MainActor
private func makeOffscreenWindow() -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 240, height: 48),
        styleMask: [],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    return window
}

@MainActor
private func place(_ field: DraftNSTextField, in window: NSWindow) {
    let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
    field.frame = NSRect(x: 8, y: 8, width: 224, height: 32)
    contentView.addSubview(field)
    window.contentView = contentView
}
