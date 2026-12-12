import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// A compact instrument strip. Automation labels and control routing stay stable across layouts.
struct MenuBarPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var state: PanelState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval
    @State private var revealed = true
    @State private var frozen: PanelFrozenSources?
    private let dailyToolsInitialStates: [DailyTool: DailyToolState]?

    init(dailyToolsInitialStates: [DailyTool: DailyToolState]? = nil) {
        self.dailyToolsInitialStates = dailyToolsInitialStates
    }

    var body: some View {
        MenuBarPanelContent(
            snapshotUpdates: frozen?.snapshot ?? state.snapshotUpdates,
            historyUpdates: frozen?.history ?? model.historyUpdates,
            statusAssessmentUpdates: frozen?.statusAssessment ?? model.statusAssessmentUpdates,
            sensorsEnabled: model.isEnabled(.sensors),
            fanControlEnabled: model.isEnabled(.fanControl),
            dailyToolsEnabled: model.isEnabled(.dailyTools),
            extensionsEnabled: model.isEnabled(.extensions),
            favoriteSensorIDs: preferences.favoriteSensorIDs,
            unit: unit,
            colorScheme: colorScheme,
            revealed: revealed,
            popoverVisible: model.popoverVisible,
            dailyToolsInitialStates: dailyToolsInitialStates,
            openFanSettings: { model.openSettings(.fanControl) }
        )
        .equatable()
        .frame(width: 340)
        .tint(DesignTokens.Colors.accent)
        .environment(\.surfaceIsActive, surfaceIsActive && model.popoverVisible)
        .environment(\.readingInterval, samplingInterval.seconds)
        // A live host built before its first open (the real popover) starts at rest, so the
        // first open plays the same entrance as every later one. Offscreen hosts are either
        // already visible or inactive and keep their content shown.
        .onAppear {
            if surfaceIsActive && !model.popoverVisible { rest() }
        }
        .onChange(of: model.popoverVisible) { visible in
            if visible {
                frozen = nil
                revealed = true
            } else {
                rest()
            }
        }
    }

    /// Hidden: reset the entrance at once and pin the data sources, so the 2-second samples
    /// stop invalidating views nobody can see. Opening swaps the live sources back in.
    private func rest() {
        let sources = PanelFrozenSources(
            snapshot: SampledValue(state.snapshotUpdates.value),
            history: SampledValue(model.historyUpdates.value),
            statusAssessment: SampledValue(model.statusAssessmentUpdates.value))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            frozen = sources
            revealed = false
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
}

private struct PanelFrozenSources {
    let snapshot: SampledValue<HardwareSnapshot?>
    let history: SampledValue<TelemetryHistory>
    let statusAssessment: SampledValue<StatusWordAssessment?>
}

private struct MenuBarPanelContent: View, @preconcurrency Equatable {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let sensorsEnabled: Bool
    let fanControlEnabled: Bool
    let dailyToolsEnabled: Bool
    let extensionsEnabled: Bool
    let favoriteSensorIDs: [String]
    let unit: TemperatureUnit
    let colorScheme: ColorScheme
    let revealed: Bool
    let popoverVisible: Bool
    let dailyToolsInitialStates: [DailyTool: DailyToolState]?
    let openFanSettings: @MainActor () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        ObjectIdentifier(lhs.snapshotUpdates) == ObjectIdentifier(rhs.snapshotUpdates)
            && ObjectIdentifier(lhs.historyUpdates) == ObjectIdentifier(rhs.historyUpdates)
            && ObjectIdentifier(lhs.statusAssessmentUpdates)
                == ObjectIdentifier(rhs.statusAssessmentUpdates)
            && lhs.sensorsEnabled == rhs.sensorsEnabled
            && lhs.fanControlEnabled == rhs.fanControlEnabled
            && lhs.dailyToolsEnabled == rhs.dailyToolsEnabled
            && lhs.extensionsEnabled == rhs.extensionsEnabled
            && lhs.favoriteSensorIDs == rhs.favoriteSensorIDs
            && lhs.unit == rhs.unit
            && lhs.colorScheme == rhs.colorScheme
            && lhs.revealed == rhs.revealed
            && lhs.popoverVisible == rhs.popoverVisible
    }

    @Environment(\.surfaceIsActive) private var surfaceIsActive

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionEntrance(revealed: revealed, order: 0) {
                PanelHeader(
                    statusAssessmentUpdates: statusAssessmentUpdates,
                    snapshotUpdates: snapshotUpdates)
            }

            PanelSectionDivider()

            PanelSectionEntrance(revealed: revealed, order: 1) {
                PanelReadoutStrip(snapshotUpdates: snapshotUpdates, unit: unit)
            }

            PanelSectionDivider()

            PanelSectionEntrance(revealed: revealed, order: 2) {
                PanelTemperatureTrend(
                    historyUpdates: historyUpdates, unit: unit,
                    isPanelVisible: popoverVisible && surfaceIsActive,
                    colorScheme: colorScheme)
            }

            if sensorsEnabled, !favoriteSensorIDs.isEmpty {
                PanelSectionDivider()
                PanelSectionEntrance(revealed: revealed, order: 3) {
                    PanelFavoriteSensors(
                        snapshotUpdates: snapshotUpdates,
                        historyUpdates: historyUpdates,
                        favoriteIDs: favoriteSensorIDs, unit: unit, colorScheme: colorScheme)
                }
            }

            if extensionsEnabled {
                PanelSectionEntrance(revealed: revealed, order: 3) {
                    MenuBarExtensionsSection()
                }
            }

            if fanControlEnabled { PanelSectionDivider() }
            PanelSectionEntrance(revealed: revealed, order: 4) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    if fanControlEnabled {
                        QuickControl(openFanSettings: openFanSettings)
                    }
                    DailyToolsCompactEntry(
                        isModuleEnabled: dailyToolsEnabled, initialStates: dailyToolsInitialStates)
                }
            }

            PanelSectionDivider()
            PanelSectionEntrance(revealed: revealed, order: 5) {
                PanelFooter()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 340)
        .background {
            Rectangle()
                .fill(DesignTokens.Colors.floatingSurface)
                .overlay(alignment: .top) {
                    PanelGlowEntrance(
                        statusAssessmentUpdates: statusAssessmentUpdates,
                        revealed: revealed)
                }
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(DesignTokens.Colors.edgeHighlight)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
        }
    }
}

private struct PanelFooter: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.appActions) private var actions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            Button {
                actions.showMainWindow(nil)
            } label: {
                Label {
                    Text("显示主窗口")
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                }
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
                Label {
                    Text("退出清晏")
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .accessibilityLabel("退出清晏")
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .buttonStyle(PanelRowButtonStyle(horizontalBleed: 6, verticalBleed: 4))
    }
}

struct PanelSectionDivider: View {
    var body: some View {
        HairlineDivider().padding(.vertical, DesignTokens.Spacing.x2)
    }
}
