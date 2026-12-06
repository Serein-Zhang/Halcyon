import Combine
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PowerHistoryCard: View {
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let hasBattery: Bool
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "趋势"), symbol: "chart.xyaxis.line",
                tint: DesignTokens.Colors.power)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                BatteryPowerHistoryPlot(
                    historyUpdates: historyUpdates,
                    historyWindowCache: historyWindowCache,
                    hasBattery: hasBattery,
                    historyLength: historyLength,
                    chartRange: chartRange)
                if hasBattery {
                    HairlineDivider()
                    BatteryChargeHistoryPlot(
                        historyUpdates: historyUpdates,
                        historyWindowCache: historyWindowCache,
                        historyLength: historyLength,
                        chartRange: chartRange)
                }
            }
        } footer: {
            if hasBattery {
                Text(String(localized: "电池功率为正表示充电，为负表示放电。"))
                    .monitoringFootnote()
            }
        }
    }
}

private struct BatteryPowerHistoryPlot: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let hasBattery: Bool
    let historyLength: HistoryLength
    let chartRange: ChartRange
    @StateObject private var statisticsCache = PowerWindowStatsCache()

    init(
        historyUpdates: SampledValue<TelemetryHistory>,
        historyWindowCache: MonitoringHistoryWindowCache,
        hasBattery: Bool,
        historyLength: HistoryLength,
        chartRange: ChartRange
    ) {
        _historyUpdates = ObservedObject(wrappedValue: historyUpdates)
        self.historyWindowCache = historyWindowCache
        self.hasBattery = hasBattery
        self.historyLength = historyLength
        self.chartRange = chartRange
    }

    var body: some View {
        let history = historyUpdates.value
        let window = MonitoringChartWindow(
            history: history, range: chartRange, historyLength: historyLength)
        let samples = historyWindowCache.samples(in: history, for: window)
        let gap = history.intervalSeconds * 2
        let maximumPixels = MonitoringSeriesDecimator.maximumChartBuckets
        let systemHistory = historyWindowCache.seriesPoints(
            key: "power.systemWatts", samples: samples, window: window, gap: gap,
            maximumPixels: maximumPixels
        ) {
            $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        let statistics = statisticsCache.statistics(
            source: historyUpdates, domain: window.domain, maxGap: gap)
        let series: [LiveChartSeries] = {
            let systemSeries = LiveChartSeries(
                id: "systemPower", name: String(localized: "整机功耗"),
                color: DesignTokens.Colors.power, points: systemHistory)
            guard hasBattery else { return [systemSeries] }
            let batteryHistory = historyWindowCache.seriesPoints(
                key: "power.batteryWatts", samples: samples, window: window, gap: gap,
                maximumPixels: maximumPixels
            ) {
                $0.batteryWatts.flatMap { $0.isFinite ? $0 : nil }
            }
            return [
                systemSeries,
                LiveChartSeries(
                    id: "batteryPower", name: String(localized: "电池功率"),
                    color: DesignTokens.Colors.power, points: batteryHistory, dashed: true)
            ]
        }()
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            LiveChart(
                title: String(localized: "功耗"),
                series: series,
                domain: window.domain,
                format: { "\(PowerFormat.number($0) ?? DisplayFormat.unavailable) W" },
                axisFormat: { "\(MonitoringFormat.axis($0)) W" },
                scale: .automatic(minimumSpan: 5, floor: hasBattery ? nil : 0), height: 120,
                startLabel: window.startLabel)
                .environment(\.readingInterval, history.intervalSeconds)
            if PowerFormat.number(statistics.averageWatts, digits: 1) != nil
                || PowerFormat.number(statistics.peakWatts, digits: 1) != nil
                || PowerFormat.number(statistics.energyWattHours, digits: 2) != nil
            {
                PowerWindowStatsLine(stats: statistics)
            }
        }
    }
}

/// Invalidates on every history update, including replacements with identical endpoints.
@MainActor
final class PowerWindowStatsCache: ObservableObject {
    private weak var source: SampledValue<TelemetryHistory>?
    private var observation: AnyCancellable?
    private var cachedDomain: ClosedRange<Date>?
    private var cachedGap: TimeInterval?
    private var cachedStatistics: PowerWindowStats?

    func statistics(
        source: SampledValue<TelemetryHistory>, domain: ClosedRange<Date>, maxGap: TimeInterval
    ) -> PowerWindowStats {
        if self.source !== source {
            self.source = source
            cachedStatistics = nil
            observation = source.objectWillChange.sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.cachedStatistics = nil
                }
            }
        }
        if let cachedStatistics, cachedDomain == domain, cachedGap == maxGap {
            return cachedStatistics
        }
        let points = source.value.samples.lazy
            .filter { domain.contains($0.date) }
            .map { (date: $0.date, watts: $0.systemWatts) }
        let statistics = PowerWindowStats(points: points, maxGap: maxGap)
        cachedDomain = domain
        cachedGap = maxGap
        cachedStatistics = statistics
        return statistics
    }
}

private struct PowerWindowStatsLine: View {
    let stats: PowerWindowStats

    var body: some View {
        let summary =
            metric(label: String(localized: "平均"), value: stats.averageWatts, digits: 1, unit: "W")
            + Text(verbatim: " · ").foregroundColor(DesignTokens.Colors.textTertiary)
            + metric(label: String(localized: "峰值"), value: stats.peakWatts, digits: 1, unit: "W")
            + Text(verbatim: " · ").foregroundColor(DesignTokens.Colors.textTertiary)
            + metric(label: String(localized: "耗电约"), value: stats.energyWattHours, digits: 2, unit: "Wh")
        summary
            .font(DesignTokens.TypeSize.metadataFont)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(label: String, value: Double?, digits: Int, unit: String) -> Text {
        let formattedValue = PowerFormat.number(value, digits: digits)
        let labelText = Text(verbatim: label + " ")
            .foregroundColor(DesignTokens.Colors.textTertiary)
        let valueText = Text(verbatim: formattedValue ?? DisplayFormat.unavailable)
            .monospacedDigit()
            .foregroundColor(
                formattedValue == nil
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
        guard formattedValue != nil else { return labelText + valueText }
        return labelText + valueText
            + Text(verbatim: " \(unit)").foregroundColor(DesignTokens.Colors.textTertiary)
    }
}

private struct BatteryChargeHistoryPlot: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        let history = historyUpdates.value
        let window = MonitoringChartWindow(
            history: history, range: chartRange, historyLength: historyLength)
        let samples = historyWindowCache.samples(in: history, for: window)
        let chargeHistory = historyWindowCache.seriesPoints(
            key: "power.batteryPercent", samples: samples, window: window,
            gap: history.intervalSeconds * 2,
            maximumPixels: MonitoringSeriesDecimator.maximumChartBuckets
        ) {
            BatteryPresentation.validPercent($0.batteryPercent)
        }
        LiveChart(
            title: String(localized: "电量"),
            series: [.init(
                id: "batteryPercent", name: String(localized: "电量"),
                color: DesignTokens.Colors.power, points: chargeHistory)],
            domain: window.domain,
            format: { DisplayFormat.percent($0 / 100) },
            scale: .percentage, height: 88,
            startLabel: window.startLabel)
            .environment(\.readingInterval, history.intervalSeconds)
    }
}
