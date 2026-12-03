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
            wrappedValue: MonitoringHistoryWindowCache())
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
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            project: { snapshot in
                BatteryChargeCardProjection(
                    snapshot: snapshot, historyUpdates: historyUpdates,
                    historyWindowCache: historyWindowCache,
                    historyLength: historyLength, chartRange: chartRange)
            }
        ) { projection in
            if let battery = projection.battery {
                BatteryChargeHero(
                    battery: battery, historyUpdates: projection.historyUpdates,
                    historyWindowCache: projection.historyWindowCache,
                    historyLength: projection.historyLength, chartRange: projection.chartRange)
            } else {
                DesignCard(hoverable: false) {
                    CardHeaderRow(
                        String(localized: "电池"), symbol: "battery.0percent",
                        tint: DesignTokens.Colors.textTertiary)
                } content: {
                    EmptyStateView(
                        symbol: "battery.0percent",
                        title: projection.isLoading
                            ? String(localized: "正在读取电池信息…")
                            : String(localized: "未检测到电池"),
                        message: projection.isLoading
                            ? String(localized: "首次采样完成后显示。")
                            : String(localized: "此 Mac 可能没有内置电池，或当前无法读取。整机功耗仍会显示。"))
                }
            }
        }
    }
}

@MainActor
private struct BatteryChargeCardProjection: @preconcurrency Equatable {
    private struct Signature: Equatable {
        let isLoading: Bool
        let hasBattery: Bool
        let chargePercent: String?
        let severity: BatteryLevelSeverity
        let chargeStatus: ChargeStatus
        let remainingTimeTitle: String
        let remainingTime: String?
        let historyLength: Int
        let chartRange: Int
        let historyUpdates: ObjectIdentifier
        let historyWindowCache: ObjectIdentifier
    }

    let battery: BatteryReadings?
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange
    let isLoading: Bool
    private let signature: Signature

