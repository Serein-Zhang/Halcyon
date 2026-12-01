import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// Live power and battery measurements; an unavailable reading remains an em dash.
struct BatteryPowerView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var chartRange = ChartRange.fifteenMinutes

    var body: some View {
        BatteryPowerSnapshotContent(
            snapshotUpdates: state.snapshotUpdates,
            historyUpdates: model.historyUpdates,
            unit: unit,
            historyLength: historyLength,
            chartRange: $chartRange)
    }
}

private struct BatteryPowerSnapshotContent: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let historyLength: HistoryLength
    @Binding var chartRange: ChartRange
    @StateObject private var historyWindowCache: MonitoringHistoryWindowCache

    init(
        snapshotUpdates: SampledValue<HardwareSnapshot?>,
        historyUpdates: SampledValue<TelemetryHistory>,
        unit: TemperatureUnit,
        historyLength: HistoryLength,
        chartRange: Binding<ChartRange>
    ) {
        _snapshotUpdates = ObservedObject(wrappedValue: snapshotUpdates)
        self.historyUpdates = historyUpdates
        self.unit = unit
        self.historyLength = historyLength
        _chartRange = chartRange
        _historyWindowCache = StateObject(
            wrappedValue: MonitoringHistoryWindowCache(historyUpdates: historyUpdates))
    }

    var body: some View {
        let snapshot = snapshotUpdates.value
        ScrollView {
            PageScaffold(
                title: String(localized: "电源"),
                subtitle: snapshot?.model ?? String(localized: "正在读取电源信息…")
            ) {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map {
                        SegmentedControl<ChartRange>.Option($0.title, value: $0)
                    },
                    selection: $chartRange
                )
                .fixedSize()
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if chartRange.rawValue > historyLength.rawValue {
                        HistoryLimitNote(historyLength: historyLength)
                    }
                    BatteryChargeSection(
                        snapshotUpdates: snapshotUpdates,
                        historyUpdates: historyUpdates,
                        historyWindowCache: historyWindowCache,
                        historyLength: historyLength,
                        chartRange: chartRange)
                    BatteryPowerSection(
                        snapshotUpdates: snapshotUpdates,
                        historyUpdates: historyUpdates,
                        historyWindowCache: historyWindowCache,
                        historyLength: historyLength,
                        chartRange: chartRange)
                    BatteryHealthSection(snapshotUpdates: snapshotUpdates, unit: unit)
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
    }
}

private struct BatteryChargeSection: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        let snapshot = snapshotUpdates.value
        if let battery = snapshot?.power.battery {
            BatteryChargeHero(
                battery: battery, historyUpdates: historyUpdates,
                historyWindowCache: historyWindowCache,
                historyLength: historyLength, chartRange: chartRange)
        } else {
            DesignCard(hoverable: false) {
                CardHeaderRow(
                    String(localized: "电池"), symbol: "battery.0percent",
                    tint: DesignTokens.Colors.textTertiary)
            } content: {
                EmptyStateView(
                    symbol: "battery.0percent",
                    title: snapshot == nil
                        ? String(localized: "正在读取电池信息…")
                        : String(localized: "未检测到电池"),
                    message: snapshot == nil
                        ? String(localized: "首次采样完成后显示。")
                        : String(localized: "此 Mac 可能没有内置电池，或当前无法读取。整机功耗仍会显示。"))
            }
        }
    }
}


// MARK: - Battery

