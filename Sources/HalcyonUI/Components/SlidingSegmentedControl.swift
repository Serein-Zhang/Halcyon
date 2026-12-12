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

/// Rail options sink like other buttons. Disabled rails draw no press state and keep full
/// opacity, so a disabled choice stays readable.
enum SelectionOptionPress {
    static func scale(pressed: Bool, isEnabled: Bool, reduceMotion: Bool) -> CGFloat {
        guard isEnabled else { return 1 }
        return DesignTokens.Motion.pressScale(pressed: pressed, reduceMotion: reduceMotion)
    }

    static func opacity(pressed: Bool, isEnabled: Bool, reduceMotion: Bool) -> Double {
        guard isEnabled else { return 1 }
        return pressed && reduceMotion ? 0.78 : 1
    }
}

struct SelectionOptionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SelectionOptionButtonAppearance(configuration: configuration)
    }
}

private struct SelectionOptionButtonAppearance: View {
    let configuration: ButtonStyle.Configuration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(SelectionOptionPress.scale(
                pressed: configuration.isPressed, isEnabled: isEnabled, reduceMotion: reduceMotion))
            .opacity(SelectionOptionPress.opacity(
                pressed: configuration.isPressed, isEnabled: isEnabled, reduceMotion: reduceMotion))
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}

/// Shared visuals, keyboard interaction and semantic representation for both rail styles.
struct SlidingSelectionRail<Value: Hashable>: View {
    let title: String
    let options: [SegmentedControl<Value>.Option]
    @Binding var selection: Value
    let contentWidth: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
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
        let layout = contentWidth
            ? AnyLayout(CategoryTabsFlow()) : AnyLayout(HStackLayout(spacing: 0))
        layout {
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
                            !isEnabled
                                ? DesignTokens.Colors.textSecondary
                                : (option.id == selection || hovered == option.id
                                    ? DesignTokens.Colors.textPrimary
                                    : DesignTokens.Colors.textSecondary))
                        .lineLimit(contentWidth ? nil : 1)
                        .fixedSize(horizontal: !contentWidth, vertical: contentWidth)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: contentWidth ? nil : .infinity)
                        .frame(minHeight: contentWidth ? height - 4 : nil)
                        .frame(height: contentWidth ? nil : height - 4)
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
                .buttonStyle(SelectionOptionButtonStyle())
                .focusable(false)
                .onHover { inside in
                    guard isEnabled else { return }
                    guard surfaceIsActive else {
                        hovered = nil
                        return
                    }
                    let animation = reduceMotion
                        ? nil
                        : (inside
                            ? DesignTokens.Motion.hoverIn : DesignTokens.Motion.hoverOut)
                    withAnimation(animation) {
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
        .frame(minHeight: contentWidth ? height : nil)
        .frame(height: contentWidth ? nil : height)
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
        .animation(
            surfaceIsActive
                ? DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion) : nil,
            value: selection)
        .onChange(of: isEnabled) { enabled in
            if !enabled { hovered = nil }
        }
        .onChange(of: surfaceIsActive) { active in
            if !active { hovered = nil }
        }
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
                optionFrames: optionFrames,
                isEnabled: isEnabled, isRightToLeft: layoutDirection == .rightToLeft,
                focus: nativeFocus)
                .allowsHitTesting(false)
        }
    }

    private var selectedSurface: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous)
        return shape
            // Disabled choices remain readable but lose the raised, interactive thumb.
            .fill(
                !isEnabled ? DesignTokens.Colors.surfaceRaised
                    : (colorScheme == .dark
                        ? DesignTokens.Colors.hoverFill : DesignTokens.Colors.surface))
            .overlay(alignment: .top) {
                if isEnabled {
                    let edge = shape.strokeBorder(
                        DesignTokens.Colors.edgeHighlight,
                        lineWidth: colorScheme == .dark ? 1 / max(displayScale, 1) : 1)
                    if colorScheme == .dark {
                        edge.mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0),
                                    .init(color: .clear, location: 0.6),
                                ],
                                startPoint: .top,
                                endPoint: .bottom)
                        }
                    } else {
                        edge
                    }
                }
            }
            .shadow(
                color: isEnabled && colorScheme == .light
                    ? DesignTokens.Colors.lightShadow : .clear,
                radius: 2, x: 0, y: 1)
    }
}

/// Keep each category together, wrapping at the same zero gap as the single-row rail.
private struct CategoryTabsFlow: Layout {
    typealias Cache = ()

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGSize {
        arrange(subviews: subviews, width: proposal.width)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        _ = arrange(subviews: subviews, width: bounds.width, in: bounds)
    }

    private func arrange(
        subviews: Subviews, width: CGFloat?, in bounds: CGRect? = nil
    ) -> CGSize {
        let availableWidth = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let idealSize = subview.sizeThatFits(.unspecified)
            let size = idealSize.width > availableWidth
                ? subview.sizeThatFits(ProposedViewSize(width: availableWidth, height: nil))
                : idealSize
            if x > 0 && x + size.width > availableWidth {
                x = 0
                y += rowHeight + DesignTokens.Spacing.x1
                rowHeight = 0
            }
            if let bounds {
                subview.place(
                    at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                    anchor: .topLeading, proposal: ProposedViewSize(size))
            }
            x += size.width
            usedWidth = max(usedWidth, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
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