    init(
        snapshot: HardwareSnapshot?,
        historyUpdates: SampledValue<TelemetryHistory>,
        historyWindowCache: MonitoringHistoryWindowCache,
        historyLength: HistoryLength,
        chartRange: ChartRange
    ) {
        let battery = snapshot?.power.battery
        let presentation = BatteryPresentation(battery)
        self.battery = battery
        self.historyUpdates = historyUpdates
        self.historyWindowCache = historyWindowCache
        self.historyLength = historyLength
        self.chartRange = chartRange
        isLoading = snapshot == nil
        signature = Signature(
            isLoading: snapshot == nil,
            hasBattery: battery != nil,
            chargePercent: PowerValue.number(presentation.percent, digits: 0),
            severity: presentation.severity,
            chargeStatus: presentation.chargeStatus,
            remainingTimeTitle: presentation.chargeStatus.remainingTimeTitle,
            remainingTime: PowerValue.remainingTime(battery?.timeRemainingMinutes),
            historyLength: historyLength.rawValue,
            chartRange: chartRange.rawValue,
            historyUpdates: ObjectIdentifier(historyUpdates),
            historyWindowCache: ObjectIdentifier(historyWindowCache))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.signature == rhs.signature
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
        let chargeHistory = historyWindowCache.seriesPoints(
            key: "power.batteryPercent", samples: samples, window: window,
            gap: history.intervalSeconds * 2,
            maximumPixels: MonitoringSeriesDecimator.maximumChartBuckets
        ) {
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
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            project: { snapshot in
                BatteryPowerCardProjection(
                    snapshot: snapshot, historyUpdates: historyUpdates,
                    historyWindowCache: historyWindowCache,
                    historyLength: historyLength, chartRange: chartRange)
            }
        ) { projection in
            DesignCard(hoverable: false) {
                CardHeaderRow(
                    String(localized: "功耗"), symbol: "bolt",
                    tint: DesignTokens.Colors.power)
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        DesignReadout(
                            label: String(localized: "整机功耗"),
                            value: PowerValue.number(projection.systemWatts),
                            numericValue: projection.systemWatts, unit: "W")
                            .help(String(localized: "SMC PSTR · 整机功耗"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        DesignReadout(
                            label: String(localized: "实际输入"),
                            value: PowerValue.number(projection.adapterInputWatts),
                            numericValue: projection.adapterInputWatts, unit: "W")
                            .help(String(localized: "SMC PDTR · 外接电源输入功率"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if projection.hasBattery {
                            DesignReadout(
                                label: String(localized: "电池功率"),
                                value: PowerValue.number(projection.batteryWatts, signed: true),
                                numericValue: projection.batteryWatts, unit: "W")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    BatteryPowerHistoryPlot(
                        historyUpdates: projection.historyUpdates,
                        historyWindowCache: projection.historyWindowCache,
                        hasBattery: projection.hasBattery,
                        historyLength: projection.historyLength,
                        chartRange: projection.chartRange)
                    if projection.hasAdapterDetails || projection.hasBatteryElectricalDetails {
                        HairlineDivider()
                        if projection.hasAdapterDetails {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("电源适配器（额定规格，非实时）")
                                    .font(DesignTokens.TypeSize.cardTitleFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                FactRow(
                                    label: String(localized: "额定功率"),
                                    value: PowerValue.number(projection.adapterRatedWatts, digits: 0),
                                    unit: "W")
                                HairlineDivider()
                                FactRow(
                                    label: String(localized: "电压"),
                                    value: PowerValue.number(projection.adapterVoltage), unit: "V")
                                HairlineDivider()
                                FactRow(
                                    label: String(localized: "电流"),
                                    value: PowerValue.number(projection.adapterCurrent, digits: 2),
                                    unit: "A")
                            }
                        }
                        if projection.hasBatteryElectricalDetails {
                            if projection.hasAdapterDetails { HairlineDivider() }
                            VStack(alignment: .leading, spacing: 12) {
                                Text("电池电压与电流")
                                    .font(DesignTokens.TypeSize.cardTitleFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                FactRow(
                                    label: String(localized: "电压"),
                                    value: PowerValue.number(projection.batteryVoltage, digits: 2),
                                    unit: "V")
                                FactRow(
                                    label: String(localized: "电流"),
                                    value: PowerValue.number(
                                        projection.batteryAmperage, digits: 2, signed: true),
                                    unit: "A")
                            }
                        }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text("整机功耗来自 SMC PSTR；实际输入来自 SMC PDTR。")
                        .monitoringFootnote()
                    if projection.hasBattery {
                        Text("电池功率为 AppleSmartBattery 电压乘以电流，正值表示充电，负值表示放电。")
                            .monitoringFootnote()
                    }
                }
            }
        }
    }
}

@MainActor
private struct BatteryPowerCardProjection: @preconcurrency Equatable {
    private struct Signature: Equatable {
        let values: [String?]
        let hasBattery: Bool
        let hasAdapterDetails: Bool
        let hasBatteryElectricalDetails: Bool
        let historyLength: Int
        let chartRange: Int
        let historyUpdates: ObjectIdentifier
        let historyWindowCache: ObjectIdentifier
    }

    let systemWatts: Double?
    let adapterInputWatts: Double?
    let batteryWatts: Double?
    let hasBattery: Bool
    let adapterRatedWatts: Double?
    let adapterVoltage: Double?
    let adapterCurrent: Double?
    let batteryVoltage: Double?
    let batteryAmperage: Double?
    let hasAdapterDetails: Bool
    let hasBatteryElectricalDetails: Bool
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let historyLength: HistoryLength
    let chartRange: ChartRange
    private let signature: Signature

    init(
        snapshot: HardwareSnapshot?,
        historyUpdates: SampledValue<TelemetryHistory>,
        historyWindowCache: MonitoringHistoryWindowCache,
        historyLength: HistoryLength,
        chartRange: ChartRange
    ) {
        let power = snapshot?.power
        let systemWatts = power?.systemWatts.flatMap {
            $0.isFinite && $0 >= 0 ? $0 : nil
        }
        let adapterInputWatts = power?.adapterInputWatts.flatMap {
            $0.isFinite && $0 >= 0 ? $0 : nil
        }
        let battery = power?.battery
        let batteryWatts = battery?.watts.flatMap { $0.isFinite ? $0 : nil }
        let adapterRatedWatts = power?.adapter?.ratedWatts
        let adapterVoltage = power?.adapter?.voltage
        let adapterCurrent = power?.adapter?.current
        let batteryVoltage = battery?.voltage
        let batteryAmperage = battery?.amperage
        let hasAdapterDetails = PowerValue.number(adapterRatedWatts, digits: 0) != nil
            || PowerValue.number(adapterVoltage) != nil
            || PowerValue.number(adapterCurrent, digits: 2) != nil
        let hasBatteryElectricalDetails = PowerValue.number(batteryVoltage, digits: 2) != nil
            || PowerValue.number(batteryAmperage, digits: 2, signed: true) != nil

        self.systemWatts = systemWatts
        self.adapterInputWatts = adapterInputWatts
        self.batteryWatts = batteryWatts
        hasBattery = battery != nil
        self.adapterRatedWatts = adapterRatedWatts
        self.adapterVoltage = adapterVoltage
        self.adapterCurrent = adapterCurrent
        self.batteryVoltage = batteryVoltage
        self.batteryAmperage = batteryAmperage
        self.hasAdapterDetails = hasAdapterDetails
        self.hasBatteryElectricalDetails = hasBatteryElectricalDetails
        self.historyUpdates = historyUpdates
        self.historyWindowCache = historyWindowCache
        self.historyLength = historyLength
        self.chartRange = chartRange
        signature = Signature(
            values: [
                PowerValue.number(systemWatts),
                PowerValue.number(adapterInputWatts),
                PowerValue.number(batteryWatts, signed: true),
                PowerValue.number(adapterRatedWatts, digits: 0),
                PowerValue.number(adapterVoltage),
                PowerValue.number(adapterCurrent, digits: 2),
                PowerValue.number(batteryVoltage, digits: 2),
                PowerValue.number(batteryAmperage, digits: 2, signed: true),
            ],
            hasBattery: battery != nil,
            hasAdapterDetails: hasAdapterDetails,
            hasBatteryElectricalDetails: hasBatteryElectricalDetails,
            historyLength: historyLength.rawValue,
            chartRange: chartRange.rawValue,
            historyUpdates: ObjectIdentifier(historyUpdates),
            historyWindowCache: ObjectIdentifier(historyWindowCache))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.signature == rhs.signature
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
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            project: { snapshot in
                BatteryHealthCardProjection(
                    snapshot: snapshot, unit: unit, colorScheme: colorScheme)
            }
        ) { projection in
            if projection.hasBattery {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "电池健康"), symbol: "heart")
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        FactRow(
                            label: String(localized: "容量保持率"),
                            value: projection.healthValue, unit: "%",
                            color: projection.healthColor)
                        HairlineDivider()
                        FactRow(
                            label: String(localized: "循环次数"),
                            value: projection.cycleCountValue)
                        HairlineDivider()
                        FactRow(
                            label: String(localized: "温度"),
                            value: projection.temperatureValue,
                            unit: projection.temperatureUnit,
                            color: projection.temperatureColor)
                        HairlineDivider()
                        FactRow(
                            label: String(localized: "满充容量"),
                            value: projection.fullChargeCapacityValue, unit: "mAh")
                        HairlineDivider()
                        FactRow(
                            label: String(localized: "设计容量"),
                            value: projection.designCapacityValue, unit: "mAh")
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
    }
}

@MainActor
private struct BatteryHealthCardProjection: @preconcurrency Equatable {
    let hasBattery: Bool
    let healthValue: String?
    let healthColor: Color
    let cycleCountValue: String?
    let temperatureValue: String?
    let temperatureUnit: String
    let temperatureColor: Color
    let fullChargeCapacityValue: String?
    let designCapacityValue: String?
    private let isDarkMode: Bool

    init(
        snapshot: HardwareSnapshot?,
        unit: TemperatureUnit,
        colorScheme: ColorScheme
    ) {
        let battery = snapshot?.power.battery
        let temperature = snapshot?.sensors.first { $0.source == "gas gauge battery" }?.celsius
        hasBattery = battery != nil
        healthValue = PowerValue.number(battery?.healthPercent, digits: 0)
        healthColor = Self.healthColor(for: battery?.healthPercent)
        cycleCountValue = battery?.cycleCount.map { String($0) }
        temperatureValue = temperature.flatMap {
            $0.isFinite ? DisplayFormat.temperatureValue($0, unit: unit) : nil
        }
        temperatureUnit = unit.symbol
        temperatureColor = temperature.flatMap {
            TemperatureRamp.color(at: $0, scheme: colorScheme)
        } ?? DesignTokens.Colors.textTertiary
        fullChargeCapacityValue = PowerValue.number(battery?.fullChargeCapacitymAh, digits: 0)
        designCapacityValue = PowerValue.number(battery?.designCapacitymAh, digits: 0)
        isDarkMode = colorScheme == .dark
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hasBattery == rhs.hasBattery
            && lhs.healthValue == rhs.healthValue
            && lhs.healthColor == rhs.healthColor
            && lhs.cycleCountValue == rhs.cycleCountValue
            && lhs.temperatureValue == rhs.temperatureValue
            && lhs.temperatureUnit == rhs.temperatureUnit
            && lhs.temperatureColor == rhs.temperatureColor
            && lhs.fullChargeCapacityValue == rhs.fullChargeCapacityValue
            && lhs.designCapacityValue == rhs.designCapacityValue
            && lhs.isDarkMode == rhs.isDarkMode
    }


    private static func healthColor(for health: Double?) -> Color {
        guard let health, health.isFinite else {
            return DesignTokens.Colors.textTertiary
        }
        if health < 60 { return DesignTokens.Colors.statusCritical }
        if health < 80 { return DesignTokens.Colors.statusAttention }
        return DesignTokens.Colors.textPrimary
    }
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
