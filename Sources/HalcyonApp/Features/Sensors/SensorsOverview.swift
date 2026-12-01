import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Thermal summary

struct TemperatureOverview: View {
    let snapshot: HardwareSnapshot?
    let unit: TemperatureUnit

    var body: some View {
        let hottest = snapshot?.sensors.lazy.filter { $0.celsius.isFinite }
            .max { $0.celsius < $1.celsius }
        let primary = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        let useSensor = hottest.map { $0.celsius >= (primary?.celsius ?? -.infinity) } ?? false
        let celsius = useSensor ? hottest?.celsius : primary?.celsius
        let label = useSensor ? hottest?.name : primary?.label
        let pressureTitle = snapshot.flatMap {
            $0.pressure == .unknown ? nil : $0.pressure.title
        }
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "散热概况"), symbol: "thermometer.medium")
        } content: {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x6) {
                VStack(spacing: 4) {
                    TemperatureGauge(celsius: celsius, unit: unit)
                        .frame(width: 146, height: 146)
                        .accessibilityLabel("当前最高温度")
                        .accessibilityValue(
                            celsius.map { DisplayFormat.temperature($0, unit: unit, fractionDigits: 0) }
                                ?? String(localized: "不可用"))
                    Text("当前最高温度")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    // Before the first sample nothing has failed yet: a dash, not “unavailable”.
                    Text(label ?? (snapshot == nil
                        ? DisplayFormat.unavailable : String(localized: "温度读数不可用")))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                }
                .frame(width: 170)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                        Text("系统热压力")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Spacer(minLength: 0)
                        if let pressureTitle {
                            StatusCapsule(title: pressureTitle, color: pressureColor)
                        } else {
                            Text(verbatim: DisplayFormat.unavailable)
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("系统热压力")
                    .accessibilityValue(pressureTitle ?? String(localized: "不可用"))
                    HairlineDivider()
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                            fanReadings
                                .frame(minWidth: 138, maxWidth: .infinity, alignment: .leading)
                            dieReadout.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                            fanReadings
                            dieReadout
                        }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), alignment: .leading)], spacing: 8) {
                    ForEach(snapshot.fanList) { fan in
                        let rpm = fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                        DesignReadout(
                            label: String(localized: "风扇 \(fan.id + 1)"),
                            value: rpm.map { DisplayFormat.rpmValue($0) }, numericValue: rpm,
                            unit: "RPM", size: 24)
                            .accessibilityLabel(String(localized: "风扇 \(fan.id + 1)"))
                            .accessibilityValue(
                                rpm.map { DisplayFormat.rpm($0) } ?? String(localized: "不可用"))
                    }
                }
            } else {
                Text(fanAvailability)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .contain)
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
            celsius: average, unit: unit, label: String(localized: "芯片平均"), size: 24,
            color: DesignTokens.Colors.textPrimary)
            .help(String(localized: "最热 \(hottest?.name ?? DisplayFormat.unavailable)"))
    }
}

struct ThermalHistoryCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    var body: some View {
        let history = model.history
        let primaryLabel = state.snapshot?.temperature?.label ?? String(localized: "主温度")
        let statistics = history.temperatureStatistics
        let window = MonitoringChartWindow(history: history, range: range, historyLength: historyLength)
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series(
                history.samples(since: window.start), maximumGap: max(history.intervalSeconds * 2, 1),
                value: { $0.temperature.map(unit.value(fromCelsius:)) }),
            maximumCount: 240)
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "主温度"), symbol: "chart.xyaxis.line") {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map { .init($0.title, value: $0) }, selection: $range)
                    .controlSize(.small)
                    .fixedSize()
            }
        } content: {
            if window.limitedByHistory {
                HistoryLimitNote(historyLength: historyLength)
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                alignment: .leading, spacing: 12
            ) {
                SensorTemperatureReadout(
                    celsius: statistics?.minimum, unit: unit,
                    label: String(localized: "启动以来最低"), size: 18,
                    color: DesignTokens.Colors.textPrimary)
                SensorTemperatureReadout(
                    celsius: statistics?.maximum, unit: unit,
                    label: String(localized: "启动以来最高"), size: 18,
                    color: DesignTokens.Colors.textPrimary)
                trendReadout
            }
            HairlineDivider()
            LiveChart(
                title: String(localized: "主温度历史"),
                series: [.init(
                    id: "temperature", name: primaryLabel,
                    color: history.latest?.temperature.flatMap {
                        TemperatureRamp.color(at: $0, scheme: colorScheme)
                    } ?? DesignTokens.Colors.textTertiary, points: points)],
                domain: window.domain,
                format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                axisFormat: { MonitoringFormat.axis($0) },
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                threshold: unit.value(fromCelsius: 75), height: 120,
                startLabel: window.startLabel)
        } footer: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                if let label = state.snapshot?.temperature?.label {
                    Text("主温度即「\(label)」；上方「当前最高温度」取全部传感器中的最高值，两者可能不同。")
                        .monitoringFootnote()
                }
                Text("注意阈值 \(DisplayFormat.temperature(75, unit: unit, fractionDigits: 0))，曲线接近时以虚线标出。")
                    .monitoringFootnote()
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
            .accessibilityValue(value.map { "\($0) \(unit.symbol)" } ?? String(localized: "不可用"))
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
