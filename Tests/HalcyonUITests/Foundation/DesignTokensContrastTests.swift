import AppKit
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Test func temperatureTextMeetsContrastAtEveryDegreeInBothSchemes() throws {
    let backgrounds: [(ColorScheme, [UInt32])] = [
        (.light, [0xFFFFFF, 0xF4F5F7, 0xF8F9FB]),
        (.dark, [0x15181D, 0x0E1014, 0x1C2027]),
    ]
    for (scheme, surfaces) in backgrounds {
        for temperature in 30...110 {
            let color = try #require(TemperatureRamp.nsColor(at: Double(temperature), scheme: scheme))
            for surface in surfaces {
                #expect(try foundationContrast(color, foundationColor(surface)) >= 4.5,
                        "Temperature \(temperature) on \(surface) in \(scheme)")
            }
        }
    }
}

@Test @MainActor func diskStrokeRetainsContrastOverBothAreaFills() throws {
    let appearance = try #require(NSAppearance(named: .aqua))
    appearance.performAsCurrentDrawingAppearance {
        guard let stroke = NSColor(DesignTokens.Colors.disk).usingColorSpace(.sRGB) else {
            Issue.record("Disk token is not representable in sRGB")
            return
        }
        // Both 22% area fills can overlap; the dashed write stroke stays fully opaque.
        let opacity: CGFloat = 1 - 0.78 * 0.78
        for surface in [UInt32(0xFFFFFF), 0xF4F5F7, 0xF8F9FB] {
            let background = foundationColor(surface)
            let composite = NSColor(
                srgbRed: stroke.redComponent * opacity + background.redComponent * (1 - opacity),
                green: stroke.greenComponent * opacity + background.greenComponent * (1 - opacity),
                blue: stroke.blueComponent * opacity + background.blueComponent * (1 - opacity), alpha: 1)
            #expect(((try? foundationContrast(stroke, composite)) ?? 0) >= 3)
        }
    }
}


@Test @MainActor func interactionRolesMeetContrastInLightAndDarkAppearances() throws {
    for (name, surfaces) in [
        // Surface, canvas, raised, sidebar and (dark only, light is white) floating surface.
        (NSAppearance.Name.aqua, [UInt32(0xFFFFFF), 0xF4F5F7, 0xF8F9FB, 0xF9FAFB]),
        (NSAppearance.Name.darkAqua, [UInt32(0x15181D), 0x0E1014, 0x1C2027, 0x121519, 0x20242B]),
    ] {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            do {
                let text = DesignTokens.Colors.accentTextNSColor
                let fill = DesignTokens.Colors.accentFillNSColor
                let selected = DesignTokens.Colors.accentSurfaceNSColor
                let hover = DesignTokens.Colors.hoverFillNSColor
                let press = DesignTokens.Colors.pressFillNSColor
                #expect(DesignTokens.Colors.accentNSColor == text)
                #expect(try #require(selected.usingColorSpace(.sRGB)).alphaComponent == 0.12)
                let expectedHover: CGFloat = name == .aqua ? 0.06 : 0.08
                let expectedPress: CGFloat = name == .aqua ? 0.10 : 0.12
                #expect(try #require(hover.usingColorSpace(.sRGB)).alphaComponent == expectedHover)
                #expect(try #require(press.usingColorSpace(.sRGB)).alphaComponent == expectedPress)
                for surface in surfaces {
                    let background = foundationColor(surface)
                    #expect(try foundationContrast(text, background) >= 4.5)
                    #expect(try foundationContrast(fill, background) >= 3)
                    let selection = try foundationComposite(selected, over: background)
                    #expect(try foundationContrast(text, selection) >= 4.5)
                    for overlay in [hover, press] {
                        let highlighted = try foundationComposite(overlay, over: background)
                        #expect(try foundationContrast(DesignTokens.Colors.textPrimaryNSColor, highlighted) >= 4.5)
                    }
                    // Selected rows use primary text while pressed, avoiding accent-on-darkened-tint.
                    let pressedSelection = try foundationComposite(press, over: selection)
                    #expect(try foundationContrast(DesignTokens.Colors.textPrimaryNSColor, pressedSelection) >= 4.5)
                }
                let primaryFill = DesignTokens.Colors.primaryButtonFillNSColor
                let primaryText = DesignTokens.Colors.primaryButtonForegroundNSColor
                #expect(try foundationContrast(primaryText, primaryFill) >= 4.5)
                for overlay in [hover, press] {
                    let highlighted = try foundationComposite(overlay, over: primaryFill)
                    #expect(try foundationContrast(primaryText, highlighted) >= 4.5)
                }
            } catch {
                Issue.record(error)
            }
        }
    }
}

