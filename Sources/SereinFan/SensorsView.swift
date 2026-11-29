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
                PageScaffold(
                    title: String(localized: "散热"), subtitle: subtitle(sensors),
                    actions: {
                        HStack(spacing: 8) {
                            HStack(spacing: 7) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .accessibilityHidden(true)
                                TextField(
                                    "", text: $query,
                                    prompt: Text("搜索名称或原始键")
                                )
                                .textFieldStyle(.plain)
                                .accessibilityLabel("搜索名称或原始键")
                                if !query.isEmpty {
                                    Button {
                                        query = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("清除搜索")
                                    .accessibilityLabel("清除搜索")
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                DesignTokens.Colors.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .frame(width: 220)
                            Menu("导出 CSV…") {
                                Button("历史样本…") { export(history: true) }
                                Button("当前传感器表…") { export(history: false) }
                            }
                        }
                    }
                ) {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                        TemperatureOverview(snapshot: state.snapshot, unit: unit)
                        ThermalHistoryCard()
                        if state.snapshot == nil {
                            EmptyStateView(
                                symbol: "hourglass", title: String(localized: "正在读取传感器"),
                                message: String(localized: "首次采样完成后显示。"))
                        } else if sensors.isEmpty {
                            EmptyStateView(
                                symbol: "thermometer.medium.slash",
                                title: String(localized: "没有可用的温度传感器"),
                                message: String(localized: "未读到通过校验的温度读数；不会以 0 代替。"))
                        }
                    if showsSensorCards {
                        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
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
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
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

/// A unit-aware temperature readout; invalid values remain absent rather than becoming zero.
struct SensorTemperatureReadout: View {
    let celsius: Double?
    let unit: TemperatureUnit
    var label: String? = nil
    var size: CGFloat = DesignTokens.TypeSize.cardReadout
    var color: Color? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let value = celsius.flatMap { $0.isFinite ? $0 : nil }
        DesignReadout(
            label: label,
            value: value.map { DisplayFormat.temperatureValue($0, unit: unit) },
            numericValue: value.map(unit.value(fromCelsius:)), unit: unit.symbol, size: size,
            color: color ?? value.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                ?? DesignTokens.Colors.textTertiary)
    }
}

// MARK: - Thermal summary

private struct TemperatureOverview: View {
    let snapshot: HardwareSnapshot?
    let unit: TemperatureUnit

    var body: some View {
        let hottest = snapshot?.sensors.lazy.filter { $0.celsius.isFinite }
            .max { $0.celsius < $1.celsius }
        let primary = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        let useSensor = hottest.map { $0.celsius >= (primary?.celsius ?? -.infinity) } ?? false
        let celsius = useSensor ? hottest?.celsius : primary?.celsius
        let label = useSensor ? hottest?.name : primary?.label
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "当前最高温度"), symbol: "thermometer.medium")
        } content: {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x6) {
                VStack(spacing: 0) {
                    TemperatureGauge(celsius: celsius, unit: unit)
                        .frame(width: 146, height: 146)
                    Text(label ?? String(localized: "温度读数不可用"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 170)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                        Text("系统热压力")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Spacer(minLength: 0)
                        StatusCapsule(
                            title: snapshot?.pressure.title ?? String(localized: "等待读取"),
                            color: pressureColor)
                    }
                    HairlineDivider()
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                        fanReadings
                            .frame(maxWidth: .infinity, alignment: .leading)
                        dieReadout
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var pressureColor: Color {
        switch snapshot?.pressure {
        case .fair: DesignTokens.Colors.statusAttention
        case .serious: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        default: DesignTokens.Colors.textSecondary
        }
    }

    @ViewBuilder private var fanReadings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("风扇实际转速")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if let snapshot, !snapshot.fanList.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), alignment: .leading)], spacing: 8) {
                    ForEach(snapshot.fanList) { fan in
                        let rpm = fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                        DesignReadout(
                            label: String(localized: "风扇 \(fan.id + 1)"),
                            value: rpm.map { DisplayFormat.rpmValue($0) }, numericValue: rpm,
                            unit: "RPM", size: 24)
                    }
                }
            } else {
                Text(fanAvailability)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("风扇实际转速")
    }

    private var fanAvailability: String {
        switch snapshot?.fans {
        case .fanless: String(localized: "无风扇机型")
        case .notSampled: String(localized: "未采样")
        case .unsupported: String(localized: "不支持读取")
        default: DisplayFormat.unavailable
        }
    }

    private var dieReadout: some View {
        var count = 0
        var sum = 0.0
        var hottest: TemperatureSensor?
        for sensor in snapshot?.sensors ?? [] where sensor.group == .soc && sensor.celsius.isFinite {
            count += 1
            sum += sensor.celsius
            if sensor.celsius > (hottest?.celsius ?? -.infinity) { hottest = sensor }
        }
        let average = count == 0 ? nil : sum / Double(count)
        return SensorTemperatureReadout(
            celsius: average, unit: unit, label: String(localized: "芯片 die 平均"), size: 18,
            color: DesignTokens.Colors.textPrimary)
            .help(String(localized: "最热 \(hottest?.name ?? DisplayFormat.unavailable)"))
    }
}

