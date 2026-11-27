import AppKit
import MistCore
import SwiftUI

enum Theme {
    static let fontIncrease: CGFloat = 2
    static let pagePadding: CGFloat = 28
    static let sectionSpacing: CGFloat = 28
    static let rowSpacing: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let panelRadius: CGFloat = 14
    static let cardFill = Color(
        nsColor: dynamic(
            light: NSColor.white.withAlphaComponent(0.70),
            dark: NSColor.white.withAlphaComponent(0.045)))
    static let cardStroke = Color.primary.opacity(0.07)

    static let heat = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.761, green: 0.384, blue: 0.106, alpha: 1),
            dark: NSColor(srgbRed: 0.941, green: 0.627, blue: 0.294, alpha: 1)))
    static let normalTemperature = Color(nsColor: .systemGreen)
    static let power = Color(
        nsColor: dynamic(
            light: NSColor(srgbRed: 0.678, green: 0.471, blue: 0, alpha: 1),
            dark: .systemYellow))
    static let cpu = Color(nsColor: .systemPurple)
    static let memory = Color(nsColor: .systemPink)
    static let gpu = Color(nsColor: .systemTeal)
    static let disk = Color(nsColor: .systemIndigo)
    static let networkDownload = Color(nsColor: .systemBlue)
    static let networkUpload = Color(nsColor: .systemOrange)
    static let battery = Color(nsColor: .systemGreen)

    static func fanColor(_ id: Int) -> Color {
        Color(nsColor: id == 1 ? .systemCyan : .systemBlue)
    }
    static let alarm = Color(nsColor: .systemRed)
    static let faint = Color(nsColor: .tertiaryLabelColor)
    static let rule = Color(nsColor: .separatorColor)
    static let panel = Color.primary.opacity(0.035)
    static var trackColor: NSColor {
        dynamic(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.10))
    }
    static let track = Color(nsColor: trackColor)

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

extension Font {
    /// macOS text style enlarged by `Theme.fontIncrease` points.
    static func app(_ style: Font.TextStyle) -> Font {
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
enum TemperatureScale {
    static let warmFrom = 50.0
    static let hotFrom = 80.0
    static let criticalFrom = 95.0
    static let gaugeRange: ClosedRange<Double> = 20...110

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

    static func gaugeFraction(_ celsius: Double) -> Double {
        let span = gaugeRange.upperBound - gaugeRange.lowerBound
        return min(max((celsius - gaugeRange.lowerBound) / span, 0), 1)
    }

    static func valueColor(_ celsius: Double?) -> Color {
        guard let celsius, celsius.isFinite else { return .secondary }
        switch celsius {
        case ..<hotFrom: return Theme.normalTemperature
        case ..<criticalFrom: return Theme.heat
        default: return Theme.alarm
        }
    }
}
