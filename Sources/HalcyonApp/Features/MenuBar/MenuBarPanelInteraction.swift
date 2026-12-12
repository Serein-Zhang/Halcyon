import AppKit
import HalcyonUI
import SwiftUI

/// Pointer hover for the menu bar panel. The popover is made key without activating the
/// accessory app, so SwiftUI's `onHover` (tracking only in the active app) never fires there.
/// This tracking area is `activeAlways` and never takes part in hit testing.
private struct PanelHoverTracking: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> PanelHoverTrackingView {
        let view = PanelHoverTrackingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: PanelHoverTrackingView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: PanelHoverTrackingView, coordinator: ()) {
        view.onChange = nil
    }
}

final class PanelHoverTrackingView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    private var inside = false
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingArea == nil {
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }
    }

    override func mouseEntered(with event: NSEvent) { report(true) }
    override func mouseExited(with event: NSEvent) { report(false) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { report(false) }
    }

    private func report(_ value: Bool) {
        guard value != inside else { return }
        inside = value
        onChange?(value)
    }
}

extension View {
    /// Reports pointer entry and exit, including in the non-activated menu bar popover.
    func panelHover(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        background(PanelHoverTracking(onChange: action))
    }
}

/// The panel's one interactive look for rows, readouts and footer actions: a material-relative
/// hover fill that reaches `bleed` past the label, a deeper press fill and a 0.985 press scale
/// (none under Reduce Motion). Label content without its own color brightens from secondary
/// to primary text while hovered or pressed. Hover clears whenever the panel stops being shown.
struct PanelRowButtonStyle: ButtonStyle {
    var horizontalBleed: CGFloat = 6
    var verticalBleed: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        PanelRowButtonAppearance(
            label: configuration.label, pressed: configuration.isPressed,
            horizontalBleed: horizontalBleed, verticalBleed: verticalBleed)
    }
}

private struct PanelRowButtonAppearance<Label: View>: View {
    let label: Label
    let pressed: Bool
    let horizontalBleed: CGFloat
    let verticalBleed: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @State private var hovering = false

    var body: some View {
        let state = PanelInteraction(
            hovering: hovering && surfaceIsActive, pressed: pressed, enabled: isEnabled,
            reduceMotion: reduceMotion)
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        return label
            .foregroundStyle(
                state.brightens ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
            .background {
                ZStack {
                    shape.fill(DesignTokens.Colors.hoverFill).opacity(state.hoverFillOpacity)
                    shape.fill(DesignTokens.Colors.pressFill).opacity(state.pressFillOpacity)
                }
                .padding(.horizontal, -horizontalBleed)
                .padding(.vertical, -verticalBleed)
            }
            .contentShape(Rectangle())
            .scaleEffect(state.scale)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(
                DesignTokens.Motion.animation(
                    for: state.hovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                value: state.hovered)
            .animation(
                DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion),
                value: state.pressed)
            .panelHover { hovering = $0 }
            .onChange(of: surfaceIsActive) { active in
                if !active { hovering = false }
            }
    }
}

/// Pure visual state of one panel control, so tests can check every combination.
struct PanelInteraction: Equatable {
    let hovered: Bool
    let pressed: Bool
    let reduceMotion: Bool

    init(hovering: Bool, pressed: Bool, enabled: Bool, reduceMotion: Bool) {
        hovered = enabled && hovering
        self.pressed = enabled && pressed
        self.reduceMotion = reduceMotion
    }

    var brightens: Bool { hovered || pressed }
    var hoverFillOpacity: Double { hovered && !pressed ? 1 : 0 }
    var pressFillOpacity: Double { pressed ? 1 : 0 }
    var scale: CGFloat { DesignTokens.Motion.pressScale(pressed: pressed, reduceMotion: reduceMotion) }
}
