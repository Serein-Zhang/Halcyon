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
        let snapshot = state.snapshot
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-chartRange.seconds(limitedBy: historyLength))
        let samples = history.samples(since: start)
        let gap = history.intervalSeconds * 2
        let battery = snapshot?.power.battery
        let temperature = snapshot?.sensors.first { $0.source == "gas gauge battery" }?.celsius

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
                        Label {
                            Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    if let battery {
                        BatteryChargeHero(
                            battery: battery,
                            chargeHistory: points(samples, gap: gap) {
                                BatteryPresentation.validPercent($0.batteryPercent)
                            },
                            domain: start...end)
                    } else {
                        DesignCard(hoverable: false) {
                            EmptyStateView(
                                symbol: "battery.0percent",
                                title: snapshot == nil
                                    ? String(localized: "正在读取电池信息…")
                                    : String(localized: "未检测到电池"),
                                message: String(localized: "此 Mac 可能没有内置电池，或当前无法读取。整机功耗仍会显示。"))
                        }
                    }
                    BatteryPowerSection(
                        power: snapshot?.power,
                        systemHistory: points(samples, gap: gap) {
                            $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                        },
                        batteryHistory: points(samples, gap: gap) {
                            $0.batteryWatts.flatMap { $0.isFinite ? $0 : nil }
                        },
                        domain: start...end)
                    if let battery {
                        BatteryHealthSection(battery: battery, temperature: temperature, unit: unit)
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
    }

    private func points(
        _ samples: [TelemetrySample], gap: TimeInterval, value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap, value: value), maximumCount: 240)
    }
}

// MARK: - Battery

private struct BatteryChargeHero: View {
    let battery: BatteryReadings
    let chargeHistory: [SeriesPoint]
    let domain: ClosedRange<Date>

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
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x6) {
                        charge(presentation)
                            .frame(width: 200, alignment: .leading)
                        remainingTime
                            .frame(width: 200, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        charge(presentation)
                        remainingTime
                    }
                }
                LoadIntensityBar(
                    fraction: presentation.fraction,
                    tint: DesignTokens.Colors.power, height: 6)
                LiveChart(
                    title: String(localized: "电池电量"),
                    series: [.init(
                        id: "batteryPercent", name: String(localized: "电量"),
                        color: DesignTokens.Colors.power, points: chargeHistory)],
                    domain: domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 0))%" },
                    scale: .percentage, height: 120,
                    startLabel: String(localized: "−\(Int(domain.upperBound.timeIntervalSince(domain.lowerBound) / 60)) 分"))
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
            label: String(localized: "剩余时间"),
            value: PowerValue.remainingTime(battery.timeRemainingMinutes),
            size: DesignTokens.TypeSize.cardReadout)
    }
}

// MARK: - Power

private struct BatteryPowerSection: View {
    let power: PowerReadings?
    let systemHistory: [SeriesPoint]
    let batteryHistory: [SeriesPoint]
    let domain: ClosedRange<Date>

