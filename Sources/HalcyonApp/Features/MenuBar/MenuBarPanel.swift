import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// A compact instrument strip. Automation labels and control routing stay stable across layouts.
struct MenuBarPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.appActions) private var actions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval
    @State private var appearanceID = 0
    private let dailyToolsInitialStates: [DailyTool: DailyToolState]?

    init(dailyToolsInitialStates: [DailyTool: DailyToolState]? = nil) {
        self.dailyToolsInitialStates = dailyToolsInitialStates
    }

    var body: some View {
        MenuBarPanelContent(
            statusAssessmentUpdates: model.statusAssessmentUpdates,
            historyUpdates: model.historyUpdates,
            sensorsEnabled: model.isEnabled(.sensors),
            fanControlEnabled: model.isEnabled(.fanControl),
            dailyToolsEnabled: model.isEnabled(.dailyTools),
            favoriteSensorIDs: preferences.favoriteSensorIDs,
            unit: unit,
            colorScheme: colorScheme,
            appearanceID: appearanceID,
            popoverVisible: model.popoverVisible,
            dailyToolsInitialStates: dailyToolsInitialStates,
            footer: footer
        )
        .frame(width: 340)
        .clipped()
        .tint(DesignTokens.Colors.accent)
        .environment(\.surfaceIsActive, surfaceIsActive && model.popoverVisible)
        .environment(\.readingInterval, samplingInterval.seconds)
        .onChange(of: model.popoverVisible) { visible in
            guard visible else { return }
            appearanceID &+= 1
        }
    }


    /// Downsample only after gap detection, keeping both ends of the actual sampled span exact.
    static func temperaturePoints(in history: TelemetryHistory, unit: TemperatureUnit)
        -> [SeriesPoint]
    {
        guard let latest = history.latest else { return [] }
        let cutoff = latest.date.addingTimeInterval(-30 * 60)
        let source = latest.temperatureSource
        let series = TelemetryHistory.series(
            history.samples(since: cutoff),
            maximumGap: max(history.intervalSeconds * 2, 4)
        ) { sample in
            guard sample.temperatureSource == source else { return nil }
            return sample.temperature.map(unit.value(fromCelsius:))
        }
        var points = TelemetryHistory.downsample(series, maximumCount: 160)
        if let first = series.first, !points.isEmpty {
            points[0] = first
        }
        if let latest = series.last, !points.isEmpty {
            points[points.count - 1] = latest
        }
        return points
    }

    static func durationLabel(for seconds: TimeInterval) -> String {
        let minutes = max(1, Int((max(seconds, 60) / 60).rounded()))
        if minutes >= 60 {
            return String(localized: "\(minutes / 60) 小时")
        }
        return String(localized: "\(minutes) 分钟")
    }


    private var footer: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            Button {
                actions.showMainWindow(nil)
            } label: {
                Label("显示主窗口", systemImage: "macwindow")
            }
            .accessibilityLabel("显示主窗口")
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Button {
                themeManager.toggleDayNight(currentIsDark: colorScheme == .dark)
            } label: {
                Image(systemName: colorScheme == .dark ? "sun.max" : "moon.stars")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 20)
            }
            .help(
                colorScheme == .dark
                    ? String(localized: "切换到日间主题 (⇧⌘D)")
                    : String(localized: "切换到夜间主题 (⇧⌘D)")
            )
            .accessibilityLabel(String(localized: "切换日间或夜间主题"))
            .accessibilityValue(
                colorScheme == .dark
                    ? String(localized: "夜间")
                    : String(localized: "日间"))
            Button {
                actions.quit()
            } label: {
                Label("退出清晏", systemImage: "power")
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .buttonStyle(QuietButtonStyle())
    }
}
private struct MenuBarPanelContent<Footer: View>: View {
    @EnvironmentObject private var state: PanelState
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    let statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let sensorsEnabled: Bool
    let fanControlEnabled: Bool
    let dailyToolsEnabled: Bool
    let favoriteSensorIDs: [String]
    let unit: TemperatureUnit
    let colorScheme: ColorScheme
    let appearanceID: Int
    let popoverVisible: Bool
    let dailyToolsInitialStates: [DailyTool: DailyToolState]?
    let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionEntrance(appearanceID: appearanceID, order: 0) {
                PanelHeader(
                    statusAssessmentUpdates: statusAssessmentUpdates,
                    snapshotUpdates: state.snapshotUpdates)
            }
            .id(appearanceID)
            .padding(.top, 4)
            .padding(.bottom, 4)

