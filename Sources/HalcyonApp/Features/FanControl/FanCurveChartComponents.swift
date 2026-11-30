import AppKit
import HalcyonUI
import SwiftUI

/// Output-colored handles become accent-colored when selected or held.
struct PointHandle: View {
    enum Emphasis {
        case normal, hovered, selected, dragging
    }

    let emphasis: Emphasis
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = emphasis == .selected || emphasis == .dragging
        let diameter: CGFloat = emphasis == .normal ? 10 : 12
        let halo: CGFloat = emphasis == .dragging ? 28 : 22
        ZStack {
            if emphasis != .normal {
                Circle()
                    .fill(
                        (active ? DesignTokens.Colors.accent : curveTint).opacity(
                            emphasis == .dragging ? 0.26 : 0.16)
                    )
                    .frame(width: halo, height: halo)
            }
            Circle()
                .fill(active ? DesignTokens.Colors.accent : DesignTokens.Colors.surface)
                .frame(width: diameter, height: diameter)
            Circle()
                .strokeBorder(active ? DesignTokens.Colors.surface : curveTint, lineWidth: 2)
                .frame(width: diameter, height: diameter)
        }
        .frame(width: 30, height: 30)
        .animation(
            DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion),
            value: emphasis)
    }
}

/// The estimated curve target stays distinct from editable handles.
struct OutputMarker: View {
    var body: some View {
        ZStack {
            Circle().fill(curveTint.opacity(0.3)).frame(width: 22, height: 22)
            Circle().fill(curveTint).frame(width: 9, height: 9)
            Circle().strokeBorder(DesignTokens.Colors.surface, lineWidth: 1.5).frame(
                width: 9, height: 9)
        }
        .frame(width: 20, height: 20)
    }
}

/// The exact values of the point under the pointer or in hand.
struct ValueBubble: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule))
            .fixedSize()
    }
}

enum Grab: Equatable {
    case none, idle, active
}

/// An open hand over a point the pointer can grab, a closed one while dragging it.
struct GrabCursor: ViewModifier {
    let grab: Grab

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(
                grab == .active ? .grabActive : grab == .idle ? .grabIdle : nil)
        } else {
            content.modifier(PushedGrabCursor(grab: grab))
        }
    }
}

/// macOS 13–14: push the hand while it applies, and always pop what was pushed.
private struct PushedGrabCursor: ViewModifier {
    let grab: Grab
    @State private var pushed = Grab.none

    func body(content: Content) -> some View {
        content
            .onChange(of: grab) { sync($0) }
            .onDisappear { sync(.none) }
    }

    private func sync(_ wanted: Grab) {
        guard wanted != pushed else { return }
        if pushed != .none { NSCursor.pop() }
        switch wanted {
        case .none: break
        case .idle: NSCursor.openHand.push()
        case .active: NSCursor.closedHand.push()
        }
        pushed = wanted
    }
}
