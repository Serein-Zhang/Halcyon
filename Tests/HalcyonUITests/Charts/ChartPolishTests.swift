import AppKit
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite(.serialized)
struct ChartPolishTests {
    @Test func niceTicksStayBetweenThreeAndFourWithoutUnnecessaryFractions() {
        let scale = LiveChartScale.automatic(minimumSpan: 1)
        for range in [0.0...100, 0...80, 50...62, 55...61, 3.1...96.9, -23...17, 0...0.08] {
            let ticks = YAxisDomainCalculator.ticks(for: range, scale: scale)
            #expect((3...4).contains(ticks.count))
            #expect(ticks.allSatisfy(range.contains))
            if ticks.count > 2 {
                let step = ticks[1] - ticks[0]
                for pair in zip(ticks.dropFirst(), ticks) {
                    #expect(abs(pair.0 - pair.1 - step) < 1e-9)
                }
            }
        }
        #expect(ChartAxisLabel.compact("60.0 °C") == "60 °C")
        #expect(ChartAxisLabel.compact("60.00 °C") == "60 °C")
        #expect(ChartAxisLabel.compact("62.5 °C") == "62.5 °C")
        #expect(ChartAxisLabel.compact("60.05 W") == "60.05 W")
    }

    @Test func fittedTimeDomainUsesOnlyAvailableHistoryAndPreservesDefault() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let window = end.addingTimeInterval(-1_800)...end
        let first = end.addingTimeInterval(-900)
        #expect(ChartTimeDomain.fitted(window, firstSample: first, enabled: false) == window)
        #expect(ChartTimeDomain.fitted(window, firstSample: first, enabled: true) == first...end)
        #expect(ChartTimeDomain.fitted(window, firstSample: nil, enabled: true) == window)
        #expect(ChartTimeDomain.fitted(window, firstSample: end, enabled: true) == window)
        #expect(ChartTimeDomain.fitted(window, firstSample: window.lowerBound.addingTimeInterval(-60), enabled: true) == window)
        #expect(ChartTimeDomain.startLabel(for: first...end).contains("15"))
    }

    @Test @MainActor func sameInactiveChartUpdatesItsPaletteWhenSchemeChanges() throws {
        _ = NSApplication.shared
        let state = SchemeState()
        let size = NSSize(width: 480, height: 250)
        let hosting = NSHostingView(rootView: AppearanceFixture(state: state))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        defer { window.contentView = nil }

        let light = try capture(hosting)
        let lightTemperature = try #require(TemperatureRamp.nsColor(at: 57, scheme: .light))
        let darkTemperature = try #require(TemperatureRamp.nsColor(at: 57, scheme: .dark))
        let lightCount = try matchingPixels(light, color: lightTemperature)
        #expect(lightCount > 100, "Light palette pixels: \(lightCount)")
        try save(light, name: "scheme-switch-light")
        // The window and LiveChart identity, samples, inactive flag and snapshot remain unchanged.
        // Only the parent appearance changes, just as in the app's appearance preference.
        state.scheme = .dark
        let dark = try capture(hosting)
        let darkCount = try matchingPixels(dark, color: darkTemperature)
        #expect(darkCount > 100, "Dark palette pixels: \(darkCount)")
        #expect(try matchingPixels(dark, color: lightTemperature) < 20)
        try save(dark, name: "scheme-switch-dark")
        state.scheme = .light
        let lightAgain = try capture(hosting)
        let restoredCount = try matchingPixels(lightAgain, color: lightTemperature)
        #expect(restoredCount > 100, "Restored palette pixels: \(restoredCount)")
    }

    @MainActor private final class SchemeState: ObservableObject {
        @Published var scheme: ColorScheme = .light
    }

    private struct AppearanceFixture: View {
        @ObservedObject var state: SchemeState
        private let end = Date(timeIntervalSince1970: 1_800_000_000)

        var body: some View {
            LiveChart(title: "Temperature", series: [
                .init(id: "temperature", name: "Temperature",
                      color: TemperatureRamp.color(at: 57, scheme: state.scheme)!,
                      points: (0...10).map {
                          SeriesPoint(date: end.addingTimeInterval(Double($0 - 10) * 6), value: 57, segment: 0)
                      }),
            ], domain: end.addingTimeInterval(-60)...end,
                      format: { String(format: "%.1f °C", $0) }, height: 180)
                .padding(18)
                .background(DesignTokens.Colors.surface)
                .environment(\.colorScheme, state.scheme)
                .environment(\.surfaceIsActive, false)
        }
    }

    @MainActor private func capture<Content: View>(_ hosting: NSHostingView<Content>) throws -> NSBitmapImageRep {
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(hosting.bounds.width * 2), pixelsHigh: Int(hosting.bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = hosting.bounds.size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap
    }

    private func save(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["HALCYON_CHART_SNAPSHOT_DIR"] else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: url.appendingPathComponent(name + ".png"))
    }

    private func matchingPixels(_ bitmap: NSBitmapImageRep, color: NSColor) throws -> Int {
        let target = try #require(color.usingColorSpace(.sRGB))
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(pixel.redComponent - target.redComponent) < 0.025,
                   abs(pixel.greenComponent - target.greenComponent) < 0.025,
                   abs(pixel.blueComponent - target.blueComponent) < 0.025 {
                    count += 1
                }
            }
        }
        return count
    }
}
