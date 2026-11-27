import MistCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @AppStorage(SettingsKey.chartRange) private var chartRange = ChartRange.fifteenMinutes

    var body: some View {
        let snapshot = state.snapshot
        let history = model.history
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "概览"), subtitle: subtitle(snapshot)) {
                    PressureLabel(pressure: snapshot?.pressure)
                }
                if state.status != .automatic {
                    ControlBanner()
                        .transition(.opacity)
                }
                HStack(alignment: .top, spacing: 20) {
                    TemperatureOverview(
                        snapshot: snapshot, statistics: history.temperatureStatistics,
                        history: history, unit: unit
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    FanColumn(snapshot: snapshot)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true)

                KeySensorsGrid(
                    sensors: snapshot?.sensors ?? [], favoriteIDs: preferences.favoriteSensorIDs,
                    history: history, unit: unit
                )
                SystemReadouts(snapshot: snapshot)
                HistorySection(
                    history: history, fanIDs: snapshot?.fanList.map(\.id) ?? [], unit: unit,
                    range: $chartRange, historyLength: historyLength
                )
            }
            .padding(Theme.pagePadding)
            .motion(Motion.page, value: state.status != .automatic)
        }
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取传感器…") }
        return String(
            localized:
                "\(snapshot.model) · 更新于 \(snapshot.sampledAt.formatted(date: .omitted, time: .standard))"
        )
    }
}

/// One line whenever the fans are not simply under system control.
struct ControlBanner: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let status = state.status
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(.app(.subheadline).weight(.medium))
                    .foregroundStyle(
                        status.isFanfoldControlling ? Color.accentColor : Color.primary)
                Text(status.detail(presets: draft.presets, curves: state.curves))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            if status.isFanfoldControlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(state.isBusy)
            }
        }
        .padding(16)
        .instrumentCard()
        .motion(Motion.status, value: status, moves: false)
    }
}

private struct TemperatureOverview: View {
    let snapshot: HardwareSnapshot?
    let statistics: SensorStatistics?
    let history: TelemetryHistory
    let unit: TemperatureUnit

    var body: some View {
        let reading = snapshot?.temperature
        let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let dieSensors = (snapshot?.sensors ?? []).filter {
            $0.group == .soc && $0.celsius.isFinite
        }
        let dieAverage =
            dieSensors.isEmpty
            ? nil : dieSensors.reduce(0.0) { $0 + $1.celsius } / Double(dieSensors.count)
        let hottestDie = dieSensors.max { $0.celsius < $1.celsius }
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            CardHeader(
                String(localized: "温度"), symbol: "thermometer.medium",
                tint: TemperatureScale.valueColor(celsius))
            RingGauge(fraction: celsius.map(TemperatureScale.gaugeFraction)) {
                VStack(spacing: 4) {
                    RollingReadout(
                        text: DisplayFormat.temperatureValue(celsius, unit: unit),
                        font: .instrumentDigits(size: 44, weight: .light),
                        color: NSColor(TemperatureScale.valueColor(celsius)),
                        unit: celsius == nil ? nil : unit.symbol,
                        unitFont: .instrumentDigits(size: 18, weight: .regular))
                    Text(
                        verbatim: reading?.label
                            ?? (snapshot == nil
                                ? String(localized: "正在读取传感器") : String(localized: "温度读数不可用"))
                    )
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("温度")
                .accessibilityValue(DisplayFormat.temperature(celsius, unit: unit))
            }
            .frame(maxWidth: 250)
            .frame(maxWidth: .infinity)
            .help("主温度与本次启动以来的最低、最高温度；刻度为 20–110 °C。")
            HStack(alignment: .top, spacing: Theme.rowSpacing) {
                Readout(
                    label: String(localized: "会话最低"),
                    value: DisplayFormat.temperatureValue(statistics?.minimum, unit: unit),
                    unit: unit.symbol, size: 16
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                Readout(
                    label: String(localized: "会话最高"),
                    value: DisplayFormat.temperatureValue(statistics?.maximum, unit: unit),
                    unit: unit.symbol, size: 16
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    "die 平均 \(DisplayFormat.temperature(dieAverage, unit: unit)) · 最热 \(hottestDie?.name ?? "—")"
                )
                .help("当前可读取的芯片 die 温度的平均值及最热传感器。")
                Text("最近 1 分钟 \(minuteTrend)")
                    .accessibilityLabel("最近 1 分钟温度变化")
                    .accessibilityValue(minuteTrend)
            }
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }

    private var minuteTrend: String {
        guard let latest = history.latest, latest.temperature != nil else { return "—" }
        let cutoff = latest.date.addingTimeInterval(-60)
        let samples = history.samples(since: cutoff)
        let points = TelemetryHistory.series(
            samples, maximumGap: max(history.intervalSeconds * 3, 6), value: \.temperature)
        guard let first = points.first, let last = points.last, first.segment == last.segment,
            last.date == latest.date,
            last.date.timeIntervalSince(first.date) >= 60 - max(history.intervalSeconds * 2, 5)
        else { return "—" }
        let delta = (last.value - first.value) * (unit == .fahrenheit ? 1.8 : 1)
        let direction = delta > 0.05 ? "↑" : delta < -0.05 ? "↓" : "↔"
        return "\(direction) \(DisplayFormat.number(abs(delta), fractionDigits: 1)) \(unit.symbol)"
    }
}

private struct FanColumn: View {
    let snapshot: HardwareSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            switch snapshot?.fans {
            case .available(let fans) where !fans.isEmpty:
                ForEach(fans) { fan in
                    FanOverview(fan: fan)
                }
            case .available, .unavailable:
                FanStateCard(
                    symbol: "exclamationmark.triangle", title: String(localized: "风扇读数不可用"),
                    detail: String(localized: "风扇接口存在，但没有读到可信的风扇数量。"))
            case .fanless:
                FanStateCard(
                    symbol: "wind", title: String(localized: "此机型没有风扇"),
                    detail: String(localized: "无风扇机型依靠被动散热；清晏只显示温度与功耗。"))
            case .unsupported:
                FanStateCard(
                    symbol: "questionmark.circle", title: String(localized: "不支持风扇监测"),
                    detail: String(localized: "没有找到此机型受支持的风扇接口。"))
            case nil:
                FanStateCard(
                    symbol: "hourglass", title: String(localized: "正在读取风扇"),
                    detail: String(localized: "首次采样完成后显示。"))
            }
        }
    }
}

