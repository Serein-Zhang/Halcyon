import AppKit
import MistCore
import SwiftUI

/// 清晏's visual language: ink and paper neutrals with one celadon (天青) accent. Surfaces sit on a
/// faint accent wash; cards are lit from above (shadow in light mode, a highlight edge in dark).
package enum Theme {
    package static let fontIncrease: CGFloat = 2
    package static let pagePadding: CGFloat = 28
    package static let sectionSpacing: CGFloat = 24
    package static let rowSpacing: CGFloat = 12
    package static let cardPadding: CGFloat = 18
    package static let gridSpacing: CGFloat = 14
    package static let controlRadius: CGFloat = 8
    package static let panelRadius: CGFloat = 16

    /// Brand accent for tint, selection and links (天青, celadon).
    package static let accent = Color(nsColor: accentColor)
    static let accentColor = dynamic(
        light: NSColor(srgbRed: 0.078, green: 0.463, blue: 0.529, alpha: 1),
        dark: NSColor(srgbRed: 0.380, green: 0.788, blue: 0.835, alpha: 1))
    /// Fill behind white labels: deep enough for contrast in both appearances.
    package static let accentFill = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.078, green: 0.463, blue: 0.529, alpha: 1),
            dark: NSColor(srgbRed: 0.137, green: 0.541, blue: 0.600, alpha: 1)))
    /// Ink of the brand tile and of neutral icon tiles.
    package static let ink = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.322, green: 0.353, blue: 0.392, alpha: 1),
            dark: NSColor(srgbRed: 0.427, green: 0.459, blue: 0.502, alpha: 1)))

    static let cardFill = Color(
        nsColor: dynamic(
            light: NSColor.white.withAlphaComponent(0.86),
            dark: NSColor.white.withAlphaComponent(0.055)))
    static let cardStroke = Color(
        nsColor: dynamic(
            light: NSColor.black.withAlphaComponent(0.07),
            dark: NSColor.white.withAlphaComponent(0.07)))
    /// Top edge of a card: a faint highlight, as if lit from above.
    static let cardHighlight = Color(
        nsColor: dynamic(
            light: NSColor.white.withAlphaComponent(0.9),
            dark: NSColor.white.withAlphaComponent(0.14)))
    static let cardShadow = Color(
        nsColor: dynamic(
            light: NSColor.black.withAlphaComponent(0.06),
            dark: NSColor.black.withAlphaComponent(0.25)))
    /// Neutral control fill at rest, under the pointer and while pressed.
    static let controlFill = Color.primary.opacity(0.06)
    static let controlHover = Color.primary.opacity(0.10)
    static let controlPress = Color.primary.opacity(0.15)
    /// Selected thumb of a segmented choice.
    static let thumbFill = Color(
        nsColor: dynamic(light: .white, dark: NSColor.white.withAlphaComponent(0.16)))
    /// Status colors: normal readings, values worth attention, and alarms. User-adjustable.
    package static var normalTemperature: Color { Palette.color(.statusNormal) }
    package static var warning: Color { Palette.color(.statusWarning) }
    package static var alarm: Color { Palette.color(.statusCritical) }

    /// Module colors, user-adjustable in Settings ▸ Colors.
    package static var power: Color { Palette.color(.power) }
    package static var cpu: Color { Palette.color(.cpu) }
    package static var memory: Color { Palette.color(.memory) }
    package static var gpu: Color { Palette.color(.gpu) }
    package static var disk: Color { Palette.color(.disk) }
    package static var networkDownload: Color { Palette.color(.networkDownload) }
    package static var networkUpload: Color { Palette.color(.networkUpload) }
    package static var battery: Color { Palette.color(.battery) }
    package static var sensors: Color { Palette.color(.sensors) }

    /// Fans alternate between the two fan colors.

    package static func fanColor(_ id: Int) -> Color {
        Palette.color(id % 2 == 1 ? .fan2 : .fan1)
    }
    package static let faint = Color(nsColor: .tertiaryLabelColor)
    package static let rule = Color(nsColor: .separatorColor)
    package static let panel = Color.primary.opacity(0.035)
    static var trackColor: NSColor {
        dynamic(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.10))
    }
    static let track = Color(nsColor: trackColor)

    package static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

