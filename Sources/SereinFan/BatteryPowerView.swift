import HalcyonCore
import HalcyonUI
import MistCore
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
        let gap = max(history.intervalSeconds * 3, 6)
        let battery = snapshot?.power.battery
        let batteryTemperature = snapshot?.sensors.first { $0.id == "hid:gas gauge battery" }?.celsius
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(
                    String(localized: "电池与电源"),
                    subtitle: snapshot?.model ?? String(localized: "正在读取电源信息…"),
                    symbol: SidebarPage.batteryPower.symbol, tint: SidebarPage.batteryPower.tint
                ) {
                    SegmentedChoice(
                        String(localized: "时间范围"),
                        options: ChartRange.allCases.map {
                            SegmentedChoice<ChartRange>.Option($0, title: $0.title)
                        },
                        selection: Binding($chartRange), fills: false
                    )
                    .fixedSize()
                }
                if chartRange.rawValue > historyLength.rawValue {
                    Label {
                        Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                }
                ChargeCard(battery: battery, sampled: snapshot != nil)
                PairedCardsLayout {
                    PowerFlowCard(power: snapshot?.power)
                    BatteryHealthCard(battery: battery, temperature: batteryTemperature, unit: unit)
                }
                PowerHistoryCard(
                    systemPower: points(samples, gap: gap, value: \.systemWatts),
                    batteryPower: points(samples, gap: gap, value: \.batteryWatts),
                    batteryCharge: points(samples, gap: gap, value: \.batteryPercent),
                    domain: start...end)
            }
            .padding(Theme.pagePadding)
        }
    }

    private func points(
        _ samples: [TelemetrySample], gap: TimeInterval, value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap, value: value), maximumCount: 240)
    }
}

// MARK: - Charge

/// The lead card: the charge level, whether the battery is charging, and its live electrical
/// readings.
private struct ChargeCard: View {
    let battery: BatteryReadings?
    /// False until the first sample arrives; only then does a missing battery mean unreadable.
    let sampled: Bool

    var body: some View {
        let status = ChargeStatus(battery)
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "电池"), symbol: "battery.100percent", tint: Theme.battery) {
                Group {
                    if status == .unknown {
                        Text(verbatim: status.title)
                    } else {
                        StatusPill(title: status.title, color: status.color)
                    }
                }
                .motion(Motion.status, value: status, moves: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("充电状态")
                .accessibilityValue(status.title)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 32) {
                    level.frame(width: 240, alignment: .leading)
                    facts
                }
                VStack(alignment: .leading, spacing: 20) {
                    level.frame(maxWidth: 300, alignment: .leading)
                    facts
                }
            }
        }
        .powerCard()
    }

    private var level: some View {
        let fraction = battery?.chargePercent.map { $0 / 100 }
        // Low charge only matters while the battery is not being refilled.
        let refilling = battery?.isCharging == true || battery?.fullyCharged == true
        let low = refilling ? nil : fraction
        let value = DisplayFormat.percentValue(fraction)
        return VStack(alignment: .leading, spacing: 12) {
            Readout(
                label: String(localized: "电量"), value: value,
                unit: "%", size: 48,
                color: value == DisplayFormat.unavailable
                    ? .secondary : LoadScale.color(remaining: low, base: .primary))
            BatteryLevelGauge(fraction: fraction, charging: battery?.isCharging == true,
                tint: LoadScale.color(remaining: low, base: Theme.battery))
                .frame(height: 24)
            if sampled, battery == nil {
                Text("读不到电池信息")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The readings form an aligned instrument group, or a single column when space is tight.
    private var facts: some View {
        let signed = String(localized: "电池功率和电流为带符号读数：负值表示放电。")
        let time = ChargeFact(
            label: String(localized: "剩余时间"),
            value: PowerValue.remainingTime(battery?.timeRemainingMinutes))
        let power = ChargeFact(
            label: String(localized: "电池功率"),
            value: PowerValue.number(battery?.watts, signed: true), unit: "W", help: signed)
        let current = ChargeFact(
            label: String(localized: "电流"),
            value: PowerValue.number(battery?.amperage, digits: 2, signed: true),
            unit: "A", help: signed)
        let voltage = ChargeFact(
            label: String(localized: "电压"),
            value: PowerValue.number(battery?.voltage, digits: 2), unit: "V")

        return ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 16) {
                GridRow {
                    time
                    power
                }
                GridRow {
                    current
                    voltage
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                time
                power
                current
                voltage
            }
        }
    }
}

private struct ChargeFact: View {
    let label: String
    let value: String
    var unit: String? = nil
    var help: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            RollingReadout(
                text: value, font: .instrumentDigits(size: 20, weight: .regular),
                color: NSColor(value == DisplayFormat.unavailable ? Color.secondary : .primary),
                unit: value == DisplayFormat.unavailable ? nil : unit,
                unitFont: .instrumentDigits(size: 11, weight: .regular))
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// The charge as a battery outline filled to its level, with a bolt while charging. An unknown
/// level leaves the outline empty.
private struct BatteryLevelGauge: View {
    let fraction: Double?
    let charging: Bool
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let inset: CGFloat = 3.5
            let terminalWidth = max(3, (height * 0.14).rounded())
            let bodyWidth = geometry.size.width - terminalWidth - 2
            let radius = height * 0.3
            let innerWidth = bodyWidth - inset * 2
            let level = fraction.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
            let outline = Color.primary.opacity(0.22)
            HStack(spacing: 2) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(outline, lineWidth: 1.5)
                    RoundedRectangle(cornerRadius: radius - inset, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                        .padding(inset)
                    if let level, level > 0 {
                        RoundedRectangle(cornerRadius: radius - inset, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tint.opacity(0.75), tint],
                                    startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: max((radius - inset) * 2, innerWidth * level))
                            .padding(inset)
                    }
                    if charging {
                        // White where the fill reaches the middle, the battery color otherwise.
                        let onFill = (level ?? 0) * innerWidth > innerWidth / 2 + height * 0.2
                        Image(systemName: "bolt.fill")
                            .font(.system(size: height * 0.48, weight: .semibold))
                            .foregroundStyle(onFill ? Color.white : Theme.battery)
                            .shadow(color: .black.opacity(onFill ? 0.18 : 0), radius: 1, y: 0.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: bodyWidth)
                RoundedRectangle(cornerRadius: terminalWidth / 2, style: .continuous)
                    .fill(outline)
                    .frame(width: terminalWidth, height: height * 0.38)
            }
        }
        .accessibilityHidden(true)
    }
}

