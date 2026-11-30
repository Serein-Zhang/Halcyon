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
    @AppStorage(OverviewLayoutConfiguration.defaultsKey) private var storedLayout = ""
    @State private var trend = OverviewTrend.temperature
    @State private var showingCustomizer = false

    private var layout: OverviewLayoutConfiguration {
        OverviewLayoutConfiguration.decode(storedLayout) ?? .standard
    }

    private var enabledModules: Set<AppModule> {
        Set(AppModule.allCases.filter { model.isEnabled($0) })
    }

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
        let gpu = snapshot?.system?.gpuUsagePercent.flatMap {
            $0.isFinite && (0...100).contains($0) ? $0 : nil
        }
        let gpuPoints = TelemetryHistory.series(samples, maximumGap: gap) { $0.gpuPercent }
        let systemWatts = snapshot?.power.systemWatts.flatMap {
            $0.isFinite && $0 >= 0 ? $0 : nil
        }
        let systemWattsPoints = TelemetryHistory.series(samples, maximumGap: gap) {
            $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        let network = OverviewNetworkMetric(
            system: snapshot?.system, samples: samples, maximumGap: gap)
        let visibleMetrics = layout.visibleMetrics(enabledModules: enabledModules)
        let visibleSummaries = layout.visibleSummaries(enabledModules: enabledModules)
        ScrollView {
            PageScaffold(
                title: String(localized: "概览"),
                subtitle: subtitle(snapshot),
                actions: {
                    Button {
                        showingCustomizer.toggle()
                    } label: {
                        Label("自定义", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .popover(isPresented: $showingCustomizer, arrowEdge: .bottom) {
                        OverviewCustomizePopover(
                            layout: layoutBinding,
                            enabledModules: enabledModules)
                    }
                    .accessibilityLabel("自定义概览")
                }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    hero(
                        snapshot: snapshot, temperature: temperature,
                        statistics: history.temperatureStatistics)
                    if model.isEnabled(.fanControl), state.status != .automatic {
                        ControlBanner()
                    }
                    if !visibleMetrics.isEmpty {
                        OverviewReadoutGrid {
                            ForEach(visibleMetrics) { kind in
                                metricTile(
                                    kind,
                                    snapshot: snapshot,
                                    domain: domain,
                                    cpu: cpu, cpuPoints: cpuPoints,
                                    memory: memory, memoryPoints: memoryPoints,
                                    peak: peak, peakColor: peakColor,
                                    rpm: rpm, fanPoints: fanPoints,
                                    power: power,
                                    gpu: gpu, gpuPoints: gpuPoints,
                                    systemWatts: systemWatts, systemWattsPoints: systemWattsPoints,
                                    network: network)
                            }
                        }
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
                    moduleCards(
                        snapshot, power: power, summaries: visibleSummaries,
                        enabledModules: enabledModules)
                }
            }
        }
    }

    private var layoutBinding: Binding<OverviewLayoutConfiguration> {
        Binding(
            get: { layout },
            set: { storedLayout = $0.encode() })
    }

    @ViewBuilder
    private func metricTile(
        _ kind: OverviewMetricKind,
        snapshot: HardwareSnapshot?,
        domain: ClosedRange<Date>,
        cpu: Double?, cpuPoints: [SeriesPoint],
        memory: Double?, memoryPoints: [SeriesPoint],
        peak: OverviewPeakTemperatureMetric, peakColor: Color,
        rpm: Double?, fanPoints: [SeriesPoint],
        power: OverviewPowerMetric,
        gpu: Double?, gpuPoints: [SeriesPoint],
        systemWatts: Double?, systemWattsPoints: [SeriesPoint],
        network: OverviewNetworkMetric
    ) -> some View {
        let openPage: (() -> Void)? = {
            let page = Self.destinationPage(for: kind)
            return model.isVisible(page) ? { model.selection = page } : nil
        }()
        switch kind {
        case .cpu:
            KeyReadoutTile(
                title: "CPU", value: cpu.map { DisplayFormat.percentValue($0) },
                numericValue: cpu.map { $0 * 100 }, unit: "%",
                points: cpuPoints, domain: domain, tint: DesignTokens.Colors.cpu,
                action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .memory:
            KeyReadoutTile(
                title: String(localized: "内存"),
                value: memory.map { DisplayFormat.percentValue($0) },
                numericValue: memory.map { $0 * 100 }, unit: "%",
                points: memoryPoints, domain: domain, tint: DesignTokens.Colors.memory,
                action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .peakTemperature:
            KeyReadoutTile(
                title: String(localized: "最高温度"),
                value: peak.celsius.map {
                    DisplayFormat.temperatureValue($0, unit: unit)
                },
                numericValue: peak.celsius.map(unit.value(fromCelsius:)),
                unit: unit.symbol,
                points: peak.points, domain: domain, tint: peakColor,
                readoutColor: peakColor, subtitle: peak.source,
                action: openPage)
                .accessibilityHint(String(localized: "打开「散热」"))
        case .fanRPM:
            KeyReadoutTile(
                title: String(localized: "风扇实际转速"),
                value: rpm.map { DisplayFormat.rpmValue($0) },
                numericValue: rpm, unit: "RPM",
                points: fanPoints, domain: domain, tint: DesignTokens.Colors.fan1,
                action: openPage
            )
            .help(fanCaption(snapshot))
            .accessibilityHint(String(localized: "打开「折扇」"))
        case .batteryOrPower:
            KeyReadoutTile(
                title: power.title,
                value: power.numericValue == nil ? nil : power.value,
                numericValue: power.numericValue, unit: power.unit,
                points: power.points, domain: domain, tint: DesignTokens.Colors.power,
                readoutColor: power.readoutColor,
                subtitle: power.chargeStatus == .charging
                    ? power.chargeStatus.title : nil,
                scale: power.chartScale,
                action: openPage
            )
            .help(power.caption)
            .accessibilityHint(String(localized: "打开「电源」"))
        case .gpu:
            KeyReadoutTile(
                title: "GPU",
                value: gpu.map { DisplayFormat.number($0, fractionDigits: 0) },
                numericValue: gpu, unit: "%",
                points: gpuPoints, domain: domain, tint: DesignTokens.Colors.gpu,
                scale: .percentage, action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .systemPower:
            KeyReadoutTile(
                title: String(localized: "整机功耗"),
                value: systemWatts.map { DisplayFormat.wattsValue($0) },
                numericValue: systemWatts, unit: "W",
                points: systemWattsPoints, domain: domain, tint: DesignTokens.Colors.power,
                scale: .automatic(minimumSpan: 2, floor: 0), action: openPage)
                .accessibilityHint(String(localized: "打开「电源」"))
        case .network:
            KeyReadoutTile(
                title: String(localized: "网络速率"),
                value: network.value, numericValue: network.numericValue, unit: network.unit,
                points: network.points, domain: domain, tint: DesignTokens.Colors.networkDownload,
                subtitle: network.subtitle,
                scale: .automatic(minimumSpan: 1_024, floor: 0), action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        }
    }

    private static func destinationPage(for kind: OverviewMetricKind) -> SidebarPage {
        switch kind.module {
        case .performance: .performance
        case .sensors: .sensors
        case .fanControl: .fanControl
        case .batteryPower: .batteryPower
        case .spaceLens: .spaceLens
        case .dailyTools: .dailyTools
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
                TemperatureGauge(celsius: temperature, unit: unit, fractionDigits: 1)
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
        .padding(.vertical, 6)
        .background(alignment: .center) {
            AmbientGlow(
                color: statusColor, state: model.statusAssessment?.title ?? "waiting", height: 220
            )
            .offset(y: -12)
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
    private func moduleCards(
        _ snapshot: HardwareSnapshot?,
        power: OverviewPowerMetric,
        summaries: [OverviewSummaryKind],
        enabledModules: Set<AppModule>
    ) -> some View {
        let hasAnyModule =
            enabledModules.contains(.performance) || enabledModules.contains(.sensors)
            || enabledModules.contains(.fanControl) || enabledModules.contains(.batteryPower)
        if !hasAnyModule {
            FanStateCard(
                symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"),
                detail: String(localized: "可在「设置 › 模块」中开启。"))
        } else if !summaries.isEmpty {
            let columns =
                summaries.count == 1
                ? [GridItem(.flexible(), spacing: 16, alignment: .topLeading)]
                : [
                    GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                    GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                ]
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(summaries) { summary in
                    summaryCard(summary, snapshot: snapshot, power: power)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    @ViewBuilder
    private func summaryCard(
        _ summary: OverviewSummaryKind,
        snapshot: HardwareSnapshot?,
        power: OverviewPowerMetric
    ) -> some View {
        switch summary {
        case .sensors:
            let items = Array(
                KeySensorSelection.items(
                    sensors: snapshot?.sensors ?? [],
                    favoriteIDs: preferences.favoriteSensorIDs,
                    catalog: model.history.sensorCatalog
                ).prefix(3))
            OverviewModuleCard(page: .sensors, title: String(localized: "重点传感器")) {
                KeySensorRows(
                    items: items, unit: unit, waiting: snapshot == nil,
                    favorites: !preferences.favoriteSensorIDs.isEmpty)
            }
        case .performance:
            OverviewModuleCard(page: .performance) {
                VStack(alignment: .leading, spacing: 10) {
                    SummaryMetricRow(
                        label: "CPU",
                        value: cpuCaption(snapshot))
                    SummaryMetricRow(
                        label: String(localized: "内存"),
                        value: memorySummary(snapshot))
                    SummaryMetricRow(
                        label: "GPU",
                        value: snapshot?.system?.gpuUsagePercent.flatMap {
                            $0.isFinite && (0...100).contains($0)
                                ? "\(DisplayFormat.number($0, fractionDigits: 0))%" : nil
                        } ?? DisplayFormat.unavailable)
                }
            }
        case .fanControl:
            OverviewModuleCard(page: .fanControl) {
                VStack(alignment: .leading, spacing: 10) {
                    SummaryMetricRow(
                        label: String(localized: "当前模式"),
                        value: state.status.title(presets: draft.presets, curves: state.curves))
                    let fans = snapshot?.fanList.sorted { $0.id < $1.id } ?? []
                    if fans.isEmpty {
                        SummaryMetricRow(
                            label: String(localized: "风扇状态"),
                            value: fanCaption(snapshot))
                    } else {
                        ForEach(fans.prefix(2)) { fan in
                            SummaryMetricRow(
                                label: String(localized: "风扇 \(fan.id + 1)"),
                                value: DisplayFormat.rpm(fan.rpm))
                        }
                    }
                }
            }
            .help(String(localized: "主数字为转速最高的风扇的实际转速。"))
        case .batteryPower:
            OverviewModuleCard(page: .batteryPower) {
                VStack(alignment: .leading, spacing: 10) {
                    SummaryMetricRow(
                        label: String(localized: "整机功耗"),
                        value: DisplayFormat.watts(snapshot?.power.systemWatts))
                    SummaryMetricRow(
                        label: String(localized: "适配器输入"),
                        value: DisplayFormat.watts(snapshot?.power.adapterInputWatts))
                    SummaryMetricRow(
                        label: String(localized: "电池"),
                        value: batterySummary(snapshot?.power.battery))
                }
            }
        }
    }

    private func memorySummary(_ snapshot: HardwareSnapshot?) -> String {
        guard let used = snapshot?.system?.memoryUsedBytes,
            let total = snapshot?.system?.memoryTotalBytes, total > 0,
            used <= UInt64(Int64.max), total <= UInt64(Int64.max)
        else { return DisplayFormat.unavailable }
        let usedText = ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .memory)
        let totalText = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .memory)
        return "\(usedText) / \(totalText)"
    }

    private func batterySummary(_ battery: BatteryReadings?) -> String {
        let presentation = BatteryPresentation(battery)
        guard let percent = presentation.percent else { return DisplayFormat.unavailable }
        return "\(DisplayFormat.number(percent, fractionDigits: 0))% · \(presentation.chargeStatus.title)"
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

    private func columnCount(for count: Int, width: CGFloat) -> Int {
        guard count > 0 else { return 1 }
        switch count {
        case 1...3: return count
        case 4: return width >= 712 ? 4 : 2
        default: return width >= 712 ? 5 : 3
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(proposal.width ?? 900, 0)
        let columns = columnCount(for: subviews.count, width: width)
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
        let columns = columnCount(for: subviews.count, width: bounds.width)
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
    var title: String? = nil
    @ViewBuilder var content: Content
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let heading = title ?? page.title
        DesignCard(action: { model.selection = page }) {
            CardHeaderRow(heading, symbol: page.symbol) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        } content: {
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityLabel(heading)
        .accessibilityHint(String(localized: "打开「\(page.title)」"))
    }
}

private struct SummaryMetricRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .monospacedDigit()
                .foregroundStyle(
                    value == DisplayFormat.unavailable
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary
                )
                .lineLimit(1)
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .accessibilityElement(children: .combine)
    }
}

private struct OverviewNetworkMetric {
    let value: String?
    let numericValue: Double?
    let unit: String?
    let subtitle: String?
    let points: [SeriesPoint]

    init(system: SystemMetrics?, samples: [TelemetrySample], maximumGap: TimeInterval) {
        let down = system?.networkDownloadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let up = system?.networkUploadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let total: Double? = {
            switch (down, up) {
            case (let d?, let u?): return d + u
            case (let d?, nil): return d
            case (nil, let u?): return u
            case (nil, nil): return nil
            }
        }()
        numericValue = total
        if let total, total < Double(Int64.max) {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            formatter.allowsNonnumericFormatting = false
            formatter.includesUnit = false
            let count = formatter.string(fromByteCount: Int64(total))
            formatter.includesCount = false
            formatter.includesUnit = true
            let byteUnit = formatter.string(fromByteCount: Int64(total))
            value = count
            unit = "\(byteUnit)/s"
        } else {
            value = nil
            unit = nil
        }
        subtitle = system?.networkInterfaceName
        points = TelemetryHistory.series(samples, maximumGap: maximumGap) { sample in
            let d = sample.networkDownloadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let u = sample.networkUploadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            switch (d, u) {
            case (let d?, let u?): return d + u
            case (let d?, nil): return d
            case (nil, let u?): return u
            case (nil, nil): return nil
            }
        }
    }
}

private struct OverviewCustomizePopover: View {
    @Binding var layout: OverviewLayoutConfiguration
    let enabledModules: Set<AppModule>

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            HStack(alignment: .firstTextBaseline) {
                Text("自定义概览")
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer(minLength: 12)
                Button("恢复默认") {
                    layout = .standard
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .font(DesignTokens.TypeSize.metadataFont)
                .disabled(layout == .standard)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    section(
                        title: String(localized: "关键读数"),
                        items: orderedMetrics,
                        isSelected: { layout.metrics.contains($0) },
                        titleOf: \.title,
                        moduleOf: \.module,
                        selectedCount: layout.metrics.count,
                        selectedIndex: { layout.metrics.firstIndex(of: $0) },
                        toggle: { layout.toggleMetric($0) },
                        move: { layout.moveMetric($0, offset: $1) })
                    HairlineDivider()
                    section(
                        title: String(localized: "底部摘要"),
                        items: orderedSummaries,
                        isSelected: { layout.summaries.contains($0) },
                        titleOf: \.title,
                        moduleOf: \.module,
                        selectedCount: layout.summaries.count,
                        selectedIndex: { layout.summaries.firstIndex(of: $0) },
                        toggle: { layout.toggleSummary($0) },
                        move: { layout.moveSummary($0, offset: $1) })
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(16)
        .frame(width: 310)
        .background(DesignTokens.Colors.surface)
    }

    private var orderedMetrics: [OverviewMetricKind] {
        layout.metrics + OverviewMetricKind.allCases.filter { !layout.metrics.contains($0) }
    }

    private var orderedSummaries: [OverviewSummaryKind] {
        layout.summaries + OverviewSummaryKind.allCases.filter { !layout.summaries.contains($0) }
    }

    private func section<Item: Identifiable & Equatable>(
        title: String,
        items: [Item],
        isSelected: @escaping (Item) -> Bool,
        titleOf: KeyPath<Item, String>,
        moduleOf: KeyPath<Item, AppModule>,
        selectedCount: Int,
        selectedIndex: @escaping (Item) -> Int?,
        toggle: @escaping (Item) -> Void,
        move: @escaping (Item, Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            VStack(spacing: DesignTokens.Spacing.x1) {
                ForEach(items) { item in
                    let selected = isSelected(item)
                    let moduleEnabled = enabledModules.contains(item[keyPath: moduleOf])
                    let index = selectedIndex(item)
                    HStack(spacing: 8) {
                        Button {
                            toggle(item)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(
                                        selected
                                            ? DesignTokens.Colors.accentFill
                                            : DesignTokens.Colors.textTertiary)
                                Text(item[keyPath: titleOf])
                                    .font(DesignTokens.TypeSize.bodyFont)
                                    .foregroundStyle(
                                        moduleEnabled
                                            ? DesignTokens.Colors.textPrimary
                                            : DesignTokens.Colors.textTertiary)
                                if !moduleEnabled {
                                    Text("模块已关")
                                        .font(DesignTokens.TypeSize.metadataFont)
                                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(QuietButtonStyle())
                        if let index {
                            HStack(spacing: 2) {
                                Button {
                                    move(item, -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .disabled(index == 0)
                                .help("上移")
                                .accessibilityLabel(Text("上移 \(item[keyPath: titleOf])"))
                                Button {
                                    move(item, 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .disabled(index + 1 >= selectedCount)
                                .help("下移")
                                .accessibilityLabel(Text("下移 \(item[keyPath: titleOf])"))
                            }
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .buttonStyle(QuietButtonStyle())
                        }
                    }
                }
            }
        }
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
                    .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.accent))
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