/// The window and popover backdrop: the system background under a faint accent wash that fades
/// out below the page header.
package struct PageBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    package init() {}

    package var body: some View {
        ZStack(alignment: .top) {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Theme.accent.opacity(colorScheme == .dark ? 0.10 : 0.07),
                    Theme.accent.opacity(0),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 280)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension Font {
    /// macOS text style enlarged by `Theme.fontIncrease` points.
    package static func app(_ style: Font.TextStyle) -> Font {
        let nativeStyle: NSFont.TextStyle
        switch style {
        case .largeTitle: nativeStyle = .largeTitle
        case .title: nativeStyle = .title1
        case .title2: nativeStyle = .title2
        case .title3: nativeStyle = .title3
        case .headline: nativeStyle = .headline
        case .subheadline: nativeStyle = .subheadline
        case .body: nativeStyle = .body
        case .callout: nativeStyle = .callout
        case .footnote: nativeStyle = .footnote
        case .caption: nativeStyle = .caption1
        case .caption2: nativeStyle = .caption2
        @unknown default: nativeStyle = .body
        }
        return .system(
            size: NSFont.preferredFont(forTextStyle: nativeStyle).pointSize + Theme.fontIncrease,
            weight: style == .headline ? .bold : .regular)
    }
}

enum TemperatureLevel: Equatable, Sendable {
    case cool, warm, hot, critical
}

/// Display bands, not Apple hardware limits.
package enum TemperatureScale {
    package static let warmFrom = 50.0
    package static let hotFrom = 80.0
    package static let criticalFrom = 95.0
    package static let gaugeRange: ClosedRange<Double> = 20...110

    /// Color stops along the 20–110 °C scale (0 = 20 °C, 1 = 110 °C) in the chosen gauge style.
    /// Gradient: green up to 50 °C, yellow at 80 °C, red from 95 °C. Bands switch at 80 °C and
    /// 95 °C without blending across either threshold.
    package static var stops: [Gradient.Stop] {
        stops(for: Palette.temperatureGaugeStyle)
    }

    static func stops(for style: TemperatureGaugeStyle) -> [Gradient.Stop] {
        let normal = Theme.normalTemperature
        let warning = Theme.warning
        let alarm = Theme.alarm
        switch style {
        case .gradient:
            return [
                .init(color: normal, location: 0),
                .init(color: normal, location: CGFloat(gaugeFraction(warmFrom))),
                .init(color: warning, location: CGFloat(gaugeFraction(hotFrom))),
                .init(color: alarm, location: CGFloat(gaugeFraction(criticalFrom))),
                .init(color: alarm, location: 1),
            ]
        case .current, .bands:
            return [
                .init(color: normal, location: 0),
                .init(color: normal, location: CGFloat(gaugeFraction(hotFrom))),
                .init(color: warning, location: CGFloat(gaugeFraction(hotFrom))),
                .init(color: warning, location: CGFloat(gaugeFraction(criticalFrom))),
                .init(color: alarm, location: CGFloat(gaugeFraction(criticalFrom))),
                .init(color: alarm, location: 1),
            ]
        }
    }

    /// The scale around a 270° ring that starts at its rotated origin.
    package
        static var ringGradient: AngularGradient
    {
        AngularGradient(
            stops: stops, center: .center, startAngle: .degrees(0), endAngle: .degrees(270))
    }

    /// The scale left to right across a full-width bar.
    package static var barGradient: LinearGradient {
        LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

    static func level(_ celsius: Double) -> TemperatureLevel {
        switch celsius {
        case ..<warmFrom: .cool
        case ..<hotFrom: .warm
        case ..<criticalFrom: .hot
        default: .critical
        }
    }

    package static func gaugeFraction(_ celsius: Double) -> Double {
        let span = gaugeRange.upperBound - gaugeRange.lowerBound
        return min(max((celsius - gaugeRange.lowerBound) / span, 0), 1)
    }

    /// The reading's color: the scale's color at that temperature. Unknown is secondary, never a
    /// status color.
    package static func valueColor(_ celsius: Double?) -> Color {
        valueColor(celsius, style: Palette.temperatureGaugeStyle)
    }

    package static func valueColor(_ celsius: Double?, style: TemperatureGaugeStyle) -> Color {
        guard let nsColor = valueNSColor(celsius, style: style) else { return .secondary }
        return Color(nsColor: nsColor)
    }

    /// The ring's main digit stays neutral in the current-status style; other temperature ink
    /// follows the selected scale.
    package static func readoutNSColor(_ celsius: Double?, style: TemperatureGaugeStyle) -> NSColor {
        guard let celsius, celsius.isFinite else { return .secondaryLabelColor }
        if style == .current { return .labelColor }
        return valueNSColor(celsius, style: style) ?? .secondaryLabelColor
    }

    package static func valueNSColor(_ celsius: Double?) -> NSColor? {
        valueNSColor(celsius, style: Palette.temperatureGaugeStyle)
    }

    static func statusRole(for celsius: Double?) -> PaletteRole? {
        guard let celsius, celsius.isFinite else { return nil }
        if celsius < hotFrom { return .statusNormal }
        if celsius < criticalFrom { return .statusWarning }
        return .statusCritical
    }

    static func statusRole(atGaugeFraction fraction: Double?) -> PaletteRole? {
        guard let fraction, fraction.isFinite else { return nil }
        if fraction < gaugeFraction(hotFrom) { return .statusNormal }
        if fraction < gaugeFraction(criticalFrom) { return .statusWarning }
        return .statusCritical
    }

    static func valueNSColor(_ celsius: Double?, style: TemperatureGaugeStyle) -> NSColor? {
        guard let celsius, celsius.isFinite else { return nil }
        switch style {
        case .gradient:
            let normal = Palette.nsColor(.statusNormal)
            let warning = Palette.nsColor(.statusWarning)
            let alarm = Palette.nsColor(.statusCritical)
            switch celsius {
            case ..<warmFrom: return normal
            case ..<hotFrom:
                return Palette.blend(
                    normal, warning, fraction: (celsius - warmFrom) / (hotFrom - warmFrom))
            case ..<criticalFrom:
                return Palette.blend(
                    warning, alarm, fraction: (celsius - hotFrom) / (criticalFrom - hotFrom))
            default: return alarm
            }
        case .current, .bands:
            guard let role = statusRole(for: celsius) else { return nil }
            return Palette.nsColor(role)
        }
    }
}

/// Colors for load-like values: the status colors past the thresholds, otherwise the caller's own
/// color. Off in Settings, or for an unknown value, there is no status color.
package enum LoadScale {
    /// Higher is worse (CPU, GPU, disk used). Thresholds are fractions 0–1.
    package static func status(
        _ fraction: Double?, warning: Double = 0.75, critical: Double = 0.9
    ) -> Color? {
        guard Palette.loadColorsEnabled, let fraction, fraction.isFinite else { return nil }
        if fraction >= critical { return Theme.alarm }
        if fraction >= warning { return Theme.warning }
        return nil
    }

    /// Lower is worse (battery charge, battery health). Thresholds are fractions 0–1.
    package static func status(
        remaining fraction: Double?, warning: Double = 0.2, critical: Double = 0.1
    ) -> Color? {
        guard Palette.loadColorsEnabled, let fraction, fraction.isFinite else { return nil }
        if fraction <= critical { return Theme.alarm }
        if fraction <= warning { return Theme.warning }
        return nil
    }

    package static func color(
        _ fraction: Double?, base: Color, warning: Double = 0.75, critical: Double = 0.9
    ) -> Color {
        status(fraction, warning: warning, critical: critical) ?? base
    }

    package static func color(
        remaining fraction: Double?, base: Color, warning: Double = 0.2, critical: Double = 0.1
    ) -> Color {
        status(remaining: fraction, warning: warning, critical: critical) ?? base
    }
}