struct FanStateCard: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.rowSpacing) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(.subheadline).weight(.medium))
                Text(detail).font(.app(.caption)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .instrumentCard()
        .accessibilityElement(children: .combine)
    }
}

private struct FanOverview: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    let fan: FanReading

    var body: some View {
        let range = ScaleBar.fanRange(fan)
        let rpmValue = DisplayFormat.rpmValue(fan.rpm)
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            HStack(alignment: .top, spacing: 10) {
                FanGlyph(rpm: fan.rpm, tint: Theme.fanColor(fan.id))
                VStack(alignment: .leading, spacing: 3) {
                    Text("风扇 \(fan.id + 1)").font(.app(.subheadline).weight(.semibold))
                    Text("实际转速").font(.app(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    RollingReadout(
                        text: rpmValue,
                        font: .instrumentDigits(size: 30, weight: .light),
                        color: .labelColor,
                        unit: rpmValue == DisplayFormat.unavailable ? nil : "RPM",
                        unitFont: .instrumentDigits(size: 12, weight: .regular))
                    Text(shareOfMaximum).font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
            FanProgressBar(
                fraction: ScaleBar.fraction(fan.rpm, in: range),
                target: ScaleBar.fraction(target, in: range),
                controlling: state.status.isFanfoldControlling, tint: Theme.fanColor(fan.id)
            )
            .help("刻度为风扇报告的最低至最高转速，标记表示控制器当前的目标转速。")
            HStack {
                Text(
                    range.map { DisplayFormat.rpmValue($0.lowerBound) }
                        ?? String(localized: "范围不可用"))
                Spacer(minLength: 6)
                Text("目标 \(DisplayFormat.rpm(target))")
                    .help("风扇控制器当前追随的目标转速（SMC F\(fan.id)Tg）")
                Spacer(minLength: 6)
                Text(range.map { DisplayFormat.rpmValue($0.upperBound) } ?? "")
            }
            .font(.app(.caption).monospacedDigit())
            .foregroundStyle(.secondary)
            Text(state.status.title(presets: draft.presets, curves: state.curves))
                .font(.app(.caption))
                .foregroundStyle(
                    state.status.isFanfoldControlling ? Color.accentColor : Color.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇 \(fan.id + 1)")
        .accessibilityValue(
            "实际转速 \(DisplayFormat.rpm(fan.rpm))，\(shareOfMaximum)，目标转速 \(DisplayFormat.rpm(target))，最低 \(DisplayFormat.rpm(range?.lowerBound))，最高 \(DisplayFormat.rpm(range?.upperBound))，\(state.status.title(presets: draft.presets, curves: state.curves))"
        )
    }

    private var shareOfMaximum: String {
        guard let rpm = fan.rpm, rpm.isFinite, rpm >= 0, let maximum = fan.maximumRPM,
            maximum.isFinite, maximum > 0
        else { return String(localized: "占最高转速 —") }
        return String(localized: "占最高转速 \(DisplayFormat.percent(rpm / maximum))")
    }
}

private struct SystemReadouts: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var model: AppModel
    let snapshot: HardwareSnapshot?

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-TelemetryHistory.sparklineDuration)...end
        let samples = history.samples(since: domain.lowerBound)
        let gap = max(history.intervalSeconds * 3, 6)
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 175), spacing: 12)], alignment: .leading,
            spacing: 12
        ) {
            StatCard(
                title: String(localized: "系统功耗"), symbol: "bolt",
                value: DisplayFormat.wattsValue(snapshot?.power.systemWatts), unit: "W",
                help: String(localized: "SMC PSTR · 整机功耗"),
                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.systemWatts),
                domain: domain, minimumSpan: 5, tint: Theme.power)
            StatCard(
                title: String(localized: "适配器输入"), symbol: "powerplug",
                value: DisplayFormat.wattsValue(snapshot?.power.adapterInputWatts), unit: "W",
                help: String(localized: "SMC PDTR · 外接电源输入功率"),
                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.adapterWatts),
                domain: domain, minimumSpan: 5, tint: Theme.power)
            StatCard(
                title: String(localized: "CPU 占用"), symbol: "cpu",
                value: DisplayFormat.percentValue(snapshot?.cpuUsage), unit: "%",
                help: String(localized: "全部核心 · 自上次采样以来"),
                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.cpuUsage),
                domain: domain, minimumSpan: 0.1, tint: Theme.cpu)
            StatCard(
                title: String(localized: "电池电量"), symbol: "battery.100percent",
                value: DisplayFormat.percentValue(
                    (snapshot?.power.battery?.chargePercent).map { $0 / 100 }), unit: "%",
                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.batteryPercent),
                domain: domain, minimumSpan: 5, tint: Theme.battery)
            StatCard(
                title: String(localized: "电池健康"), symbol: "heart",
                value: DisplayFormat.percentValue(
                    (snapshot?.power.battery?.healthPercent).map { $0 / 100 }), unit: "%",
                tint: Theme.battery)
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(String(localized: "风扇模式"), symbol: "fanblades", tint: Theme.fanColor(0))
                Text(state.status.title(presets: draft.presets, curves: state.curves))
                    .font(.system(size: 20 + Theme.fontIncrease, weight: .medium))
                    .foregroundStyle(
                        state.status.isFanfoldControlling ? Color.accentColor : Color.primary
                    )
                    .lineLimit(1)
                Text(state.status.detail(presets: draft.presets, curves: state.curves))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 128, maxHeight: 128, alignment: .topLeading)
            .padding(16)
            .instrumentCard()
            .accessibilityElement(children: .combine)
        }
    }
}

