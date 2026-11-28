import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

/// Opt-in, offscreen render checks. No app launch, hardware access or persistent preferences.
@Suite(.serialized)
struct TemperatureGaugeSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func currentTemperatureColorsTheArcEndpoint() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (name, scheme, appearance) in [
            ("light", ColorScheme.light, NSAppearance.Name.aqua),
            ("dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            for celsius in [50.0, 61.0, 90.0] {
                let content = TemperatureGauge(celsius: celsius)
                    .frame(width: 180, height: 180)
                    .padding(16)
                    .background(DesignTokens.Colors.canvas)
                    .environment(\.colorScheme, scheme)
                    .environment(\.surfaceIsActive, false)
                let hosting = NSHostingView(rootView: content)
                let size = NSSize(width: 212, height: 212)
                let window = NSWindow(
                    contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                    backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = hosting
                hosting.frame = NSRect(origin: .zero, size: size)
                hosting.layoutSubtreeIfNeeded()
                let bitmap = try #require(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 424, pixelsHigh: 424,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = size
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: directory.appendingPathComponent(
                    "temperature-gauge-\(Int(celsius))-\(name).png"))

                let fraction = try #require(TemperatureRamp.fraction(celsius, in: TemperatureRamp.gaugeRange))
                let angle = (135 + 270 * fraction) * .pi / 180
                let x = Int(((106 + 90 * cos(angle)) * 2).rounded())
                let y = Int(((106 + 90 * sin(angle)) * 2).rounded())
                let actual = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let expected = try #require(
                    TemperatureRamp.nsColor(at: celsius, scheme: scheme)?.usingColorSpace(.sRGB))
                #expect(abs(actual.redComponent - expected.redComponent) < 0.08)
                #expect(abs(actual.greenComponent - expected.greenComponent) < 0.08)
                #expect(abs(actual.blueComponent - expected.blueComponent) < 0.08)
            }
        }
    }
}
