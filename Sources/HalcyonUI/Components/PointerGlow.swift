import SwiftUI

/// Geometry is shared with deterministic Reduce Motion tests; no display link or timer is needed.
enum PointerGlowGeometry {
    static let radius: CGFloat = 160
    static let minimumStep: CGFloat = 2

    static func shouldMove(from old: CGPoint?, to new: CGPoint, reduceMotion: Bool) -> Bool {
        guard !reduceMotion else { return false }
        guard let old else { return true }
        let deltaX = new.x - old.x
        let deltaY = new.y - old.y
        return deltaX * deltaX + deltaY * deltaY >= minimumStep * minimumStep
    }

    static func center(pointer: CGPoint?, size: CGSize, reduceMotion: Bool) -> CGPoint {
        guard !reduceMotion, let pointer else {
            return CGPoint(x: size.width / 2, y: size.height / 2)
        }
        return pointer
    }

    static func opacity(scheme: ColorScheme, reduceMotion: Bool) -> Double {
        (scheme == .dark ? 0.14 : 0.07) * (reduceMotion ? 0.5 : 1)
    }
}

@MainActor
final class CardPointerTracker: ObservableObject {
    @Published private(set) var isHovering = false
    @Published private(set) var pointer: CGPoint?

    func hover(_ phase: HoverPhase, tracksPointer: Bool, reduceMotion: Bool) {
        switch phase {
        case .active(let location):
            if !isHovering { isHovering = true }
            guard tracksPointer,
                  PointerGlowGeometry.shouldMove(
                    from: pointer, to: location, reduceMotion: reduceMotion)
            else { return }
            if pointer != location { pointer = location }
        case .ended:
            reset()
        }
    }

    func reset() {
        if isHovering { isHovering = false }
        if pointer != nil { pointer = nil }
    }
}

/// Renders the glow behind actionable cards. Pointer motion invalidates this layer, not card content.
struct PointerGlow: View {
    let tint: Color
    let cornerRadius: CGFloat
    @ObservedObject var tracker: CardPointerTracker

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    var body: some View {
        GeometryReader { geometry in
            let center = PointerGlowGeometry.center(
                pointer: tracker.pointer, size: geometry.size, reduceMotion: reduceMotion)
            let unitCenter = UnitPoint(
                x: center.x / max(geometry.size.width, 1),
                y: center.y / max(geometry.size.height, 1))
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let showsGlow = tracker.isHovering && isEnabled && surfaceIsActive && !reduceTransparency
            ZStack {
                RadialGradient(
                    colors: [tint.opacity(PointerGlowGeometry.opacity(
                        scheme: colorScheme, reduceMotion: reduceMotion)), .clear],
                    center: unitCenter, startRadius: 0, endRadius: PointerGlowGeometry.radius)
                if colorScheme == .dark {
                    shape.strokeBorder(
                        DesignTokens.Colors.pointerEdgeHighlight,
                        lineWidth: 1 / max(displayScale, 1))
                        .mask {
                            RadialGradient(
                                colors: [.white, .clear], center: unitCenter,
                                startRadius: 0, endRadius: PointerGlowGeometry.radius)
                        }
                        .opacity(reduceMotion ? 0.5 : 1)
                }
            }
            .clipShape(shape)
            .animation(nil, value: center)
            .opacity(showsGlow ? 1 : 0)
            .animation(
                surfaceIsActive
                    ? DesignTokens.Motion.animation(
                        for: showsGlow ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
                    : nil,
                value: showsGlow)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