@Test func disabledSelectionTextIsReadableOnItsTrackAndThumb() throws {
    for name in [
        NSAppearance.Name.aqua, .darkAqua,
        .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
    ] {
        let palette = DesignTokens.Colors.palette(matching: name)
        let text = palette.nsColor(palette.textSecondary)
        let thumb = palette.nsColor(palette.surfaceRaised)
        #expect(try foundationContrast(text, thumb) >= 4.5)
        for surface in [palette.canvas, palette.surface] {
            let track = try foundationComposite(palette.hoverFillNSColor, over: palette.nsColor(surface))
            #expect(try foundationContrast(text, track) >= 4.5)
        }
    }
}

private func foundationComposite(_ foreground: NSColor, over background: NSColor) throws -> NSColor {
    let front = try #require(foreground.usingColorSpace(.sRGB))
    let back = try #require(background.usingColorSpace(.sRGB))
    let alpha = front.alphaComponent
    return NSColor(
        srgbRed: front.redComponent * alpha + back.redComponent * (1 - alpha),
        green: front.greenComponent * alpha + back.greenComponent * (1 - alpha),
        blue: front.blueComponent * alpha + back.blueComponent * (1 - alpha), alpha: 1)
}

private func foundationColor(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

private func foundationContrast(_ first: NSColor, _ second: NSColor) throws -> Double {
    func luminance(_ color: NSColor) throws -> Double {
        let rgb = try #require(color.usingColorSpace(.sRGB))
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { component in
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
    }
    let a = try luminance(first)
    let b = try luminance(second)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}
@Test @MainActor func designTextAndDataTokensMeetContrastInBothAppearances() throws {
    let foregrounds: [(NSColor, Double)] = [
        (DesignTokens.Colors.textPrimaryNSColor, 4.5),
        (DesignTokens.Colors.textSecondaryNSColor, 4.5),
        (DesignTokens.Colors.textTertiaryNSColor, 3),
    ]
    let backgrounds = [DesignTokens.Colors.canvasNSColor, DesignTokens.Colors.surfaceNSColor,
                       DesignTokens.Colors.surfaceRaisedNSColor, DesignTokens.Colors.sidebarNSColor,
                       DesignTokens.Colors.floatingSurfaceNSColor]
    let data: [Color] = [
        DesignTokens.Colors.cpu, DesignTokens.Colors.memory, DesignTokens.Colors.gpu,
        DesignTokens.Colors.disk, DesignTokens.Colors.networkDownload, DesignTokens.Colors.networkUpload,
        DesignTokens.Colors.power, DesignTokens.Colors.fan1, DesignTokens.Colors.fan2,
        DesignTokens.Colors.statusNormal, DesignTokens.Colors.statusAttention,
        DesignTokens.Colors.statusElevated, DesignTokens.Colors.statusCritical,
    ]
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            for background in backgrounds {
                for (foreground, minimum) in foregrounds {
                    #expect(((try? contrast(foreground, background)) ?? 0) >= minimum)
                }
            }
            for foreground in data {
                for background in backgrounds {
                    #expect(((try? contrast(NSColor(foreground), background)) ?? 0) >= 4.5)
                }
            }
        }
    }
}

/// High-contrast appearance names cannot be instantiated; `bestMatch(from:)` reports them only
/// while the system setting is on. The mapping from that match to a palette is what changes.
@Test func increaseContrastMatchesSelectStrongerPalettes() throws {
    for (normal, increased) in [
        (NSAppearance.Name.aqua, NSAppearance.Name.accessibilityHighContrastAqua),
        (.darkAqua, .accessibilityHighContrastDarkAqua),
    ] {
        let base = DesignTokens.Colors.palette(matching: normal)
        let strong = DesignTokens.Colors.palette(matching: increased)
        #expect(strong.canvas == base.canvas, "\(increased) keeps the surfaces")
        #expect(strong.hairlineAlpha > base.hairlineAlpha, "\(increased) hairline")
        let canvas = foundationColor(base.canvas)
        #expect(
            try foundationContrast(foundationColor(strong.textTertiary), canvas)
                > foundationContrast(foundationColor(base.textTertiary), canvas),
            "\(increased) tertiary text")
    }
    #expect(DesignTokens.Colors.palette(matching: nil) == DesignTokens.Colors.palette(matching: .aqua))
}

