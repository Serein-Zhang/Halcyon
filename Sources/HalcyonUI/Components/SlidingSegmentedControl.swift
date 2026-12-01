import SwiftUI

/// A neutral sliding rail. The binding remains the only source of selected state:
/// a setter may reject a request or keep the old value while confirmation is pending.
package struct SegmentedControl<Value: Hashable>: View {
    package struct Option: Identifiable {
        package let id: Value
        package let title: String

        package init(_ title: String, value: Value) {
            self.id = value
            self.title = title
        }
    }

    let title: String
    let options: [Option]
    @Binding var selection: Value

    package init(_ title: String, options: [Option], selection: Binding<Value>) {
        self.title = title
        self.options = options
        self._selection = selection
    }

    package var body: some View {
        SlidingSelectionRail(
            title: title, options: options, selection: $selection, contentWidth: false)
    }
}

enum SelectionControlMetrics {
    static func height(compact: Bool) -> CGFloat { compact ? 24 : 28 }
}

/// Shared visuals, keyboard interaction and semantic representation for both rail styles.
struct SlidingSelectionRail<Value: Hashable>: View {
    let title: String
    let options: [SegmentedControl<Value>.Option]
    @Binding var selection: Value
    let contentWidth: Bool
    var visibleBounds: CGRect? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Namespace private var slider
    @StateObject private var nativeFocus = SelectionControlFocus()
    @State private var optionFrames: [Int: CGRect] = [:]
    @State private var hovered: Value?
    @State private var focusRing = FocusRingState<Value>()

    private var height: CGFloat {
        contentWidth ? 32 : SelectionControlMetrics.height(
            compact: controlSize == .small || controlSize == .mini)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button {
                    guard isEnabled else { return }
                    focusRing.pointerDidChoose(option.id)
                    nativeFocus.requestFocus()
                    if option.id != selection { selection = option.id }
                } label: {
                    Text(option.title)
                        .font(.system(size: DesignTokens.TypeSize.body, weight: .medium))
                        .foregroundStyle(
                            option.id == selection || (isEnabled && hovered == option.id)
                                ? DesignTokens.Colors.textPrimary
                                : DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: contentWidth ? nil : .infinity)
                        .frame(height: height - 4)
                        .background {
                            // Hover only brightens the label: one surface — the slider — marks
                            // the selection, so two options never look selected at once.
                            if option.id == selection {
                                if reduceMotion {
                                    selectedSurface.transition(.opacity)
                                } else {
                                    selectedSurface
                                        .matchedGeometryEffect(id: "selection", in: slider)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { inside in
                    withAnimation(
                        surfaceIsActive
                            ? (inside ? DesignTokens.Motion.hoverIn : DesignTokens.Motion.hoverOut)
                            : nil
                    ) {
                        if inside { hovered = option.id }
                        else if hovered == option.id { hovered = nil }
                    }
                }
                .id(option.id)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: SelectionOptionFramesKey.self,
                            value: [index: geometry.frame(in: .named(slider))])
                    }
                }
            }
        }
        .padding(2)
        .frame(height: height)
        .coordinateSpace(name: slider)
        .onPreferenceChange(SelectionOptionFramesKey.self) { optionFrames = $0 }
        .background(DesignTokens.Colors.hoverFill, in: shape)
        .overlay {
            shape
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay {
            shape
                .strokeBorder(DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                .opacity(focusRing.showsRing(
                    isFocused: nativeFocus.isFocused, isEnabled: isEnabled) ? 1 : 0)
                .allowsHitTesting(false)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .animation(
            surfaceIsActive
                ? DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion) : nil,
            value: selection)
        .onChange(of: nativeFocus.isFocused) { focused in
            focusRing.focusDidChange(isFocused: focused)
        }
        .onChange(of: selection) { value in
            focusRing.selectionDidChange(to: value)
        }
        // Only the native bridge is exposed. The visible buttons keep mouse/hover delivery.
        .accessibilityHidden(true)
        .overlay {
            SelectionAccessibilityBridge(
                title: title, options: options, selection: $selection,
                optionFrames: optionFrames, visibleBounds: visibleBounds,
                isEnabled: isEnabled, isRightToLeft: layoutDirection == .rightToLeft,
                focus: nativeFocus)
                .allowsHitTesting(false)
        }
    }

    private var selectedSurface: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous)
        return shape
            // Dark: one more hoverFill layer on the track, so the thumb reads lighter than the
            // groove (a solid surfaceRaised thumb read darker than the 8% white track).
            .fill(colorScheme == .dark ? DesignTokens.Colors.hoverFill : DesignTokens.Colors.surface)
            .overlay(alignment: .top) {
                shape
                    .strokeBorder(DesignTokens.Colors.edgeHighlight, lineWidth: 1)
            }
            .shadow(
                color: colorScheme == .light ? DesignTokens.Colors.lightShadow : .clear,
                radius: 2, x: 0, y: 1)
    }
}

/// Whether the rail draws its focus ring. Focus that arrives with a click keeps the arrow keys
/// working but draws no ring; the ring appears on Tab focus, or once the keyboard moves the
/// selection to a value the pointer did not pick. Losing focus forgets the click.
struct FocusRingState<Value: Hashable> {
    private var pointerSelection: Value?
    private var pointerFocused = false

    mutating func pointerDidChoose(_ value: Value) {
        pointerFocused = true
        pointerSelection = value
    }

    mutating func focusDidChange(isFocused: Bool) {
        if !isFocused { pointerFocused = false }
    }

    mutating func selectionDidChange(to value: Value) {
        if value != pointerSelection { pointerFocused = false }
    }

    func showsRing(isFocused: Bool, isEnabled: Bool) -> Bool {
        isFocused && !pointerFocused && isEnabled
    }
}

/// Index arithmetic stays independent of SwiftUI focus delivery and asynchronous setters.
enum SelectionNavigation {
    static func targetIndex(
        count: Int, selectedIndex: Int?, step: Int, isEnabled: Bool
    ) -> Int? {
        guard isEnabled, count > 0, step == -1 || step == 1 else { return nil }
        guard let selectedIndex, (0..<count).contains(selectedIndex) else {
            return step > 0 ? 0 : count - 1
        }
        let next = selectedIndex + step
        return (0..<count).contains(next) ? next : nil
    }
}
