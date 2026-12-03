import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Thermal summary

struct TemperatureOverview: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit

    var body: some View {
        let snapshot = snapshotUpdates.value
        let primary = snapshot?.primaryTemperature
        let celsius = primary.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let sourceTitle = snapshot?.primaryTemperatureSource.title ?? DisplayFormat.unavailable
        let sourceKey = primary?.sensorSource
        let pressureTitle = snapshot.flatMap {
            $0.pressure == .unknown ? nil : $0.pressure.title
        }
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "散热概况"), symbol: "thermometer.medium")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x6) {
                    VStack(spacing: 4) {
                        TemperatureGauge(celsius: celsius, unit: unit)
                            .frame(width: 146, height: 146)
                            .accessibilityLabel("主温度")
                            .accessibilityValue(
                                celsius.map { DisplayFormat.temperature($0, unit: unit, fractionDigits: 0) }
                                    ?? String(localized: "不可用"))
                        Text("主温度")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                        Text(String(localized: "选源：\(sourceTitle)"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(String(localized: "用户选择的温度来源"))
                        Text(String(localized: "实际传感器：\(primary?.label ?? DisplayFormat.unavailable)"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(
                                primary == nil ? DesignTokens.Colors.textTertiary
                                    : DesignTokens.Colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(String(localized: "实际温度来源"))
                        Text(String(localized: "键：\(sourceKey ?? DisplayFormat.unavailable)"))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityLabel(String(localized: "实际传感器键"))
                    }
                    .frame(width: 170)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                            Text("系统热压力")
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            Spacer(minLength: 0)
                            if let pressureTitle {
                                StatusCapsule(title: pressureTitle, color: pressureColor(for: snapshot))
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
                                fanReadings(for: snapshot)
                                    .frame(minWidth: 138, maxWidth: .infinity, alignment: .leading)
                                dieReadout(for: snapshot).fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                                fanReadings(for: snapshot)
                                dieReadout(for: snapshot)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(String(localized: "主温度按用户选择的来源显示，仅用于监测，不是 macOS 风扇控制依据；未知读数显示「—」。"))
                    .monitoringFootnote()
                if snapshot?.primaryTemperatureSource == .allMaximum {
                    Text(String(localized: "「所有部位最高温度」排除未明确分类的 HID 和未标注的原始 SMC 键。"))
                        .monitoringFootnote()
                }
            }
        }
    }

    private func pressureColor(for snapshot: HardwareSnapshot?) -> Color {
        switch snapshot?.pressure {
        case .fair: DesignTokens.Colors.statusAttention
        case .serious: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        default: DesignTokens.Colors.textSecondary
        }
    }

    @ViewBuilder private func fanReadings(for snapshot: HardwareSnapshot?) -> some View {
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
                Text(fanAvailability(for: snapshot))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("风扇实际转速")
    }

    private func fanAvailability(for snapshot: HardwareSnapshot?) -> String {
        switch snapshot?.fans {
        case .fanless: String(localized: "无风扇机型")
        case .notSampled: String(localized: "未采样")
        case .unsupported: String(localized: "不支持读取")
        default: DisplayFormat.unavailable
        }
    }

    private func dieReadout(for snapshot: HardwareSnapshot?) -> some View {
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
    private struct ArchiveDataKey: Equatable {
        let rangeSeconds: Int
        let requested: Bool
        let revision: UInt64
    }

    private struct ArchiveTaskKey: Equatable {
        let data: ArchiveDataKey
        let isActive: Bool

        var fetchesArchive: Bool { data.requested }
    }

    @EnvironmentObject private var model: AppModel
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var legacyRange = ChartRange.fifteenMinutes
    @AppStorage(TelemetryRangeControl.storageKey) private var storedRangeSeconds = 0
    @State private var archivedPoints: [TelemetryArchivePoint] = []
    @State private var archiveError: String?
    @State private var archiveLoadingKey: ArchiveTaskKey?
    @State private var archivedDataKey: ArchiveDataKey?

    private var range: TelemetryRange {
        TelemetryRange(
            seconds: storedRangeSeconds > 0 ? storedRangeSeconds : legacyRange.rawValue * 60)
    }

    private var rangeSelection: Binding<TelemetryRange> {
        Binding(
            get: { range },
            set: { storedRangeSeconds = $0.seconds })
    }

    private var archiveTaskKey: ArchiveTaskKey {
        ArchiveTaskKey(
            data: ArchiveDataKey(
                rangeSeconds: range.seconds,
                requested: shouldReadArchive,
                revision: model.historyArchiveRevision),
            isActive: surfaceIsActive)
    }

    private var shouldReadArchive: Bool {
        range.seconds > historyUpdates.value.historyMinutes * 60
    }

    var body: some View {
        let history = historyUpdates.value
        let snapshot = snapshotUpdates.value
        let source = snapshot?.primaryTemperatureSource ?? history.latest?.temperatureSource ?? .chipMaximum
        let statistics = history.temperatureStatistics
        let request = archiveTaskKey
        let window = history.chartWindow(
            range: range, includesArchive: request.fetchesArchive, now: Date())
        let availableArchive = archivedDataKey == request.data ? archivedPoints : []
        let celsiusPoints = history.primaryTemperatureSeries(
            in: window, archived: availableArchive, source: source, maximumCount: 240)
        let points = unit == .celsius
            ? celsiusPoints
            : celsiusPoints.map {
                SeriesPoint(
                    date: $0.date, value: unit.value(fromCelsius: $0.value), segment: $0.segment)
            }
        let current = snapshot.map { $0.primaryTemperature?.celsius } ?? history.latest?.temperature
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "主温度"), symbol: "chart.xyaxis.line") {
                TelemetryRangeControl(
                    selection: rangeSelection, title: String(localized: "时间范围"))
            }
        } content: {
            if window.limitedByHistory {
                HistoryLimitNote(historyLength: historyLength)
                Text(String(localized: "超出内存保留范围的时段不在图表中显示。"))
                    .monitoringFootnote()
            }
            if request.fetchesArchive, window.archiveEnd.map({ $0 > window.start }) == true {
                if let archiveError {
                    Text(String(localized: "无法读取长历史归档：\(archiveError)。当前仍显示内存样本。"))
                        .monitoringFootnote()
                } else if archiveLoadingKey == request {
                    Text(String(localized: "正在读取长历史归档；归档以分钟或小时聚合，空档保持断线。"))
                        .monitoringFootnote()
                } else if availableArchive.isEmpty {
                    Text(String(localized: "所选范围内没有可用归档样本；图线只显示内存样本。"))
                        .monitoringFootnote()
                } else {
                    Text(String(localized: "长历史归档可用，按分钟或小时聚合；采样空档保持断线，不跨空档连线。"))
                        .monitoringFootnote()
                    if let archiveEnd = window.archiveEnd {
                        Text(String(localized: "归档与内存交界（内存样本从此处开始）：\(archiveEnd.formatted(date: .abbreviated, time: .shortened))。"))
                            .monitoringFootnote()
                    }
                }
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
                trendReadout(in: history)
            }
            HairlineDivider()
            LiveChart(
                title: String(localized: "主温度历史"),
                series: [.init(
                    id: "temperature", name: source.title,
                    color: current.flatMap {
                        TemperatureRamp.color(at: $0, scheme: colorScheme)
                    } ?? DesignTokens.Colors.textTertiary, points: points)],
                domain: window.domain,
                format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                axisFormat: { "\(MonitoringFormat.axis($0)) \(unit.symbol)" },
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                threshold: unit.value(fromCelsius: 75), height: 120,
                startLabel: window.startLabel)
        } footer: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "曲线对应当前选择的温度来源；实时读数来自所选来源，未知读数显示「—」。"))
                    .monitoringFootnote()
                Text("注意阈值 \(DisplayFormat.temperature(75, unit: unit, fractionDigits: 0))，曲线接近时以虚线标出。")
                    .monitoringFootnote()
            }
        }
        .task(id: request) {
            await refreshArchive(for: request)
        }
    }

    private func refreshArchive(for key: ArchiveTaskKey) async {
        guard key.fetchesArchive else {
            guard !Task.isCancelled else { return }
            archivedPoints = []
            archiveError = nil
            archiveLoadingKey = nil
            archivedDataKey = key.data
            return
        }
        guard key.isActive else {
            archiveLoadingKey = nil
            return
        }
        if archivedDataKey != key.data {
            archivedPoints = []
            archiveError = nil
            archivedDataKey = key.data
        }

        while !Task.isCancelled {
            let history = historyUpdates.value
            let window = history.chartWindow(
                range: range, includesArchive: true, now: Date())
            if let archiveEnd = window.archiveEnd, archiveEnd > window.start {
                archiveLoadingKey = key
                do {
                    let points = try await model.archivedTelemetry(
                        since: window.start, before: archiveEnd)
                    guard !Task.isCancelled else { return }
                    archivedPoints = points
                    archiveError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    archivedPoints = []
                    archiveError = error.localizedDescription
                }
                if archiveLoadingKey == key { archiveLoadingKey = nil }
            } else {
                archivedPoints = []
                archiveError = nil
                archiveLoadingKey = nil
            }
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                return
            }
        }
    }

    private func trendReadout(in history: TelemetryHistory) -> some View {
        let delta = minuteDelta(in: history)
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

    private func minuteDelta(in history: TelemetryHistory) -> Double? {
        guard let latest = history.latest, latest.temperature != nil else { return nil }
        let samples = history.samples(since: latest.date.addingTimeInterval(-60))
        let points = TelemetryHistory.series(
            samples, maximumGap: max(history.intervalSeconds * 2, 1),
            value: { $0.temperatureSource == latest.temperatureSource ? $0.temperature : nil })
        guard let first = points.first, let last = points.last, first.segment == last.segment,
            last.date == latest.date,
            last.date.timeIntervalSince(first.date) >= 60 - max(history.intervalSeconds * 2, 5)
        else { return nil }
        return (last.value - first.value) * (unit == .fahrenheit ? 1.8 : 1)
    }
}
