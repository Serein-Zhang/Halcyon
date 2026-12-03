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
            for celsius in [50.0, 61.0, 70.0, 90.0] {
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
                let radius = 86.0
                let x = Int(((106 + radius * cos(angle)) * 2).rounded())
                let y = Int(((106 + radius * sin(angle)) * 2).rounded())
                let actual = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let expected = try #require(
                    TemperatureRamp.nsColor(at: celsius, scheme: scheme)?.usingColorSpace(.sRGB))
                #expect(abs(actual.redComponent - expected.redComponent) < 0.08)
                #expect(abs(actual.greenComponent - expected.greenComponent) < 0.08)
                #expect(abs(actual.blueComponent - expected.blueComponent) < 0.08)
                if celsius == 70.0 {
                    let background = try #require(
                        bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
                    let opening = try #require(
                        bitmap.colorAt(x: 212, y: 384)?.usingColorSpace(.sRGB))
                    #expect(abs(opening.redComponent - background.redComponent) < 0.03)
                    #expect(abs(opening.greenComponent - background.greenComponent) < 0.03)
                    #expect(abs(opening.blueComponent - background.blueComponent) < 0.03)

                    let range = TemperatureRamp.gaugeRange
                    let leftTemperature =
                        range.lowerBound + (range.upperBound - range.lowerBound) / 6
                    let expectedLeft = try #require(
                        TemperatureRamp.nsColor(at: leftTemperature, scheme: scheme)?
                            .usingColorSpace(.sRGB))
                    let left = try #require(
                        bitmap.colorAt(x: 40, y: 212)?.usingColorSpace(.sRGB))
                    #expect(abs(left.redComponent - expectedLeft.redComponent) < 0.08)
                    #expect(abs(left.greenComponent - expectedLeft.greenComponent) < 0.08)
                    #expect(abs(left.blueComponent - expectedLeft.blueComponent) < 0.08)

                    let nsAppearance = try #require(NSAppearance(named: appearance))
                    var trackColor: NSColor?
                    nsAppearance.performAsCurrentDrawingAppearance {
                        trackColor = DesignTokens.Colors.hairlineNSColor.usingColorSpace(.sRGB)
                    }
                    let trackStroke = try #require(trackColor)
                    let strokeAlpha = trackStroke.alphaComponent
                    let expectedTrack = NSColor(
                        srgbRed: trackStroke.redComponent * strokeAlpha
                            + background.redComponent * (1 - strokeAlpha),
                        green: trackStroke.greenComponent * strokeAlpha
                            + background.greenComponent * (1 - strokeAlpha),
                        blue: trackStroke.blueComponent * strokeAlpha
                            + background.blueComponent * (1 - strokeAlpha),
                        alpha: 1)
                    let right = try #require(
                        bitmap.colorAt(x: 384, y: 212)?.usingColorSpace(.sRGB))
                    #expect(abs(right.redComponent - expectedTrack.redComponent) < 0.03)
                    #expect(abs(right.greenComponent - expectedTrack.greenComponent) < 0.03)
                    #expect(abs(right.blueComponent - expectedTrack.blueComponent) < 0.03)

                    let startCap = try #require(
                        bitmap.colorAt(x: 90, y: 334)?.usingColorSpace(.sRGB))
                    let coolest = try #require(
                        TemperatureRamp.nsColor(at: range.lowerBound, scheme: scheme)?
                            .usingColorSpace(.sRGB))
                    let hottest = try #require(
                        TemperatureRamp.nsColor(at: range.upperBound, scheme: scheme)?
                            .usingColorSpace(.sRGB))
                    #expect(abs(startCap.redComponent - coolest.redComponent) < 0.08)
                    #expect(abs(startCap.greenComponent - coolest.greenComponent) < 0.08)
                    #expect(abs(startCap.blueComponent - coolest.blueComponent) < 0.08)
                    #expect(
                        abs(startCap.redComponent - hottest.redComponent)
                            + abs(startCap.greenComponent - hottest.greenComponent)
                            + abs(startCap.blueComponent - hottest.blueComponent) > 0.5)
                }
            }
        }
    }
}
