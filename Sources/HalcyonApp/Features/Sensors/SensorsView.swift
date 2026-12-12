import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

struct SensorsView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var query = ""
    @State private var presentedSheet: PresentedSheet?
    @State private var exportError: String?

    private enum PresentedSheet: Identifiable {
        case sensor(TemperatureSensor)
        case historyExport

        var id: String {
            switch self {
            case .sensor(let sensor): "sensor-\(sensor.id)"
            case .historyExport: "history-export"
            }
        }
    }

    private var selectedSensor: Binding<TemperatureSensor?> {
        Binding(
            get: {
                guard case let .sensor(sensor) = presentedSheet else { return nil }
                return sensor
            },
            set: { sensor in
                if let sensor {
                    presentedSheet = .sensor(sensor)
                } else if case .some(.sensor(_)) = presentedSheet {
                    presentedSheet = nil
                }
            }
        )
    }

    var body: some View {
        SensorsContent(
            snapshotUpdates: state.snapshotUpdates,
            historyUpdates: model.historyUpdates,
            rawSMCReadUpdates: model.rawSMCReadUpdates,
            unit: unit,
            query: $query,
            selectedSensor: selectedSensor,
            onExportSensors: exportSensors,
            onExportHistory: presentHistoryExport
        )
        .background(DesignTokens.Colors.canvas)
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .sensor(let sensor):
                SensorDetailView(sensor: sensor)
            case .historyExport:
                HistoryExportSheet()
            }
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

    private func presentHistoryExport() {
        presentedSheet = .historyExport
    }

    @MainActor
    private func exportSensors() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = String(localized: "清晏-传感器.csv")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = TelemetryCSV.sensors(
            state.snapshot?.sensors ?? [], statistics: model.history.sensorStatistics)
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

/// Snapshot-backed inventory and navigation. History is passed only to its chart and row consumers.
private struct SensorsContent: View {
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let rawSMCReadUpdates: SampledValue<RawSMCReadState>
    let unit: TemperatureUnit
    @Binding var query: String
    @Binding var selectedSensor: TemperatureSensor?
    let onExportSensors: () -> Void
    let onExportHistory: () -> Void
    @AppStorage(SensorGroupDisclosure.storageKey) private var disclosure = SensorGroupDisclosure()

    private static let labeledGroups = TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }
    private static let compactWidth: CGFloat = 700

    var body: some View {
        let snapshot = snapshotUpdates.value
        let sensors = snapshot?.sensors ?? []
        let matches = filter(sensors)
        let favorites = sensorPreferences.favoriteSensorIDs.compactMap { id in
            matches.first { $0.id == id }
        }
        let missingFavorites = sensorPreferences.favoriteSensorIDs.filter { id in
            snapshot != nil && !sensors.contains { $0.id == id } && !isSearching
        }
        let rawSensors = matches.filter { $0.group == .smcRaw }
        let hasKnownRawSensors = sensors.contains { $0.group == .smcRaw }
        let showsSensorCards =
            snapshot != nil || !favorites.isEmpty || !missingFavorites.isEmpty
        GeometryReader { proxy in
            let window = SensorWindow(
                unit: unit, compact: proxy.size.width < Self.compactWidth)
            ScrollView {
                PageScaffold(
                    title: String(localized: "散热"),
                    subtitle: snapshot == nil ? String(localized: "正在读取传感器…") : subtitle(sensors),
                    actions: {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            SensorSearchField(query: $query)
                            ExportMenuButton(
                                onExportHistory: onExportHistory,
                                onExportSensors: onExportSensors)
                        }
                        .fixedSize()
                    }
                ) {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                        TemperatureOverview(snapshotUpdates: snapshotUpdates, unit: unit)
                        ThermalHistoryCard(
                            historyUpdates: historyUpdates,
                            snapshotUpdates: snapshotUpdates)
                        if snapshot == nil {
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
                                        missingIDs: missingFavorites,
                                        historyUpdates: historyUpdates,
                                        window: window
                                    ) { selectedSensor = $0 }
                                }
                                ForEach(Self.labeledGroups, id: \.self) { group in
                                    let rows = matches.filter { $0.group == group }
                                    if !rows.isEmpty {
                                        SensorGroup(
                                            group: group, sensors: rows, window: window,
                                            historyUpdates: historyUpdates,
                                            expanded: isSearching
                                                || disclosure.isExpanded(group, count: rows.count),
                                            toggle: isSearching
                                                ? nil
                                                : {
                                                    disclosure.setExpanded(
                                                        !disclosure.isExpanded(group, count: rows.count),
                                                        for: group)
                                                }
                                        ) { selectedSensor = $0 }
                                    }
                                }
                            }
                        }
                        RawSensorsGroup(
                            sensors: rawSensors,
                            hasKnownRawSensors: hasKnownRawSensors,
                            rawSMCReadUpdates: rawSMCReadUpdates,
                            isSearching: isSearching,
                            expanded: Binding(
                                get: { disclosure.isExpanded(.smcRaw, count: rawSensors.count) },
                                set: { disclosure.setExpanded($0, for: .smcRaw) }),
                            window: window,
                            historyUpdates: historyUpdates,
                            open: { selectedSensor = $0 }
                        )
                        if isSearching, matches.isEmpty, !sensors.isEmpty {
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
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
            }
        }
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func subtitle(_ sensors: [TemperatureSensor]) -> String {
        let labeled = sensors.filter { $0.group != .smcRaw }.count
        let raw = sensors.count - labeled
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
                || $0.id.localizedCaseInsensitiveContains(needle)
        }
    }
}

/// The page's search field, as tall as the export button beside it.
private struct SensorSearchField: View {
    @Binding var query: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField("", text: $query, prompt: Text("搜索名称或原始键"))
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
        .frame(width: 220, height: ExportMenuButton.height)
        .background(shape.fill(DesignTokens.Colors.hoverFill))
        .overlay(shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}

/// A compact lozenge that lists what can be exported, in place of a full-width pop-up.
private struct ExportMenuButton: View {
    static let height: CGFloat = 30
    let onExportHistory: () -> Void
    let onExportSensors: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        Menu {
            Button("历史样本…", action: onExportHistory)
            Button("当前传感器表…", action: onExportSensors)
        } label: {
            Label("导出 CSV", systemImage: "square.and.arrow.up")
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(isHovered ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background {
            ZStack {
                shape.fill(DesignTokens.Colors.hoverFill)
                shape.fill(DesignTokens.Colors.hoverFill).opacity(isHovered ? 1 : 0)
            }
        }
        .overlay(shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
        }
        .help("导出历史样本或当前传感器表")
        .accessibilityLabel("导出 CSV")
    }
}

extension TemperatureSensorGroup {
    /// The group's mark on its card and in the sensor detail.
    var iconSymbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "gpu"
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
        .accessibilityValue(
            value.map { DisplayFormat.temperature($0, unit: unit) }
                ?? DesignReadout.unknownSpokenValue)
    }
}



