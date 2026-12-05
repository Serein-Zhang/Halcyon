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
        LiveChart(
            title: String(localized: "功耗"),
            series: series,
            domain: window.domain,
            format: { "\(PowerFormat.number($0) ?? DisplayFormat.unavailable) W" },
            axisFormat: { "\(MonitoringFormat.axis($0)) W" },
            scale: .automatic(minimumSpan: 5), height: 140,
            startLabel: window.startLabel)
            .environment(\.readingInterval, history.intervalSeconds)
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
