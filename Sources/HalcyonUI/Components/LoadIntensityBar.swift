import HalcyonCore
import SwiftUI

/// A load bar whose opacity carries intensity while hue stays in its data category.
package struct LoadIntensityBar: View {
    let fraction: Double?
    let tint: Color
    let statusColor: Color?
    let height: CGFloat

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        fraction: Double?, tint: Color, statusColor: Color? = nil,
        height: CGFloat = 6
    ) {
        self.fraction = fraction
        self.tint = tint
        self.statusColor = statusColor
        self.height = height
    }

    package var body: some View {
        GeometryReader { geometry in
            let valid = fraction.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil } ?? 0
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hairline)
                Capsule()
                    .fill(LoadIntensityGradient.make(tint: tint, statusColor: statusColor))
                    .frame(width: geometry.size.width * valid)
            }
        }
        .frame(height: height)
        .animation(
            surfaceIsActive && !reduceMotion
                ? DesignTokens.Motion.animation(for: .standard, reduceMotion: false) : nil,
            value: fraction
        )
        .accessibilityHidden(true)
    }
}