private struct ThermalHistoryCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    var body: some View {
        let history = model.history
        let primaryLabel = state.snapshot?.temperature?.label ?? DisplayFormat.unavailable
        let statistics = history.temperatureStatistics
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series(
                history.samples(since: start), maximumGap: max(history.intervalSeconds * 2, 1),
                value: { $0.temperature.map(unit.value(fromCelsius:)) }),
            maximumCount: 240)
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "主温度历史"), symbol: "chart.xyaxis.line") {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map { .init($0.title, value: $0) }, selection: $range)
                    .controlSize(.small)
                    .frame(maxWidth: 240)
            }
        } content: {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                alignment: .leading, spacing: 12
            ) {
                SensorTemperatureReadout(
                    celsius: statistics?.minimum, unit: unit,
                    label: String(localized: "会话最低"), size: 18,
                    color: DesignTokens.Colors.textPrimary)
                SensorTemperatureReadout(
                    celsius: statistics?.maximum, unit: unit,
                    label: String(localized: "会话最高"), size: 18,
                    color: DesignTokens.Colors.textPrimary)
                trendReadout
            }
            HairlineDivider()
            LiveChart(
                title: String(localized: "主温度"),
                series: [.init(
                    id: "temperature", name: primaryLabel,
                    color: history.latest?.temperature.flatMap {
                        TemperatureRamp.color(at: $0, scheme: colorScheme)
                    } ?? DesignTokens.Colors.textTertiary, points: points)],
                domain: start...end,
                format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                axisFormat: { DisplayFormat.number($0, fractionDigits: 0) },
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                threshold: unit.value(fromCelsius: 75), height: 120,
                startLabel: String(localized: "−\(min(range.rawValue, historyLength.rawValue)) 分钟"))
            Text("注意阈值 \(DisplayFormat.temperature(75, unit: unit, fractionDigits: 0))")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if range.rawValue > historyLength.rawValue {
                Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
    }

    private var trendReadout: some View {
        let delta = minuteDelta
        let value = delta.map {
            let direction = $0 > 0.05 ? "↑" : $0 < -0.05 ? "↓" : "↔"
            return "\(direction) \(DisplayFormat.number(abs($0), fractionDigits: 1))"
        }
        return DesignReadout(
            label: String(localized: "最近 1 分钟"), value: value, numericValue: delta,
            unit: unit.symbol, size: 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("最近 1 分钟温度变化")
            .accessibilityValue(value.map { "\($0) \(unit.symbol)" } ?? DisplayFormat.unavailable)
    }

    private var minuteDelta: Double? {
        let history = model.history
        guard let latest = history.latest, latest.temperature != nil else { return nil }
        let samples = history.samples(since: latest.date.addingTimeInterval(-60))
        let points = TelemetryHistory.series(
            samples, maximumGap: max(history.intervalSeconds * 2, 1), value: \.temperature)
        guard let first = points.first, let last = points.last, first.segment == last.segment,
            last.date == latest.date,
            last.date.timeIntervalSince(first.date) >= 60 - max(history.intervalSeconds * 2, 5)
        else { return nil }
        return (last.value - first.value) * (unit == .fahrenheit ? 1.8 : 1)
    }
}

// MARK: - Sensor lists

/// What every sensor row needs to draw its sparkline and extremes, and how much room it has.
private struct SensorWindow {
    let history: TelemetryHistory
    let domain: ClosedRange<Date>
    let unit: TemperatureUnit
    /// Narrow rows retain a smaller sparkline and put extremes below the sensor name.
    let compact: Bool

    func points(_ sensor: TemperatureSensor) -> [SeriesPoint] {
        let series = history.sensorSeries(for: sensor.id, minutes: 5)
        return TelemetryHistory.series(
            series, since: domain.lowerBound, maximumGap: max(history.intervalSeconds * 2, 1))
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
        DesignCard(hoverable: false) {
            header
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) { rows }
        }
    }
}

