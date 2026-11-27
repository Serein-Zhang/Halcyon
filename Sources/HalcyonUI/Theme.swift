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

    package static let heat = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.761, green: 0.384, blue: 0.106, alpha: 1),
            dark: NSColor(srgbRed: 0.941, green: 0.627, blue: 0.294, alpha: 1)))
    /// Normal readings. A deeper green in light mode keeps small text legible on white cards.
    package static let normalTemperature = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.157, green: 0.576, blue: 0.267, alpha: 1),
            dark: .systemGreen))
    package static let power = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.678, green: 0.471, blue: 0, alpha: 1),
            dark: .systemYellow))
    package static let cpu = Color(nsColor: .systemPurple)
    package static let memory = Color(nsColor: .systemPink)
    package static let gpu = Color(nsColor: .systemTeal)
    package static let disk = Color(nsColor: .systemIndigo)
    package static let networkDownload = Color(nsColor: .systemBlue)
    package static let networkUpload = Color(nsColor: .systemOrange)
    package static let battery = Color(nsColor: .systemGreen)

    package static func fanColor(_ id: Int) -> Color {
        Color(nsColor: id == 1 ? .systemCyan : .systemBlue)
    }
    package static let alarm = Color(nsColor: .systemRed)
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

    /// The small blends end exactly at the display-band thresholds on the 20–110 °C arc.
    static let ringStops: [Gradient.Stop] = [
        .init(color: Theme.normalTemperature, location: 0),
        .init(color: Theme.normalTemperature, location: CGFloat(gaugeFraction(hotFrom - 2))),
        .init(color: Theme.heat, location: CGFloat(gaugeFraction(hotFrom))),
        .init(color: Theme.heat, location: CGFloat(gaugeFraction(criticalFrom - 2))),
        .init(color: Theme.alarm, location: CGFloat(gaugeFraction(criticalFrom))),
        .init(color: Theme.alarm, location: 1),
    ]
    static let ringGradient = AngularGradient(
        stops: ringStops, center: .center, startAngle: .degrees(0), endAngle: .degrees(270))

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

    package static func valueColor(_ celsius: Double?) -> Color {
        guard let celsius, celsius.isFinite else { return .secondary }
        switch celsius {
        case ..<hotFrom: return Theme.normalTemperature
        case ..<criticalFrom: return Theme.heat
        default: return Theme.alarm
        }
    }
}
