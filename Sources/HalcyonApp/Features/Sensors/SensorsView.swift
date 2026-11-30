import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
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
                model.history.samples, fanIDs: state.snapshot?.fanList.map(\.id) ?? [])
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



