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
        let domain = start...end
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "电池与电源"), subtitle: snapshot?.model ?? String(localized: "正在读取电源信息…")) {
                    Picker("时间范围", selection: $chartRange) {
                        ForEach(ChartRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if chartRange.rawValue > historyLength.rawValue {
                    Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 16) {
                    CardHeader(String(localized: "整机功耗"), symbol: "bolt", tint: Theme.power)
                    Readout(
                        label: String(localized: "当前功耗"), value: DisplayFormat.wattsValue(snapshot?.power.systemWatts),
                        unit: "W", size: 44, help: String(localized: "SMC PSTR · 整机功耗")
                    )
                    MetricChart(
                        title: String(localized: "整机功耗"),
                        lines: [.init(
                            id: "systemPower", label: String(localized: "整机功耗"), color: Theme.power,
                            points: points(samples, gap: gap, value: \.systemWatts))],
                        domain: domain,
                        format: { "\(DisplayFormat.number($0, fractionDigits: 1)) W" },
                        minimumSpan: 5, floor: 0, height: 120)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard()

                AdapterSection(power: snapshot?.power)
                BatterySection(snapshot: snapshot, unit: unit)

                VStack(alignment: .leading, spacing: 16) {
                    CardHeader(String(localized: "电池历史"), symbol: "chart.xyaxis.line", tint: Theme.battery)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 20)], spacing: 24) {
                        MetricChart(
                            title: String(localized: "电池功率"),
                            lines: [.init(
                                id: "batteryPower", label: String(localized: "电池功率"), color: Theme.battery,
                                points: points(samples, gap: gap, value: \.batteryWatts))],
                            domain: domain,
                            format: { "\(PowerValue.number($0, signed: true)) W" },
                            minimumSpan: 5, height: 110)
                        MetricChart(
                            title: String(localized: "电池电量"),
                            lines: [.init(
                                id: "batteryPercent", label: String(localized: "电池电量"), color: Theme.battery,
                                points: points(samples, gap: gap, value: \.batteryPercent))],
                            domain: domain,
                            format: { "\(DisplayFormat.number($0, fractionDigits: 0))%" },
                            minimumSpan: 5, floor: 0, height: 110)
                    }
                    Text("电池功率和电流为带符号读数：负值表示放电。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard()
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

private struct AdapterSection: View {
    let power: PowerReadings?

    var body: some View {
        let adapter = power?.adapter
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(String(localized: "电源适配器"), symbol: "powerplug", tint: Theme.power)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 16) {
                Readout(label: String(localized: "额定功率"), value: PowerValue.number(adapter?.ratedWatts, digits: 0), unit: "W", size: 20)
                Readout(label: String(localized: "电压"), value: PowerValue.number(adapter?.voltage), unit: "V", size: 20)
                Readout(label: String(localized: "电流"), value: PowerValue.number(adapter?.current, digits: 2), unit: "A", size: 20)
                Readout(
                    label: String(localized: "实际输入"), value: DisplayFormat.wattsValue(power?.adapterInputWatts),
                    unit: "W", size: 20, help: String(localized: "SMC PDTR · 外接电源输入功率"))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct BatterySection: View {
    let snapshot: HardwareSnapshot?
    let unit: TemperatureUnit

    var body: some View {
        let battery = snapshot?.power.battery
        let temperature = snapshot?.sensors.first { $0.id == "hid:gas gauge battery" }?.celsius
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(String(localized: "电池"), symbol: "battery.100percent", tint: Theme.battery) {
                Text(PowerValue.chargingState(battery))
                    .accessibilityLabel("充电状态")
                    .accessibilityValue(PowerValue.chargingState(battery))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 16) {
                Readout(
                    label: String(localized: "电量"), value: DisplayFormat.percentValue((battery?.chargePercent).map { $0 / 100 }),
                    unit: "%", size: 20)
                Readout(
                    label: String(localized: "健康度"), value: DisplayFormat.percentValue((battery?.healthPercent).map { $0 / 100 }),
                    unit: "%", size: 20, help: String(localized: "满充容量与设计容量之比"))
                Readout(label: String(localized: "循环次数"), value: (battery?.cycleCount).map { String($0) } ?? DisplayFormat.unavailable, size: 20)
                Readout(label: String(localized: "设计容量"), value: PowerValue.number(battery?.designCapacitymAh, digits: 0), unit: "mAh", size: 20)
                Readout(label: String(localized: "满充容量"), value: PowerValue.number(battery?.fullChargeCapacitymAh, digits: 0), unit: "mAh", size: 20)
                Readout(label: String(localized: "电压"), value: PowerValue.number(battery?.voltage, digits: 2), unit: "V", size: 20)
                Readout(label: String(localized: "电流"), value: PowerValue.number(battery?.amperage, digits: 2, signed: true), unit: "A", size: 20)
                Readout(label: String(localized: "电池功率"), value: PowerValue.number(battery?.watts, signed: true), unit: "W", size: 20)
                Readout(label: String(localized: "剩余时间"), value: PowerValue.remainingTime(battery?.timeRemainingMinutes), size: 16)
                Readout(
                    label: String(localized: "温度"), value: DisplayFormat.temperatureValue(temperature, unit: unit),
                    unit: unit.symbol, size: 20, color: TemperatureScale.valueColor(temperature),
                    help: String(localized: "gas gauge battery 温度传感器"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private enum PowerValue {
    static func number(_ value: Double?, digits: Int = 1, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return DisplayFormat.unavailable }
        let sign = signed && value > 0 ? "+" : ""
        return sign + DisplayFormat.number(value, fractionDigits: digits)
    }

    static func chargingState(_ battery: BatteryReadings?) -> String {
        guard let battery else { return DisplayFormat.unavailable }
        if battery.isCharging == true { return String(localized: "正在充电") }
        if battery.fullyCharged == true { return String(localized: "已充满") }
        if battery.externalConnected == true, battery.isCharging == false { return String(localized: "已接通电源，未充电") }
        if battery.externalConnected == false { return String(localized: "使用电池") }
        if battery.isCharging == false { return String(localized: "未充电") }
        return DisplayFormat.unavailable
    }

    static func remainingTime(_ minutes: Int?) -> String {
        guard let minutes, minutes >= 0 else { return DisplayFormat.unavailable }
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? String(localized: "\(hours) 小时") : String(localized: "\(hours) 小时 \(remainder) 分钟")
    }
}