private struct HistorySection: View {
    let history: TelemetryHistory
    let fanIDs: [Int]
    let unit: TemperatureUnit
    @Binding var range: ChartRange
    let historyLength: HistoryLength

    private static let maximumPoints = 240

    var body: some View {
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let samples = history.samples(since: start)
        let gap = max(history.intervalSeconds * 3, 6)
        let unit = unit
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                Picker("时间范围", selection: $range) {
                    ForEach(ChartRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if range.rawValue > historyLength.rawValue {
                Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 370), spacing: 20)], spacing: 24) {
                MetricChart(
                    title: String(localized: "温度"),
                    lines: [
                        .init(
                            id: "temperature", label: String(localized: "主温度"),
                            color: TemperatureScale.valueColor(history.latest?.temperature),
                            points: points(samples, gap: gap) {
                                $0.temperature.map(unit.value(fromCelsius:))
                            })
                    ],
                    domain: start...end,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                    minimumSpan: unit == .celsius ? 6 : 10, height: 120)
                MetricChart(
                    title: String(localized: "风扇转速"),
                    lines: fanIDs.map { id in
                        .init(
                            id: "fan\(id)", label: String(localized: "风扇 \(id + 1)"),
                            color: Theme.fanColor(id),
                            points: points(samples, gap: gap) { $0.fanRPM[id] },
                            dash: id == 1 ? [4, 3] : [])
                    },
                    domain: start...end,
                    format: { "\(DisplayFormat.rpm(Int($0.rounded()))) RPM" },
                    minimumSpan: 400, floor: 0, height: 120)
                MetricChart(
                    title: String(localized: "系统功耗"),
                    lines: [
                        .init(
                            id: "power", label: String(localized: "系统功耗"), color: Theme.power,
                            points: points(samples, gap: gap) { $0.systemWatts })
                    ],
                    domain: start...end,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 1)) W" },
                    minimumSpan: 5, floor: 0, height: 100)
                MetricChart(
                    title: String(localized: "CPU 占用"),
                    lines: [
                        .init(
                            id: "cpu", label: String(localized: "CPU 占用"), color: Theme.cpu,
                            points: points(samples, gap: gap) { $0.cpuUsage.map { $0 * 100 } })
                    ],
                    domain: start...end,
                    format: { "\(DisplayFormat.number($0, fractionDigits: 0))%" },
                    minimumSpan: 10, floor: 0, height: 100)
            }
        }
        .padding(20)
        .instrumentCard()
    }

    private func points(
        _ samples: [TelemetrySample], gap: TimeInterval, value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap, value: value),
            maximumCount: Self.maximumPoints)
    }
}