            PanelSectionDivider()

            PanelSectionEntrance(appearanceID: appearanceID, order: 1) {
                PanelReadoutStrip(snapshotUpdates: state.snapshotUpdates, unit: unit)
            }
            .id(appearanceID)
            .padding(.vertical, DesignTokens.Spacing.x1)

            PanelSectionDivider()

            PanelSectionEntrance(appearanceID: appearanceID, order: 2) {
                PanelTemperatureTrend(
                    historyUpdates: historyUpdates, unit: unit,
                    isPanelVisible: popoverVisible && surfaceIsActive,
                    colorScheme: colorScheme)
            }
            .id(appearanceID)
            .padding(.vertical, DesignTokens.Spacing.x1)

            if sensorsEnabled, !favoriteSensorIDs.isEmpty {
                PanelSectionDivider()
                PanelSectionEntrance(appearanceID: appearanceID, order: 3) {
                    PanelFavoriteSensors(
                        snapshotUpdates: state.snapshotUpdates,
                        historyUpdates: historyUpdates,
                        favoriteIDs: favoriteSensorIDs, unit: unit, colorScheme: colorScheme)
                }
                .id(appearanceID)
            }

            if fanControlEnabled { PanelSectionDivider() }
            PanelSectionEntrance(appearanceID: appearanceID, order: 4) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    if fanControlEnabled { QuickControl() }
                    DailyToolsCompactEntry(
                        isModuleEnabled: dailyToolsEnabled, initialStates: dailyToolsInitialStates)
                }
            }
            .id(appearanceID)

            PanelSectionDivider()
            PanelSectionEntrance(appearanceID: appearanceID, order: 5) {
                footer
            }
            .id(appearanceID)
            .padding(.top, 4)
        }
        .padding(DesignTokens.Spacing.x4)
        .frame(width: 340)
        .background {
            DesignTokens.Colors.surface
                .overlay(alignment: .top) {
                    if popoverVisible {
                        PanelGlowEntrance(
                            statusAssessmentUpdates: statusAssessmentUpdates,
                            snapshotUpdates: state.snapshotUpdates,
                            appearanceID: appearanceID)
                    }
                }
        }
    }
}

private enum PanelStatusAppearance {
    static func color(for assessment: StatusWordAssessment?) -> Color {
        switch assessment?.level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }
}

struct PanelStatusGlow: View {
    @ObservedObject var statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let height: CGFloat

    var body: some View {
        let assessment = statusAssessmentUpdates.value
        let temperature = PrimaryTemperatureDisplay.celsius(snapshotUpdates.value)
        AmbientGlow(
            temperature: temperature,
            fallback: PanelStatusAppearance.color(for: assessment),
            height: height)
    }
}


private struct PanelHeader: View {
    @ObservedObject var statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        let assessment = statusAssessmentUpdates.value
        let statusColor = PanelStatusAppearance.color(for: assessment)
        let reason = assessment?.reason ?? String(localized: "等待读取")
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                Text(verbatim: assessment?.title ?? DisplayFormat.unavailable)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .accessibilityLabel("清晏")
                    .accessibilityValue(
                        assessment?.title ?? String(localized: "等待读取")
                    )
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                PanelSnapshotMetadata(snapshotUpdates: snapshotUpdates, statusColor: statusColor)
            }
            Text(verbatim: reason)
                .font(.system(size: DesignTokens.TypeSize.metadata))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(String(localized: "状态词与高温判断按固定芯片温度。\(reason)"))
        }
    }
}

private struct PanelSnapshotMetadata: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let statusColor: Color

    var body: some View {
        let snapshot = snapshotUpdates.value
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text("系统热压力 \(snapshot?.pressure.title ?? DisplayFormat.unavailable)")
                .font(.system(size: DesignTokens.TypeSize.metadata))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .accessibilityLabel("系统热压力")
                .accessibilityValue(snapshot?.pressure.title ?? String(localized: "不可用"))
                .help(snapshot?.model ?? String(localized: "等待读取机型"))
            Circle()
                .fill(snapshot == nil ? DesignTokens.Colors.textTertiary : statusColor)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityLabel("采样状态")
                .accessibilityValue(
                    snapshot.map {
                        String(
                            localized:
                                "更新于 \($0.sampledAt.formatted(date: .omitted, time: .standard))"
                        )
                    } ?? String(localized: "等待读取"))
        }
    }
}

