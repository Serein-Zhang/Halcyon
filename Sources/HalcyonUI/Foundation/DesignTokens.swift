import AppKit
import HalcyonCore
import SwiftUI

/// The shared design-system foundation for all app surfaces and controls.
package enum DesignTokens {
    package enum Colors {
        package static let canvasNSColor = paletteColor(\.canvas)
        package static let surfaceNSColor = paletteColor(\.surface)
        package static let surfaceRaisedNSColor = paletteColor(\.surfaceRaised)
        package static let sidebarNSColor = paletteColor(\.sidebar)
        package static let floatingSurfaceNSColor = paletteColor(\.floatingSurface)
        package static let floatingShadowNSColor = dynamic {
            NSColor.black.withAlphaComponent($0.floatingShadowAlpha)
        }
        package static let hairlineNSColor = dynamic { $0.hairlineNSColor }
        package static let edgeHighlightNSColor = dynamic { $0.edgeHighlightNSColor }
        package static let textPrimaryNSColor = paletteColor(\.textPrimary)
        package static let textSecondaryNSColor = paletteColor(\.textSecondary)
        // Metadata must retain ≥3:1 against canvas, surface and raised surface in both schemes.
        package static let textTertiaryNSColor = paletteColor(\.textTertiary)
        /// Text and icons retain the original AA palette; fills have their own component palette.
        package static let accentTextNSColor = paletteColor(\.accentText)
        package static let accentFillNSColor = paletteColor(\.accentFill)
        package static let accentSurfaceNSColor = dynamic { $0.accentSurfaceNSColor }
        package static let hoverFillNSColor = dynamic { $0.hoverFillNSColor }
        package static let pressFillNSColor = dynamic { $0.pressFillNSColor }
        package static let primaryButtonFillNSColor = paletteColor(\.primaryButtonFill)
        package static let primaryButtonForegroundNSColor = paletteColor(\.primaryButtonForeground)
        // Compatibility for existing text/data call sites; new interaction code names the role.
        package static let accentNSColor = accentTextNSColor

        package static let canvas = Color(nsColor: canvasNSColor)
        package static let surface = Color(nsColor: surfaceNSColor)
        package static let surfaceRaised = Color(nsColor: surfaceRaisedNSColor)
        package static let sidebar = Color(nsColor: sidebarNSColor)
        package static let floatingSurface = Color(nsColor: floatingSurfaceNSColor)
        package static let floatingShadow = Color(nsColor: floatingShadowNSColor)
        package static let hairline = Color(nsColor: hairlineNSColor)
        package static let edgeHighlight = Color(nsColor: edgeHighlightNSColor)
        package static let textPrimary = Color(nsColor: textPrimaryNSColor)
        package static let textSecondary = Color(nsColor: textSecondaryNSColor)
        package static let textTertiary = Color(nsColor: textTertiaryNSColor)
        package static let accentText = Color(nsColor: accentTextNSColor)
        package static let accentFill = Color(nsColor: accentFillNSColor)
        package static let accentSurface = Color(nsColor: accentSurfaceNSColor)
        package static let hoverFill = Color(nsColor: hoverFillNSColor)
        package static let pressFill = Color(nsColor: pressFillNSColor)
        package static let primaryButtonFill = Color(nsColor: primaryButtonFillNSColor)
        package static let primaryButtonForeground = Color(nsColor: primaryButtonForegroundNSColor)
        package static let accent = accentText
        package static let lightShadow = Color(nsColor: dynamic {
            NSColor.black.withAlphaComponent($0.lightShadowAlpha)
        })
        package static let pointerEdgeHighlight = Color(nsColor: NSColor.white.withAlphaComponent(0.30))

        package static let cpu = Color(nsColor: paletteColor(\.cpu))
        package static let memory = Color(nsColor: paletteColor(\.memory))
        package static let gpu = Color(nsColor: paletteColor(\.gpu))
        package static let disk = Color(nsColor: paletteColor(\.disk))
        package static let networkDownload = Color(nsColor: paletteColor(\.networkDownload))
        package static let networkUpload = Color(nsColor: paletteColor(\.networkUpload))
        package static let power = Color(nsColor: paletteColor(\.power))
        package static let fan1 = Color(nsColor: paletteColor(\.fan1))
        package static let fan2 = Color(nsColor: paletteColor(\.fan2))

        package static let statusNormal = Color(nsColor: paletteColor(\.statusNormal))
        package static let statusAttention = Color(nsColor: paletteColor(\.statusAttention))
        package static let statusElevated = Color(nsColor: paletteColor(\.statusElevated))
        package static let statusCritical = Color(nsColor: paletteColor(\.statusCritical))

        package static func fan(_ id: Int) -> Color { id.isMultiple(of: 2) ? fan1 : fan2 }

        private static let appearanceNames: [NSAppearance.Name] = [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]

        /// The palette for an appearance match. `bestMatch(from:)` reports the high-contrast
        /// names only while the system's Increase Contrast setting is on; those names cannot be
        /// instantiated with `NSAppearance(named:)`, so this mapping is what tests can reach.
        static func palette(matching name: NSAppearance.Name?) -> ThemeColorPalette {
            let (variant, increasedContrast): (ResolvedThemeAppearance, Bool) =
                switch name {
                case .darkAqua: (.night, false)
                case .accessibilityHighContrastAqua: (.day, true)
                case .accessibilityHighContrastDarkAqua: (.night, true)
                default: (.day, false)
                }
            return ThemeRegistry.activeDescriptor.palette(
                for: variant, increasedContrast: increasedContrast)
        }

        private static func paletteColor(_ keyPath: KeyPath<ThemeColorPalette, UInt32> & Sendable)
            -> NSColor
        {
            dynamic { $0.nsColor($0[keyPath: keyPath]) }
        }

        private static func dynamic(_ resolve: @escaping @Sendable (ThemeColorPalette) -> NSColor)
            -> NSColor
        {
            NSColor(name: nil) { appearance in
                resolve(palette(matching: appearance.bestMatch(from: appearanceNames)))
            }
        }
    }

    package enum Spacing {
        package static let x1: CGFloat = 4
        package static let x2: CGFloat = 8
        package static let x3: CGFloat = 12
        package static let x4: CGFloat = 16
        package static let x4_5: CGFloat = 18
        package static let x6: CGFloat = 24
        package static let grid: CGFloat = 4
        package static let pagePadding: CGFloat = 24
        package static let sectionGap: CGFloat = 24
        package static let cardGap: CGFloat = 16
        package static let cardPadding: CGFloat = 18
        package static let compactCardPadding: CGFloat = 14
    }

    package enum Layout {
        package static let pageMaxWidth: CGFloat = 1120
        package static let formMaxWidth: CGFloat = 760
    }

    package enum Corner {
        package static let card: CGFloat = 14
        package static let control: CGFloat = 8
        package static let capsule: CGFloat = 6
        package static let chartBar: CGFloat = 3
    }

    /// Keyboard focus only: pointer clicks never draw a ring. One restrained accent stroke.
    package enum Focus {
        package static let ringWidth: CGFloat = 1.5
        package static let ring = Colors.accentFill
    }

    package enum TypeSize {
        package static let pageTitle: CGFloat = 26
        package static let primaryReadout: CGFloat = 44
        package static let cardReadout: CGFloat = 24
        package static let cardTitle: CGFloat = 13
        package static let body: CGFloat = 13
        package static let metadata: CGFloat = 11
        /// The trailing chevron of a card or row that opens another page.
        package static let disclosure: CGFloat = 10

        package static let pageTitleFont = Font.system(size: pageTitle, weight: .semibold)
        package static let primaryReadoutFont = Font.system(size: primaryReadout, weight: .semibold)
        package static let cardReadoutFont = Font.system(size: cardReadout, weight: .semibold)
        package static let cardTitleFont = Font.system(size: cardTitle, weight: .semibold)
        package static let bodyFont = Font.system(size: body, weight: .regular)
        package static let metadataFont = Font.system(size: metadata, weight: .medium)
        package static let disclosureFont = Font.system(size: disclosure, weight: .semibold)
    }

    package enum Motion {
        package enum Token: Sendable {
            case quick
            case hoverIn
            case hoverOut
            case standard
            case emphasized
            case ambient
            case page
        }

        package static let quick = Animation.easeOut(duration: 0.12)
        package static let hoverIn = Animation.easeOut(duration: 0.14)
        package static let hoverOut = Animation.easeOut(duration: 0.20)
        package static let standard = Animation.spring(response: 0.32, dampingFraction: 0.86)
        package static let emphasized = Animation.spring(response: 0.5, dampingFraction: 0.82)
        package static let ambient = Animation.easeInOut(duration: 1.2)
        package static let page = Animation.easeInOut(duration: 0.22)

        package static func animation(for token: Token, reduceMotion: Bool) -> Animation {
            if reduceMotion { return .easeInOut(duration: 0.18) }
            switch token {
            case .quick: return quick
            case .hoverIn: return hoverIn
            case .hoverOut: return hoverOut
            case .standard: return standard
            case .emphasized: return emphasized
            case .ambient: return ambient
            case .page: return page
            }
        }

        package static func pressScale(pressed: Bool, reduceMotion: Bool) -> CGFloat {
            pressed && !reduceMotion ? 0.985 : 1
        }

        package static func pageTransition(reduceMotion: Bool) -> AnyTransition {
            guard !reduceMotion else { return .opacity }
            return .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 8)),
                removal: .opacity.animation(.easeOut(duration: 0.12)))
        }
    }
}

