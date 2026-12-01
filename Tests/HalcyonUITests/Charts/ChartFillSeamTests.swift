import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite struct ChartFillSeamTests {
    @Test @MainActor func flatTraceFillHasNoVerticalSeams() throws {
        _ = NSApplication.shared
        for scheme in [ColorScheme.light, .dark] {
            let bitmap = try renderFlatTrace(scheme: scheme)
            try withExtendedLifetime(bitmap) {
                let data = try #require(bitmap.bitmapData)
                let width = bitmap.pixelsWide
                let stride = bitmap.bytesPerRow

                // The opaque CPU stroke is much bluer than the neutral background or its 22% fill.
                func isStroke(x: Int, y: Int) -> Bool {
                    let offset = y * stride + x * 4
                    return Int(data[offset + 2]) - Int(data[offset]) > 64
                }
                func luminance(x: Int, y: Int) -> Double {
                    let offset = y * stride + x * 4
                    return (0.2126 * Double(data[offset]) + 0.7152 * Double(data[offset + 1])
                        + 0.0722 * Double(data[offset + 2])) / 255
                }

                let strokeY = try #require((bitmap.pixelsHigh / 5..<bitmap.pixelsHigh / 2)
                    .first { isStroke(x: width / 2, y: $0) }, "Missing horizontal stroke in \(scheme)")
                let left = try #require((0..<width).first { isStroke(x: $0, y: strokeY) })
                let right = try #require((0..<width).last { isStroke(x: $0, y: strokeY) })
                try #require(right - left > width / 2)

                // Exclude stroke, bottom edge and endpoint halo without excluding either band join.
                let rows = (strokeY + 16)..<(strokeY + 128)
                let means = ((left + 12)...(right - 12)).map { x in
                    rows.reduce(0.0) { $0 + luminance(x: x, y: $1) } / Double(rows.count)
                }
                let background = luminance(x: width / 2, y: strokeY - 12)
                #expect(abs(means[means.count / 2] - background) > 2.0 / 255, "Missing fill in \(scheme)")
                let deviation = try #require((1..<(means.count - 1)).lazy.map { i in
                    abs(means[i] - (means[i - 1] + means[i + 1]) / 2)
                }.max())
                #expect(deviation < 0.6 / 255, "Largest single-column deviation in \(scheme): \(deviation * 255)/255")
            }
        }
    }

    @MainActor private func renderFlatTrace(scheme: ColorScheme) throws -> NSBitmapImageRep {
        let size = NSSize(width: 384, height: 208)
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        let end = start.addingTimeInterval(58)
        let points = (0..<30).map {
            SeriesPoint(date: start.addingTimeInterval(Double($0) * 2), value: 75, segment: 0)
        }
        let hosting = NSHostingView(rootView:
            LiveChart(title: "Load", series: [
                .init(id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu, points: points),
            ], domain: start...end, format: { String(Int($0)) }, scale: .percentage, height: 200)
                .environment(\.surfaceIsActive, false)
                .environment(\.chartRendersFinalSample, true)
                .environment(\.colorScheme, scheme)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.surface))
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // Four interleaved 8-bit samples per pixel, with alpha last.
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap
    }
}