@Test func highContrastDesignTokensMeetTextAndHairlineTargets() throws {
    for variant in [ResolvedThemeAppearance.day, .night] {
        let normal = ThemeRegistry.halcyon.palette(for: variant)
        let increased = normal.increasingContrast(for: variant)
        for background in [increased.canvas, increased.sidebar, increased.surface,
                           increased.surfaceRaised, increased.floatingSurface] {
            let color = foundationColor(background)
            #expect(try foundationContrast(foundationColor(increased.textPrimary), color) >= 7, "\(variant) primary on \(background)")
            #expect(try foundationContrast(foundationColor(increased.textSecondary), color) >= 7, "\(variant) secondary on \(background)")
            #expect(try foundationContrast(foundationColor(increased.textTertiary), color) >= 4.5, "\(variant) tertiary on \(background)")
        }

        let surface = foundationColor(normal.surface)
        let normalHairline = try foundationComposite(normal.hairlineNSColor, over: surface)
        let increasedHairline = try foundationComposite(increased.hairlineNSColor, over: surface)
        #expect(try foundationContrast(increasedHairline, surface) > foundationContrast(normalHairline, surface),
                "\(variant) hairline")
    }
}

@Test func temperatureStopsTrackPerceptualCurveAndClipToVisibleRange() throws {
    for scheme in [ColorScheme.light, .dark] {
        let stops = TemperatureRamp.stops(through: 105, in: 30...105, scheme: scheme)
        #expect(stops.count == 76)
        for (index, stop) in stops.enumerated() {
            let expected = try #require(TemperatureRamp.color(at: 30 + Double(index), scheme: scheme))
            #expect(stop.color == expected)
        }
        let clipped = TemperatureRamp.stops(through: 105, in: 30...75, scheme: scheme)
        #expect(clipped.last?.color == TemperatureRamp.color(at: 75, scheme: scheme))
        // Perceptual mixing between green and amber must retain chroma, not a grey middle.
        let middle = try #require(TemperatureRamp.nsColor(at: 67.5, scheme: scheme)?.usingColorSpace(.sRGB))
        let components = [middle.redComponent, middle.greenComponent, middle.blueComponent]
        #expect(try #require(components.max()) - #require(components.min()) > 0.3)
    }
}

private func contrast(_ foreground: NSColor, _ background: NSColor) throws -> Double {
    func luminance(_ color: NSColor) throws -> Double {
        let rgb = try #require(color.usingColorSpace(.sRGB))
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { component in
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
    }
    let first = try luminance(foreground)
    let second = try luminance(background)
    return (max(first, second) + 0.05) / (min(first, second) + 0.05)
}

/// The navigation column and floating layers stay in the canvas hue family: the sidebar sits one
/// lightness step from the canvas toward the card surface, floating layers above everything.
@Test func surfaceHierarchyStaysInOneHueFamily() throws {
    for variant in [ResolvedThemeAppearance.day, .night] {
        let palette = ThemeRegistry.halcyon.palette(for: variant)
        let canvas = foundationColor(palette.canvas)
        let sidebar = foundationColor(palette.sidebar)
        let surface = foundationColor(palette.surface)
        let canvasToSidebar = try foundationContrast(canvas, sidebar)
        #expect(canvasToSidebar > 1.03 && canvasToSidebar < 1.25, "\(variant) sidebar step")
        #expect(try foundationLuminance(sidebar) > foundationLuminance(canvas))
        #expect(try foundationLuminance(sidebar) < foundationLuminance(surface))
        // Chroma stays low and the hue matches the canvas: no grey material next to blue-black.
        let hue = { (color: NSColor) -> CGFloat in
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            return h * 360
        }
        #expect(abs(hue(canvas) - hue(sidebar)) < 12, "\(variant) sidebar hue")
        if variant == .night {
            let floating = try foundationLuminance(foundationColor(palette.floatingSurface))
            for surface in [palette.canvas, palette.surface, palette.surfaceRaised] {
                #expect(try floating > foundationLuminance(foundationColor(surface)))
            }
        }
    }
}

private func foundationLuminance(_ color: NSColor) throws -> Double {
    try foundationContrast(color, .black) * 0.05 - 0.05
}
