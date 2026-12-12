import AppKit
import HalcyonCore
import SwiftUI
import Testing

@testable import HalcyonUI

@Test func sensorsTemperatureRampMeetsTextContrastOnEverySurface() throws {
    for (scheme, appearance) in [
        (ColorScheme.light, ResolvedThemeAppearance.day),
        (.dark, .night),
    ] {
        let normalPalette = ThemeRegistry.halcyon.palette(for: appearance)
        let increasedContrastPalette = normalPalette.increasingContrast(for: appearance)
        for palette in [normalPalette, increasedContrastPalette] {
            let surfaces: [(String, UInt32)] = [
                ("canvas", palette.canvas),
                ("sidebar", palette.sidebar),
                ("surface", palette.surface),
                ("surfaceRaised", palette.surfaceRaised),
                ("floatingSurface", palette.floatingSurface),
            ]

            for temperature in 30...110 {
                let foreground = try #require(
                    SensorsPalette.temperature.nsColor(at: Double(temperature), scheme: scheme))
                for (surfaceName, surfaceHex) in surfaces {
                    let surface = sensorsPaletteColor(surfaceHex)
                    #expect(
                        try sensorsPaletteContrast(foreground, surface) >= 4.5,
                        "\(temperature) °C on \(surfaceName), \(scheme), palette \(palette)")
                }
            }
        }
    }
}

@Test func sensorsTemperatureScaleClampsAtItsEndpointAnchorsAndRejectsUnknownValues() throws {
    let endpoints: [(ColorScheme, UInt32, UInt32)] = [
        (.dark, 0x8C8CF7, 0xFF5E66),
        (.light, 0x4B45D6, 0xBE1E3C),
    ]
    for (scheme, firstHex, lastHex) in endpoints {
        let first = sensorsPaletteColor(firstHex)
        let last = sensorsPaletteColor(lastHex)
        #expect(SensorsPalette.temperature.anchors.first?.celsius == 40)
        #expect(SensorsPalette.temperature.anchors.last?.celsius == 98)
        #expect(SensorsPalette.temperature.nsColor(at: 30, scheme: scheme) == first)
        #expect(SensorsPalette.temperature.nsColor(at: 40, scheme: scheme) == first)
        #expect(SensorsPalette.temperature.nsColor(at: 98, scheme: scheme) == last)
        #expect(SensorsPalette.temperature.nsColor(at: 110, scheme: scheme) == last)
        #expect(SensorsPalette.color(at: .nan, scheme: scheme) == nil)
        #expect(SensorsPalette.color(at: .infinity, scheme: scheme) == nil)
        #expect(SensorsPalette.color(at: nil, scheme: scheme) == nil)
    }
}

@Test func sensorsTemperatureRampKeepsIndigoCoolTonesAndWarmHotTones() throws {
    for scheme in [ColorScheme.light, .dark] {
        let coolColor = try #require(SensorsPalette.temperature.nsColor(at: 50, scheme: scheme))
        let cool = try sensorsPaletteLab(coolColor)
        #expect(cool.a > 0 && cool.b < 0, "50 °C should remain in the purple/indigo hue family in \(scheme)")

        let hotColor = try #require(SensorsPalette.temperature.nsColor(at: 90, scheme: scheme))
        let hot = try sensorsPaletteLab(hotColor)
        #expect(hot.a > 0 && hot.b > 0, "90 °C should remain warm in \(scheme)")
    }
}

@Test func standardTemperatureScalePreservesTheGlobalRamp() throws {
    for scheme in [ColorScheme.light, .dark] {
        // DESIGN §3.5 anchors, written out independently of `TemperatureRamp.anchors`.
        let designAnchors: [(celsius: Double, dark: UInt32, light: UInt32)] = [
            (45, 0x38BDF8, 0x0369A1), (60, 0x2DD4BF, 0x0F766E), (75, 0xFBBF24, 0xB45309),
            (88, 0xFB923C, 0xC2410C), (98, 0xF64261, 0xBE123C),
        ]
        for anchor in designAnchors {
            let color = try #require(
                TemperatureColorScale.standard.nsColor(at: anchor.celsius, scheme: scheme)?
                    .usingColorSpace(.sRGB))
            let hex = scheme == .dark ? anchor.dark : anchor.light
            let expected = [(hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF].map { Double($0) / 255 }
            let actual = [color.redComponent, color.greenComponent, color.blueComponent].map(Double.init)
            #expect(
                zip(actual, expected).allSatisfy { abs($0 - $1) < 0.002 },
                "The standard scale must keep the \(anchor.celsius) °C anchor in \(scheme)")
        }

        let sensorsColor = try #require(SensorsPalette.temperature.nsColor(at: 50, scheme: scheme))
        let standardColor = try #require(TemperatureColorScale.standard.nsColor(at: 50, scheme: scheme))
        #expect(sensorsColor != standardColor, "The Sensors palette must stay isolated from the app-wide ramp")
    }
}

