import AppKit
import SwiftUI

// MARK: - Tokens

/// Shared motion for page changes, pointer feedback and status changes.
/// Per-sample readings animate in Core Animation; Reduce Motion suppresses movement.
package enum Motion {
    /// The incoming page in the main window.
    package static let page = Animation.spring(response: 0.34, dampingFraction: 0.88)
    /// The outgoing page leaves quickly so two pages never read as one.
    static let pageExit = Animation.easeOut(duration: 0.12)
    /// Reduce Motion: pages crossfade in place.
    package static let fade = Animation.easeInOut(duration: 0.18)
    static let pageOffset: CGFloat = 8


    /// Pointer entering or leaving a control.
    static let hover = Animation.easeOut(duration: 0.15)
    /// Mouse down sinks at once; mouse up springs back.
    static let pressIn = Animation.easeOut(duration: 0.08)
    static let pressOut = Animation.spring(response: 0.3, dampingFraction: 0.65)

    /// Status colors and labels crossfading.
    package static let status = Animation.easeInOut(duration: 0.3)
    /// Disclosure chevrons and the rows they reveal.
    package static let disclosure = Animation.easeInOut(duration: 0.2)


    package static func pageTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: pageOffset)),
            removal: .opacity.animation(pageExit))
    }
}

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
    @State private var isHovered = false
    @State private var showsPressed = false

    var body: some View {
        let state = InteractionState(
            isHovered: isHovered, isPressed: showsPressed, isEnabled: isEnabled,
            allowsMotion: !reduceMotion)
        appearance(state)
            .onHover { inside in
                withAnimation(Motion.hover) { isHovered = inside }
            }
            .onChange(of: isPressed) { pressed in
                withAnimation(pressed ? Motion.pressIn : Motion.pressOut) { showsPressed = pressed }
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
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return tinted
            .modifier(ControlSizeFont())
            .padding(.horizontal, Self.horizontalBleed)
            .padding(.vertical, Self.verticalBleed)
            .background(shape.fill(Color.primary.opacity(state.pressed ? 0.10 : state.hovered ? 0.06 : 0)))
            .contentShape(shape)
            .scaleEffect(state.scale(pressed: 0.96))
            .opacity(state.isEnabled ? 1 : 0.4)
            .padding(.horizontal, -Self.horizontalBleed)
            .padding(.vertical, -Self.verticalBleed)
    }

    @ViewBuilder private var tinted: some View {
        if isLink {
            label.foregroundStyle(Color.primary)
        } else {
            label
        }
    }
}

/// Compact controls with neutral pointer feedback.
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
        let metrics = metrics
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return label
            .modifier(ControlSizeFont())
            .lineLimit(1)
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
            .padding(.horizontal, metrics.horizontal)
            .padding(.vertical, metrics.vertical)
            .background(shape.fill(Color.primary.opacity(state.pressed ? 0.10 : state.hovered ? 0.06 : 0)))
            .contentShape(shape)
            .scaleEffect(state.scale(pressed: 0.97))
            .opacity(state.isEnabled ? 1 : 0.45)
    }

    private var metrics: (horizontal: CGFloat, vertical: CGFloat, radius: CGFloat) {
        switch controlSize {
        case .mini, .small: (9, 3, 6)
        case .large: (14, 7, 8)
        default: (12, 5, 7)
        }
    }
}

/// A selectable card responds to pointer and press with fill only, never elevation.
package struct CardButtonStyle: ButtonStyle {
    var selected = false

    package init(selected: Bool = false) {
        self.selected = selected
    }

    package func makeBody(configuration: Configuration) -> some View {
        InteractiveButton(isPressed: configuration.isPressed) { state in
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
                        .fill(Color.primary.opacity(state.pressed ? 0.10 : state.hovered ? 0.055 : 0)))
                .instrumentCard(selected: selected)
                .contentShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
                .opacity(state.isEnabled ? 1 : 0.5)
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
        label
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(Color.primary.opacity(state.pressed ? 0.10 : state.hovered ? 0.06 : 0))
                    .padding(highlightInsets))
            .scaleEffect(state.scale(pressed: 0.99))
            .opacity(state.isEnabled ? 1 : 0.5)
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

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.055 : 0))
                    .padding(.horizontal, -horizontalBleed)
                    .animation(Motion.hover, value: isHovered))
            .onHover { isHovered = $0 }
    }
}

extension View {
    package func hoverHighlight(horizontalBleed: CGFloat = 8) -> some View {
        modifier(HoverHighlight(horizontalBleed: horizontalBleed))
    }
}

// MARK: - State changes

/// Animates what changes with `value`, only while the surface is on screen. Meant for state
/// changes such as the control mode or thermal pressure; per-sample readings animate in Core
/// Animation instead (see `ValueLayers.swift`). Movement stops under Reduce Motion; color and
/// opacity fades (`moves: false`) still run.
private struct ValueMotion<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    let moves: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    func body(content: Content) -> some View {
        content.animation(
            surfaceIsActive && !(moves && reduceMotion) ? animation : nil, value: value)
    }
}

extension View {
    package func motion<Value: Equatable>(_ animation: Animation, value: Value, moves: Bool = true)
        -> some View
    {
        modifier(ValueMotion(animation: animation, value: value, moves: moves))
    }
}

