import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

enum OverviewTrend: Hashable {
    case temperature, load
}

struct OverviewTrendChart: View {
    @Binding var trend: OverviewTrend
    let snapshot: HardwareSnapshot?
    let samples: [TelemetrySample]
    let domain: ClosedRange<Date>
    let maximumGap: TimeInterval
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let temperature = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let temperatureColor =
            temperature.flatMap {
                TemperatureRamp.color(at: $0, scheme: colorScheme)
            } ?? DesignTokens.Colors.textTertiary
        let temperaturePoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.temperature.map(unit.value(fromCelsius:))
        }
        let cpuPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.cpuUsage.map { $0 * 100 }
        }
        let memoryPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.memoryUsedFraction.map { $0 * 100 }
        }
        DesignCard {
            CardHeaderRow(
                trend == .temperature
                    ? String(localized: "温度趋势") : String(localized: "负载趋势"),
                symbol: "chart.xyaxis.line"
            ) {
                Text(String(localized: "近 1 分钟"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                SegmentedControl(
                    String(localized: "趋势指标"),
                    options: [
                        .init(String(localized: "温度"), value: OverviewTrend.temperature),
                        .init(String(localized: "负载"), value: OverviewTrend.load),
                    ], selection: $trend
                )
                .frame(width: 148)
            }
        } content: {
            if trend == .temperature {
                LiveChart(
                    title: String(localized: "温度"),
                    series: [
                        .init(
                            id: "temperature", name: String(localized: "主温度"),
                            color: temperatureColor, points: temperaturePoints)
                    ],
                    domain: domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                    scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                    threshold: unit.value(
                        fromCelsius: StatusWordCalculator.sustainedTemperatureThreshold),
                    height: 200, startLabel: String(localized: "−1 分"),
                    showsTitle: false)
            } else {
                LiveChart(
                    title: String(localized: "占用率"),
                    series: [
                        .init(
                            id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                            points: cpuPoints),
                        .init(
                            id: "memory", name: String(localized: "内存"),
                            color: DesignTokens.Colors.memory, points: memoryPoints),
                    ], domain: domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 0)) %" },
                    scale: .percentage, height: 200,
                    startLabel: String(localized: "−1 分"),
                    showsTitle: false)
            }
        }
    }
}