private struct BatteryChargeHero: View {
    let battery: BatteryReadings
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        let presentation = BatteryPresentation(battery)
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "电池"), symbol: "battery.100percent",
                tint: presentation.percent == nil
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.power
            ) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        badges(presentation)
                    }
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        badges(presentation)
                    }
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                ViewThatFits(in: .horizontal) {
                    // Three equal columns, the same grid as the power readouts below, so the
                    // second column lines up across the two cards.
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x6) {
                        charge(presentation)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        remainingTime
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 0)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        charge(presentation)
                        remainingTime
                    }
                }
                LoadIntensityBar(
                    fraction: presentation.fraction,
                    tint: presentation.severity == .normal || presentation.severity == .unknown
                        ? DesignTokens.Colors.power : presentation.severity.readoutColor, height: 6)
                BatteryChargeHistoryPlot(
                    historyUpdates: historyUpdates,
                    historyWindowCache: historyWindowCache,
                    historyLength: historyLength,
                    chartRange: chartRange)
            }
        }
    }

    @ViewBuilder
    private func badges(_ presentation: BatteryPresentation) -> some View {
        if let warning = presentation.severity.warningTitle {
            StatusCapsule(title: warning, color: presentation.severity.readoutColor)
        }
        StatusCapsule(
            title: presentation.chargeStatus.title, color: presentation.chargeStatus.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("充电状态")
            .accessibilityValue(presentation.chargeStatus.title)
    }

    private func charge(_ presentation: BatteryPresentation) -> some View {
        DesignReadout(
            label: String(localized: "电量"),
            value: PowerValue.number(presentation.percent, digits: 0),
            numericValue: presentation.percent, unit: "%",
            size: DesignTokens.TypeSize.primaryReadout,
            color: presentation.severity.readoutColor)
    }

    private var remainingTime: some View {
        DesignReadout(
            label: BatteryPresentation(battery).chargeStatus.remainingTimeTitle,
            value: PowerValue.remainingTime(battery.timeRemainingMinutes),
            size: DesignTokens.TypeSize.cardReadout)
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
        let chargeHistory = sampledPoints(samples, gap: history.intervalSeconds * 2) {
            BatteryPresentation.validPercent($0.batteryPercent)
        }
        LiveChart(
            title: String(localized: "电量历史"),
            series: [.init(
                id: "batteryPercent", name: String(localized: "电量"),
                color: DesignTokens.Colors.power, points: chargeHistory)],
            domain: window.domain,
            format: { DisplayFormat.percent($0 / 100) },
            scale: .percentage, height: 120,
            startLabel: window.startLabel)
            .environment(\.readingInterval, history.intervalSeconds)
    }
}

// MARK: - Power

