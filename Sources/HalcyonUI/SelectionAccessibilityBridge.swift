import AppKit
import SwiftUI

/// Geometry comes from the visible labels, not an equal-width approximation.
struct SelectionOptionFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
final class SelectionControlFocus: ObservableObject {
    @Published var isFocused = false
    weak var control: SelectionRadioGroup?

    func requestFocus() {
        guard let control, control.acceptsFirstResponder else { return }
        control.window?.makeFirstResponder(control)
    }
}

struct SelectionAccessibilityBridge<Value: Hashable>: NSViewRepresentable {
    let title: String
    let options: [SegmentedControl<Value>.Option]
    @Binding var selection: Value
    let optionFrames: [Int: CGRect]
    let visibleBounds: CGRect?
    let isEnabled: Bool
    let isRightToLeft: Bool
    let focus: SelectionControlFocus

    func makeNSView(context: Context) -> SelectionRadioGroup {
        let view = SelectionRadioGroup(frame: .zero)
        view.focusState = focus
        focus.control = view
        return view
    }

    func updateNSView(_ view: SelectionRadioGroup, context: Context) {
        let binding = $selection
        let options = options
        view.update(
            title: title, optionCount: options.count, labelAt: { options[$0].title },
            selection: Binding(
                get: { options.firstIndex { $0.id == binding.wrappedValue } },
                set: { index in
                    guard let index, options.indices.contains(index) else { return }
                    binding.wrappedValue = options[index].id
                }),
            optionFrames: optionFrames, visibleBounds: visibleBounds,
            isEnabled: isEnabled, isRightToLeft: isRightToLeft)
    }

    static func dismantleNSView(_ view: SelectionRadioGroup, coordinator: ()) {
        view.invalidate()
        view.focusState?.control = nil
    }
}

/// A transparent, mouse-pass-through semantic layer shared by both rail layouts.
/// No selected state is stored here: even immediately after AXPress, getters read the binding.
@MainActor
final class SelectionRadioGroup: NSControl {
    private(set) var radioButtons: [SelectionRadioButton] = []
    private var selection: Binding<Int?> = .constant(nil)
    private var optionFrames: [Int: CGRect] = [:]
    private var viewport: CGRect?
    private var isRightToLeft = false
    private var lastReportedSelection: Int?
    private var focusedIndex: Int?
    weak var focusState: SelectionControlFocus?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        focusRingType = .none  // The visible SwiftUI rail draws the shared design-token ring.
    }

    required init?(coder: NSCoder) { return nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled && radioButtons.count > 1 }

    // SwiftUI's visible buttons own normal mouse delivery and hover tracking.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(
        title: String, optionCount: Int, labelAt: (Int) -> String, selection: Binding<Int?>,
        optionFrames: [Int: CGRect], visibleBounds: CGRect?,
        isEnabled: Bool, isRightToLeft: Bool
    ) {
        var layoutChanged = self.optionFrames != optionFrames || viewport != visibleBounds
        setAccessibilityLabel(title)
        self.selection = selection
        self.optionFrames = optionFrames
        viewport = visibleBounds
        self.isRightToLeft = isRightToLeft
        self.isEnabled = isEnabled
        if radioButtons.count != optionCount
            || radioButtons.contains(where: { $0.label != labelAt($0.index) })
        {
            invalidate()
            radioButtons = (0..<optionCount).map {
                SelectionRadioButton(owner: self, index: $0, label: labelAt($0))
            }
            layoutChanged = true
        }
        if !acceptsFirstResponder, window?.firstResponder === self {
            window?.makeFirstResponder(nil)
        }
        if layoutChanged { NSAccessibility.post(element: self, notification: .layoutChanged) }
        reportSelectionChange()
    }

    func invalidate() {
        for button in radioButtons {
            button.owner = nil
            NSAccessibility.post(element: button, notification: .uiElementDestroyed)
        }
    }

    override func accessibilityTitle() -> String? { nil }

    override func accessibilityChildren() -> [Any]? { radioButtons }

    override func accessibilityVisibleChildren() -> [Any]? {
        radioButtons.filter { isVisible(index: $0.index) }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        radioButtons.filter { isSelected(index: $0.index) }
    }

    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }

    override func setAccessibilityFocused(_ focused: Bool) {
        if focused, acceptsFirstResponder {
            window?.makeFirstResponder(self)
        } else if !focused, window?.firstResponder === self {
            window?.makeFirstResponder(nil)
        }
    }

    override func accessibilityFrame() -> NSRect {
        screenFrame(for: bounds.intersection(viewport ?? bounds))
    }

    // AppKit assumes the point already lies inside the receiver; options scrolled out of the
    // category viewport must not answer. Only a Sendable fact crosses the isolation boundary.
    nonisolated override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let inViewport = MainActor.assumeIsolated { accessibilityFrame().contains(point) }
        return inViewport ? super.accessibilityHitTest(point) : nil
    }

    override func becomeFirstResponder() -> Bool {
        guard acceptsFirstResponder, super.becomeFirstResponder() else { return false }
        focusedIndex = selection.wrappedValue ?? radioButtons.indices.first
        focusState?.isFocused = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focusState?.isFocused = false
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        let step: Int
        switch event.keyCode {
        case 123: step = isRightToLeft ? 1 : -1
        case 124: step = isRightToLeft ? -1 : 1
        default:
            super.keyDown(with: event)
            return
        }
        if let index = SelectionNavigation.targetIndex(
            count: radioButtons.count, selectedIndex: selection.wrappedValue,
            step: step, isEnabled: isEnabled)
        {
            requestSelection(index: index)
            // A rejected setter must not move keyboard selection either.
            focusedIndex = selection.wrappedValue
        }
    }

    fileprivate func isSelected(index: Int) -> Bool { selection.wrappedValue == index }

    fileprivate func isFocused(index: Int) -> Bool {
        isAccessibilityFocused() && focusedIndex == index
    }

    fileprivate func focus(index: Int, focused: Bool) {
        if focused {
            guard acceptsFirstResponder, radioButtons.indices.contains(index) else { return }
            if window?.makeFirstResponder(self) == true {
                focusedIndex = index
                if let frame = optionFrames[index] { scrollToVisible(frame) }
                NSAccessibility.post(
                    element: radioButtons[index], notification: .focusedUIElementChanged)
            }
        } else if isFocused(index: index) {
            window?.makeFirstResponder(nil)
        }
    }

    @discardableResult
    fileprivate func requestSelection(index: Int) -> Bool {
        guard isEnabled, radioButtons.indices.contains(index) else { return false }
        if selection.wrappedValue != index {
            selection.wrappedValue = index
            reportSelectionChange()
        }
        return true
    }

    fileprivate func frame(index: Int) -> NSRect {
        screenFrame(for: optionFrames[index] ?? .zero)
    }

    private func isVisible(index: Int) -> Bool {
        guard let frame = optionFrames[index] else { return false }
        return !frame.intersection(bounds).intersection(viewport ?? bounds).isEmpty
    }

    private func screenFrame(for rect: NSRect) -> NSRect {
        guard let window, !rect.isEmpty, !rect.isNull else { return .zero }
        return window.convertToScreen(convert(rect, to: nil))
    }

    private func reportSelectionChange() {
        let selected = selection.wrappedValue
        guard selected != lastReportedSelection else { return }
        lastReportedSelection = selected
        if isAccessibilityFocused() {
            focusedIndex = selected
            if let selected, radioButtons.indices.contains(selected) {
                NSAccessibility.post(
                    element: radioButtons[selected], notification: .focusedUIElementChanged)
            }
        }
        for button in radioButtons {
            NSAccessibility.post(element: button, notification: .valueChanged)
        }
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }
}

