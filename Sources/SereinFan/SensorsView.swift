import AppKit
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI
import UniformTypeIdentifiers

struct SensorsView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var query = ""
    @State private var showsRawSensors = false
    @State private var selectedSensor: TemperatureSensor?
    @State private var exportError: String?

    private static let labeledGroups = TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }

    var body: some View {
        let sensors = state.snapshot?.sensors ?? []
        let matches = filter(sensors)
        let history = model.history
        let end = history.latest?.date ?? Date()
        let window = SensorWindow(
            history: history, domain: end.addingTimeInterval(-TelemetryHistory.sparklineDuration)...end,
            unit: unit)
        let favorites = sensorPreferences.favoriteSensorIDs.compactMap { id in
            matches.first { $0.id == id }
        }
        let missingFavorites = sensorPreferences.favoriteSensorIDs.filter { id in
            !sensors.contains { $0.id == id } && query.isEmpty
        }
        let rawSensors = matches.filter { $0.group == .smcRaw }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "传感器"), subtitle: subtitle(sensors))
                TemperatureOverview(
                    snapshot: state.snapshot, statistics: history.temperatureStatistics,
                    history: history, unit: unit)
                HistoryCard(metric: .temperature)
                if state.snapshot == nil {
                    FanStateCard(symbol: "hourglass", title: String(localized: "正在读取传感器"), detail: String(localized: "首次采样完成后显示。"))
                } else if sensors.isEmpty {
                    FanStateCard(
                        symbol: "thermometer.medium.slash", title: String(localized: "没有可用的温度传感器"),
                        detail: String(localized: "未读到通过校验的温度读数；不会以 0 代替。")
                    )
                }
                if !favorites.isEmpty || !missingFavorites.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        CardHeader(String(localized: "收藏"), symbol: "star") {
                            Text("\(favorites.count + missingFavorites.count) 个")
                        }
                        .padding(.bottom, Theme.rowSpacing)
                        Divider()
                        ForEach(favorites) { sensor in
                            SensorRow(sensor: sensor, window: window) { selectedSensor = sensor }
                            Divider()
                        }
                        ForEach(missingFavorites, id: \.self) { id in
                            HStack {
                                Button {
                                    sensorPreferences.toggleFavorite(id)
                                } label: {
                                    Image(systemName: "star.fill").foregroundStyle(.primary)
                                }
                                .buttonStyle(.plain)
                                .help("取消收藏")
                                Text(id)
                                Spacer()
                                Text("—").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                            Divider()
                        }
                    }
                    .padding(18)
                    .instrumentCard()
                }
                ForEach(Self.labeledGroups, id: \.self) { group in
                    let rows = matches.filter { $0.group == group }
                    if !rows.isEmpty {
                        SensorGroup(title: group.title, sensors: rows, window: window) {
                            selectedSensor = $0
                        }
                    }
                }
                if state.snapshot != nil {
                    RawSensorsGroup(
                        sensors: rawSensors, loaded: sensors.contains { $0.group == .smcRaw },
                        isSearching: !query.isEmpty, expanded: $showsRawSensors, window: window,
                        open: { selectedSensor = $0 }
                    )
                }
                if !query.isEmpty, matches.isEmpty, !sensors.isEmpty {
                    Text("没有名称或原始键包含「\(query)」的传感器。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                Text("名称来自传感器自身的描述或已公开的来源；芯片 die 传感器不是 CPU 核心温度。统计为本次启动以来的值，行内曲线为最近 5 分钟。")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.pagePadding)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "搜索名称或原始键")
        .toolbar {
            Menu("导出 CSV…") {
                Button("历史样本…") { export(history: true) }
                Button("当前传感器表…") { export(history: false) }
            }
        }
        .sheet(item: $selectedSensor) { sensor in
            SensorDetailView(sensor: sensor)
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private func subtitle(_ sensors: [TemperatureSensor]) -> String {
        let labeled = sensors.filter { $0.group != .smcRaw }.count
        let raw = sensors.count - labeled
        guard labeled + raw > 0 else { return String(localized: "温度传感器") }
        return raw > 0 ? String(localized: "\(labeled) 个已标注 · \(raw) 个 SMC 原始键") : String(localized: "\(labeled) 个已标注的温度传感器")
    }

    private func filter(_ sensors: [TemperatureSensor]) -> [TemperatureSensor] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return sensors }
        return sensors.filter {
            $0.name.localizedCaseInsensitiveContains(needle)
                || $0.source.localizedCaseInsensitiveContains(needle)
        }
    }

    @MainActor
    private func export(history: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = history ? String(localized: "清晏-历史.csv") : String(localized: "清晏-传感器.csv")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv: String
        if history {
            csv = TelemetryCSV.history(
                Array(model.history.samples), fanIDs: state.snapshot?.fanList.map(\.id) ?? [])
        } else {
            csv = TelemetryCSV.sensors(
                state.snapshot?.sensors ?? [], statistics: model.history.sensorStatistics)
        }
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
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

/// What every sensor row needs to draw its sparkline and extremes.
private struct SensorWindow {
    let history: TelemetryHistory
    let domain: ClosedRange<Date>
    let unit: TemperatureUnit

    func points(_ sensor: TemperatureSensor) -> [SeriesPoint] {
        let series = history.sensorSeries(for: sensor.id, minutes: 5)
        return TelemetryHistory.series(
            series, since: domain.lowerBound, maximumGap: max(history.intervalSeconds * 3, 6))
    }
}

private struct SensorGroup: View {
    let title: String
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        let hottest = sensors.lazy.map(\.celsius).filter(\.isFinite).max()
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title, symbol: "thermometer.medium") {
                GroupSummary(count: sensors.count, hottest: hottest, unit: window.unit)
            }
            .padding(.bottom, Theme.rowSpacing)
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            ForEach(sensors) { sensor in
                SensorRow(sensor: sensor, window: window) { open(sensor) }
                Rectangle().fill(Theme.rule).frame(height: 0.5)
            }
        }
        .padding(18)
        .instrumentCard()
    }
}

