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
    /// Narrower detail columns drop the row sparklines, so sensor names keep their room.
    private static let compactWidth: CGFloat = 700

    var body: some View {
        let sensors = state.snapshot?.sensors ?? []
        let matches = filter(sensors)
        let history = model.history
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-TelemetryHistory.sparklineDuration)...end
        let favorites = sensorPreferences.favoriteSensorIDs.compactMap { id in
            matches.first { $0.id == id }
        }
        let missingFavorites = sensorPreferences.favoriteSensorIDs.filter { id in
            !sensors.contains { $0.id == id } && query.isEmpty
        }
        let rawSensors = matches.filter { $0.group == .smcRaw }
        let showsSensorCards =
            state.snapshot != nil || !favorites.isEmpty || !missingFavorites.isEmpty
        GeometryReader { proxy in
            let window = SensorWindow(
                history: history, domain: domain, unit: unit,
                compact: proxy.size.width < Self.compactWidth)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    PageHeader(
                        String(localized: "传感器"), subtitle: subtitle(sensors),
                        symbol: SidebarPage.sensors.symbol, tint: SidebarPage.sensors.tint
                    ) {
                        PressureLabel(pressure: state.snapshot?.pressure)
                    }
                    TemperatureOverview(
                        snapshot: state.snapshot, statistics: history.temperatureStatistics,
                        history: history, unit: unit)
                    HistoryCard(metric: .temperature)
                    if state.snapshot == nil {
                        FanStateCard(
                            symbol: "hourglass", title: String(localized: "正在读取传感器"),
                            detail: String(localized: "首次采样完成后显示。"))
                    } else if sensors.isEmpty {
                        FanStateCard(
                            symbol: "thermometer.medium.slash",
                            title: String(localized: "没有可用的温度传感器"),
                            detail: String(localized: "未读到通过校验的温度读数；不会以 0 代替。")
                        )
                    }
                    if showsSensorCards {
                        LazyVStack(alignment: .leading, spacing: Theme.gridSpacing) {
                            if !favorites.isEmpty || !missingFavorites.isEmpty {
                                FavoritesCard(
                                    favorites: favorites,
                                    missing: missingFavorites.map { id in
                                        MissingFavorite(
                                            id: id, name: history.sensorCatalog[id]?.name ?? id)
                                    },
                                    window: window
                                ) { selectedSensor = $0 }
                            }
                            ForEach(Self.labeledGroups, id: \.self) { group in
                                let rows = matches.filter { $0.group == group }
                                if !rows.isEmpty {
                                    SensorGroup(group: group, sensors: rows, window: window) {
                                        selectedSensor = $0
                                    }
                                }
                            }
                            if state.snapshot != nil {
                                RawSensorsGroup(
                                    sensors: rawSensors,
                                    loaded: sensors.contains { $0.group == .smcRaw },
                                    isSearching: !query.isEmpty, expanded: $showsRawSensors,
                                    window: window, open: { selectedSensor = $0 }
                                )
                            }
                        }
                    }
                    if !query.isEmpty, matches.isEmpty, !sensors.isEmpty {
                        NoMatches(query: query)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "info.circle")
                            .accessibilityHidden(true)
                        Text(
                            "名称来自传感器自身的描述或已公开的来源；芯片 die 传感器不是 CPU 核心温度。统计为本次启动以来的值，行内曲线为最近 5 分钟。"
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                }
                .padding(Theme.pagePadding)
            }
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
        .alert(
            "导出失败",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private func subtitle(_ sensors: [TemperatureSensor]) -> String {
        let labeled = sensors.filter { $0.group != .smcRaw }.count
        let raw = sensors.count - labeled
        guard labeled + raw > 0 else { return String(localized: "温度传感器") }
        return raw > 0
            ? String(localized: "\(labeled) 个已标注 · \(raw) 个 SMC 原始键")
            : String(localized: "\(labeled) 个已标注的温度传感器")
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
        panel.nameFieldStringValue =
            history ? String(localized: "清晏-历史.csv") : String(localized: "清晏-传感器.csv")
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

extension TemperatureSensorGroup {
    /// The group's mark on its card and in the sensor detail.
    var iconSymbol: String {
        switch self {
        case .soc: "cpu"
        case .storage: "internaldrive"
        case .battery: "battery.100percent"
        case .other: "thermometer.medium"
        case .smcRaw: "memorychip"
        }
    }
}

/// A figure on a faint inset ground: the few readings that summarize a card.
struct SensorStatTile<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel)
            )
    }
}