/// What the battery is doing, in the order the system's flags decide it.
private enum ChargeStatus: Equatable {
    case charging, full, pluggedInNotCharging, onBattery, notCharging, unknown

    init(_ battery: BatteryReadings?) {
        guard let battery else {
            self = .unknown
            return
        }
        if battery.isCharging == true {
            self = .charging
        } else if battery.fullyCharged == true {
            self = .full
        } else if battery.externalConnected == true, battery.isCharging == false {
            self = .pluggedInNotCharging
        } else if battery.externalConnected == false {
            self = .onBattery
        } else if battery.isCharging == false {
            self = .notCharging
        } else {
            self = .unknown
        }
    }

    var title: String {
        switch self {
        case .charging: String(localized: "正在充电")
        case .full: String(localized: "已充满")
        case .pluggedInNotCharging: String(localized: "已接通电源，未充电")
        case .onBattery: String(localized: "使用电池")
        case .notCharging: String(localized: "未充电")
        case .unknown: DisplayFormat.unavailable
        }
    }

    var color: Color {
        switch self {
        case .charging, .full: Theme.battery
        case .pluggedInNotCharging, .onBattery, .notCharging: Theme.ink
        case .unknown: Theme.faint
        }
    }
}

// MARK: - Power and health

/// What the whole machine draws, and what the adapter supplies.
private struct PowerFlowCard: View {
    let power: PowerReadings?

    var body: some View {
        let adapter = power?.adapter
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "整机功耗"), symbol: "bolt", tint: Theme.power)
            CardReading(
                label: String(localized: "当前功耗"),
                value: DisplayFormat.wattsValue(power?.systemWatts), unit: "W",
                help: String(localized: "SMC PSTR · 整机功耗"))
            Label("电源适配器", systemImage: "powerplug")
                .font(.app(.caption).weight(.semibold))
                .foregroundStyle(.secondary)
                .pairedBand(alignment: .bottomLeading)
            VStack(alignment: .leading, spacing: Theme.rowSpacing) {
                DetailRow(
                    label: String(localized: "实际输入"),
                    value: DisplayFormat.wattsValue(power?.adapterInputWatts), unit: "W",
                    help: String(localized: "SMC PDTR · 外接电源输入功率"))
                DetailRow(
                    label: String(localized: "额定功率"),
                    value: PowerValue.number(adapter?.ratedWatts, digits: 0), unit: "W")
                DetailRow(
                    label: String(localized: "电压"), value: PowerValue.number(adapter?.voltage),
                    unit: "V")
                DetailRow(
                    label: String(localized: "电流"),
                    value: PowerValue.number(adapter?.current, digits: 2), unit: "A")
            }
        }
        .powerCard()
    }
}

private struct BatteryHealthCard: View {
    let battery: BatteryReadings?
    let temperature: Double?
    let unit: TemperatureUnit