private struct PanelReadoutStrip: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snapshot = snapshotUpdates.value
        let temperatureTitle = PrimaryTemperatureDisplay.title(snapshot)
        let celsius = PrimaryTemperatureDisplay.celsius(snapshot)
        let cpu = snapshot?.cpuUsage.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let rpm = snapshot?.fanList.compactMap {
            $0.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }.max()
        let fanDetails = fanDescription(snapshot)
        return HStack(alignment: .center, spacing: 0) {
            PanelReading(
                label: temperatureTitle, title: String(localized: "主温度"),
                value: celsius.map {
                    DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: 0)
                },
                unit: unit.symbol,
                color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary,
                page: .sensors
            )
            .help(temperatureTitle)
            HairlineDivider(.vertical).frame(height: 36)
            PanelReading(
                label: String(localized: "CPU 占用"), title: "CPU",
                value: cpu.map { DisplayFormat.percentValue($0) }, unit: "%",
                color: DesignTokens.Colors.textPrimary, page: .performance)
            HairlineDivider(.vertical).frame(height: 36)
            PanelReading(
                label: String(localized: "风扇实际转速"), title: String(localized: "实际转速"),
                value: rpm.map { DisplayFormat.rpmValue($0) }, unit: "RPM",
                color: DesignTokens.Colors.textPrimary, page: .fanControl,
                spokenValue: fanDetails
            )
            .help(fanDetails)
        }
    }

    private func fanDescription(_ snapshot: HardwareSnapshot?) -> String {
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            fans.map { fan in
                String(localized: "风扇 \(fan.id + 1)") + " "
                    + DisplayFormat.rpm(fan.rpm)
            }.joined(separator: "\n")
        case .fanless: String(localized: "此机型没有风扇")
        case .unsupported: String(localized: "不支持风扇监测")
        case .available, .unavailable: String(localized: "风扇读数不可用")
        case .notSampled, nil: String(localized: "等待读取")
        }
    }
}

