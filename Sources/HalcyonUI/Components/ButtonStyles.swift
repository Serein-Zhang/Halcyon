import AppKit
import SwiftUI

// MARK: - Interaction state

/// Pointer, press and enabled state of one control. Styles draw from this alone, so tests and
/// offscreen renders can show every state without a pointer.
struct InteractionState: Equatable, Sendable {
    var isHovered = false
    var isPressed = false
    var isEnabled = true
    /// False under Reduce Motion: colors still respond, nothing scales.
    var allowsMotion = true

    /// Hover and press count only while the control can act.
    var hovered: Bool { isEnabled && isHovered }
    var pressed: Bool { isEnabled && isPressed }

    /// Scale while pressed.
    func scale(pressed amount: CGFloat) -> CGFloat {
        pressed && allowsMotion ? amount : 1
    }

}

/// Feeds hover, press and enabled state to a style's appearance.
private struct InteractiveButton<Appearance: View>: View {
    let isPressed: Bool
    var showsLinkCursor = false
    @ViewBuilder let appearance: (InteractionState) -> Appearance

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @State private var isHovered = false
    @State private var showsPressed = false

    var body: some View {
        let state = InteractionState(
            isHovered: isHovered, isPressed: showsPressed, isEnabled: isEnabled,
            allowsMotion: !reduceMotion)
        appearance(state)
            .onHover { inside in
                withAnimation(
                    DesignTokens.Motion.animation(
                        for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
                ) { isHovered = inside }
            }
            .onChange(of: isPressed) { pressed in
                withAnimation(
                    DesignTokens.Motion.animation(
                        for: .standard, reduceMotion: reduceMotion)
                ) { showsPressed = pressed }
            }
            .onChange(of: surfaceIsActive) { active in
                if !active { isHovered = false }
            }
            .modifier(LinkCursor(active: showsLinkCursor && state.hovered))
    }
}

/// The pointing hand, for link-like controls only.
private struct LinkCursor: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(active ? .link : nil)
        } else {
            content.modifier(PushedCursor(active: active))
        }
    }
}

/// macOS 13–14: push the pointing hand while active, and always pop what was pushed.
private struct PushedCursor: ViewModifier {
    let active: Bool
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onChange(of: active) { sync($0) }
            .onDisappear { sync(false) }
    }

    private func sync(_ wanted: Bool) {
        guard wanted != pushed else { return }
        if wanted { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        pushed = wanted
    }
}

/// Small controls use enlarged native text styles; larger ones keep the caller’s font.
private struct ControlSizeFont: ViewModifier {
    @Environment(\.controlSize) private var controlSize

    func body(content: Content) -> some View {
        switch controlSize {
        case .mini: content.font(.app(.caption))
        case .small: content.font(.app(.subheadline))
        default: content
        }
    }
}

// MARK: - Button styles

/// Text and icon buttons without a border. The highlight reaches past the label, so the label
/// keeps its alignment with its neighbors. `isLink` tints it and shows the pointing hand.
package struct QuietButtonStyle: ButtonStyle {
    var isLink = false

    package init(isLink: Bool = false) {
        self.isLink = isLink
    }

    package func makeBody(configuration: Configuration) -> some View {
        InteractiveButton(isPressed: configuration.isPressed, showsLinkCursor: isLink) { state in
            QuietButtonAppearance(label: configuration.label, state: state, isLink: isLink)
        }
    }
}

struct QuietButtonAppearance<Label: View>: View {
    let label: Label
    let state: InteractionState
    var isLink = false

    private static var horizontalBleed: CGFloat { 6 }
    private static var verticalBleed: CGFloat { 3 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        return
            tinted
            .modifier(ControlSizeFont())
            .padding(.horizontal, Self.horizontalBleed)
            .padding(.vertical, Self.verticalBleed)
            .background {
                ZStack {
                    shape.fill(DesignTokens.Colors.hoverFill).opacity(state.hovered && !state.pressed ? 1 : 0)
                    shape.fill(DesignTokens.Colors.pressFill).opacity(state.pressed ? 1 : 0)
                }
            }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(state.isEnabled ? 1 : 0.4)
            .padding(.horizontal, -Self.horizontalBleed)
            .padding(.vertical, -Self.verticalBleed)
    }

    @ViewBuilder private var tinted: some View {
        if isLink {
            label.foregroundStyle(
                state.hovered || state.pressed ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.accentText)
        } else {
            label
        }
    }
}

/// Secondary actions: a filled lozenge that reads as a button at rest. With a tint the fill and
/// label take that color (for example the accent for "back to automatic").
package struct SoftButtonStyle: ButtonStyle {
    var tint: Color?

    package init(tint: Color? = nil) {
        self.tint = tint
    }

    package func makeBody(configuration: Configuration) -> some View {
        InteractiveButton(isPressed: configuration.isPressed) { state in
            SoftButtonAppearance(label: configuration.label, state: state, tint: tint)
        }
    }
}