private struct GroupSummary: View {
    let count: Int
    let hottest: Double?
    let unit: TemperatureUnit

    var body: some View {
        HStack(spacing: 6) {
            Text("\(count) 个")
            if let hottest {
                Text("·")
                Text("最高 \(DisplayFormat.temperature(hottest, unit: unit))")
                    .foregroundStyle(TemperatureScale.valueColor(hottest))
            }
        }
        .font(.app(.caption))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

private struct RawSensorsGroup: View {
    let sensors: [TemperatureSensor]
    let loaded: Bool
    let isSearching: Bool
    @Binding var expanded: Bool
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let showsRows = expanded || (isSearching && !sensors.isEmpty)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.disclosure) { expanded.toggle() }
            } label: {
                CardHeader(TemperatureSensorGroup.smcRaw.title, symbol: "cpu") {
                    HStack(spacing: 8) {
                        if loaded {
                            GroupSummary(
                                count: sensors.count,
                                hottest: sensors.lazy.map(\.celsius).filter(\.isFinite).max(),
                                unit: window.unit)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Image(systemName: "chevron.right")
                            .font(.app(.caption).weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsRows ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(
                RowButtonStyle(
                    highlightInsets: EdgeInsets(top: -6, leading: -8, bottom: -6, trailing: -8)))
            .help("按原始键名显示，不推断含义；收藏或用于菜单栏、提醒时会持续读取。")
            .accessibilityLabel(TemperatureSensorGroup.smcRaw.title)
            .accessibilityValue(showsRows ? String(localized: "已展开") : String(localized: "已收起"))
            .accessibilityHint("展开或收起原始 SMC 温度键")
            .padding(.bottom, Theme.rowSpacing)
            Rectangle().fill(Theme.rule).frame(height: 0.5)

            if showsRows {
                if !loaded {
                    Text("正在读取 SMC 原始温度键…")
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else if sensors.isEmpty {
                    Text(isSearching ? String(localized: "没有匹配的原始键。") : String(localized: "未读到通过校验的 SMC 原始温度键。"))
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sensors) { sensor in
                            SensorRow(sensor: sensor, window: window) { open(sensor) }
                            Rectangle().fill(Theme.rule).frame(height: 0.5)
                        }
                    }
                }
            }
        }
        .padding(18)
        .instrumentCard()
    }
}

private struct SensorRow: View {
    let sensor: TemperatureSensor
    let window: SensorWindow
    let open: () -> Void
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @State private var isHovered = false

    var body: some View {
        let statistics = window.history.sensorStatistics[sensor.id]
        let reading = DisplayFormat.temperature(sensor.celsius, unit: window.unit)
        let unit = window.unit
        let raw = sensor.group == .smcRaw
        HStack(spacing: 14) {
            Button {
                sensorPreferences.toggleFavorite(sensor.id)
            } label: {
                Image(systemName: sensorPreferences.isFavorite(sensor.id) ? "star.fill" : "star")
                    .foregroundStyle(.primary)
                    .opacity(sensorPreferences.isFavorite(sensor.id) || isHovered ? 1 : 0)
            }
            .buttonStyle(.plain)
            .help(sensorPreferences.isFavorite(sensor.id) ? String(localized: "取消收藏") : String(localized: "收藏"))
            .accessibilityLabel(sensorPreferences.isFavorite(sensor.id) ? String(localized: "取消收藏 \(sensor.name)") : String(localized: "收藏 \(sensor.name)"))

            Button(action: open) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: sensor.name)
                            .font(raw ? Font.app(.body).monospaced() : Font.app(.body))
                        Text(verbatim: raw ? "SMC · \(sensor.source)" : sensor.source)
                            .font(raw ? Font.app(.caption) : Font.app(.caption).monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 12)
                    Sparkline(
                        points: window.points(sensor), domain: window.domain,
                        tint: TemperatureScale.valueColor(sensor.celsius), minimumSpan: 3, lineWidth: 1.25
                    )
                    .frame(width: 84, height: 18)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("最低 \(DisplayFormat.temperatureValue(statistics?.minimum, unit: unit))")
                        Text("最高 \(DisplayFormat.temperatureValue(statistics?.maximum, unit: unit))")
                    }
                    .font(.app(.caption2))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 88, alignment: .trailing)
                    RollingReadout(
                        text: reading,
                        font: .monospacedDigitSystemFont(ofSize: 14 + Theme.fontIncrease, weight: .regular),
                        color: NSColor(TemperatureScale.valueColor(sensor.celsius))
                    )
                    .frame(width: 90, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sensor.name)
            .accessibilityValue(
                "\(reading)，最低 \(DisplayFormat.temperature(statistics?.minimum, unit: unit))，最高 \(DisplayFormat.temperature(statistics?.maximum, unit: unit))，来源 \(sensor.source)"
            )
            .accessibilityHint("打开传感器详情")
        }
        .padding(.vertical, 8)
        .hoverHighlight()
        .onHover { isHovered = $0 }
    }
}
