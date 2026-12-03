import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// A page's recent main reading, on a single quiet surface.
struct HistoryCard: View {
    enum Metric {
        case temperature, fanSpeed
    }

    let metric: Metric
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    var body: some View {
        HistoryCardContent(
            metric: metric, historyUpdates: model.historyUpdates,
            snapshotUpdates: state.snapshotUpdates, colorScheme: colorScheme, unit: unit,
            historyLength: historyLength, range: $range)
    }
}

private struct HistoryCardContent: View {
    let metric: HistoryCard.Metric
    let historyUpdates: SampledValue<TelemetryHistory>
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let colorScheme: ColorScheme
    let unit: TemperatureUnit
    let historyLength: HistoryLength
    @Binding var range: ChartRange

    var body: some View {
        DesignCard {
            CardHeaderRow(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map { .init($0.title, value: $0) },
                    selection: $range)
                    .controlSize(.small)
                    .fixedSize()
            }
        } content: {
            if range.rawValue > historyLength.rawValue {
                Label(
                    String(localized: "历史长度设置为 \(historyLength.title)，图表最多显示这么长。"),
                    systemImage: "info.circle")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            switch metric {
            case .temperature:
                HistoryTemperatureChart(
                    historyUpdates: historyUpdates, snapshotUpdates: snapshotUpdates,
                    colorScheme: colorScheme, unit: unit,
                    historyLength: historyLength, range: range)
            case .fanSpeed:
                HistoryFanSpeedCharts(
                    historyUpdates: historyUpdates, snapshotUpdates: snapshotUpdates,
                    historyLength: historyLength, range: range)
            }
        }
    }
}

private struct HistoryTemperatureChart: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    let colorScheme: ColorScheme
    let unit: TemperatureUnit
    let historyLength: HistoryLength
    let range: ChartRange

    var body: some View {
        let history = historyUpdates.value
        let snapshot = snapshotUpdates.value
        let source = snapshot?.primaryTemperatureSource
            ?? history.latest?.temperatureSource ?? .chipMaximum
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let gap = max(history.intervalSeconds * 2, 4)
        let samples = history.samples(since: start)
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap) {
                $0.temperatureSource == source
                    ? $0.temperature.map(unit.value(fromCelsius:))
                    : nil
            },
            maximumCount: 240)
        let threshold = unit.value(fromCelsius: TemperatureChartThreshold.celsius)
        LiveChart(
            title: String(localized: "温度"),
            series: [.init(
                id: "temperature", name: String(localized: "主温度"),
                color: PrimaryTemperatureDisplay.celsius(snapshot).flatMap {
                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                } ?? DesignTokens.Colors.textTertiary,
                points: points, coloring: .temperature(threshold: threshold))],
            domain: start...end,
            format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
            scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
            threshold: threshold,
            height: 120)
            .id(source)
    }
}

private struct HistoryFanSpeedCharts: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    let historyLength: HistoryLength
    let range: ChartRange

    var body: some View {
        let history = historyUpdates.value
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let gap = max(history.intervalSeconds * 2, 4)
        let samples = history.samples(since: start)
        let fans = snapshotUpdates.value?.fanList ?? []
        let starts = Array(stride(from: 0, to: max(fans.count, 1), by: 3))
        ForEach(starts, id: \.self) { startIndex in
            LiveChart(
                title: String(localized: "风扇转速"),
                series: fans.dropFirst(startIndex).prefix(3).map { fan in
                    .init(
                        id: "fan\(fan.id)", name: String(localized: "风扇 \(fan.id + 1)"),
                        color: DesignTokens.Colors.fan(fan.id),
                        points: TelemetryHistory.downsample(
                            TelemetryHistory.series(samples, maximumGap: gap) {
                                $0.fanRPM[fan.id]
                            },
                            maximumCount: 240))
                },
                domain: start...end,
                format: { "\(DisplayFormat.rpm(Int($0.rounded()))) RPM" },
                scale: .automatic(minimumSpan: 400, floor: 0), height: 120)
        }
    }
}