private struct FavoritesCard: View {
    let favorites: [TemperatureSensor]
    let missing: [MissingFavorite]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        SensorCard {
            CardHeaderRow(String(localized: "收藏"), symbol: "star.fill") {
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
            CardHeaderRow(group.title, symbol: group.iconSymbol) {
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
        HairlineDivider()
            .padding(.leading, SensorRow.textInset)
            .accessibilityHidden(true)
    }
}

private struct GroupSummary: View {
    let count: Int
    let hottest: Double?
    let unit: TemperatureUnit

    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 6) {
            Text("\(count) 个")
            if let hottest {
                Circle()
                    .fill(DesignTokens.Colors.textTertiary)
                    .frame(width: 3, height: 3)
                    .accessibilityHidden(true)
                Text("最高 \(DisplayFormat.temperature(hottest, unit: unit))")
                    .fontWeight(.medium)
                    .foregroundStyle(
                        TemperatureRamp.color(at: hottest, scheme: colorScheme)
                            ?? DesignTokens.Colors.textTertiary)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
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

    var body: some View {
        let showsRows = expanded || (isSearching && !sensors.isEmpty)
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: TemperatureSensorGroup.smcRaw.iconSymbol)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TemperatureSensorGroup.smcRaw.title)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                        Text("按原始键名显示，不推断含义；收藏或用于菜单栏、提醒时会持续读取。")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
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
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .rotationEffect(.degrees(showsRows ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel(TemperatureSensorGroup.smcRaw.title)
            .accessibilityValue(showsRows ? String(localized: "已展开") : String(localized: "已收起"))
            .accessibilityHint("展开或收起原始 SMC 温度键")

            if showsRows {
                Group {
                    if !loaded {
                        Text("正在读取 SMC 原始温度键…")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .padding(.vertical, 8)
                    } else if sensors.isEmpty {
                        Text(
                            isSearching
                                ? String(localized: "没有匹配的原始键。")
                                : String(localized: "未读到通过校验的 SMC 原始温度键。")
                        )
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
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
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(DesignTokens.Colors.surface))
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
        ZStack {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.hoverFill)
                .opacity(hovered && !pressed ? 1 : 0)
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.pressFill)
                .opacity(pressed ? 1 : 0)
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .modifier(SymbolSwap())
                .frame(width: SensorRow.starWidth, height: SensorRow.starWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
        }
        .help(isFavorite ? String(localized: "取消收藏") : String(localized: "收藏"))
        .accessibilityLabel(
            isFavorite
                ? String(localized: "取消收藏 \(sensorName)") : String(localized: "收藏 \(sensorName)"))
    }

    private var color: Color {
        if isFavorite || isHovered { return DesignTokens.Colors.accentText }
        return rowHovered ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        let statistics = window.history.sensorStatistics[sensor.id]
        let reading = DisplayFormat.temperature(sensor.celsius, unit: window.unit)
        let unit = window.unit
        let raw = sensor.group == .smcRaw
        let color = TemperatureRamp.color(at: sensor.celsius, scheme: colorScheme)
            ?? DesignTokens.Colors.textTertiary
        let low = DisplayFormat.temperatureValue(statistics?.minimum, unit: unit)
        let high = DisplayFormat.temperatureValue(statistics?.maximum, unit: unit)
        HStack(spacing: Self.spacing) {
            FavoriteButton(
                isFavorite: sensorPreferences.isFavorite(sensor.id), rowHovered: isHovered,
                sensorName: sensor.name
            ) {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    sensorPreferences.toggleFavorite(sensor.id)
                }
            }

            Button(action: open) {
                HStack(spacing: window.compact ? 12 : 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: sensor.name)
                            .font(raw ? DesignTokens.TypeSize.bodyFont.monospaced() : DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !sensor.source.isEmpty, raw || sensor.source != sensor.name {
                            Text(verbatim: raw ? "SMC · \(sensor.source)" : sensor.source)
                                .font(DesignTokens.TypeSize.metadataFont.monospaced())
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 12) {
                            Text("最低 \(low)")
                            Text("最高 \(high)")
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    Sparkline(
                        points: window.points(sensor), domain: window.domain, tint: color,
                        minimumSpan: 3, lineWidth: 1.75)
                        .frame(width: window.compact ? 56 : 100, height: 32)
                        .accessibilityHidden(true)
                    SensorTemperatureReadout(celsius: sensor.celsius, unit: unit, size: 24)
                        .fixedSize()
                        .frame(width: unit == .fahrenheit ? 112 : 96, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            isHovered ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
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
        .padding(.vertical, 12)
        .background(RowHighlight(hovered: isHovered, pressed: isPressed))
        .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
        .animation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion), value: isPressed)
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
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
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    sensorPreferences.toggleFavorite(item.id)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Group {
                    if item.name == item.id {
                        Text("不可用")
                    } else {
                        Text(verbatim: "\(item.id) · ") + Text("不可用")
                    }
                }
                .font(DesignTokens.TypeSize.metadataFont.monospaced())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(verbatim: DisplayFormat.unavailable)
                .font(DesignTokens.TypeSize.cardReadoutFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 84, alignment: .trailing)
            // Keeps the value column aligned with rows that open a detail.
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .hidden()
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .background(RowHighlight(hovered: isHovered, pressed: false))
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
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
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text("没有名称或原始键包含「\(query)」的传感器。")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}
