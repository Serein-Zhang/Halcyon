import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SensorDetailView: View {
    let sensor: TemperatureSensor
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var alerts: TemperatureAlertController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @AppStorage(SettingsKey.chartRange) private var legacyChartRange = ChartRange.fifteenMinutes
    @AppStorage(TelemetryRangeControl.storageKey) private var storedRangeSeconds = 0
    /// Set once the sensor has been added to (or found in) the menu bar from this sheet.
    @State private var shownInMenuBar = false
    private var historyRange: TelemetryRange {
        TelemetryRange(
            seconds: storedRangeSeconds > 0 ? storedRangeSeconds : legacyChartRange.rawValue * 60)
    }

    private var historyRangeBinding: Binding<TelemetryRange> {
        Binding(
            get: { historyRange },
            set: { storedRangeSeconds = $0.seconds })
    }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: sensor.name,
                subtitle: sensor.source.isEmpty || sensor.source == sensor.name
                    ? sensor.group.title : "\(sensor.group.title) · \(sensor.source)"
            ) {
                Button("完成") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } content: {
                SensorDetailHistoryCard(
                    sensor: sensor,
                    snapshotUpdates: state.snapshotUpdates,
                    historyUpdates: model.historyUpdates,
                    unit: unit,
                    historyLength: historyLength,
                    range: historyRangeBinding,
                    thresholdCelsius: preferences.sensorThresholds[sensor.id])
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "传感器设置"), symbol: "slider.horizontal.3")
                } content: {
                    options
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("统计为本次启动以来的值；历史仅保留设置中指定的时长。提醒阈值按摄氏度保存，不改变风扇行为。")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .frame(minWidth: 650, minHeight: 500)
        .background(DesignTokens.Colors.canvas)
        .onExitCommand { dismiss() }
    }

    /// Where the reading comes from, then what 清晏 does with it: favorite, menu bar, alert.
    private var options: some View {
        let threshold = preferences.sensorThresholds[sensor.id]
        return VStack(alignment: .leading, spacing: 0) {
            OptionRow {
                Text("来源").foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer(minLength: 16)
                Text(verbatim: sensor.source.isEmpty ? DisplayFormat.unavailable : sensor.source)
                    .foregroundStyle(
                        sensor.source.isEmpty ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                    .accessibilityLabel(
                        sensor.source.isEmpty ? String(localized: "不可用") : sensor.source)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OptionDivider()
            OptionRow {
                Text("原始键").foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer(minLength: 16)
                Text(verbatim: sensor.id)
                    .font(DesignTokens.TypeSize.bodyFont.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            OptionDivider(section: true)
            OptionRow {
                Toggle(
                    isOn: Binding(
                        get: { preferences.isFavorite(sensor.id) },
                        set: { enabled in
                            if enabled != preferences.isFavorite(sensor.id) {
                                preferences.toggleFavorite(sensor.id)
                            }
                        }
                    )
                ) {
                    Text("收藏").frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(DesignTokens.Colors.accentFill)
            }
            OptionDivider()
            OptionRow {
                Text("菜单栏")
                Spacer(minLength: 16)
                Button {
                    var configuration = StatusItemsConfiguration.load()
                    if !configuration.items.contains(where: {
                        $0.kind == .sensor && $0.sensorID == sensor.id
                    }) {
                        configuration.items.append(.init(kind: .sensor, sensorID: sensor.id))
                        configuration.save()
                    }
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        shownInMenuBar = true
                    }
                } label: {
                    if shownInMenuBar {
                        Label("已显示", systemImage: "checkmark")
                    } else {
                        Label(
                            String(localized: "显示（菜单栏操作）", defaultValue: "显示"), // localization-ignore: 中文回退值
                            systemImage: "menubar.rectangle")
                    }
                }
                .buttonStyle(PressScaleButtonStyle())
                .controlSize(.small)
                .accessibilityLabel("显示在菜单栏")
                .accessibilityValue(shownInMenuBar ? String(localized: "已在菜单栏显示") : "")
            }
            OptionDivider(section: true)
            OptionRow {
                Toggle(
                    isOn: Binding(
                        get: { preferences.sensorThresholds[sensor.id] != nil },
                        set: { enabled in
                            if enabled {
                                Task {
                                    if await alerts.requestPermission() {
                                        preferences.setThreshold(80, for: sensor.id)
                                    }
                                }
                            } else {
                                preferences.setThreshold(nil, for: sensor.id)
                            }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("该传感器的温度提醒")
                        if alerts.isRequestingAuthorization {
                            Text("正在请求通知权限…")
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(DesignTokens.Colors.accentFill)
                .disabled(alerts.isRequestingAuthorization)
            }
            OptionDivider()
            OptionRow {
                Text("提醒阈值")
                    .accessibilityHidden(true)
                Spacer(minLength: 16)
                Text(DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                    .monospacedDigit()
                    .foregroundStyle(
                        threshold == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                    .accessibilityHidden(true)
                Stepper(
                    "提醒阈值",
                    value: Binding(
                        get: { preferences.sensorThresholds[sensor.id] ?? 80 },
                        set: { preferences.setThreshold($0, for: sensor.id) }
                    ), in: -20...125, step: sensorAlertThresholdStepCelsius(for: unit)
                )
                .labelsHidden()
                .accessibilityValue(
                    threshold.map { DisplayFormat.temperature($0, unit: unit, fractionDigits: 0) }
                        ?? String(localized: "不可用"))
            }
            .disabled(threshold == nil)
            if let message = alerts.message {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text(message)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.bottom, 10)
            }
        }
    }
}

func sensorAlertThresholdStepCelsius(for unit: TemperatureUnit) -> Double {
    switch unit {
    case .celsius: 1
    case .fahrenheit: 5.0 / 9.0
    }
}


private struct SensorDetailHistoryCard: View {
    let sensor: TemperatureSensor
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let historyLength: HistoryLength
    @Binding var range: TelemetryRange
    let thresholdCelsius: Double?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let history = historyUpdates.value
        let window = history.chartWindow(
            range: range, includesArchive: false, now: history.latest?.date ?? Date())
        let requestedMinutes = (range.seconds + 59) / 60
        let values = history.sensorSeries(for: sensor.id, minutes: requestedMinutes)
        let celsiusPoints = TelemetryHistory.downsample(
            TelemetryHistory.series(
                values, since: window.start, maximumGap: max(history.intervalSeconds * 2, 1)),
            maximumCount: 240)
        let points = unit == .celsius
            ? celsiusPoints
            : celsiusPoints.map { point in
                point.mapValue { unit.value(fromCelsius: $0) }
            }
        let statistics = history.sensorStatistics[sensor.id]
        let effectiveThreshold = thresholdCelsius ?? TemperatureChartThreshold.celsius
        let displayThreshold = unit.value(fromCelsius: effectiveThreshold)
        let current = values.last.flatMap {
            $0.date == history.latest?.date ? $0.celsius : nil
        }
        let latestSample = SeriesLatestSample(
            date: history.latest?.date ?? window.end,
            value: current.map(unit.value(fromCelsius:)))
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "温度"), symbol: "chart.xyaxis.line") {
                TelemetryRangeControl(selection: $range, title: String(localized: "时间范围"))
            }
        } content: {
            if window.limitedByHistory {
                HistoryLimitNote(historyLength: historyLength)
                Text(String(localized: "所选范围超出内存保留期；更早的单传感器原始明细没有归档。", defaultValue: "The selected range exceeds in-memory retention; earlier per-sensor raw details are not archived."))
                    .monitoringFootnote()
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    SensorDetailCurrentStatistic(
                        sensorID: sensor.id, snapshotUpdates: snapshotUpdates, unit: unit)
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        statistic(String(localized: "最低"), statistics?.minimum)
                        statistic(String(localized: "平均"), statistics?.average)
                        statistic(String(localized: "最高"), statistics?.maximum)
                    }
                }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
                    alignment: .leading, spacing: 12
                ) {
                    SensorDetailCurrentStatistic(
                        sensorID: sensor.id, snapshotUpdates: snapshotUpdates, unit: unit)
                    statistic(String(localized: "最低"), statistics?.minimum)
                    statistic(String(localized: "平均"), statistics?.average)
                    statistic(String(localized: "最高"), statistics?.maximum)
                }
            }
            .padding(.vertical, 8)
            HairlineDivider()
            LiveChart(
                title: String(localized: "温度历史"),
                series: [.init(
                    id: sensor.id, name: String(localized: "当前"),
                    color: SensorsPalette.color(at: current, scheme: colorScheme)
                        ?? DesignTokens.Colors.textTertiary,
                    points: points,
                    coloring: SensorsPalette.chartColoring(threshold: displayThreshold, unit: unit),
                    latestSample: latestSample)],
                domain: window.domain,
                format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                axisFormat: { "\(MonitoringFormat.axis($0)) \(unit.symbol)" },
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                threshold: displayThreshold,
                height: 200, startLabel: window.startLabel,
                thresholdColor: SensorsPalette.alert)
        } footer: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                if thresholdCelsius != nil {
                    Text("虚线为该传感器的提醒阈值 \(DisplayFormat.temperature(effectiveThreshold, unit: unit, fractionDigits: 0))，曲线接近时显示。")
                        .monitoringFootnote()
                } else {
                    Text(String(localized: "虚线为统一注意阈值 \(DisplayFormat.temperature(effectiveThreshold, unit: unit, fractionDigits: 0))，与提醒无关，曲线接近时显示。"))
                        .monitoringFootnote()
                }
                Text(String(localized: "单传感器原始读数只保存在内存中；长历史归档不保存这些明细。"))
                    .monitoringFootnote()
            }
        }
    }

    private func statistic(_ title: String, _ value: Double?) -> some View {
        SensorTemperatureReadout(
            celsius: value, unit: unit, label: title, size: 24)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SensorDetailCurrentStatistic: View {
    let sensorID: String
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit

    var body: some View {
        let current = snapshotUpdates.value?.sensors.first { $0.id == sensorID }?.celsius
        SensorTemperatureReadout(
            celsius: current, unit: unit, label: String(localized: "当前"), size: 44)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line of the options card: a label leading, its value or control trailing.
private struct OptionRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 10) { content }
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .tint(DesignTokens.Colors.accentFill)
            .frame(minHeight: 30)
            .padding(.vertical, 6)
    }
}

/// Parts the rows of the options card; `section` marks a change of subject with more room.
/// `Divider` keeps the line on whole pixels.
private struct OptionDivider: View {
    var section = false

    var body: some View {
        HairlineDivider()
            .padding(.vertical, section ? 6 : 0)
            .accessibilityHidden(true)
    }
}