/// Interpolates opaque or translucent sRGB colors in perceptual OKLab rather than gamma-encoded
/// RGB. Nil means one of the source colors could not be represented as sRGB.
package enum OKLabColor {
    private struct Lab {
        var lightness: Double
        var a: Double
        var b: Double
    }

    package static func interpolate(
        from start: NSColor, to end: NSColor, fraction: Double,
        preservingChroma: Bool = false
    ) -> NSColor? {
        guard fraction.isFinite,
            let first = components(of: start), let second = components(of: end)
        else { return nil }
        let amount = min(max(fraction, 0), 1)
        let firstLab = toLab(first)
        let secondLab = toLab(second)
        var lab = Lab(
            lightness: mix(firstLab.lightness, secondLab.lightness, amount),
            a: mix(firstLab.a, secondLab.a, amount),
            b: mix(firstLab.b, secondLab.b, amount))
        if preservingChroma {
            // Lab's straight chord loses saturation between green and amber. Keep the
            // interpolated endpoint chroma while retaining its perceptual lightness and hue.
            let chroma = hypot(lab.a, lab.b)
            if chroma > 1e-9 {
                let target = mix(hypot(firstLab.a, firstLab.b), hypot(secondLab.a, secondLab.b), amount)
                lab.a *= target / chroma
                lab.b *= target / chroma
            }
        }
        let rgb = fromLab(lab)
        return NSColor(
            srgbRed: CGFloat(encoded(rgb.0)), green: CGFloat(encoded(rgb.1)),
            blue: CGFloat(encoded(rgb.2)), alpha: CGFloat(mix(first.3, second.3, amount)))
    }

    private static func components(of color: NSColor) -> (Double, Double, Double, Double)? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        return (Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent), Double(rgb.alphaComponent))
    }

    private static func toLab(_ rgba: (Double, Double, Double, Double)) -> Lab {
        let red = linear(rgba.0)
        let green = linear(rgba.1)
        let blue = linear(rgba.2)
        let l = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let m = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let s = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        return Lab(
            lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func fromLab(_ lab: Lab) -> (Double, Double, Double) {
        let l = pow(lab.lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b, 3)
        let m = pow(lab.lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b, 3)
        let s = pow(lab.lightness - 0.0894841775 * lab.a - 1.2914855480 * lab.b, 3)
        return (
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        let bounded = min(max(value, 0), 1)
        return bounded <= 0.0031308 ? bounded * 12.92 : 1.055 * pow(bounded, 1 / 2.4) - 0.055
    }

    private static func mix(_ first: Double, _ second: Double, _ amount: Double) -> Double {
        first + (second - first) * amount
    }
}

/// Absolute-temperature palette. The range limits only define progress; colors are always selected
/// from the same °C anchors, so the same physical temperature has the same color at every scale.
package enum TemperatureRamp {
    package static let gaugeRange: ClosedRange<Double> = 20...110
    package static let anchors: [(celsius: Double, darkHex: UInt32, lightHex: UInt32)] = [
        (45, 0x38BDF8, 0x0369A1),
        (60, 0x2DD4BF, 0x0F766E),
        (75, 0xFBBF24, 0xB45309),
        (88, 0xFB923C, 0xC2410C),
        (98, 0xF64261, 0xBE123C),
    ]

    package static func fraction(_ celsius: Double, in range: ClosedRange<Double> = gaugeRange) -> Double? {
        guard celsius.isFinite, range.lowerBound.isFinite, range.upperBound.isFinite,
            range.upperBound > range.lowerBound
        else { return nil }
        return min(max((celsius - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }

    package static func nsColor(at celsius: Double, scheme: ColorScheme) -> NSColor? {
        guard celsius.isFinite, let first = anchors.first, let last = anchors.last else { return nil }
        func color(_ hex: UInt32) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
        }
        let lowerHex = scheme == .dark ? first.darkHex : first.lightHex
        let upperHex = scheme == .dark ? last.darkHex : last.lightHex
        if celsius <= first.celsius { return color(lowerHex) }
        if celsius >= last.celsius { return color(upperHex) }
        for index in 1..<anchors.count where celsius <= anchors[index].celsius {
            let lower = anchors[index - 1]
            let upper = anchors[index]
            let lowerColor = color(scheme == .dark ? lower.darkHex : lower.lightHex)
            let upperColor = color(scheme == .dark ? upper.darkHex : upper.lightHex)
            let fraction = (celsius - lower.celsius) / (upper.celsius - lower.celsius)
            return OKLabColor.interpolate(
                from: lowerColor, to: upperColor, fraction: fraction, preservingChroma: true)
        }
        return nil
    }

    package static func color(at celsius: Double, scheme: ColorScheme) -> Color? {
        nsColor(at: celsius, scheme: scheme).map(Color.init(nsColor:))
    }

    /// Stop locations are normalized across the visible portion only; the final stop is always the
    /// exact current-temperature color. Fill views clip to `fraction(_:in:)`.
    package static func stops(
        through celsius: Double, in range: ClosedRange<Double> = gaugeRange,
        scheme: ColorScheme
    ) -> [Gradient.Stop] {
        guard fraction(celsius, in: range) != nil,
            let current = nsColor(at: min(max(celsius, range.lowerBound), range.upperBound), scheme: scheme)
        else { return [] }
        let startTemperature = range.lowerBound
        let endTemperature = min(max(celsius, range.lowerBound), range.upperBound)
        let span = endTemperature - startTemperature
        guard span > 0, let initial = nsColor(at: startTemperature, scheme: scheme) else {
            let flat = Color(nsColor: current)
            return [.init(color: flat, location: 0), .init(color: flat, location: 1)]
        }
        // SwiftUI gradients interpolate their stops in RGB. Dense perceptual stops preserve the
        // OKLab trajectory between physical anchors instead of reverting to RGB across 15–20 °C.
        let subdivisions = max(1, min(180, Int(ceil(span))))
        var result: [Gradient.Stop] = []
        result.reserveCapacity(subdivisions + 1)
        result.append(.init(color: Color(nsColor: initial), location: 0))
        for index in 1..<subdivisions {
            let amount = Double(index) / Double(subdivisions)
            guard let sample = nsColor(at: startTemperature + span * amount, scheme: scheme) else { continue }
            result.append(.init(color: Color(nsColor: sample), location: CGFloat(amount)))
        }
        result.append(.init(color: Color(nsColor: current), location: 1))
        return result
    }
}

/// A single-hue load ramp: opacity, not hue, communicates intensity. Callers provide a status tint
/// only after an alert threshold has actually been crossed.
package enum LoadIntensityGradient {
    package static func make(tint: Color, statusColor: Color? = nil) -> LinearGradient {
        let selected = statusColor ?? tint
        return LinearGradient(
            stops: [
                .init(color: selected.opacity(statusColor == nil ? 0.55 : 1), location: 0),
                .init(color: selected.opacity(1), location: 1),
            ],
            startPoint: .leading, endPoint: .trailing)
    }
}

/// A non-interactive status glow. It animates only when the owning surface is active.
package struct AmbientGlow: View {
    let color: Color
    let state: String
    var height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var displayedColor: Color?
    package init(color: Color, state: String, height: CGFloat = 240) {
        self.color = color
        self.state = state
        self.height = height
    }

    package var body: some View {
        GeometryReader { geometry in
            // The radial field reaches zero before every edge of its own bounds. A top-centered,
            // width-sized gradient was still opaque at the bottom and exposed a rectangular seam.
            let diameter = max(height, 1)
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: (displayedColor ?? color).opacity(1), location: 0),
                        .init(color: (displayedColor ?? color).opacity(0.55), location: 0.3),
                        .init(color: (displayedColor ?? color).opacity(0.12), location: 0.65),
                        .init(color: (displayedColor ?? color).opacity(0), location: 1),
                    ], center: .center, startRadius: 0, endRadius: diameter / 2))
                .frame(width: diameter, height: diameter)
                .scaleEffect(x: geometry.size.width / diameter, y: 1)
                .position(x: geometry.size.width / 2, y: height / 2)
                .opacity(colorScheme == .dark ? 0.16 : 0.10)
        }
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(
            surfaceIsActive
                ? DesignTokens.Motion.animation(for: .ambient, reduceMotion: reduceMotion) : nil,
            value: displayedColor)
        .onAppear { if displayedColor == nil { displayedColor = color } }
        .onChange(of: color) { next in if surfaceIsActive { displayedColor = next } }
        .onChange(of: surfaceIsActive) { active in if active { displayedColor = color } }
    }
}
