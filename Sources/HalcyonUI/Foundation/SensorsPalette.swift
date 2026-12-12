import AppKit
import HalcyonCore
import SwiftUI

/// Semantic colors owned by the Sensors (散热) page. Every other surface keeps the app-wide
/// `TemperatureRamp` and category colors; nothing here is part of the global theme.
///
/// Mapping, by absolute temperature (same °C → same color at every scale and in °F):
/// - ≤ 40 °C indigo iris → 55 °C iris → 68 °C pale lavender: the normal working range.
/// - 80 °C apricot: warm. The lavender → apricot segment passes through a soft rose in OKLab.
/// - 90 °C coral → ≥ 98 °C coral red: hot. `alert` is that coral red and also marks a reading
///   crossing the user's notification threshold, so "above my threshold" and "very hot" agree.
/// - Fans are a separate cold blue, used only on graphics (glyphs, dots), never on RPM numbers.
/// - Unknown readings have no color: callers show `DesignReadout`'s "—" in tertiary text and
///   draw no fill. System thermal pressure keeps the app's status colors on its capsule.
///
/// Every ramp color is ≥ 4.5:1 against canvas, sidebar, surface, raised and floating surfaces
/// in its scheme, sampled every 1 °C from 30 to 110 °C, so it can color temperature numbers.
package enum SensorsPalette {
    package static let temperature = TemperatureColorScale(anchors: [
        .init(40, dark: 0x8C8CF7, light: 0x4B45D6),
        .init(55, dark: 0xA897FA, light: 0x6A4BD2),
        .init(68, dark: 0xCDB8FE, light: 0x8A44C2),
        .init(80, dark: 0xFDB27A, light: 0xA9520C),
        .init(90, dark: 0xFF8A70, light: 0xBF3A2C),
        .init(98, dark: 0xFF5E66, light: 0xBE1E3C),
    ])

    /// Threshold crossings and the dashed threshold line on Sensors charts.
    package static let alertNSColor = dynamic(dark: 0xFF5E66, light: 0xBE1E3C)
    package static let alert = Color(nsColor: alertNSColor)

    /// Fan graphics on the Sensors page: a cold blue clear of the iris temperature range.
    package static let fanNSColor = dynamic(dark: 0x6CB4FF, light: 0x1F6FC5)
    package static let fan = Color(nsColor: fanNSColor)

    /// The color for a temperature number or fill; nil for unknown (non-finite or absent) values.
    package static func color(at celsius: Double?, scheme: ColorScheme) -> Color? {
        celsius.flatMap { temperature.color(at: $0, scheme: scheme) }
    }

    /// Chart coloring for Sensors temperature series whose values are in `unit`. Below the
    /// threshold the line follows the absolute ramp; within ±1 °C of the threshold it blends to
    /// `alert`. `displayThreshold` is in the same display unit as the plotted values, and the
    /// blend width is the same 1 °C difference expressed in that unit (1.8 °F).
    package static func chartColoring(
        threshold displayThreshold: Double, unit: TemperatureUnit
    ) -> ChartThresholdColoring {
        .init(
            threshold: displayThreshold, ramp: temperature, unit: unit, above: alert,
            transition: unit.value(fromCelsius: 1) - unit.value(fromCelsius: 0))
    }

    private static func dynamic(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
        }
    }
}
