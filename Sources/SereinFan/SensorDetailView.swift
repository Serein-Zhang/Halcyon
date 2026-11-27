import Charts
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct SensorDetailView: View {
    let sensor: TemperatureSensor
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var alerts: TemperatureAlertController
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @State private var rangeMinutes = 15

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let minutes = min(rangeMinutes, historyLength.rawValue)
        let start = end.addingTimeInterval(-Double(minutes) * 60)
        let values = history.sensorSeries(for: sensor.id, minutes: minutes)
        let points = TelemetryHistory.series(
            values, since: start, maximumGap: max(history.intervalSeconds * 3, 6))
        let current = state.snapshot?.sensors.first { $0.id == sensor.id }?.celsius
        let statistics = history.sensorStatistics[sensor.id]
        let content = VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sensor.name).font(.app(.title2).weight(.semibold))
                    Text("\(sensor.group.title) · \(sensor.source)").font(.app(.caption)).foregroundStyle(
                        .secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            VStack(alignment: .leading, spacing: 16) {
                CardHeader(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                    Picker(
                        "历史范围",
                        selection: Binding(
                            get: { min(rangeMinutes, historyLength.rawValue) },
                            set: { rangeMinutes = $0 }
                        )
                    ) {
                        ForEach([5, 15, 30, 60], id: \.self) { minutes in
                            Text("\(minutes) 分钟").tag(minutes).disabled(
                                minutes > historyLength.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 300)
                }
                let plotted = points.map { unit.value(fromCelsius: $0.value) }
                let low = plotted.min() ?? 0
                let high = plotted.max() ?? 1
                // Frame the data instead of starting at zero; keep at least a 6° window.
                let padding = max((6 - (high - low)) / 2, 0) + 1
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("时间", point.date),
                            y: .value("温度", unit.value(fromCelsius: point.value)),
                            series: .value("区间", point.segment)
                        )
                        .foregroundStyle(TemperatureScale.valueColor(current))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: (low - padding)...(high + padding))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                        AxisValueLabel(format: .dateTime.hour().minute(), anchor: .top)
                            .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                            .foregroundStyle(Theme.faint)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                        AxisValueLabel()
                            .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                            .foregroundStyle(Theme.faint)
                    }
                }
                .frame(height: 220)
                .overlay {
                    if points.isEmpty { Text("暂无历史数据").foregroundStyle(.secondary) }
                }
                HStack(spacing: 24) {
                    statistic(String(localized: "当前"), current)
                    statistic(String(localized: "最低"), statistics?.minimum)
                    statistic(String(localized: "平均"), statistics?.average)
                    statistic(String(localized: "最高"), statistics?.maximum)
                }
            }
            .padding(16)
            .instrumentCard()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("来源").foregroundStyle(.secondary)
                    Text(sensor.source)
                    Spacer()
                    Text("原始键").foregroundStyle(.secondary)
                    Text(sensor.id).font(.app(.body).monospaced()).textSelection(.enabled)
                }
                HStack(spacing: 20) {
                    Toggle(
                        "收藏",
                        isOn: Binding(
                            get: { preferences.isFavorite(sensor.id) },
                            set: { enabled in
                                if enabled != preferences.isFavorite(sensor.id) {
                                    preferences.toggleFavorite(sensor.id)
                                }
                            }
                        ))
                    Button("显示在菜单栏") {
                        var configuration = StatusItemsConfiguration.load()
                        if !configuration.items.contains(where: { $0.kind == .sensor && $0.sensorID == sensor.id }) {
                            configuration.items.append(.init(kind: .sensor, sensorID: sensor.id))
                            configuration.save()
                        }
                    }
                }
                HStack {
                    Toggle(
                        "该传感器的温度提醒",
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
                    )
                    .disabled(alerts.isRequestingAuthorization)
                    Spacer()
                    Text(
                        DisplayFormat.temperature(
                            preferences.sensorThresholds[sensor.id], unit: unit, fractionDigits: 0)
                    )
                    .monospacedDigit()
                    Stepper(
                        "提醒阈值",
                        value: Binding(
                            get: { preferences.sensorThresholds[sensor.id] ?? 80 },
                            set: { preferences.setThreshold($0, for: sensor.id) }
                        ), in: -20...125, step: 1
                    )
                    .labelsHidden()
                    .disabled(preferences.sensorThresholds[sensor.id] == nil)
                }
                if let message = alerts.message {
                    Text(message).font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .instrumentCard()
            Text("统计为本次启动以来的值；历史仅保留设置中指定的时长。提醒阈值按摄氏度保存，不改变风扇行为。")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .padding(24)
        ScrollView { content }
        .frame(minWidth: 650, minHeight: 500)
    }

    private func statistic(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.app(.caption)).foregroundStyle(.secondary)
            Text(DisplayFormat.temperature(value, unit: unit)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
