import AppKit
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite(.serialized)
struct ChartGallerySnapshot {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_CHART_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderGallery() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_CHART_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (suffix, size) in [
                ("", NSSize(width: 1120, height: 1040)),
                ("-narrow", NSSize(width: 760, height: 1600)),
            ] {
            let hosting = NSHostingView(rootView: Gallery(width: size.width, height: size.height)
                .environment(\.surfaceIsActive, false)
                .environment(\.colorScheme, name == "dark" ? .dark : .light))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.wantsLayer = true
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("charts-\(name)\(suffix).png"))
            window.contentView = nil
            }
        }
    }

    private struct Gallery: View {
        @Environment(\.colorScheme) private var scheme
        let width: CGFloat
        let height: CGFloat
        private let end = Date(timeIntervalSince1970: 1_800_000_000)
        private var domain: ClosedRange<Date> { end.addingTimeInterval(-240)...end }

        private func samples(base: Double, amplitude: Double, gaps: Bool = false) -> [SeriesPoint] {
            (0...120).compactMap { index in
                if gaps && (45...54).contains(index) { return nil }
                return SeriesPoint(
                    date: end.addingTimeInterval(Double(index - 120) * 2),
                    value: gaps && index == 78 ? .nan
                        : base + amplitude * sin(Double(index) / 11) + amplitude * 0.15 * cos(Double(index) / 3),
                    segment: gaps && index > 54 ? 1 : 0)
            }
        }

        private var load: [LiveChartSeries] {
            [
                .init(id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                      points: samples(base: 42, amplitude: 25)),
                .init(id: "memory", name: "Memory", color: DesignTokens.Colors.memory,
                      points: samples(base: 65, amplitude: 8)),
                .init(id: "gpu", name: "GPU", color: DesignTokens.Colors.gpu,
                      points: samples(base: 18, amplitude: 12), dashed: true),
            ]
        }

        private var aggregatedTemperature: [SeriesPoint] {
            TelemetryHistory.downsample((0...450).map {
                SeriesPoint(date: end.addingTimeInterval(Double($0 - 450) * 2),
                            value: 56 + sin(Double($0) / 15), segment: 0)
            }, maximumCount: 160)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("精密仪表 · 图表验收").font(DesignTokens.TypeSize.pageTitleFont)
                    Text("Monotone · stable domain · missing samples remain missing")
                        .font(DesignTokens.TypeSize.bodyFont).foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16),
                                       count: width < 980 ? 1 : 2), spacing: 16) {
                        panel {
                            LiveChart(title: "负载 · 3 系列", series: load, domain: domain,
                                      format: { String(format: "%.0f %%", $0) }, scale: .percentage,
                                      height: 190, startLabel: "−4 分")
                        }
                        panel {
                            LiveChart(title: "远阈值 · 不压缩走势", series: [
                                .init(id: "temperature", name: "最高温度", color: DesignTokens.Colors.power,
                                      points: samples(base: 58, amplitude: 7))], domain: domain,
                                      format: { String(format: "%.0f °C", $0) },
                                      scale: .automatic(minimumSpan: 10), threshold: 95,
                                      height: 190, startLabel: "−4 分")
                        }
                        panel {
                            LiveChart(title: "缺口 · 不跨空值", series: [
                                .init(id: "gaps", name: "CPU", color: DesignTokens.Colors.cpu,
                                      points: samples(base: 42, amplitude: 25, gaps: true))], domain: domain,
                                      format: { String(format: "%.0f %%", $0) }, scale: .percentage,
                                      height: 190, startLabel: "−4 分")
                        }
                        panel {
                            LiveChart(title: "注意阈值 · 75 °C", series: [
                                .init(id: "threshold", name: "温度", color: DesignTokens.Colors.power,
                                      points: samples(base: 68, amplitude: 5))],
                                      domain: end.addingTimeInterval(-480)...end,
                                      format: { String(format: "%.1f °C", $0) },
                                      scale: .automatic(minimumSpan: 10), threshold: 75,
                                      height: 190, startLabel: "−8 分", fitsDataSpan: true)
                        }
                }
                panel {
                    HStack(spacing: 20) {
                        Text("Sparkline · 32 pt").font(DesignTokens.TypeSize.cardTitleFont)
                        Sparkline(points: aggregatedTemperature,
                                  domain: end.addingTimeInterval(-1_800)...end,
                                  tint: DesignTokens.Colors.cpu, fitsDataSpan: true)
                            .frame(maxWidth: .infinity).frame(height: 32)
                        Sparkline(points: samples(base: 42, amplitude: 25, gaps: true), domain: domain,
                                  tint: DesignTokens.Colors.memory).frame(maxWidth: .infinity).frame(height: 32)
                        Sparkline(points: [SeriesPoint(date: end, value: 50, segment: 0)], domain: domain,
                                  tint: DesignTokens.Colors.fan2).frame(maxWidth: .infinity).frame(height: 32)
                    }
                }
                panel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("绝对温度 · 30–105 °C · OKLab").font(DesignTokens.TypeSize.cardTitleFont)
                        RoundedRectangle(cornerRadius: DesignTokens.Corner.chartBar)
                            .fill(LinearGradient(stops: TemperatureRamp.stops(
                                through: 105, in: 30...105, scheme: scheme),
                                startPoint: .leading, endPoint: .trailing))
                            .frame(height: 14)
                        GeometryReader { geometry in
                            ForEach([30, 45, 60, 75, 88, 98, 105], id: \.self) { temperature in
                                Text("\(temperature)°").monospacedDigit()
                                    .position(
                                        x: min(max(CGFloat(temperature - 30) / 75 * geometry.size.width, 14),
                                               geometry.size.width - 14),
                                        y: 7)
                            }
                        }
                        .frame(height: 14)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                HStack(spacing: 16) {
                    glow("清晏", color: DesignTokens.Colors.accent)
                    glow("正常", color: DesignTokens.Colors.statusNormal)
                    glow("微澜", color: DesignTokens.Colors.statusAttention)
                    glow("偏高", color: DesignTokens.Colors.statusElevated)
                    glow("危急", color: DesignTokens.Colors.statusCritical)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
        }

        private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
            content().padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(DesignTokens.Colors.surface,
                            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.card))
        }

        private func glow(_ title: String, color: Color) -> some View {
            ZStack(alignment: .topLeading) {
                DesignTokens.Colors.surface
                AmbientGlow(color: color, state: title, height: 100)
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).font(DesignTokens.TypeSize.cardTitleFont)
                    Text("24 %").font(DesignTokens.TypeSize.cardReadoutFont).monospacedDigit()
                }
                .padding(16)
            }
            .frame(height: 100)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.card))
        }
    }
}