    var body: some View {
        let health = battery?.healthPercent.map { $0 / 100 }
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "电池健康"), symbol: "heart", tint: Theme.battery)
            CardReading(
                label: String(localized: "健康度"), value: DisplayFormat.percentValue(health),
                unit: "%",
                color: LoadScale.color(
                    remaining: health, base: .primary, warning: 0.8, critical: 0.6),
                help: String(localized: "满充容量与设计容量之比"))
            MeterBar(
                fraction: health,
                tint: LoadScale.color(
                    remaining: health, base: Theme.battery, warning: 0.8, critical: 0.6),
                height: 6)
                .pairedBand(alignment: .center)
            VStack(alignment: .leading, spacing: Theme.rowSpacing) {
                DetailRow(
                    label: String(localized: "循环次数"),
                    value: (battery?.cycleCount).map { String($0) } ?? DisplayFormat.unavailable)
                DetailRow(
                    label: String(localized: "满充容量"),
                    value: PowerValue.number(battery?.fullChargeCapacitymAh, digits: 0), unit: "mAh")
                DetailRow(
                    label: String(localized: "设计容量"),
                    value: PowerValue.number(battery?.designCapacitymAh, digits: 0), unit: "mAh")
                DetailRow(
                    label: String(localized: "温度"),
                    value: DisplayFormat.temperatureValue(temperature, unit: unit), unit: unit.symbol,
                    color: TemperatureScale.valueColor(temperature),
                    help: String(localized: "gas gauge battery 温度传感器"))
            }
        }
        .powerCard()
    }
}

/// A card's primary reading, with its title supplied by the card header.
private struct CardReading: View {
    let label: String
    let value: String
    let unit: String
    var color: Color = .primary
    let help: String

    var body: some View {
        RollingReadout(
            text: value, font: .instrumentDigits(size: 34, weight: .light),
            color: NSColor(value == DisplayFormat.unavailable ? Color.secondary : color),
            unit: value == DisplayFormat.unavailable ? nil : unit,
            unitFont: .instrumentDigits(size: 34 * 0.45, weight: .light))
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: value == DisplayFormat.unavailable ? value : "\(value) \(unit)"))
    }
}

/// A secondary reading aligned opposite its label.
private struct DetailRow: View {
    let label: String
    let value: String
    var unit: String? = nil
    var color: Color = .primary
    var help: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            RollingReadout(
                text: value, font: .instrumentDigits(size: 14, weight: .medium),
                color: NSColor(value == DisplayFormat.unavailable ? Color.secondary : color),
                unit: value == DisplayFormat.unavailable ? nil : unit,
                unitFont: .instrumentDigits(size: 10, weight: .regular))
                .fixedSize(horizontal: true, vertical: false)
        }
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

// MARK: - History

private struct PowerHistoryCard: View {
    let systemPower: [SeriesPoint]
    let batteryPower: [SeriesPoint]
    let batteryCharge: [SeriesPoint]
    let domain: ClosedRange<Date>

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CardHeader(String(localized: "历史"), symbol: "chart.xyaxis.line", tint: Theme.battery)
            MetricChart(
                title: String(localized: "整机功耗"),
                lines: [.init(
                    id: "systemPower", label: String(localized: "整机功耗"), color: Theme.power,
                    points: systemPower)],
                domain: domain,
                format: { "\(DisplayFormat.number($0, fractionDigits: 1)) W" },
                minimumSpan: 5, floor: 0, height: 120)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 300), spacing: 24, alignment: .top)],
                spacing: 20
            ) {
                MetricChart(
                    title: String(localized: "电池功率"),
                    lines: [.init(
                        id: "batteryPower", label: String(localized: "电池功率"), color: Theme.battery,
                        points: batteryPower)],
                    domain: domain,
                    format: { "\(PowerValue.number($0, signed: true)) W" },
                    minimumSpan: 5, height: 110)
                MetricChart(
                    title: String(localized: "电池电量"),
                    lines: [.init(
                        id: "batteryPercent", label: String(localized: "电池电量"), color: Theme.battery,
                        points: batteryCharge)],
                    domain: domain,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 0))%" },
                    minimumSpan: 5, floor: 0, height: 110)
            }
            Text("电池功率和电流为带符号读数：负值表示放电。")
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .powerCard()
    }
}

private enum PowerValue {
    static func number(_ value: Double?, digits: Int = 1, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return DisplayFormat.unavailable }
        let sign = signed && value > 0 ? "+" : ""
        return sign + DisplayFormat.number(value, fractionDigits: digits)
    }

    static func remainingTime(_ minutes: Int?) -> String {
        guard let minutes, minutes >= 0 else { return DisplayFormat.unavailable }
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? String(localized: "\(hours) 小时") : String(localized: "\(hours) 小时 \(remainder) 分钟")
    }
}

extension View {
    /// The card surface of this page. Cards fill the height their row offers, so paired cards
    /// line up; on their own they keep their natural height.
    fileprivate func powerCard() -> some View {
        padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .instrumentCard()
    }

    /// Keep the caption and meter at the same height above the paired detail rows.
    fileprivate func pairedBand(alignment: Alignment) -> some View {
        frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: alignment)
    }
}
