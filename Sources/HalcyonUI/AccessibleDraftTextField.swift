import AppKit
import SwiftUI

/// Edits a draft without submitting it, including writes through AXValue.
package struct AccessibleDraftTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var monospacedDigits = false
    var alignment: NSTextAlignment = .left
    var accessibilityLabel: String? = nil
    var accessibilityHint: String? = nil

    package init(
        placeholder: String,
        text: Binding<String>,
        monospacedDigits: Bool = false,
        alignment: NSTextAlignment = .left,
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.monospacedDigits = monospacedDigits
        self.alignment = alignment
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityHint = accessibilityHint
    }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    package func makeNSView(context: Context) -> DraftNSTextField {
        let field = DraftNSTextField(text: $text)
        updateNSView(field, context: context)
        return field
    }

    package func updateNSView(_ field: DraftNSTextField, context: Context) {
        field.update(text: $text, isEnabled: isEnabled)
        field.placeholderString = placeholder
        field.alignment = alignment
        let size: NSControl.ControlSize
        switch controlSize {
        case .mini: size = .mini
        case .small: size = .small
        case .large: size = .large
        default: size = .regular
        }
        field.controlSize = size
        let fontSize = NSFont.systemFontSize(for: size) + Theme.fontIncrease
        field.font =
            monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
            : .systemFont(ofSize: fontSize)
        field.setAccessibilityLabel(accessibilityLabel ?? placeholder)
        field.setAccessibilityHelp(accessibilityHint)
    }
}

@MainActor
package final class DraftNSTextField: NSTextField, NSTextFieldDelegate {
    private var text: Binding<String>
    private var lastModelValue: String

    init(text: Binding<String>) {
        self.text = text
        lastModelValue = text.wrappedValue
        super.init(frame: .zero)
        isEditable = true
        isBezeled = true
        bezelStyle = .roundedBezel
        isSelectable = true
        delegate = self
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stringValue = text.wrappedValue
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) {
        fatalError("Use init(text:)")
    }

    package override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }

    func update(text: Binding<String>, isEnabled: Bool) {
        // SwiftUI can reuse this view for another draft. Never retain its old binding,
        // or use a previously captured string in place of the binding's latest value.
        self.text = text
        self.isEnabled = isEnabled
        isEditable = isEnabled
        let value = text.wrappedValue
        // Routine renders must not disturb in-progress typing or marked IME text.
        // Only a changed model value replaces the native editing buffer.
        if value != lastModelValue {
            lastModelValue = value
            replaceDisplayedText(value)
        }
    }

    package override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard isEnabled, isEditable, let value = accessibilityValue as? String else { return }
        replaceDisplayedText(value)
        lastModelValue = value
        if text.wrappedValue != value {
            text.wrappedValue = value
        }
    }

    package func controlTextDidChange(_ notification: Notification) {
        guard isEnabled, isEditable, notification.object as? NSTextField === self else { return }
        lastModelValue = stringValue
        if text.wrappedValue != stringValue {
            text.wrappedValue = stringValue
        }
    }

    private func replaceDisplayedText(_ value: String) {
        let editor = currentEditor()
        let selection = editor?.selectedRange
        if stringValue != value {
            stringValue = value
        }
        // AX/model updates must also replace an active field editor's buffer. Otherwise
        // the next keystroke would write the pre-update text back into the draft.
        if let editor, editor.string != value {
            editor.string = value
            if let selection {
                let length = (value as NSString).length
                let start = min(selection.location, length)
                editor.selectedRange = NSRange(
                    location: start, length: min(selection.length, length - start))
            }
        }
    }
}