private struct PanelTemperatureTrend: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let isPanelVisible: Bool
    let colorScheme: ColorScheme

    @Environment(\.displayScale) private var displayScale
    @State private var seriesCache = PanelTemperatureSeriesCache()

    var body: some View {
        let history = historyUpdates.value
        let latestDate = history.latest?.date
        let source = history.latest?.temperatureSource
        let sourceTitle = source?.title ?? DisplayFormat.unavailable
        let caption = captionValue(history: history)
        GeometryReader { geometry in
            let maximumPointCount = max(
                2, Int((geometry.size.width * displayScale).rounded(.down)))
            Group {
                if isPanelVisible {
                    trend(
                        history: history,
                        source: source,
                        points: seriesCache.points,
                        caption: caption)
                } else {
                    Color.clear.frame(height: 63)
                }
            }
            .onAppear { refresh(maximumPointCount: maximumPointCount) }
            .onChange(of: latestDate) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: source) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: isPanelVisible) { visible in
                if visible { refresh(maximumPointCount: maximumPointCount) }
            }
            .onChange(of: maximumPointCount) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: unit.rawValue) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
        }
        .frame(height: 63)
        .help(
            String(
                localized:
                    "主温度（\(sourceTitle)）在已采样时段内的变化，最长显示 30 分钟。"
            ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "主温度变化（\(sourceTitle)）"))
        .accessibilityValue(caption)
    }

    private func captionValue(history: TelemetryHistory) -> String {
        let latest = history.latest
        let sourceTitle = latest?.temperatureSource.title ?? DisplayFormat.unavailable
        guard isPanelVisible, seriesCache.pointCount > 0 else {
            return String(localized: "主温度（\(sourceTitle)） · 暂无数据")
        }
        let end = latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let celsius = latest?.temperature.flatMap { $0.isFinite ? $0 : nil }
        let span = end.timeIntervalSince(max(start, seriesCache.firstPointDate ?? end))
        let duration = MenuBarPanel.durationLabel(for: span)
        return String(
            localized:
                "主温度（\(sourceTitle)） \(DisplayFormat.temperature(celsius, unit: unit)) · 近 \(duration)"
        )
    }

    private func trend(
        history: TelemetryHistory, source: PrimaryTemperatureSource?, points: [SeriesPoint],
        caption: String
    ) -> some View {
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let celsius = history.latest?.temperature.flatMap { $0.isFinite ? $0 : nil }
        return VStack(spacing: 4) {
            Sparkline(
                points: points, domain: start...end,
                tint: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary,
                minimumSpan: unit == .celsius ? 3 : 5.4, lineWidth: 1.75, fitsDataSpan: true,
                coloring: .temperature(threshold: unit.value(
                    fromCelsius: TemperatureChartThreshold.celsius))
            )
            .id(source)
            .frame(height: 48)
            .environment(\.surfaceIsActive, isPanelVisible)
            HStack {
                Text(verbatim: caption)
                Spacer()
                Text("现在")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func refresh(maximumPointCount: Int) {
        guard isPanelVisible else { return }
        seriesCache.update(
            history: historyUpdates.value, unit: unit, maximumPointCount: maximumPointCount)
    }
}

private struct PanelFavoriteSensors: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let favoriteIDs: [String]
    let unit: TemperatureUnit
    let colorScheme: ColorScheme

    var body: some View {
        let items = KeySensorSelection.items(
            sensors: snapshotUpdates.value?.sensors ?? [], favoriteIDs: favoriteIDs,
            catalog: historyUpdates.value.sensorCatalog
        ).map { item in
            let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
            return PanelFavoriteReading(
                id: item.id,
                name: item.name,
                temperature: DisplayFormat.temperature(celsius, unit: unit),
                colorTemperature: displayedCelsius(celsius))
        }
        return PanelFavoriteSensorRows(items: items, colorScheme: colorScheme).equatable()
    }

    private func displayedCelsius(_ celsius: Double?) -> Double? {
        guard let celsius, celsius.isFinite else { return nil }
        let displayedValue = unit.value(fromCelsius: celsius)
        guard displayedValue.isFinite else { return nil }
        return unit.celsius(fromValue: (displayedValue * 10).rounded() / 10)
    }
}


/// A single button column, not a nested card. The full reading is retained for VoiceOver.
private struct PanelReading: View {
    let label: String
    let title: String
    let value: String?
    let unit: String
    let color: Color
    let page: SidebarPage
    var spokenValue: String? = nil
    @Environment(\.appActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button {
            actions.showMainWindow(page)
        } label: {
            DesignReadout(
                label: title, value: value, unit: unit, size: 22, color: color, fit: .compact)
                .padding(.horizontal, DesignTokens.Spacing.x1)
                .padding(.vertical, DesignTokens.Spacing.x2)
                .frame(minWidth: 0, maxWidth: .infinity)
                .background {
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                        .fill(DesignTokens.Colors.hoverFill)
                        .opacity(hovering ? 1 : 0)
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(
                    DesignTokens.Motion.animation(
                        for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                    value: hovering)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(
            Text(
                verbatim: spokenValue ?? value.map { "\($0) \(unit)" }
                    ?? String(localized: "不可用"))
        )
        .accessibilityHint("打开「\(page.title)」")
    }
}

/// Presets/custom modes leave every segment unselected. Selection and install confirmation still
/// go through PanelState and the main window; this view does not issue hardware commands.
private struct QuickControl: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.appActions) private var actions

    var body: some View {
        let unsupportedReason: String? = if case .unsupported(let reason) = state.controlSupport {
            reason
        } else {
            nil
        }
        let status = unsupportedReason.map { ControlStatus.unavailable(HelperReason.localized($0)) }
            ?? state.status
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            SegmentedControl<FanMode?>(
                String(localized: "风扇模式"), options: options, selection: selection
            )
            .disabled(unsupportedReason != nil || state.helper == .installing || state.isBusy)
            statusLine(status)
        }
    }

    private func statusLine(_ status: ControlStatus) -> some View {
        let title = status.title(presets: draft.presets, curves: state.curves)
        let message = state.message.flatMap { $0.isEmpty ? nil : $0 }
        let failure = status.failureParts
        let detail: String
        let completeDetail: String
        if let failure {
            detail = DisplayText.sentences(failure.suggestion, failure.reason)
            completeDetail = DisplayText.sentences(failure.reason, failure.suggestion)
        } else {
            let fullDetail = message ?? statusDetail(status)
            completeDetail = fullDetail
            if message == nil, let compactDetail = compactStatusDetail(status) {
                detail = compactDetail
            } else {
                detail = fullDetail
            }
        }
        let fullText = "\(title) · \(completeDetail)"
        let dotColor: Color = switch status {
        case .failed: DesignTokens.Colors.statusCritical
        case .unavailable: DesignTokens.Colors.textTertiary
        case .fallback: DesignTokens.Colors.statusAttention
        case _ where message != nil: DesignTokens.Colors.statusAttention
        case .applying, .controlling: DesignTokens.Colors.accent
        case .automatic: DesignTokens.Colors.textTertiary
        }
        var text = AttributedString(title)
        text.font = .system(size: DesignTokens.TypeSize.metadata, weight: .medium)
        text.foregroundColor = DesignTokens.Colors.textPrimary
        text += AttributedString(" · \(detail)")

        return HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(text)
                .font(.system(size: DesignTokens.TypeSize.metadata))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2, reservesSpace: true)
                .truncationMode(.tail)
        }
        // Fallback fonts in custom names or error messages cannot resize the popover.
        .frame(height: 32, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇状态")
        .accessibilityValue(fullText)
        .help(fullText)
    }

    private func statusDetail(_ status: ControlStatus) -> String {
        guard case .automatic = status else {
            return status.detail(presets: draft.presets, curves: state.curves)
        }
        switch state.helper {
        case .notInstalled: return String(localized: "切换模式前需要安装后台助手")
        case .outdated: return String(localized: "需要更新后台助手")
        default: return String(localized: "macOS 根据温度和负载调节风扇")
        }
    }

    private func compactStatusDetail(_ status: ControlStatus) -> String? {
        guard case .controlling(_, let targets) = status, targets.count >= 3 else {
            return nil
        }
        return String(localized: "清晏正在控制 · \(DisplayFormat.compactTargets(targets))")
    }

    private var options: [SegmentedControl<FanMode?>.Option] {
        [SegmentedControl<FanMode?>.Option(String(localized: "自动"), value: .automatic)]
            + BoostLevel.allCases.map {
                SegmentedControl<FanMode?>.Option($0.title, value: .boost($0))
            }
    }

    private var selection: Binding<FanMode?> {
        Binding(
            get: { state.status.highlightedSegment },
            set: { mode in
                guard let mode else { return }
                Task {
                    await state.select(mode, presets: draft.presets)
                    if state.installRequest != nil { actions.showMainWindow(.fanControl) }
                }
            })
    }
}
private struct PanelSectionDivider: View {
    var body: some View {
        HairlineDivider().padding(.vertical, DesignTokens.Spacing.x1)
    }
}