// MARK: - Overview

/// The page's hero: the primary temperature on its ring, the session's range on the same
/// 20–110 °C scale, and the figures that put the reading in context.
private struct TemperatureOverview: View {
    let snapshot: HardwareSnapshot?
    let statistics: SensorStatistics?
    let history: TelemetryHistory
    let unit: TemperatureUnit

    var body: some View {
        let reading = snapshot?.temperature
        let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let gaugeStyle = Palette.temperatureGaugeStyle
        VStack(alignment: .leading, spacing: 6) {
            CardHeader(
                String(localized: "温度"), symbol: "thermometer.medium",
                tint: SidebarPage.sensors.tint)
            HStack(alignment: .center, spacing: 28) {
                RingGauge(
                    fraction: celsius.map(TemperatureScale.gaugeFraction), style: gaugeStyle
                ) {
                    VStack(spacing: 2) {
                        RollingReadout(
                            text: DisplayFormat.temperatureValue(celsius, unit: unit),
                            font: .instrumentDigits(size: 42, weight: .light),
                            color: TemperatureScale.readoutNSColor(celsius, style: gaugeStyle),
                            unit: celsius == nil ? nil : unit.symbol,
                            unitFont: .instrumentDigits(size: 16, weight: .regular))
                        Text(
                            verbatim: reading?.label
                                ?? (snapshot == nil
                                    ? String(localized: "正在读取传感器")
                                    : String(localized: "温度读数不可用"))
                        )
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 130)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("温度")
                    .accessibilityValue(DisplayFormat.temperature(celsius, unit: unit))
                }
                .frame(width: 196, height: 196)
                .help("主温度与本次启动以来的最低、最高温度；刻度为 20–110 °C。")
                VStack(alignment: .leading, spacing: 16) {
                    sessionRange(celsius: celsius)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) { tiles }
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top, spacing: 16) {
                                sessionLowTile
                                sessionHighTile
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .top, spacing: 16) {
                                dieTile
                                trendTile
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            BandLegend(unit: unit)
                .padding(.top, 2)
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }

    /// The session's lowest-to-highest band and the current marker, on the ring's scale.
    private func sessionRange(celsius: Double?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("会话范围")
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            ScaleBar(
                fraction: celsius.map(TemperatureScale.gaugeFraction),
                color: TemperatureScale.valueColor(celsius),
                range: statistics.map {
                    TemperatureScale.gaugeFraction($0.minimum)...TemperatureScale.gaugeFraction(
                        $0.maximum)
                },
                ticks: .temperature(unit), height: 6, temperature: true)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var tiles: some View {
        sessionLowTile
        sessionHighTile
        dieTile
        trendTile
    }

    private var sessionLowTile: some View {
        let value = DisplayFormat.temperatureValue(statistics?.minimum, unit: unit)
        return Readout(
            label: String(localized: "会话最低"),
            value: value, unit: unit.symbol, size: 17,
            color: value == DisplayFormat.unavailable ? .secondary : .primary)
            .frame(minWidth: 100, maxWidth: .infinity, alignment: .topLeading)
    }

    private var sessionHighTile: some View {
        let value = DisplayFormat.temperatureValue(statistics?.maximum, unit: unit)
        return Readout(
            label: String(localized: "会话最高"),
            value: value, unit: unit.symbol, size: 17,
            color: value == DisplayFormat.unavailable ? .secondary : .primary)
            .frame(minWidth: 100, maxWidth: .infinity, alignment: .topLeading)
    }

    private var dieTile: some View {
        let dieSensors = (snapshot?.sensors ?? []).filter {
            $0.group == .soc && $0.celsius.isFinite
        }
        let dieAverage =
            dieSensors.isEmpty
            ? nil : dieSensors.reduce(0.0) { $0 + $1.celsius } / Double(dieSensors.count)
        let hottestDie = dieSensors.max { $0.celsius < $1.celsius }
        return VStack(alignment: .leading, spacing: 3) {
            Readout(
                label: String(localized: "die 平均"),
                value: DisplayFormat.temperatureValue(dieAverage, unit: unit),
                unit: unit.symbol, size: 17,
                color: dieAverage == nil ? .secondary : .primary)
            Text("最热 \(hottestDie?.name ?? DisplayFormat.unavailable)")
                .font(.app(.caption2))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 100, maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .help("当前可读取的芯片 die 温度的平均值及最热传感器。")
    }

    private var trendTile: some View {
        let value = minuteDelta.map { delta in
            let direction = delta > 0.05 ? "↑" : delta < -0.05 ? "↓" : "↔"
            return "\(direction) \(DisplayFormat.number(abs(delta), fractionDigits: 1))"
        }
        return Readout(
            label: String(localized: "最近 1 分钟"),
            value: value ?? DisplayFormat.unavailable, unit: unit.symbol, size: 17,
            color: value == nil ? .secondary : .primary)
        .frame(minWidth: 100, maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最近 1 分钟温度变化")
        .accessibilityValue(value.map { "\($0) \(unit.symbol)" } ?? DisplayFormat.unavailable)
    }

    /// Change of the primary temperature over the last minute in display units, when one
    /// unbroken stretch of samples covers that minute.
    private var minuteDelta: Double? {
        guard let latest = history.latest, latest.temperature != nil else { return nil }
        let cutoff = latest.date.addingTimeInterval(-60)
        let samples = history.samples(since: cutoff)
        let points = TelemetryHistory.series(
            samples, maximumGap: max(history.intervalSeconds * 3, 6), value: \.temperature)
        guard let first = points.first, let last = points.last, first.segment == last.segment,
            last.date == latest.date,
            last.date.timeIntervalSince(first.date) >= 60 - max(history.intervalSeconds * 2, 5)
        else { return nil }
        return (last.value - first.value) * (unit == .fahrenheit ? 1.8 : 1)
    }
}

/// What the reading colors mean: in gradient style, the scale with where it turns elevated and
/// serious; in band style, where each band starts. Both in the chosen unit, so every elevated or
/// serious reading on the page has its reason in words.
private struct BandLegend: View {
    let unit: TemperatureUnit

    var body: some View {
        Group {
            switch Palette.temperatureGaugeStyle {
            case .current: current
            case .gradient: gradient
            case .bands: bands
            }
        }
        .font(.app(.caption))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private func label(_ celsius: Double) -> String {
        DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
    }

    /// The 20–110 °C scale with its thresholds marked where they fall on it.
    private var gradient: some View {
        VStack(alignment: .leading, spacing: 4) {
            Capsule()
                .fill(TemperatureScale.barGradient)
                .frame(height: 6)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                ForEach(
                    [
                        TemperatureScale.warmFrom, TemperatureScale.hotFrom,
                        TemperatureScale.criticalFrom,
                    ],
                    id: \.self
                ) { celsius in
                    Text(verbatim: label(celsius))
                        .font(.app(.caption2).monospacedDigit())
                        .fixedSize()
                        .position(
                            x: geometry.size.width * TemperatureScale.gaugeFraction(celsius),
                            y: geometry.size.height / 2)
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            Text(
                "\(label(TemperatureScale.warmFrom)) 起渐变为偏高色，\(label(TemperatureScale.criticalFrom)) 起为严重色；显示分档，不是硬件上限"
            )
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 360, alignment: .leading)
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule()
                .fill(TemperatureScale.barGradient)
                .frame(height: 6)
                .accessibilityHidden(true)
            bands
        }
        .frame(maxWidth: 360, alignment: .leading)
    }
    private var bands: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            swatch(TemperatureScale.valueColor(TemperatureScale.hotFrom)) {
                Text("\(label(TemperatureScale.hotFrom)) 起偏高")
            }
            swatch(TemperatureScale.valueColor(TemperatureScale.criticalFrom)) {
                Text("\(label(TemperatureScale.criticalFrom)) 起严重")
            }
            Text("显示分档，不是硬件上限")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func swatch<Label: View>(_ color: Color, @ViewBuilder label: () -> Label)
        -> some View
    {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                .accessibilityHidden(true)
            label()
        }
        .fixedSize()
    }
}

// MARK: - Sensor lists

/// What every sensor row needs to draw its sparkline and extremes, and how much room it has.
private struct SensorWindow {
    let history: TelemetryHistory
    let domain: ClosedRange<Date>
    let unit: TemperatureUnit
    /// The detail column is narrow: rows leave out their sparkline.
    let compact: Bool

    func points(_ sensor: TemperatureSensor) -> [SeriesPoint] {
        let series = history.sensorSeries(for: sensor.id, minutes: 5)
        return TelemetryHistory.series(
            series, since: domain.lowerBound, maximumGap: max(history.intervalSeconds * 3, 6))
    }
}

/// A favorite whose sensor is missing from the current sample.
private struct MissingFavorite: Identifiable {
    let id: String
    let name: String
}

/// A raised card: a header over sensor rows parted by inset hairlines.
private struct SensorCard<Header: View, Rows: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            LazyVStack(alignment: .leading, spacing: 0) { rows }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct FavoritesCard: View {
    let favorites: [TemperatureSensor]
    let missing: [MissingFavorite]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        SensorCard {
            CardHeader(
                String(localized: "收藏"), symbol: "star.fill", tint: SidebarPage.sensors.tint
            ) {
                Text("\(favorites.count + missing.count) 个")
                    .monospacedDigit()
            }
        } rows: {
            SensorRows(sensors: favorites, window: window, open: open)
            ForEach(Array(missing.enumerated()), id: \.element.id) { index, item in
                if index > 0 || !favorites.isEmpty { RowSeparator() }
                MissingFavoriteRow(item: item)
            }
        }
    }
}

private struct SensorGroup: View {
    let group: TemperatureSensorGroup
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        SensorCard {
            CardHeader(group.title, symbol: group.iconSymbol, tint: SidebarPage.sensors.tint) {
                GroupSummary(
                    count: sensors.count,
                    hottest: sensors.lazy.map(\.celsius).filter(\.isFinite).max(),
                    unit: window.unit)
            }
        } rows: {
            SensorRows(sensors: sensors, window: window, open: open)
        }
    }
}

private struct SensorRows: View {
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        ForEach(Array(sensors.enumerated()), id: \.element.id) { index, sensor in
            if index > 0 { RowSeparator() }
            SensorRow(sensor: sensor, window: window) { open(sensor) }
        }
    }
}

/// A hairline that starts where the sensor names start, clear of the favorite column.
/// `Divider` keeps it on whole pixels, so every separator draws at the same weight.
private struct RowSeparator: View {
    var body: some View {
        Divider()
            .padding(.leading, SensorRow.textInset)
            .accessibilityHidden(true)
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
                Circle()
                    .fill(Theme.faint)
                    .frame(width: 3, height: 3)
                    .accessibilityHidden(true)
                Text("最高 \(DisplayFormat.temperature(hottest, unit: unit))")
                    .fontWeight(.medium)
                    .foregroundStyle(TemperatureScale.valueColor(hottest))
            }
        }
        .font(.app(.caption))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

/// The unlabeled SMC keys: a recessed panel rather than a raised card, collapsed until asked
/// for, so the labeled sensors stay the page's subject.
private struct RawSensorsGroup: View {
    let sensors: [TemperatureSensor]
    let loaded: Bool
    let isSearching: Bool
    @Binding var expanded: Bool
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let showsRows = expanded || (isSearching && !sensors.isEmpty)
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.disclosure) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    SymbolBadge(TemperatureSensorGroup.smcRaw.iconSymbol, tint: Theme.ink, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TemperatureSensorGroup.smcRaw.title)
                            .font(.app(.subheadline).weight(.semibold))
                        Text("按原始键名显示，不推断含义；收藏或用于菜单栏、提醒时会持续读取。")
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(
                RowButtonStyle(
                    highlightInsets: EdgeInsets(top: -6, leading: -8, bottom: -6, trailing: -8)))
            .accessibilityLabel(TemperatureSensorGroup.smcRaw.title)
            .accessibilityValue(showsRows ? String(localized: "已展开") : String(localized: "已收起"))
            .accessibilityHint("展开或收起原始 SMC 温度键")

            if showsRows {
                Group {
                    if !loaded {
                        Text("正在读取 SMC 原始温度键…")
                            .font(.app(.callout))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else if sensors.isEmpty {
                        Text(
                            isSearching
                                ? String(localized: "没有匹配的原始键。")
                                : String(localized: "未读到通过校验的 SMC 原始温度键。")
                        )
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            SensorRows(sensors: sensors, window: window, open: open)
                        }
                    }
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.panel))
        .overlay(shape.strokeBorder(Theme.rule.opacity(0.7), lineWidth: 1 / displayScale))
    }
}

