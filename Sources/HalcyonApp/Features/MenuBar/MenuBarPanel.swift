import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// A compact instrument strip. Automation labels and control routing stay stable across layouts.
struct MenuBarPanel: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.appActions) private var actions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval
    private let dailyToolsInitialStates: [DailyTool: DailyToolState]?

    init(dailyToolsInitialStates: [DailyTool: DailyToolState]? = nil) {
        self.dailyToolsInitialStates = dailyToolsInitialStates
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            PanelHeader(
                statusAssessmentUpdates: model.statusAssessmentUpdates,
                snapshotUpdates: state.snapshotUpdates)
            PanelReadoutStrip(snapshotUpdates: state.snapshotUpdates, unit: unit)
            PanelTemperatureTrend(
                historyUpdates: model.historyUpdates, unit: unit,
                isPanelVisible: model.popoverVisible, colorScheme: colorScheme)
            if model.isEnabled(.sensors), !preferences.favoriteSensorIDs.isEmpty {
                PanelFavoriteSensors(
                    snapshotUpdates: state.snapshotUpdates,
                    historyUpdates: model.historyUpdates,
                    favoriteIDs: preferences.favoriteSensorIDs, unit: unit, colorScheme: colorScheme)
            }
            if model.isEnabled(.fanControl) {
                HairlineDivider()
                QuickControl()
            }
            DailyToolsCompactEntry(
                isModuleEnabled: model.isEnabled(.dailyTools), initialStates: dailyToolsInitialStates)
            HairlineDivider()
            footer
        }
        .padding(DesignTokens.Spacing.x4_5)
        .frame(width: 340)
        .background {
            DesignTokens.Colors.surface
                .overlay(alignment: .top) {
                    PanelStatusGlow(updates: model.statusAssessmentUpdates, height: 260)
                }
        }
        .clipped()
        .tint(DesignTokens.Colors.accent)
        .environment(\.surfaceIsActive, surfaceIsActive && model.popoverVisible)
        .environment(\.readingInterval, samplingInterval.seconds)
    }

    /// Downsample only after gap detection, keeping both ends of the actual sampled span exact.
    static func temperaturePoints(in history: TelemetryHistory, unit: TemperatureUnit)
        -> [SeriesPoint]
    {
        guard let end = history.latest?.date else { return [] }
        let source = TelemetryHistory.series(
            history.samples(since: end.addingTimeInterval(-30 * 60)),
            maximumGap: max(history.intervalSeconds * 2, 4)
        ) { $0.temperature.map(unit.value(fromCelsius:)) }
        var points = TelemetryHistory.downsample(source, maximumCount: 160)
        if let first = source.first, !points.isEmpty {
            points[0] = first
        }
        if let latest = source.last, !points.isEmpty {
            points[points.count - 1] = latest
        }
        return points
    }

    static func highestTemperature(in snapshot: HardwareSnapshot?) -> TemperatureReading? {
        var highest = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        for sensor in snapshot?.sensors ?? [] where sensor.celsius.isFinite {
            if sensor.celsius > (highest?.celsius ?? -.infinity) {
                highest = TemperatureReading(label: sensor.name, celsius: sensor.celsius)
            }
        }
        return highest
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

private struct PanelStatusGlow: View {
    @ObservedObject var updates: SampledValue<StatusWordAssessment?>
    let height: CGFloat

    var body: some View {
        let assessment = updates.value
        AmbientGlow(
            color: PanelStatusAppearance.color(for: assessment),
            state: assessment?.title ?? "", height: height)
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
                .help(reason)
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
        let reading = MenuBarPanel.highestTemperature(in: snapshot)
        let celsius = reading?.celsius
        let cpu = snapshot?.cpuUsage.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let rpm = snapshot?.fanList.compactMap {
            $0.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }.max()
        let fanDetails = fanDescription(snapshot)
        return HStack(alignment: .center, spacing: 0) {
            PanelReading(
                label: String(localized: "温度"), title: String(localized: "最高温度"),
                value: celsius.map {
                    DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: 0)
                },
                unit: unit.symbol,
                color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary,
                page: .sensors
            )
            .help(reading?.label ?? String(localized: "不可用"))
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

    var body: some View {
        let history = historyUpdates.value
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let points = MenuBarPanel.temperaturePoints(in: history, unit: unit)
        let celsius = history.latest?.temperature.flatMap { $0.isFinite ? $0 : nil }
        let span = end.timeIntervalSince(max(start, points.first?.date ?? end))
        let duration = MenuBarPanel.durationLabel(for: span)
        let caption =
            points.isEmpty
            ? String(localized: "暂无数据")
            : String(
                localized: "主温度 \(DisplayFormat.temperature(celsius, unit: unit)) · 近 \(duration)")
        return VStack(spacing: 4) {
            Sparkline(
                points: points, domain: start...end,
                tint: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary,
                minimumSpan: unit == .celsius ? 3 : 5.4, lineWidth: 1.75, fitsDataSpan: true
            )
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
        .help(String(localized: "主温度在已采样时段内的变化，最长显示 30 分钟。"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("主温度变化")
        .accessibilityValue(caption)
    }
}

private struct PanelFavoriteSensors: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let favoriteIDs: [String]
    let unit: TemperatureUnit
    let colorScheme: ColorScheme
    @Environment(\.appActions) private var actions

    var body: some View {
        let items = KeySensorSelection.items(
            sensors: snapshotUpdates.value?.sensors ?? [], favoriteIDs: favoriteIDs,
            catalog: historyUpdates.value.sensorCatalog)
        return VStack(spacing: 0) {
            ForEach(items) { item in
                HairlineDivider()
                let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                Button {
                    actions.showMainWindow(.sensors)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: item.name)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text(verbatim: DisplayFormat.temperature(celsius, unit: unit))
                            .monospacedDigit()
                            .foregroundStyle(
                                celsius.flatMap {
                                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                                }
                                    ?? DesignTokens.Colors.textTertiary
                            )
                            .fixedSize()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SidebarRowButtonStyle())
                .accessibilityLabel("传感器 \(item.name)")
                .accessibilityValue(DisplayFormat.temperature(celsius, unit: unit))
                .accessibilityHint("打开散热页面")
            }
        }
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