struct SoftButtonAppearance<Label: View>: View {
    let label: Label
    let state: InteractionState
    var tint: Color?

    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let metrics = ButtonMetrics(controlSize)
        let shape = RoundedRectangle(cornerRadius: metrics.radius, style: .continuous)
        return
            label
            .modifier(ControlSizeFont())
            .fontWeight(.medium)
            .lineLimit(1)
            .foregroundStyle(
                state.hovered || state.pressed ? DesignTokens.Colors.textPrimary : tint ?? DesignTokens.Colors.textPrimary)
            .padding(.horizontal, metrics.horizontal)
            .padding(.vertical, metrics.vertical)
            .background {
                ZStack {
                    shape.fill(tint?.opacity(0.12) ?? DesignTokens.Colors.hoverFill)
                    shape.fill(DesignTokens.Colors.hoverFill).opacity(state.hovered && !state.pressed ? 1 : 0)
                    shape.fill(DesignTokens.Colors.pressFill).opacity(state.pressed ? 1 : 0)
                }
            }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(state.isEnabled ? 1 : 0.4)
    }

}

/// The primary action: AA white-on-text-accent in light, dark-on-fill-accent in dark.
package struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color

    package init(tint: Color = DesignTokens.Colors.primaryButtonFill) {
        self.tint = tint
    }

    package func makeBody(configuration: Configuration) -> some View {
        InteractiveButton(isPressed: configuration.isPressed) { state in
            PrimaryButtonAppearance(label: configuration.label, state: state, tint: tint)
        }
    }
}

struct PrimaryButtonAppearance<Label: View>: View {
    let label: Label
    let state: InteractionState
    var tint: Color

    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let metrics = ButtonMetrics(controlSize)
        let shape = RoundedRectangle(cornerRadius: metrics.radius, style: .continuous)
        return
            label
            .modifier(ControlSizeFont())
            .fontWeight(.semibold)
            .lineLimit(1)
            .foregroundStyle(DesignTokens.Colors.primaryButtonForeground)
            .padding(.horizontal, metrics.horizontal + 2)
            .padding(.vertical, metrics.vertical)
            .background {
                ZStack {
                    shape.fill(tint)
                    shape.fill(DesignTokens.Colors.hoverFill).opacity(state.hovered && !state.pressed ? 1 : 0)
                    shape.fill(DesignTokens.Colors.pressFill).opacity(state.pressed ? 1 : 0)
                }
            }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(state.isEnabled ? 1 : 0.4)
    }
}

/// Padding and corner radius shared by filled buttons.
private struct ButtonMetrics {
    let horizontal: CGFloat
    let vertical: CGFloat
    let radius: CGFloat

    init(_ controlSize: ControlSize) {
        switch controlSize {
        case .mini, .small:
            (horizontal, vertical, radius) = (10, 4, DesignTokens.Corner.control)
        case .large:
            (horizontal, vertical, radius) = (16, 8, DesignTokens.Corner.control)
        default:
            (horizontal, vertical, radius) = (13, 6, DesignTokens.Corner.control)
        }
    }
}

/// List rows and section headers: a highlight under the pointer, a deeper one while pressed.
/// Negative `highlightInsets` let the highlight reach past the label.
package struct RowButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var highlightInsets = EdgeInsets()

    package init(tint: Color = .primary, highlightInsets: EdgeInsets = EdgeInsets()) {
        self.tint = tint
        self.highlightInsets = highlightInsets
    }

    package func makeBody(configuration: Configuration) -> some View {
        InteractiveButton(isPressed: configuration.isPressed) { state in
            RowButtonAppearance(
                label: configuration.label, state: state, tint: tint,
                highlightInsets: highlightInsets)
        }
    }
}

struct RowButtonAppearance<Label: View>: View {
    let label: Label
    let state: InteractionState
    var tint: Color = .primary
    var highlightInsets = EdgeInsets()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        return label
            .foregroundStyle(tint)
            // Clear fills do not make spacer gaps hit-testable.
            .contentShape(Rectangle())
            .background {
                ZStack {
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(state.hovered && !state.pressed ? 1 : 0)
                        .padding(highlightInsets)
                    shape.fill(DesignTokens.Colors.pressFill)
                        .opacity(state.pressed ? 1 : 0)
                        .padding(highlightInsets)
                }
            }
            .contentShape(.focusEffect, shape)
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(state.isEnabled ? 1 : 0.4)
    }
}

extension EdgeInsets {
    /// The same inset on every edge; negative values reach outward.
    static func all(_ value: CGFloat) -> EdgeInsets {
        EdgeInsets(top: value, leading: value, bottom: value, trailing: value)
    }
}

// MARK: - Hover on surfaces that are not buttons

/// A soft highlight under the pointer for rows that show detail, not actions.
private struct HoverHighlight: ViewModifier {
    var horizontalBleed: CGFloat
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    func body(content: Content) -> some View {
        content
            // Keep the highlight from flickering across spacer gaps.
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .fill(DesignTokens.Colors.hoverFill)
                    .opacity(isHovered ? 1 : 0)
                    .padding(.horizontal, -horizontalBleed)
                    .animation(
                        DesignTokens.Motion.animation(
                            for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                        value: isHovered)
            )
            .onHover { isHovered = $0 }
            .onChange(of: surfaceIsActive) { active in
                if !active { isHovered = false }
            }
    }
}

extension View {
    package func hoverHighlight(horizontalBleed: CGFloat = 8) -> some View {
        modifier(HoverHighlight(horizontalBleed: horizontalBleed))
    }
}

