import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

@MainActor
@Test func temperatureGlowUsesSchemeSpecificStatusEndpoints() throws {
    for (scheme, appearanceName) in [
        (ColorScheme.light, NSAppearance.Name.aqua),
        (ColorScheme.dark, NSAppearance.Name.darkAqua),
    ] {
        let appearance = try #require(NSAppearance(named: appearanceName))
        for (temperature, token) in [
            (54.0, DesignTokens.Colors.accent),
            (55.0, DesignTokens.Colors.accent),
            (80.0, DesignTokens.Colors.statusAttention),
            (92.0, DesignTokens.Colors.statusElevated),
            (100.0, DesignTokens.Colors.statusCritical),
            (110.0, DesignTokens.Colors.statusCritical),
        ] {
            let actual = try #require(components(
                for: TemperatureRamp.glowColor(celsius: temperature, scheme: scheme),
                appearance: appearance))
            let expected = try #require(components(for: token, appearance: appearance))
            #expect(colorsMatch(actual, expected))
        }
    }
}

@MainActor
@Test func temperatureGlowIsContinuousAtIntermediateStatusThresholds() throws {
    let appearance = try #require(NSAppearance(named: .aqua))
    for threshold in [80.0, 92.0] {
        let before = try #require(components(
            for: TemperatureRamp.glowColor(celsius: threshold - 0.001, scheme: .light),
            appearance: appearance))
        let at = try #require(components(
            for: TemperatureRamp.glowColor(celsius: threshold, scheme: .light),
            appearance: appearance))
        let after = try #require(components(
            for: TemperatureRamp.glowColor(celsius: threshold + 0.001, scheme: .light),
            appearance: appearance))
        #expect(colorsMatch(before, at, tolerance: 0.002))
        #expect(colorsMatch(after, at, tolerance: 0.002))
    }
}

@MainActor
@Test func ambientGlowRadialGradientRendersAtCenterAndFadesAtEdge() throws {
    _ = NSApplication.shared
    let glowSize = NSSize(width: 200, height: 120)
    let size = NSSize(width: 220, height: 140)
    let appearance = try #require(NSAppearance(named: .aqua))
    let content = AmbientGlow(color: .red, state: "snapshot", height: glowSize.height)
        .frame(width: glowSize.width, height: glowSize.height)
        .frame(width: size.width, height: size.height)
        .background(DesignTokens.Colors.canvas)
        .environment(\.colorScheme, .light)
        .environment(\.surfaceIsActive, false)
    let hosting = NSHostingView(rootView: content)
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
        backing: .buffered, defer: false)
    defer { window.contentView = nil }
    window.appearance = appearance
    window.contentView = hosting
    hosting.frame = NSRect(origin: .zero, size: size)
    hosting.layoutSubtreeIfNeeded()

    let scale: CGFloat = 2
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = size
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)

    func rgb(_ x: CGFloat, _ y: CGFloat) throws -> NSColor {
        try #require(bitmap.colorAt(
            x: Int((x * scale).rounded()), y: Int((y * scale).rounded()))?.usingColorSpace(.sRGB))
    }
    let background = try rgb(2, 2)
    let center = try rgb(size.width / 2, size.height / 2)
    let edge = try rgb((size.width - glowSize.width) / 2, (size.height - glowSize.height) / 2)
    let centerDifference = abs(center.redComponent - background.redComponent)
        + abs(center.greenComponent - background.greenComponent)
        + abs(center.blueComponent - background.blueComponent)
    let edgeDifference = abs(edge.redComponent - background.redComponent)
        + abs(edge.greenComponent - background.greenComponent)
        + abs(edge.blueComponent - background.blueComponent)
    #expect(centerDifference > 0.08)
    #expect(edgeDifference < 0.03)
}


private func components(for color: Color, appearance: NSAppearance) -> [CGFloat]? {
    var rgb: NSColor?
    appearance.performAsCurrentDrawingAppearance {
        rgb = NSColor(color).usingColorSpace(.sRGB)
    }
    guard let rgb else { return nil }
    return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
}

private func colorsMatch(
    _ first: [CGFloat], _ second: [CGFloat], tolerance: CGFloat = 0.002
) -> Bool {
    first.count == second.count && zip(first, second).allSatisfy {
        abs($0.0 - $0.1) <= tolerance
    }
}
