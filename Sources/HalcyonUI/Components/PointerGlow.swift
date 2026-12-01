import SwiftUI

/// Geometry is shared with deterministic Reduce Motion tests; no display link or timer is needed.
enum PointerGlowGeometry {
    static let radius: CGFloat = 160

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

/// Lives only behind actionable cards. Pointer motion invalidates this background, not its content.
struct PointerGlow: View {
    let tint: Color
    let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    @State private var pointer: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let center = PointerGlowGeometry.center(
                pointer: pointer, size: geometry.size, reduceMotion: reduceMotion)
            let unitCenter = UnitPoint(
                x: center.x / max(geometry.size.width, 1),
                y: center.y / max(geometry.size.height, 1))
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let showsGlow = isHovering && isEnabled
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
                DesignTokens.Motion.animation(
                    for: showsGlow ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                value: showsGlow)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    // In Reduce Motion, enter/exit still fade but movement causes no state writes.
                    if !reduceMotion || pointer == nil {
                        pointer = reduceMotion
                            ? CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                            : location
                    }
                    if !isHovering { isHovering = true }
                case .ended:
                    isHovering = false
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