/// A favorite remains visible when its current reading is temporarily unavailable.
struct KeySensorItem: Identifiable {
    let id: String
    let sensor: TemperatureSensor?
    let name: String
}

enum KeySensorSelection {
    static func items(
        sensors: [TemperatureSensor], favoriteIDs: [String], catalog: [String: TemperatureSensor]
    ) -> [KeySensorItem] {
        if !favoriteIDs.isEmpty {
            return favoriteIDs.map { id in
                let current = sensors.first { $0.id == id }
                return KeySensorItem(
                    id: id, sensor: current, name: current?.name ?? catalog[id]?.name ?? id)
            }
        }
        return TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }.compactMap { group in
            sensors.filter { $0.group == group && $0.celsius.isFinite }
                .max { $0.celsius < $1.celsius }
                .map { KeySensorItem(id: $0.id, sensor: $0, name: $0.name) }
        }
    }

    static func points(id: String, history: TelemetryHistory, since cutoff: Date) -> [SeriesPoint] {
        TelemetryHistory.series(
            history.sensorSeries(for: id, minutes: 5), since: cutoff,
            maximumGap: max(history.intervalSeconds * 3, 6))
    }
}

private struct KeySensorsGrid: View {
    @EnvironmentObject private var model: AppModel
    let sensors: [TemperatureSensor]
    let favoriteIDs: [String]
    let history: TelemetryHistory
    let unit: TemperatureUnit

    var body: some View {
        let items = KeySensorSelection.items(
            sensors: sensors, favoriteIDs: favoriteIDs, catalog: history.sensorCatalog)
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-5 * 60)...end
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            CardHeader(String(localized: "关键传感器"), symbol: "thermometer.medium") {
                Text(
                    favoriteIDs.isEmpty
                        ? String(localized: "各分组最高温度")
                        : String(localized: "已收藏 \(favoriteIDs.count) 个"))
            }
            if items.isEmpty {
                Text("没有可用的温度传感器")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            } else {
                // Up to four tiles share the row evenly; more fall back to adaptive columns.
                let columns =
                    items.count <= 4
                    ? Array(
                        repeating: GridItem(.flexible(minimum: 140), spacing: 12),
                        count: items.count)
                    : [GridItem(.adaptive(minimum: 190), spacing: 12)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(items) { item in
                        let statistics = history.sensorStatistics[item.id]
                        Button {
                            model.selection = .sensors
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(verbatim: item.name)
                                        .font(.app(.callout))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(
                                        DisplayFormat.temperature(item.sensor?.celsius, unit: unit)
                                    )
                                    .font(.app(.callout).weight(.medium).monospacedDigit())
                                    .foregroundStyle(
                                        TemperatureScale.valueColor(item.sensor?.celsius)
                                    )
                                    .fixedSize()
                                }
                                Sparkline(
                                    points: KeySensorSelection.points(
                                        id: item.id, history: history, since: domain.lowerBound),
                                    domain: domain,
                                    tint: TemperatureScale.valueColor(item.sensor?.celsius),
                                    minimumSpan: 3,
                                    lineWidth: 1.25
                                )
                                .frame(height: 24)
                                Text(
                                    "最低 \(DisplayFormat.temperatureValue(statistics?.minimum, unit: unit)) · 最高 \(DisplayFormat.temperature(statistics?.maximum, unit: unit))"
                                )
                                .font(.app(.caption2).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(CardButtonStyle())
                        .accessibilityLabel("传感器 \(item.name)")
                        .accessibilityValue(
                            "当前 \(DisplayFormat.temperature(item.sensor?.celsius, unit: unit))，会话最低 \(DisplayFormat.temperature(statistics?.minimum, unit: unit))，最高 \(DisplayFormat.temperature(statistics?.maximum, unit: unit))"
                        )
                        .accessibilityHint("打开传感器页面")
                    }
                }
            }
        }
    }
}
