import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var preferences: SensorPreferences
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var trend = OverviewTrend.temperature

    var body: some View {
        let snapshot = state.snapshot
        let history = model.history
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-60)...end
        let samples = history.samples(since: domain.lowerBound)
        let gap = max(history.intervalSeconds * 2, 4)
        let temperature = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let temperatureColor =
            temperature.flatMap {
                TemperatureRamp.color(at: $0, scheme: colorScheme)
            } ?? DesignTokens.Colors.textTertiary
        let temperaturePoints = TelemetryHistory.series(samples, maximumGap: gap) {
            $0.temperature.map(unit.value(fromCelsius:))
        }
        let peak = OverviewPeakTemperatureMetric(
            snapshot: snapshot, history: history, samples: samples, maximumGap: gap, unit: unit)
        let peakColor =
            peak.celsius.flatMap {
                TemperatureRamp.color(at: $0, scheme: colorScheme)
            } ?? DesignTokens.Colors.textTertiary
        let cpu = snapshot?.cpuUsage.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let cpuPoints = TelemetryHistory.series(samples, maximumGap: gap) {
            $0.cpuUsage.map { $0 * 100 }
        }
        let memory = memoryFraction(snapshot)
        let memoryPoints = TelemetryHistory.series(samples, maximumGap: gap) {
            $0.memoryUsedFraction.map { $0 * 100 }
        }
        let rpm = snapshot?.fanList.compactMap(\.rpm).filter { $0.isFinite && $0 >= 0 }.max()
        let fanPoints = TelemetryHistory.series(samples, maximumGap: gap) { $0.fanRPM.values.max() }
        let power = OverviewPowerMetric(power: snapshot?.power, samples: samples, maximumGap: gap)
        ScrollView {
            PageScaffold(title: String(localized: "概览"), subtitle: subtitle(snapshot)) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    hero(
                        snapshot: snapshot, temperature: temperature,
                        statistics: history.temperatureStatistics)
                    if model.isEnabled(.fanControl), state.status != .automatic {
                        ControlBanner()
                    }
                    OverviewReadoutGrid {
                        KeyReadoutTile(
                            title: "CPU", value: cpu.map { DisplayFormat.percentValue($0) },
                            numericValue: cpu.map { $0 * 100 }, unit: "%",
                            points: cpuPoints, domain: domain, tint: DesignTokens.Colors.cpu)
                        KeyReadoutTile(
                            title: String(localized: "内存"),
                            value: memory.map { DisplayFormat.percentValue($0) },
                            numericValue: memory.map { $0 * 100 }, unit: "%",
                            points: memoryPoints, domain: domain, tint: DesignTokens.Colors.memory)
                        KeyReadoutTile(
                            title: String(localized: "最高温度"),
                            value: peak.celsius.map {
                                DisplayFormat.temperatureValue($0, unit: unit)
                            },
                            numericValue: peak.celsius.map(unit.value(fromCelsius:)),
                            unit: unit.symbol,
                            points: peak.points, domain: domain, tint: peakColor,
                            readoutColor: peakColor, subtitle: peak.source)
                        KeyReadoutTile(
                            title: String(localized: "风扇实际转速"),
                            value: rpm.map { DisplayFormat.rpmValue($0) },
                            numericValue: rpm, unit: "RPM",
                            points: fanPoints, domain: domain, tint: DesignTokens.Colors.fan1
                        )
                        .help(fanCaption(snapshot))
                        KeyReadoutTile(
                            title: power.title,
                            value: power.numericValue == nil ? nil : power.value,
                            numericValue: power.numericValue, unit: power.unit,
                            points: power.points, domain: domain, tint: DesignTokens.Colors.power,
                            readoutColor: power.readoutColor,
                            subtitle: power.chargeStatus == .charging
                                ? power.chargeStatus.title : nil,
                            scale: power.chartScale
                        )
                        .help(power.caption)
                    }
                    DesignCard {
                        CardHeaderRow(
                            trend == .temperature
                                ? String(localized: "温度趋势") : String(localized: "负载趋势"),
                            symbol: "chart.xyaxis.line"
                        ) {
                            Text(String(localized: "近 1 分钟"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                            SegmentedControl(
                                String(localized: "趋势指标"),
                                options: [
                                    .init(
                                        String(localized: "温度"), value: OverviewTrend.temperature),
                                    .init(String(localized: "负载"), value: OverviewTrend.load),
                                ], selection: $trend
                            )
                            .frame(width: 148)
                        }
                    } content: {
                        if trend == .temperature {
                            LiveChart(
                                title: String(localized: "温度"),
                                series: [
                                    .init(
                                        id: "temperature", name: String(localized: "主温度"),
                                        color: temperatureColor, points: temperaturePoints)
                                ],
                                domain: domain,
                                format: {
                                    "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)"
                                },
                                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10),
                                threshold: unit.value(
                                    fromCelsius: StatusWordCalculator.sustainedTemperatureThreshold),
                                height: 200, startLabel: String(localized: "−1 分"),
                                showsTitle: false)
                        } else {
                            LiveChart(
                                title: String(localized: "占用率"),
                                series: [
                                    .init(
                                        id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                                        points: cpuPoints),
                                    .init(
                                        id: "memory", name: String(localized: "内存"),
                                        color: DesignTokens.Colors.memory, points: memoryPoints),
                                ], domain: domain,
                                format: { "\(DisplayFormat.number($0, fractionDigits: 0)) %" },
                                scale: .percentage, height: 200,
                                startLabel: String(localized: "−1 分"),
                                showsTitle: false)
                        }
                    }
                    moduleCards(snapshot, power: power)
                }
            }
        }
    }

    private func hero(
        snapshot: HardwareSnapshot?, temperature: Double?, statistics: SensorStatistics?
    ) -> some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.statusAssessment?.title ?? String(localized: "等待读取"))
                    .font(.system(size: 44, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(statusColor)
                    .accessibilityAddTraits(.isHeader)
                Text(model.statusAssessment?.reason ?? String(localized: "正在读取传感器…"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(String(localized: "系统热压力"))
                    Text(snapshot?.pressure.title ?? String(localized: "未知"))
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityElement(children: .combine)
                HStack(spacing: 20) {
                    sessionStatistic(String(localized: "会话最低"), statistics?.minimum)
                    sessionStatistic(String(localized: "会话最高"), statistics?.maximum)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 4) {
                TemperatureGauge(celsius: temperature, unit: unit)
                    .frame(width: 120, height: 120)
                Text(
                    String(localized: "主温度") + " · "
                        + (snapshot?.temperature?.label ?? DisplayFormat.unavailable)
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 180)
        }
        .padding(.horizontal, 8)
        .background(alignment: .topLeading) {
            AmbientGlow(
                color: statusColor, state: model.statusAssessment?.title ?? "waiting", height: 220
            )
            .mask {
                LinearGradient(
                    colors: [.clear, DesignTokens.Colors.textPrimary.opacity(0.8), .clear],
                    startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private var statusColor: Color {
        switch model.statusAssessment?.level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }

    private func sessionStatistic(_ title: String, _ celsius: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(DisplayFormat.temperature(celsius, unit: unit))
                .font(DesignTokens.TypeSize.bodyFont)
                .monospacedDigit()
                .foregroundStyle(
                    celsius.flatMap {
                        TemperatureRamp.color(at: $0, scheme: colorScheme)
                    } ?? DesignTokens.Colors.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func moduleCards(_ snapshot: HardwareSnapshot?, power: OverviewPowerMetric) -> some View
    {
        let hasCards =
            model.isEnabled(.performance) || model.isEnabled(.sensors)
            || model.isEnabled(.fanControl) || model.isEnabled(.batteryPower)
        if hasCards {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                    GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                ], spacing: 16
            ) {
                if model.isEnabled(.performance) {
                    OverviewModuleCard(page: .performance) {
                        Text(cpuCaption(snapshot))
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if model.isEnabled(.sensors) {
                    let items = Array(
                        KeySensorSelection.items(
                            sensors: snapshot?.sensors ?? [],
                            favoriteIDs: preferences.favoriteSensorIDs,
                            catalog: model.history.sensorCatalog
                        ).prefix(3))
                    OverviewModuleCard(page: .sensors) {
                        KeySensorRows(
                            items: items, unit: unit, waiting: snapshot == nil,
                            favorites: !preferences.favoriteSensorIDs.isEmpty)
                    }
                }
                if model.isEnabled(.fanControl) {
                    OverviewModuleCard(page: .fanControl) {
                        Text(fanCaption(snapshot))
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .help(String(localized: "主数字为转速最高的风扇的实际转速。"))
                }
                if model.isEnabled(.batteryPower) {
                    OverviewModuleCard(page: .batteryPower) {
                        Text(power.caption)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } else {
            FanStateCard(
                symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"),
                detail: String(localized: "可在「设置 › 模块」中开启。"))
        }
    }

    private func memoryFraction(_ snapshot: HardwareSnapshot?) -> Double? {
        guard let used = snapshot?.system?.memoryUsedBytes,
            let total = snapshot?.system?.memoryTotalBytes, total > 0, used <= total
        else { return nil }
        return Double(used) / Double(total)
    }

    private func cpuCaption(_ snapshot: HardwareSnapshot?) -> String {
        let cores = snapshot?.system?.cpuCoreUsage?.count ?? 0
        guard let usage = snapshot?.cpuUsage, usage.isFinite, (0...1).contains(usage), cores > 0
        else {
            return String(localized: "整机 CPU 占用")
        }
        return String(
            localized:
                "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核"
        )
    }

    private func fanCaption(_ snapshot: HardwareSnapshot?) -> String {
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            String(
                localized:
                    "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇"
            )
        case .fanless: String(localized: "此机型没有风扇")
        case .unsupported: String(localized: "不支持风扇监测")
        case .available, .unavailable, .notSampled: String(localized: "风扇读数不可用")
        case nil: String(localized: "正在读取风扇")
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

private enum OverviewTrend: Hashable {
    case temperature, load
}

/// Readings and their trends always select the same power metric.
struct OverviewPowerMetric {
    let value: String
    let numericValue: Double?
    let title: String
    let unit: String
    let caption: String
    let points: [SeriesPoint]
    let chargeFraction: Double?
    let levelSeverity: BatteryLevelSeverity
    let chargeStatus: ChargeStatus

    var chartScale: LiveChartScale {
        chargeFraction != nil ? .percentage : .automatic(minimumSpan: 1)
    }

    var readoutColor: Color {
        chargeFraction != nil
            ? levelSeverity.readoutColor
            : numericValue == nil
                ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary
    }

    init(power: PowerReadings?, samples: [TelemetrySample], maximumGap: TimeInterval) {
        let battery = power?.battery
        let presentation = BatteryPresentation(battery)
        let fraction = presentation.fraction
        chargeFraction = fraction
        levelSeverity = presentation.severity
        chargeStatus = presentation.chargeStatus
        if let fraction {
            title = String(localized: "电池电量")
            numericValue = fraction * 100
            value = DisplayFormat.percentValue(fraction)
            unit = "%"
            caption = String(localized: "整机功耗 \(DisplayFormat.watts(power?.systemWatts))")
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                BatteryPresentation.validPercent($0.batteryPercent)
            }
        } else {
            title = String(localized: "整机功耗")
            numericValue = power?.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            value = DisplayFormat.wattsValue(numericValue)
            unit = "W"
            let context =
                battery == nil
                ? String(localized: "适配器输入 \(DisplayFormat.watts(power?.adapterInputWatts))")
                : String(localized: "电池电量") + " " + DisplayFormat.unavailable
            caption = String(localized: "整机功耗") + " · " + context
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            }
        }
    }
}

/// The breakpoint includes the shell's 220-point sidebar and 48-point page inset.
private struct OverviewReadoutGrid: Layout {
    private let spacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(proposal.width ?? 900, 0)
        let columns = width >= 712 ? 5 : 3
        let cellWidth = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            rowHeight = max(
                rowHeight, view.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            )
            if index % columns == columns - 1 || index == subviews.count - 1 {
                if totalHeight > 0 { totalHeight += spacing }
                totalHeight += rowHeight
                rowHeight = 0
            }
        }
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = bounds.width >= 712 ? 5 : 3
        let width = max(0, (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        var y = bounds.minY
        for rowStart in stride(from: 0, to: subviews.count, by: columns) {
            let rowEnd = min(rowStart + columns, subviews.count)
            var height: CGFloat = 0
            for index in rowStart..<rowEnd {
                height = max(
                    height,
                    subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                )
            }
            for index in rowStart..<rowEnd {
                subviews[index].place(
                    at: CGPoint(
                        x: bounds.minX + CGFloat(index - rowStart) * (width + spacing), y: y),
                    anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
        }
    }
}

private struct OverviewModuleCard<Content: View>: View {
    let page: SidebarPage
    @ViewBuilder var content: Content
    @EnvironmentObject private var model: AppModel

    var body: some View {
        DesignCard(action: { model.selection = page }) {
            CardHeaderRow(page.title, symbol: page.symbol) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        } content: {
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityLabel(page.title)
        .accessibilityHint(String(localized: "打开「\(page.title)」"))
    }
}

private struct KeySensorRows: View {
    let items: [KeySensorItem]
    let unit: TemperatureUnit
    let waiting: Bool
    let favorites: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                Text(waiting ? String(localized: "正在读取传感器…") : String(localized: "没有可用的温度传感器"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                ForEach(items) { item in
                    let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(favorites ? item.name : (item.sensor?.group.title ?? item.name))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(item.detail)
                        Spacer(minLength: 0)
                        Text(DisplayFormat.temperature(celsius, unit: unit))
                            .monospacedDigit()
                            .foregroundStyle(
                                celsius.flatMap {
                                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                                } ?? DesignTokens.Colors.textTertiary
                            )
                            .fixedSize()
                    }
                    .font(DesignTokens.TypeSize.bodyFont)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(item.detail) \(DisplayFormat.temperature(celsius, unit: unit))")
                }
                Text(favorites ? String(localized: "收藏的传感器") : String(localized: "各组最热的传感器"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
    }
}

struct ControlStatusTone {
    let symbol: String
    let color: Color
    let emphasized: Bool

    init(_ status: ControlStatus) {
        switch status {
        case .automatic:
            (symbol, color, emphasized) = ("fanblades", DesignTokens.Colors.textSecondary, false)
        case .applying, .controlling:
            (symbol, color, emphasized) = ("fanblades.fill", DesignTokens.Colors.accent, true)
        case .fallback:
            (symbol, color, emphasized) = (
                "arrow.uturn.backward", DesignTokens.Colors.statusAttention, true
            )
        case .failed:
            (symbol, color, emphasized) = (
                "exclamationmark.triangle.fill", DesignTokens.Colors.statusCritical, true
            )
        case .unavailable:
            (symbol, color, emphasized) = ("slash.circle", DesignTokens.Colors.textTertiary, false)
        }
    }
}

struct ControlBanner: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let status = state.status
        let tone = ControlStatusTone(status)
        DesignCard {
            HStack(spacing: 12) {
                if case .applying = status {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: tone.symbol)
                        .foregroundStyle(tone.color)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.title(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(status.detail(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if status.isFanfoldControlling {
                    Button(String(localized: "切回自动")) {
                        Task { await state.select(.automatic, presets: draft.presets) }
                    }
                    .buttonStyle(.bordered)
                    .tint(DesignTokens.Colors.accent)
                    .disabled(state.isBusy)
                }
            }
        }
    }
}

struct FanStateCard: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        DesignCard {
            EmptyStateView(symbol: symbol, title: title, message: detail)
        }
    }
}

/// A favorite remains visible when its current reading is temporarily unavailable.
struct KeySensorItem: Identifiable {
    let id: String
    let sensor: TemperatureSensor?
    let name: String

    var detail: String {
        guard let source = sensor?.source, source != name else { return name }
        return "\(name) (\(source))"
    }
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
}

/// One temperature definition across the readout and every point of its sparkline.
struct OverviewPeakTemperatureMetric {
    let celsius: Double?
    let source: String?
    let points: [SeriesPoint]

    init(
        snapshot: HardwareSnapshot?, history: TelemetryHistory, samples: [TelemetrySample],
        maximumGap: TimeInterval, unit: TemperatureUnit
    ) {
        var hottest = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        for sensor in snapshot?.sensors ?? [] where sensor.celsius.isFinite {
            if sensor.celsius > (hottest?.celsius ?? -.infinity) {
                hottest = TemperatureReading(label: sensor.name, celsius: sensor.celsius)
            }
        }
        celsius = hottest?.celsius
        source = hottest?.label
        var highestByDate: [Date: Double] = [:]
        highestByDate.reserveCapacity(samples.count)
        for sample in samples {
            if let value = sample.temperature, value.isFinite { highestByDate[sample.date] = value }
        }
        for id in history.sensorCatalog.keys {
            for point in history.sensorSeries(for: id, minutes: 1) where point.celsius.isFinite {
                highestByDate[point.date] = max(
                    highestByDate[point.date] ?? point.celsius, point.celsius)
            }
        }
        points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            highestByDate[$0.date].map(unit.value(fromCelsius:))
        }
    }
}