private struct PanelFavoriteReading: Equatable, Identifiable {
    let id: String
    let name: String
    let temperature: String
    let colorTemperature: Double?
}

private struct PanelFavoriteSensorRows: View, @preconcurrency Equatable {
    let items: [PanelFavoriteReading]
    let colorScheme: ColorScheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                PanelFavoriteSensorRow(
                    item: item, colorScheme: colorScheme,
                    showsDivider: item.id != items.first?.id)
                    .equatable()
            }
        }
    }
}

private struct PanelFavoriteSensorRow: View, @preconcurrency Equatable {
    let item: PanelFavoriteReading
    let colorScheme: ColorScheme
    let showsDivider: Bool

    @Environment(\.appActions) private var actions

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.colorScheme == rhs.colorScheme
            && lhs.showsDivider == rhs.showsDivider
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsDivider { HairlineDivider() }
            Button {
                actions.showMainWindow(.sensors)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.name)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(verbatim: item.temperature)
                        .foregroundStyle(
                            item.colorTemperature.flatMap {
                                TemperatureRamp.color(at: $0, scheme: colorScheme)
                            } ?? DesignTokens.Colors.textTertiary)
                        .fixedSize()
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarRowButtonStyle())
            .accessibilityLabel("传感器 \(item.name)")
            .accessibilityValue(item.temperature)
            .accessibilityHint("打开散热页面")
        }
    }
}

private struct PanelTemperatureSeriesCache {
    private var buffer = PanelTrendPointBuffer(capacity: 2)
    private var configuredUnit: String?
    private var configuredSource: PrimaryTemperatureSource?
    private var configuredInterval: TimeInterval?
    private var bucketSize = 1
    private var bucketCount = 0
    private var bucketMinimum: SeriesPoint?
    private var bucketMaximum: SeriesPoint?
    private var firstPoint: SeriesPoint?
    private var latestPoint: SeriesPoint?
    private var segment = 0
    private var latestSourceDate: Date?
    private var lastSourceHadTemperature = false
    private var isConfigured = false

