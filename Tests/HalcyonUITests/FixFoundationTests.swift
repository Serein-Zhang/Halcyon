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

@Test func downsampledContinuousHistoryRemainsOneRenderedSegment() {
    let start = Date(timeIntervalSince1970: 1_000)
    let raw = (0...450).map {
        SeriesPoint(date: start.addingTimeInterval(Double($0) * 2),
                    value: 56 + sin(Double($0) / 15), segment: 0)
    }
    let sampled = TelemetryHistory.downsample(raw, maximumCount: 160)
    #expect(sampled.count <= 160)
    #expect(sampled[1].date.timeIntervalSince(sampled[0].date) > 4)
    let rendered = RenderedChartSeries.prepare([
        .init(id: "temperature", name: "Temperature", color: .blue, points: sampled),
    ], domain: start...start.addingTimeInterval(900))[0]
    #expect(rendered.points.count == sampled.count)
    #expect(Set(rendered.points.map(\.segmentKey)).count == 1)
}

@Test func downsamplingPreservesRealAcquisitionGapsBeforeRendering() {
    let start = Date(timeIntervalSince1970: 1_000)
    let raw: [SensorPoint] = (0...450).compactMap { index in
        guard !(200...220).contains(index) else { return nil }
        return SensorPoint(date: start.addingTimeInterval(Double(index) * 2), celsius: 56)
    }
    let segmented = TelemetryHistory.series(raw, since: start, maximumGap: 4)
    let sampled = TelemetryHistory.downsample(segmented, maximumCount: 160)
    let rendered = RenderedChartSeries.prepare([
        .init(id: "temperature", name: "Temperature", color: .blue, points: sampled),
    ], domain: start...start.addingTimeInterval(900))[0]
    #expect(Set(rendered.points.map(\.segmentKey)).count == 2)
    #expect(rendered.points.allSatisfy { !(400...440).contains($0.date.timeIntervalSince(start)) })
}

@Test @MainActor func interactionRolesMeetContrastInLightAndDarkAppearances() throws {
    for (name, surfaces) in [
        (NSAppearance.Name.aqua, [UInt32(0xFFFFFF), 0xF4F5F7, 0xF8F9FB]),
        (NSAppearance.Name.darkAqua, [UInt32(0x15181D), 0x0E1014, 0x1C2027]),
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