/// Not `@MainActor`: AppKit declares `NSAccessibilityElement` nonisolated with an explicitly
/// unavailable `Sendable` conformance, so isolating this subclass could neither make it Sendable
/// nor isolate its overrides. Its own state is set at creation and only the group clears `owner`.
/// Live group state is read on the main actor by capturing the Sendable group and plain values,
/// never `self`.
final class SelectionRadioButton: NSAccessibilityElement {
    fileprivate weak var owner: SelectionRadioGroup?
    let index: Int
    let label: String

    init(owner: SelectionRadioGroup, index: Int, label: String) {
        self.owner = owner
        self.index = index
        self.label = label
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    override func accessibilityParent() -> Any? { owner }
    override func accessibilityTitle() -> String? { nil }
    override func accessibilityLabel() -> String? { label }

    override func accessibilityFrame() -> NSRect {
        guard let owner else { return .zero }
        let index = self.index
        return MainActor.assumeIsolated { owner.frame(index: index) }
    }

    override func accessibilityValue() -> Any? {
        NSNumber(value: isAccessibilitySelected())
    }

    override func isAccessibilitySelected() -> Bool {
        guard let owner else { return false }
        let index = self.index
        return MainActor.assumeIsolated { owner.isSelected(index: index) }
    }

    override func isAccessibilityEnabled() -> Bool {
        guard let owner else { return false }
        return MainActor.assumeIsolated { owner.isEnabled }
    }

    override func isAccessibilityFocused() -> Bool {
        guard let owner else { return false }
        let index = self.index
        return MainActor.assumeIsolated { owner.isFocused(index: index) }
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        guard let owner else { return }
        let index = self.index
        MainActor.assumeIsolated { owner.focus(index: index, focused: focused) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let owner else { return false }
        let index = self.index
        return MainActor.assumeIsolated { owner.requestSelection(index: index) }
    }
}
