import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

enum OverviewTrend: Hashable {
    case temperature, load
}

struct OverviewTrendChart: View {
    @Binding var trend: OverviewTrend

    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit

    @AppStorage("halcyon.overview.trendRangeSeconds") private var storedRangeSeconds = 60
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @State private var isHistoryExportPresented = false

    private var range: TelemetryRange {
        TelemetryRange(seconds: storedRangeSeconds)
    }

    private var rangeSelection: Binding<TelemetryRange> {
        Binding(
            get: { range },
            set: { storedRangeSeconds = $0.seconds })
    }

    var body: some View {
        DesignCard {
            CardHeaderRow(
                trend == .temperature
                    ? String(localized: "温度趋势") : String(localized: "负载趋势"),
                symbol: "chart.xyaxis.line"
            ) {
                TelemetryRangeControl(
                    selection: rangeSelection, title: String(localized: "时间范围"))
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
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                switch trend {
                case .temperature:
                    OverviewTemperatureTrend(
                        snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                        unit: unit, range: range, historyLength: historyLength)
                case .load:
                    OverviewLoadTrend(
                        historyUpdates: historyUpdates, range: range, historyLength: historyLength)
                }
                OverviewHistoryExportEntry {
                    isHistoryExportPresented = true
                }
            }
        }
        .sheet(isPresented: $isHistoryExportPresented) {
            HistoryExportSheet()
        }
    }
}

private struct OverviewTemperatureTrend: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let range: TelemetryRange
    let historyLength: HistoryLength

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TelemetryRangeReader(historyUpdates: historyUpdates, range: range) { context in
            let snapshot = snapshotUpdates.value
            let source = snapshot?.primaryTemperatureSource
                ?? context.history.latest?.temperatureSource ?? .chipMaximum
            let maximumGap = max(context.history.intervalSeconds * 2, 4)
            let points = temperaturePoints(in: context, source: source, maximumGap: maximumGap)
            let temperature = PrimaryTemperatureDisplay.celsius(snapshot)
            let temperatureColor =
                temperature.flatMap {
                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                } ?? DesignTokens.Colors.textTertiary
            let threshold = unit.value(fromCelsius: TemperatureChartThreshold.celsius)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                LiveChart(
                    title: String(localized: "温度"),
                    series: [
                        .init(
                            id: "temperature",
                            name: PrimaryTemperatureDisplay.sourceDetail(snapshot) ?? source.title,
                            color: temperatureColor, points: points,
                            coloring: .temperature(threshold: threshold))
                    ],
                    domain: context.window.domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                    scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                    threshold: threshold,
                    height: 200, startLabel: context.window.startLabel,
                    fitsDataSpan: true, showsTitle: false)
                    .id(source)
                TelemetryRangeNotes(context: context, historyLength: historyLength)
            }
        }
    }

    private func temperaturePoints(
        in context: TelemetryRangeContext, source: PrimaryTemperatureSource,
        maximumGap: TimeInterval
    ) -> [SeriesPoint] {
        let preroll = max(context.history.intervalSeconds, 0.1) * 8
        if let samples = inMemoryChartSamples(in: context, preroll: preroll) {
            let celsiusPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.temperatureSource == source ? $0.temperature : nil
            }
            return celsiusPoints.map { point in
                point.mapValue { unit.value(fromCelsius: $0) }
            }
        }

        return context.history.primaryTemperatureSeries(
            in: context.window, archived: context.archived, source: source, maximumCount: 240
        ).map { point in
            point.mapValue { unit.value(fromCelsius: $0) }
        }
    }
}

private struct OverviewLoadTrend: View {
    let historyUpdates: SampledValue<TelemetryHistory>
    let range: TelemetryRange
    let historyLength: HistoryLength

    var body: some View {
        TelemetryRangeReader(historyUpdates: historyUpdates, range: range) { context in
            let points = loadPoints(in: context)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                LiveChart(
                    title: String(localized: "占用率"),
                    series: [
                        .init(
                            id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                            points: points.cpu),
                        .init(
                            id: "memory", name: String(localized: "内存"),
                            color: DesignTokens.Colors.memory, points: points.memory),
                    ], domain: context.window.domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 0)) %" },
                    scale: .percentage, height: 200,
                    startLabel: context.window.startLabel,
                    fitsDataSpan: true, showsTitle: false)
                TelemetryRangeNotes(context: context, historyLength: historyLength)
            }
        }
    }

    private func loadPoints(
        in context: TelemetryRangeContext
    ) -> (cpu: [SeriesPoint], memory: [SeriesPoint]) {
        let maximumGap = max(context.history.intervalSeconds * 2, 4)
        let preroll = max(context.history.intervalSeconds, 0.1) * 8
        if let samples = inMemoryChartSamples(in: context, preroll: preroll) {
            return (
                cpu: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                    $0.cpuUsage.map { $0 * 100 }
                },
                memory: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                    $0.memoryUsedFraction.map { $0 * 100 }
                })
        }

        return (
            cpu: context.history.chartSeries(
                in: context.window, archived: context.archived, maximumCount: 240
            ) { $0.cpuUsage.map { $0 * 100 } },
            memory: context.history.chartSeries(
                in: context.window, archived: context.archived, maximumCount: 240
            ) { $0.memoryUsedFraction.map { $0 * 100 } })
    }
}

private func inMemoryChartSamples(
    in context: TelemetryRangeContext, preroll: TimeInterval
) -> [TelemetrySample]? {
    guard !context.fetchesArchive else { return nil }

    let history = context.history
    let samples = history.samples
    let cutoff = context.window.start.addingTimeInterval(-preroll)
    var low = 0
    var high = samples.count
    while low < high {
        let middle = low + (high - low) / 2
        if samples[middle].date < cutoff {
            low = middle + 1
        } else {
            high = middle
        }
    }
    guard samples.count - low <= 240 else { return nil }
    return history.samples(since: cutoff)
}

private struct OverviewHistoryExportEntry: View {
    let action: () -> Void

    private var scopeDescription: String {
        String(localized: "导出范围不受当前图表的指标或时间范围限制。")
    }

    private var exportButton: some View {
        Button(action: action) {
            Label(String(localized: "导出历史"), systemImage: "square.and.arrow.up")
        }
        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
        .foregroundStyle(DesignTokens.Colors.accentText)
        .buttonStyle(.borderless)
        .accessibilityHint(Text(scopeDescription))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                exportButton
                Text(scopeDescription)
                    .monitoringFootnote()
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                exportButton
                Text(scopeDescription)
                    .monitoringFootnote()
            }
        }
    }
}
