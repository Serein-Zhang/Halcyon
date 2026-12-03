import AppKit
import SwiftUI

package struct ChartThresholdColoring: Equatable {
    package var threshold: Double
    package var below: Color
    package var above: Color
    package var transition: Double

    package init(threshold: Double, below: Color, above: Color, transition: Double = 1) {
        self.threshold = threshold
        self.below = below
        self.above = above
        self.transition = transition
    }

    package static func temperature(threshold: Double) -> ChartThresholdColoring {
        .init(
            threshold: threshold,
            below: DesignTokens.Colors.accent,
            above: DesignTokens.Colors.statusAttention)
    }

    func resolvedColors(appearance: NSAppearance) -> (below: NSColor, above: NSColor) {
        func resolve(_ color: Color) -> NSColor {
            var resolved = NSColor(color)
            appearance.performAsCurrentDrawingAppearance {
                resolved = resolved.usingColorSpace(.sRGB) ?? resolved
            }
            return resolved
        }
        return (resolve(below), resolve(above))
    }

    func resolvedColor(at value: Double, appearance: NSAppearance) -> NSColor {
        let colors = resolvedColors(appearance: appearance)
        return resolvedColor(at: value, below: colors.below, above: colors.above)
    }

    func resolvedColor(at value: Double, below lower: NSColor, above upper: NSColor) -> NSColor {
        guard value.isFinite, threshold.isFinite else { return lower }
        let width = transition.isFinite ? max(0, transition) : 0
        let fraction: Double
        if width == 0 {
            fraction = value >= threshold ? 1 : 0
        } else {
            fraction = min(1, max(0, (value - (threshold - width)) / (2 * width)))
        }
        return OKLabColor.interpolate(from: lower, to: upper, fraction: fraction) ?? lower
    }
}
