import AppKit
import SwiftUI
import Testing

@testable import SereinFan

@Test @MainActor
func accessibilityValueWritesUpdateTheDraftWithoutSubmission() {
    let draft = DraftTextStorage("initial")
    let field = DraftNSTextField(text: draft.binding)

    for value in ["0", "你好42", "风扇🌬️e\u{301}", "42", ""] {
        let previousWrites = draft.writes
        field.setAccessibilityValue(value)
        #expect(draft.value == value)
        #expect(field.stringValue == value)
        #expect(field.accessibilityValue() == value)
        #expect(draft.writes == previousWrites + 1)
    }
}

@Test @MainActor
func disabledOrNoneditableFieldsRejectAccessibilityDraftWrites() {
    let draft = DraftTextStorage("2500")
    let field = DraftNSTextField(text: draft.binding)
    field.update(text: draft.binding, isEnabled: false)

    field.setAccessibilityValue("中文")
    field.setAccessibilityValue("")
    #expect(draft.value == "2500")
    #expect(field.stringValue == "2500")
    #expect(draft.writes == 0)

    field.stringValue = "unexpected native edit"
    field.delegate?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(draft.value == "2500")
    #expect(draft.writes == 0)

    field.update(text: draft.binding, isEnabled: true)
    field.isEditable = false
    field.setAccessibilityValue("3000")
    #expect(draft.value == "2500")
    #expect(draft.writes == 0)
}

@Test @MainActor
func nativeTypingUpdatesDraftAndUnchangedRendersPreservePendingInput() {
    let draft = DraftTextStorage("2500")
    let field = DraftNSTextField(text: draft.binding)

    // An unrelated SwiftUI render can arrive before the native change notification.
    field.stringValue = "输入中"
    field.update(text: draft.binding, isEnabled: true)
    #expect(field.stringValue == "输入中")
    #expect(draft.value == "2500")
    field.delegate?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(draft.value == "输入中")
    #expect(draft.writes == 1)

    field.update(text: draft.binding, isEnabled: true)
    #expect(field.stringValue == "输入中")
    // A genuine model change (e.g. clearing a manual draft) still replaces the text.
    draft.value = ""
    field.update(text: draft.binding, isEnabled: true)
    #expect(field.stringValue.isEmpty)
    field.delegate?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(draft.value.isEmpty)
    #expect(draft.writes == 1)
}

@Test @MainActor
func reusedNativeFieldWritesOnlyToItsLatestBinding() {
    let first = DraftTextStorage("old draft")
    let second = DraftTextStorage("new draft")
    let field = DraftNSTextField(text: first.binding)
    field.update(text: second.binding, isEnabled: true)
    #expect(field.stringValue == "new draft")

    field.setAccessibilityValue("无障碍输入")
    #expect(second.value == "无障碍输入")
    field.stringValue = "normal typing"
    field.delegate?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(second.value == "normal typing")
    #expect(first.value == "old draft")
    #expect(first.writes == 0)

    field.setAccessibilityValue(NSNumber(value: 42))
    #expect(second.value == "normal typing")
    #expect(field.stringValue == "normal typing")
}

@MainActor
private final class DraftTextStorage {
    var value: String
    var writes = 0

    init(_ value: String) {
        self.value = value
    }

    var binding: Binding<String> {
        Binding(
            get: { self.value },
            set: {
                self.value = $0
                self.writes += 1
            }
        )
    }
}