    var points: [SeriesPoint] {
        var result = buffer.elements
        if let firstPoint, result.first?.date != firstPoint.date {
            result.insert(firstPoint, at: 0)
        }
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if result.last?.date != minimum.date { result.append(minimum) }
                if result.last?.date != maximum.date { result.append(maximum) }
            } else {
                if result.last?.date != maximum.date { result.append(maximum) }
                if result.last?.date != minimum.date { result.append(minimum) }
            }
        } else if let minimum = bucketMinimum {
            if result.last?.date != minimum.date { result.append(minimum) }
        } else if let maximum = bucketMaximum {
            if result.last?.date != maximum.date { result.append(maximum) }
        }
        if let latestPoint, result.last?.date != latestPoint.date {
            result.append(latestPoint)
        }
        return result
    }

    var pointCount: Int {
        var count = buffer.count
        var lastDate = buffer.last?.date ?? firstPoint?.date
        if let firstPoint, buffer.first?.date != firstPoint.date { count += 1 }
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if lastDate != minimum.date { count += 1; lastDate = minimum.date }
                if lastDate != maximum.date { count += 1; lastDate = maximum.date }
            } else {
                if lastDate != maximum.date { count += 1; lastDate = maximum.date }
                if lastDate != minimum.date { count += 1; lastDate = minimum.date }
            }
        } else if let minimum = bucketMinimum {
            if lastDate != minimum.date { count += 1; lastDate = minimum.date }
        } else if let maximum = bucketMaximum {
            if lastDate != maximum.date { count += 1; lastDate = maximum.date }
        }
        if let latestPoint, lastDate != latestPoint.date { count += 1 }
        return count
    }

    var firstPointDate: Date? {
        firstPoint?.date ?? buffer.first?.date ?? bucketMinimum?.date
            ?? bucketMaximum?.date ?? latestPoint?.date
    }

    mutating func update(
        history: TelemetryHistory, unit: TemperatureUnit, maximumPointCount: Int
    ) {
        let maximumPointCount = max(2, maximumPointCount)
        guard let latest = history.latest else {
            reset(
                maximumPointCount: maximumPointCount, unit: unit, source: nil,
                interval: history.intervalSeconds)
            return
        }
        let source = latest.temperatureSource
        let cutoff = latest.date.addingTimeInterval(-30 * 60)
        let mustRebuild = !isConfigured
            || configuredUnit != unit.rawValue
            || configuredSource != source
            || configuredInterval != history.intervalSeconds
            || buffer.capacity != maximumPointCount
            || latestSourceDate.map { $0 > latest.date || $0 < cutoff } == true

        if mustRebuild {
            reset(
                maximumPointCount: maximumPointCount, unit: unit, source: source,
                interval: history.intervalSeconds)
            append(
                history.samples(since: cutoff), source: source, unit: unit,
                interval: history.intervalSeconds)
        } else if let latestSourceDate {
            append(
                history.samples(since: max(cutoff, latestSourceDate)),
                source: source, unit: unit, interval: history.intervalSeconds)
        } else {
            append(
                history.samples(since: cutoff), source: source, unit: unit,
                interval: history.intervalSeconds)
        }
        buffer.removePoints(before: cutoff)
        if let firstPoint, firstPoint.date < cutoff { self.firstPoint = nil }
        if let bucketMinimum, bucketMinimum.date < cutoff { self.bucketMinimum = nil }
        if let bucketMaximum, bucketMaximum.date < cutoff { self.bucketMaximum = nil }
        if let latestPoint, latestPoint.date < cutoff { self.latestPoint = nil }
    }

    private mutating func reset(
        maximumPointCount: Int, unit: TemperatureUnit, source: PrimaryTemperatureSource?,
        interval: TimeInterval
    ) {
        buffer = PanelTrendPointBuffer(capacity: maximumPointCount)
        configuredUnit = unit.rawValue
        configuredSource = source
        configuredInterval = interval
        let safeInterval = interval.isFinite && interval > 0 ? interval : 1
        let estimatedCount = min(30 * 60 / safeInterval + 1, 1_000_000)
        let bucketBudget = max(1, maximumPointCount / 2)
        bucketSize = max(1, Int((estimatedCount / Double(bucketBudget)).rounded(.up)))
        bucketCount = 0
        bucketMinimum = nil
        bucketMaximum = nil
        firstPoint = nil
        latestPoint = nil
        segment = 0
        latestSourceDate = nil
        lastSourceHadTemperature = false
        isConfigured = true
    }

    private mutating func append(
        _ samples: [TelemetrySample], source: PrimaryTemperatureSource, unit: TemperatureUnit,
        interval: TimeInterval
    ) {
        for sample in samples where latestSourceDate.map({ sample.date > $0 }) ?? true {
            append(sample, source: source, unit: unit, interval: interval)
        }
    }

    private mutating func append(
        _ sample: TelemetrySample, source: PrimaryTemperatureSource, unit: TemperatureUnit,
        interval: TimeInterval
    ) {
        let maximumGap = max(interval * 2, 4)
        let gap = latestSourceDate.map {
            sample.date.timeIntervalSince($0) > maximumGap
        } ?? false
        guard sample.temperatureSource == source,
            let celsius = sample.temperature, celsius.isFinite
        else {
            finishBucket(preservingLatest: true)
            latestPoint = nil
            latestSourceDate = sample.date
            lastSourceHadTemperature = false
            return
        }
        let value = unit.value(fromCelsius: celsius)
        guard value.isFinite else {
            finishBucket(preservingLatest: true)
            latestPoint = nil
            latestSourceDate = sample.date
            lastSourceHadTemperature = false
            return
        }
        if !lastSourceHadTemperature || gap {
            if lastSourceHadTemperature { finishBucket(preservingLatest: true) }
            if latestSourceDate != nil { segment += 1 }
        }

        let point = SeriesPoint(date: sample.date, value: value, segment: segment)
        if firstPoint == nil { firstPoint = point }
        latestPoint = point
        if bucketMinimum.map({ value < $0.value }) ?? true { bucketMinimum = point }
        if bucketMaximum.map({ value > $0.value }) ?? true { bucketMaximum = point }
        bucketCount += 1
        if bucketCount >= bucketSize { finishBucket(preservingLatest: false) }
        latestSourceDate = sample.date
        lastSourceHadTemperature = true
    }

    private mutating func finishBucket(preservingLatest: Bool) {
        var lastDate = buffer.last?.date
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if lastDate != minimum.date {
                    buffer.append(minimum)
                    lastDate = minimum.date
                }
                if lastDate != maximum.date {
                    buffer.append(maximum)
                    lastDate = maximum.date
                }
            } else {
                if lastDate != maximum.date {
                    buffer.append(maximum)
                    lastDate = maximum.date
                }
                if lastDate != minimum.date {
                    buffer.append(minimum)
                    lastDate = minimum.date
                }
            }
        } else if let minimum = bucketMinimum {
            if lastDate != minimum.date {
                buffer.append(minimum)
                lastDate = minimum.date
            }
        } else if let maximum = bucketMaximum {
            if lastDate != maximum.date {
                buffer.append(maximum)
                lastDate = maximum.date
            }
        }
        if preservingLatest, let latestPoint, lastDate != latestPoint.date {
            buffer.append(latestPoint)
        }
        bucketCount = 0
        bucketMinimum = nil
        bucketMaximum = nil
    }
}