// MARK: - Rows

/// Reports the press of a row's main button, so the whole row (favorite star included) can
/// darken and settle together.
private struct PressReportingButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { isPressed = $0 }
    }
}

/// The row's highlight: a soft fill under the pointer, a deeper one while pressed. It reaches
/// past the row's content into the card's padding, like a list selection.
private struct RowHighlight: View {
    let hovered: Bool
    let pressed: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
            .fill(Color.primary.opacity(pressed ? 0.10 : hovered ? 0.06 : 0))
            .padding(.horizontal, -8)
    }
}

/// A sensor's favorite star. At rest a faint outline, clearer while the row is under the
/// pointer and in the module color under the pointer itself; a favorite is filled.
private struct FavoriteButton: View {
    let isFavorite: Bool
    let rowHovered: Bool
    let sensorName: String
    let toggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .modifier(SymbolSwap())
                .frame(width: SensorRow.starWidth, height: SensorRow.starWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .onHover { inside in
            withAnimation(Motion.hover) { isHovered = inside }
        }
        .help(isFavorite ? String(localized: "取消收藏") : String(localized: "收藏"))
        .accessibilityLabel(
            isFavorite
                ? String(localized: "取消收藏 \(sensorName)") : String(localized: "收藏 \(sensorName)"))
    }