    var body: some View {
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
                    DesignReadout(
                        label: String(localized: "电池功率"),
                        value: PowerValue.number(power?.battery?.watts, signed: true),
                        numericValue: power?.battery?.watts.flatMap { $0.isFinite ? $0 : nil }, unit: "W")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LiveChart(
                    title: String(localized: "功耗趋势"),
                    series: chartSeries,
                    domain: domain,
                    format: { "\(PowerValue.number($0, signed: true) ?? DisplayFormat.unavailable) W" },
                    scale: .automatic(minimumSpan: 5), height: 120,
                    startLabel: String(localized: "−\(Int(domain.upperBound.timeIntervalSince(domain.lowerBound) / 60)) 分"))
                if hasAdapterDetails || hasBatteryElectricalDetails {
                    HairlineDivider()
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 260), spacing: 32, alignment: .top)],
                        alignment: .leading, spacing: 20
                    ) {
                        if hasAdapterDetails {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("电源适配器")
                                    .font(DesignTokens.TypeSize.cardTitleFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                BatteryDetailRow(
                                    label: String(localized: "额定功率"),
                                    value: PowerValue.number(power?.adapter?.ratedWatts, digits: 0), unit: "W")
                                BatteryDetailRow(
                                    label: String(localized: "电压"),
                                    value: PowerValue.number(power?.adapter?.voltage), unit: "V")
                                BatteryDetailRow(
                                    label: String(localized: "电流"),
                                    value: PowerValue.number(power?.adapter?.current, digits: 2), unit: "A")
                            }
                        }
                        if hasBatteryElectricalDetails, let battery = power?.battery {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("电池")
                                    .font(DesignTokens.TypeSize.cardTitleFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                BatteryDetailRow(
                                    label: String(localized: "电压"),
                                    value: PowerValue.number(battery.voltage, digits: 2), unit: "V")
                                BatteryDetailRow(
                                    label: String(localized: "电流"),
                                    value: PowerValue.number(battery.amperage, digits: 2, signed: true), unit: "A")
                            }
                        }
                    }
                    Text("电池功率和电流为带符号读数：负值表示放电。")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("适配器与电池的电压、电流明细当前不可读；电池功率负值表示放电。")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var hasAdapterDetails: Bool {
        let adapter = power?.adapter
        return PowerValue.number(adapter?.ratedWatts, digits: 0) != nil
            || PowerValue.number(adapter?.voltage) != nil
            || PowerValue.number(adapter?.current, digits: 2) != nil
    }

    private var hasBatteryElectricalDetails: Bool {
        let battery = power?.battery
        return PowerValue.number(battery?.voltage, digits: 2) != nil
            || PowerValue.number(battery?.amperage, digits: 2, signed: true) != nil
    }

    private var chartSeries: [LiveChartSeries] {
        var series = [LiveChartSeries(
            id: "systemPower", name: String(localized: "整机功耗"),
            color: DesignTokens.Colors.power, points: systemHistory)]
        if power?.battery != nil || !batteryHistory.isEmpty {
            series.append(.init(
                id: "batteryPower", name: String(localized: "电池功率"),
                color: DesignTokens.Colors.power, points: batteryHistory, dashed: true))
        }
        return series
    }
}

// MARK: - Health

private struct BatteryHealthSection: View {
    let battery: BatteryReadings
    let temperature: Double?
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "电池健康"), symbol: "heart")
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                BatteryDetailRow(
                    label: String(localized: "最大容量"),
                    value: PowerValue.number(battery.healthPercent, digits: 0), unit: "%",
                    color: healthColor)
                    .help(String(localized: "满充容量与设计容量之比"))
                HairlineDivider()
                BatteryDetailRow(
                    label: String(localized: "循环次数"),
                    value: battery.cycleCount.map { String($0) })
                HairlineDivider()
                HStack(spacing: 16) {
                    Text("温度")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: 12)
                    temperatureBand
                        .frame(width: 80, height: 4)
                    DesignReadout(
                        value: temperature.flatMap {
                            $0.isFinite ? DisplayFormat.temperatureValue($0, unit: unit) : nil
                        },
                        numericValue: temperature, unit: unit.symbol, size: 14,
                        color: temperature.flatMap {
                            TemperatureRamp.color(at: $0, scheme: colorScheme)
                        } ?? DesignTokens.Colors.textTertiary)
                }
                .accessibilityElement(children: .combine)
                .help(String(localized: "gas gauge battery 温度传感器"))
                HairlineDivider()
                BatteryDetailRow(
                    label: String(localized: "满充容量"),
                    value: PowerValue.number(battery.fullChargeCapacitymAh, digits: 0), unit: "mAh")
                HairlineDivider()
                BatteryDetailRow(
                    label: String(localized: "设计容量"),
                    value: PowerValue.number(battery.designCapacitymAh, digits: 0), unit: "mAh")
            }
        }
    }

    private var healthColor: Color {
        guard let health = battery.healthPercent, health.isFinite else {
            return DesignTokens.Colors.textTertiary
        }
        if health < 60 { return DesignTokens.Colors.statusCritical }
        if health < 80 { return DesignTokens.Colors.statusAttention }
        return DesignTokens.Colors.textPrimary
    }

    private var temperatureBand: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hairline)
                if let temperature,
                    let fraction = TemperatureRamp.fraction(temperature, in: 0...100)
                {
                    Capsule()
                        .fill(LinearGradient(
                            stops: TemperatureRamp.stops(
                                through: temperature, in: 0...100, scheme: colorScheme),
                            startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * fraction)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct BatteryDetailRow: View {
    let label: String
    let value: String?
    var unit: String? = nil
    var color: Color = DesignTokens.Colors.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            DesignReadout(value: value, unit: unit, size: 14, color: color)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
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