private struct BatteryPowerSection: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        let power = snapshotUpdates.value?.power
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "功耗"), symbol: "bolt",
                tint: DesignTokens.Colors.power)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    DesignReadout(
                        label: String(localized: "整机功耗"),
                        value: PowerValue.number(
                            power?.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }),
                        numericValue: power?.systemWatts.flatMap {
                            $0.isFinite && $0 >= 0 ? $0 : nil
                        }, unit: "W")
                        .help(String(localized: "SMC PSTR · 整机功耗"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DesignReadout(
                        label: String(localized: "实际输入"),
                        value: PowerValue.number(
                            power?.adapterInputWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }),
                        numericValue: power?.adapterInputWatts.flatMap {
                            $0.isFinite && $0 >= 0 ? $0 : nil
                        }, unit: "W")
                        .help(String(localized: "SMC PDTR · 外接电源输入功率"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if power?.battery != nil {
                        DesignReadout(
                            label: String(localized: "电池功率"),
                            value: PowerValue.number(power?.battery?.watts, signed: true),
                            numericValue: power?.battery?.watts.flatMap { $0.isFinite ? $0 : nil }, unit: "W")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                BatteryPowerHistoryPlot(
                    historyUpdates: historyUpdates,
                    historyWindowCache: historyWindowCache,
                    hasBattery: power?.battery != nil,
                    historyLength: historyLength,
                    chartRange: chartRange)
                if hasAdapterDetails || hasBatteryElectricalDetails {
                    HairlineDivider()
                    if hasAdapterDetails {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("电源适配器（额定规格，非实时）")
                                .font(DesignTokens.TypeSize.cardTitleFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            FactRow(label: String(localized: "额定功率"),
                                    value: PowerValue.number(power?.adapter?.ratedWatts, digits: 0), unit: "W")
                            HairlineDivider()
                            FactRow(label: String(localized: "电压"),
                                    value: PowerValue.number(power?.adapter?.voltage), unit: "V")
                            HairlineDivider()
                            FactRow(label: String(localized: "电流"),
                                    value: PowerValue.number(power?.adapter?.current, digits: 2), unit: "A")
                        }
                    }
                    if hasBatteryElectricalDetails, let battery = power?.battery {
                        if hasAdapterDetails { HairlineDivider() }
                        VStack(alignment: .leading, spacing: 12) {
                            Text("电池电压与电流")
                                .font(DesignTokens.TypeSize.cardTitleFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            FactRow(label: String(localized: "电压"),
                                    value: PowerValue.number(battery.voltage, digits: 2), unit: "V")
                            FactRow(label: String(localized: "电流"),
                                    value: PowerValue.number(battery.amperage, digits: 2, signed: true), unit: "A")
                        }
                    }
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text("整机功耗来自 SMC PSTR；实际输入来自 SMC PDTR。")
                    .monitoringFootnote()
                if power?.battery != nil {
                    Text("电池功率为 AppleSmartBattery 电压乘以电流，正值表示充电，负值表示放电。")
                        .monitoringFootnote()
                }
            }
        }
    }

    private var hasAdapterDetails: Bool {
        let adapter = snapshotUpdates.value?.power.adapter
        return PowerValue.number(adapter?.ratedWatts, digits: 0) != nil
            || PowerValue.number(adapter?.voltage) != nil
            || PowerValue.number(adapter?.current, digits: 2) != nil
    }

    private var hasBatteryElectricalDetails: Bool {
        let battery = snapshotUpdates.value?.power.battery
        return PowerValue.number(battery?.voltage, digits: 2) != nil
            || PowerValue.number(battery?.amperage, digits: 2, signed: true) != nil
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
        let systemHistory = sampledPoints(samples, gap: gap) {
            $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        let series: [LiveChartSeries] = {
            let systemSeries = LiveChartSeries(
                id: "systemPower", name: String(localized: "整机功耗"),
                color: DesignTokens.Colors.power, points: systemHistory)
            guard hasBattery else { return [systemSeries] }
            let batteryHistory = sampledPoints(samples, gap: gap) {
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
            title: String(localized: "功耗历史"),
            series: series,
            domain: window.domain,
            format: { "\(PowerValue.number($0) ?? DisplayFormat.unavailable) W" },
            axisFormat: { "\(MonitoringFormat.axis($0)) W" },
            scale: .automatic(minimumSpan: 5), height: 120,
            startLabel: window.startLabel)
            .environment(\.readingInterval, history.intervalSeconds)
    }
}

// MARK: - Health

private struct BatteryHealthSection: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let snapshot = snapshotUpdates.value, let battery = snapshot.power.battery {
            let temperature = snapshot.sensors.first { $0.source == "gas gauge battery" }?.celsius
            DesignCard(hoverable: false) {
                CardHeaderRow(String(localized: "电池健康"), symbol: "heart")
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    FactRow(
                        label: String(localized: "容量保持率"),
                        value: PowerValue.number(battery.healthPercent, digits: 0), unit: "%",
                        color: healthColor(for: battery))
                    HairlineDivider()
                    FactRow(
                        label: String(localized: "循环次数"),
                        value: battery.cycleCount.map { String($0) })
                    HairlineDivider()
                    FactRow(
                        label: String(localized: "温度"),
                        value: temperature.flatMap {
                            $0.isFinite ? DisplayFormat.temperatureValue($0, unit: unit) : nil
                        },
                        unit: unit.symbol,
                        color: temperature.flatMap {
                            TemperatureRamp.color(at: $0, scheme: colorScheme)
                        } ?? DesignTokens.Colors.textTertiary)
                    HairlineDivider()
                    FactRow(
                        label: String(localized: "满充容量"),
                        value: PowerValue.number(battery.fullChargeCapacitymAh, digits: 0), unit: "mAh")
                    HairlineDivider()
                    FactRow(
                        label: String(localized: "设计容量"),
                        value: PowerValue.number(battery.designCapacitymAh, digits: 0), unit: "mAh")
                }
            } footer: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text("容量保持率 = 满充容量 ÷ 设计容量（取自 AppleSmartBattery 的 AppleRawMaxCapacity 与 DesignCapacity），可能与系统设置里的「最大容量」不同。")
                        .monitoringFootnote()
                    Text("电池温度取自电量计传感器。")
                        .monitoringFootnote()
                }
            }
        }
    }

    private func healthColor(for battery: BatteryReadings) -> Color {
        guard let health = battery.healthPercent, health.isFinite else {
            return DesignTokens.Colors.textTertiary
        }
        if health < 60 { return DesignTokens.Colors.statusCritical }
        if health < 80 { return DesignTokens.Colors.statusAttention }
        return DesignTokens.Colors.textPrimary
    }
}
private func sampledPoints(
    _ samples: [TelemetrySample], gap: TimeInterval, value: (TelemetrySample) -> Double?
) -> [SeriesPoint] {
    TelemetryHistory.downsample(
        TelemetryHistory.series(samples, maximumGap: gap, value: value), maximumCount: 240)
}



private enum PowerValue {
    static func number(_ value: Double?, digits: Int = 1, signed: Bool = false) -> String? {
        guard let value, value.isFinite else { return nil }
        let sign = signed && value > 0 ? "+" : ""
        return sign + DisplayFormat.number(value, fractionDigits: digits)
    }

    static func remainingTime(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0
            ? String(localized: "\(hours) 小时")
            : String(localized: "\(hours) 小时 \(remainder) 分钟")
    }
}