    private var color: Color {
        if isFavorite || isHovered { return SidebarPage.sensors.tint }
        return rowHovered ? Color.secondary : Theme.faint
    }
}

/// macOS 14 and later swap the outline and filled star as one symbol.
private struct SymbolSwap: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content
        }
    }
}

private struct SensorRow: View {
    static let starWidth: CGFloat = 22
    static let spacing: CGFloat = 10
    /// Where the name column starts, for separators.
    static var textInset: CGFloat { starWidth + spacing }

    let sensor: TemperatureSensor
    let window: SensorWindow
    let open: () -> Void
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        let statistics = window.history.sensorStatistics[sensor.id]
        let reading = DisplayFormat.temperature(sensor.celsius, unit: window.unit)
        let unit = window.unit
        let raw = sensor.group == .smcRaw
        let color = TemperatureScale.valueColor(sensor.celsius)
        let low = DisplayFormat.temperatureValue(statistics?.minimum, unit: unit)
        let high = DisplayFormat.temperatureValue(statistics?.maximum, unit: unit)
        HStack(spacing: Self.spacing) {
            FavoriteButton(
                isFavorite: sensorPreferences.isFavorite(sensor.id), rowHovered: isHovered,
                sensorName: sensor.name
            ) {
                withAnimation(reduceMotion ? nil : Motion.disclosure) {
                    sensorPreferences.toggleFavorite(sensor.id)
                }
            }

            Button(action: open) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: sensor.name)
                            .font(raw ? Font.app(.body).monospaced() : Font.app(.body))
                        Text(verbatim: raw ? "SMC · \(sensor.source)" : sensor.source)
                            .font(raw ? Font.app(.caption) : Font.app(.caption).monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .layoutPriority(1)
                    Spacer(minLength: 8)
                    if !window.compact {
                        Sparkline(
                            points: window.points(sensor), domain: window.domain, tint: color,
                            minimumSpan: 3, lineWidth: 1.25
                        )
                        .frame(width: 88, height: 22)
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("最低 \(low)")
                        Text("最高 \(high)")
                    }
                    .font(.app(.caption2))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 92, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 5) {
                        RollingReadout(
                            text: DisplayFormat.temperatureValue(sensor.celsius, unit: unit),
                            font: .instrumentDigits(size: 15, weight: .medium),
                            color: NSColor(color),
                            unit: sensor.celsius.isFinite ? unit.symbol : nil,
                            unitFont: .instrumentDigits(size: 10, weight: .regular))
                        MeterBar(
                            fraction: sensor.celsius.isFinite
                                ? TemperatureScale.gaugeFraction(sensor.celsius) : nil,
                            tint: color, height: 4, temperature: true)
                    }
                    .frame(width: 84, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.secondary : Theme.faint)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressReportingButtonStyle(isPressed: $isPressed))
            .accessibilityLabel(sensor.name)
            .accessibilityValue(
                "\(reading)，最低 \(DisplayFormat.temperature(statistics?.minimum, unit: unit))，最高 \(DisplayFormat.temperature(statistics?.maximum, unit: unit))，来源 \(sensor.source)"
            )
            .accessibilityHint("打开传感器详情")
        }
        .padding(.vertical, 8)
        .background(RowHighlight(hovered: isHovered, pressed: isPressed))
        .scaleEffect(isPressed && !reduceMotion ? 0.99 : 1)
        .animation(isPressed ? Motion.pressIn : Motion.pressOut, value: isPressed)
        .onHover { inside in
            withAnimation(Motion.hover) { isHovered = inside }
        }
    }
}

/// A favorite that the current sample does not contain: kept in place, unreadable, never zero.
private struct MissingFavoriteRow: View {
    let item: MissingFavorite
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: SensorRow.spacing) {
            FavoriteButton(isFavorite: true, rowHovered: isHovered, sensorName: item.name) {
                withAnimation(reduceMotion ? nil : Motion.disclosure) {
                    sensorPreferences.toggleFavorite(item.id)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name)
                    .font(.app(.body))
                    .foregroundStyle(.secondary)
                Group {
                    if item.name == item.id {
                        Text("不可用")
                    } else {
                        Text(verbatim: "\(item.id) · ") + Text("不可用")
                    }
                }
                .font(.app(.caption).monospaced())
                .foregroundStyle(.tertiary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: DisplayFormat.unavailable)
                .font(.app(.body))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
            // Keeps the value column aligned with rows that open a detail.
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .hidden()
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .background(RowHighlight(hovered: isHovered, pressed: false))
        .onHover { inside in
            withAnimation(Motion.hover) { isHovered = inside }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct NoMatches: View {
    let query: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("没有名称或原始键包含「\(query)」的传感器。")
                .font(.app(.callout))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}