private struct PanelTrendPointBuffer {
    private var storage: [SeriesPoint?]
    private var head = 0
    private(set) var count = 0
    let capacity: Int

    init(capacity: Int) {
        let capacity = max(2, capacity)
        self.capacity = capacity
        storage = Array(repeating: nil, count: capacity)
    }

    var first: SeriesPoint? {
        guard count > 0 else { return nil }
        return storage[head]
    }
    var last: SeriesPoint? {
        guard count > 0 else { return nil }
        return storage[(head + count - 1) % capacity]
    }

    var elements: [SeriesPoint] {
        var result: [SeriesPoint] = []
        result.reserveCapacity(count)
        for offset in 0..<count {
            if let point = storage[(head + offset) % capacity] { result.append(point) }
        }
        return result
    }

    mutating func append(_ point: SeriesPoint) {
        if count < capacity {
            storage[(head + count) % capacity] = point
            count += 1
        } else {
            storage[head] = point
            head = (head + 1) % capacity
        }
    }

    mutating func replaceLast(_ point: SeriesPoint) {
        guard count > 0 else {
            append(point)
            return
        }
        storage[(head + count - 1) % capacity] = point
    }

    mutating func removePoints(before cutoff: Date) {
        while let first, first.date < cutoff {
            storage[head] = nil
            head = (head + 1) % capacity
            count -= 1
        }
    }
}