@Test @MainActor func sensorsAlertAndFanGraphicsMeetContrastOnCanvasAndSurface() throws {
    let appearances: [(ColorScheme, NSAppearance.Name)] = [
        (.light, .aqua),
        (.dark, .darkAqua),
    ]
    for (scheme, appearanceName) in appearances {
        let appearance = try #require(NSAppearance(named: appearanceName))
        appearance.performAsCurrentDrawingAppearance {
            let foregrounds: [(String, NSColor)] = [
                ("alert", NSColor(SensorsPalette.alert)),
                ("fan", NSColor(SensorsPalette.fan)),
            ]
            let backgrounds = [
                ("canvas", DesignTokens.Colors.canvasNSColor),
                ("surface", DesignTokens.Colors.surfaceNSColor),
            ]
            for (foregroundName, foreground) in foregrounds {
                for (backgroundName, background) in backgrounds {
                    #expect(
                        ((try? sensorsPaletteContrast(foreground, background)) ?? 0) >= 3,
                        "\(foregroundName) on \(backgroundName) in \(scheme)")
                }
            }
        }
    }
}

@Test @MainActor func fanBlueStaysPerceptuallyDistinctFromCoolTemperatureColors() throws {
    let appearances: [(ColorScheme, NSAppearance.Name)] = [
        (.light, .aqua),
        (.dark, .darkAqua),
    ]
    for (scheme, appearanceName) in appearances {
        let appearance = try #require(NSAppearance(named: appearanceName))
        var minimumDistance: Double?
        appearance.performAsCurrentDrawingAppearance {
            guard let fan = try? sensorsPaletteLab(NSColor(SensorsPalette.fan)) else {
                Issue.record("Fan color must resolve to sRGB")
                return
            }

            var closest = Double.infinity
            for temperature in 30...70 {
                guard let color = SensorsPalette.temperature.nsColor(at: Double(temperature), scheme: scheme),
                    let temperatureLab = try? sensorsPaletteLab(color)
                else {
                    Issue.record("Temperature color must resolve in \(scheme)")
                    return
                }
                let distance = hypot(
                    fan.lightness - temperatureLab.lightness,
                    hypot(fan.a - temperatureLab.a, fan.b - temperatureLab.b))
                closest = min(closest, distance)
            }
            minimumDistance = closest
        }

        // ΔE_OKLab 0.08 is a visible separation while leaving margin below the current closest pair.
        #expect((minimumDistance ?? 0) >= 0.08, "Fan blue must remain distinguishable in \(scheme)")
    }
}

private struct SensorsPaletteLab {
    let lightness: Double
    let a: Double
    let b: Double
}

private func sensorsPaletteLab(_ color: NSColor) throws -> SensorsPaletteLab {
    let rgb = try #require(color.usingColorSpace(.sRGB))
    func linear(_ component: CGFloat) -> Double {
        let value = Double(component)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let red = linear(rgb.redComponent)
    let green = linear(rgb.greenComponent)
    let blue = linear(rgb.blueComponent)
    let l = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
    let m = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
    let s = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
    return SensorsPaletteLab(
        lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
}

private func sensorsPaletteColor(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1)
}

private func sensorsPaletteContrast(_ first: NSColor, _ second: NSColor) throws -> Double {
    func luminance(_ color: NSColor) throws -> Double {
        let rgb = try #require(color.usingColorSpace(.sRGB))
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { component in
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
    }
    let firstLuminance = try luminance(first)
    let secondLuminance = try luminance(second)
    return (max(firstLuminance, secondLuminance) + 0.05) / (min(firstLuminance, secondLuminance) + 0.05)
}
