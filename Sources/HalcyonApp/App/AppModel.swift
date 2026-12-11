import Combine
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

enum SidebarPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case performance
    case sensors
    case batteryPower
    case fanControl
    case sweep
    case dailyTools
    case extensions
    case settings
    case help

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: String(localized: "概览")
        case .performance: String(localized: "性能")
        case .sensors: String(localized: "散热")
        case .batteryPower: String(localized: "电源")
        case .fanControl: String(localized: "折扇")
        case .sweep: String(localized: "拂尘")
        case .dailyTools: String(localized: "日常工具")
        case .extensions: String(localized: "扩展")
        case .settings: String(localized: "设置")
        case .help: String(localized: "帮助")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .performance: "cpu"
        case .sensors: "thermometer.medium"
        case .batteryPower: "bolt.batteryblock"
        case .fanControl: "fanblades"
        case .sweep: "internaldrive"
        case .dailyTools: "wrench.and.screwdriver"
        case .extensions: "puzzlepiece.extension"
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }

    /// The module that can hide this page; nil for pages that are always shown.
    var module: AppModule? {
        switch self {
        case .performance: .performance
        case .sensors: .sensors
        case .batteryPower: .batteryPower
        case .fanControl: .fanControl
        case .sweep: .sweep
        case .dailyTools: .dailyTools
        case .extensions: .extensions
        case .overview, .settings, .help: nil
        }
    }
}

extension AppModule {
    /// Every registered module has a destination, even when its backend is unavailable.
    var page: SidebarPage {
        switch self {
        case .performance: .performance
        case .sensors: .sensors
        case .batteryPower: .batteryPower
        case .fanControl: .fanControl
        case .sweep: .sweep
        case .dailyTools: .dailyTools
        case .extensions: .extensions
        }
    }

    var title: String {
        switch self {
        case .performance: SidebarPage.performance.title
        case .sensors: SidebarPage.sensors.title
        case .batteryPower: SidebarPage.batteryPower.title
        case .fanControl: SidebarPage.fanControl.title
        case .sweep: String(localized: "拂尘")
        case .dailyTools: String(localized: "日常工具")
        case .extensions: SidebarPage.extensions.title
        }
    }

    var symbol: String {
        switch self {
        case .performance: SidebarPage.performance.symbol
        case .sensors: SidebarPage.sensors.symbol
        case .batteryPower: SidebarPage.batteryPower.symbol
        case .fanControl: SidebarPage.fanControl.symbol
        case .sweep: "internaldrive"
        case .dailyTools: "wrench.and.screwdriver"
        case .extensions: SidebarPage.extensions.symbol
        }
    }
}

/// Main navigation only. Settings and help remain fixed in the sidebar footer.
enum SidebarSection: CaseIterable, Identifiable {
    case home, monitoring, control, tools

    var id: Self { self }

    var title: String? {
        switch self {
        case .monitoring: String(localized: "监测")
        case .control: String(localized: "控制")
        case .tools: String(localized: "工具")
        case .home: nil
        }
    }

    var pages: [SidebarPage] {
        switch self {
        case .home: [.overview]
        case .monitoring: [.performance, .sensors, .batteryPower]
        case .control: [.fanControl]
        case .tools: [.sweep, .dailyTools, .extensions]
        }
    }
}

/// Coverage of the latest accepted snapshot, or the first full read currently in flight.
enum RawSMCReadState: Equatable {
    case notRequested
    case reading
    case completed
}

/// Navigation, visibility, enabled modules and telemetry history shared by the window and the
/// menu-bar panel.
@MainActor
final class AppModel: ObservableObject {
    @Published var selection: SidebarPage = .overview
    @Published private(set) var settingsCategory: SettingsCategory = .general
    let historyUpdates: SampledValue<TelemetryHistory>
    @Published private(set) var longHistoryEnabled: Bool
    @Published private(set) var longHistorySaveFailed = false
    @Published private(set) var historyArchiveRevision: UInt64 = 0
    let statusAssessmentUpdates = SampledValue<StatusWordAssessment?>(nil)
    let rawSMCReadUpdates = SampledValue<RawSMCReadState>(.notRequested)
    private(set) var sweepModel = SweepViewModel()

    var history: TelemetryHistory { _read { yield historyUpdates.value } }
    var statusAssessment: StatusWordAssessment? { statusAssessmentUpdates.value }
    /// Completed means a full read was attempted for the latest accepted sample, not that it returned keys.
    var rawSMCReadState: RawSMCReadState { rawSMCReadUpdates.value }
    @Published private(set) var enabledModules: Set<AppModule>
    @Published var mainWindowVisible = false
    /// 主窗口已打开（可能被遮挡或最小化）。关闭时卸载详情页，否则每次采样都会继续重算并布局
    /// 最后停留的页面；遮挡与最小化不卸载，以免回到窗口时先看到空白页。
    @Published var mainWindowIsOpen = false {
        didSet {
            if oldValue && !mainWindowIsOpen { discardSweepSession() }
            if !mainWindowIsOpen, mainWindowVisible { mainWindowVisible = false }
        }
    }
    @Published var popoverVisible = false
    @Published var showOnboarding = false

    private var latestSnapshot: HardwareSnapshot?
    private var fanControlStatus: ControlStatus = .automatic
    private var fanControlObservation: AnyCancellable?
    private let telemetryArchiveDirectory: URL?
    private var telemetryArchive: TelemetryArchive?

    init(settings: AppSettings, telemetryArchiveDirectory: URL? = TelemetryArchive.directory) {
        historyUpdates = SampledValue(
            TelemetryHistory(
                historyMinutes: settings.historyLength.rawValue,
                intervalSeconds: settings.samplingInterval.seconds))
        longHistoryEnabled = settings.longHistoryEnabled
        enabledModules = settings.enabledModules
        self.telemetryArchiveDirectory = telemetryArchiveDirectory
        telemetryArchive = telemetryArchiveDirectory.map { TelemetryArchive(directory: $0) }
    }

    func selectSettingsCategory(_ category: SettingsCategory) {
        if settingsCategory != category { settingsCategory = category }
    }

    func openSettings(_ category: SettingsCategory) {
        selectSettingsCategory(category)
        if selection != .settings { selection = .settings }
    }

    func updateMainWindowActivity(
        appHidden: Bool, orderedIn: Bool, miniaturized: Bool, occluded: Bool
    ) {
        let visible = mainWindowIsOpen && !appHidden && orderedIn && !miniaturized && !occluded
        if mainWindowVisible != visible { mainWindowVisible = visible }
    }

    /// Raw SMC temperature keys cost extra reads; sample them only while they are on screen.
    var wantsRawSensors: Bool { mainWindowVisible && selection == .sensors }

    func isEnabled(_ module: AppModule) -> Bool { enabledModules.contains(module) }

    /// Pages without a module (overview, settings, help) are always visible.
    func isVisible(_ page: SidebarPage) -> Bool {
        guard let module = page.module else { return true }
        return isEnabled(module)
    }

    /// Adopts the saved module set; a page whose module was turned off gives way to the overview.
    func applyModules(_ modules: Set<AppModule>) {
        guard modules != enabledModules else { return }
        if enabledModules.contains(.sweep), !modules.contains(.sweep) { discardSweepSession() }
        enabledModules = modules
        if !isVisible(selection) { selection = .overview }
    }

    private func discardSweepSession() {
        sweepModel.discardSession()
        if !sweepModel.hasBatchState {
            sweepModel = SweepViewModel()
        }
    }

    /// Saves one module's switch and applies it at once. Turning Fan Control off must first go
    /// through `PanelState.prepareForModuleOff`.
    func setModuleEnabled(_ module: AppModule, _ enabled: Bool, defaults: UserDefaults = .standard)
    {
        defaults.set(enabled, forKey: SettingsKey.moduleEnabled(module))
        var modules = enabledModules
        if enabled {
            modules.insert(module)
        } else {
            modules.remove(module)
        }
        applyModules(modules)
    }

    func observeFanControl(_ state: PanelState) {
        guard fanControlObservation == nil else { return }
        fanControlObservation = state.$status
            .map { status -> ControlStatus in
                switch status {
                case .failed, .fallback: status
                default: .automatic
                }
            }
            .removeDuplicates()
            .sink { [weak self] status in
                // PanelState is main-actor isolated, including all of its status writes.
                MainActor.assumeIsolated {
                    guard let self, self.fanControlStatus != status else { return }
                    self.fanControlStatus = status
                    self.updateStatusAssessment()
                }
            }
    }

    /// Call before awaiting the sampler. A previous full result stays valid until superseded.
    func beginSample(includingRawSMC: Bool) {
        guard rawSMCReadState != .completed else { return }
        updateRawSMCState(includingRawSMC ? .reading : .notRequested)
    }

    func record(_ snapshot: HardwareSnapshot) {
        record(snapshot, includedRawSMC: false)
    }

    func record(_ snapshot: HardwareSnapshot, includedRawSMC: Bool) {
        notifyLegacyObservers()
        historyUpdates.modify { $0.record(snapshot) }
        latestSnapshot = snapshot
        updateStatusAssessment(acceptingSample: true)
        updateRawSMCState(includedRawSMC ? .completed : .notRequested, notifyLegacy: false)
    }

    func configureHistory(_ settings: AppSettings) {
        let minutes = settings.historyLength.rawValue
        let interval = settings.samplingInterval.seconds
        if longHistoryEnabled != settings.longHistoryEnabled {
            longHistoryEnabled = settings.longHistoryEnabled
            historyArchiveRevision &+= 1
            if settings.longHistoryEnabled {
                telemetryArchive = telemetryArchiveDirectory.map { TelemetryArchive(directory: $0) }
                longHistorySaveFailed = false
            }
        }
        guard history.historyMinutes != minutes || history.intervalSeconds != interval else {
            return
        }
        notifyLegacyObservers()
        historyUpdates.modify { $0.configure(historyMinutes: minutes, intervalSeconds: interval) }
    }

    /// Records only while opted in. A storage failure stops future writes until the user
    /// re-enables saving or clears the archive.
    func archiveLatestTelemetry() async {
        guard longHistoryEnabled, !longHistorySaveFailed, let sample = history.latest,
            let telemetryArchive
        else { return }
        if await telemetryArchive.record(sample) == .failed, !longHistorySaveFailed {
            longHistorySaveFailed = true
        }
    }

    func archivedTelemetry(since start: Date, before end: Date) async throws
        -> [TelemetryArchivePoint]
    {
        guard let telemetryArchive else { throw CocoaError(.fileNoSuchFile) }
        let revision = historyArchiveRevision
        let samples = try await telemetryArchive.samples(since: start, before: end)
        return historyArchiveRevision == revision ? samples : []
    }

    @discardableResult
    func clearArchivedTelemetry() async throws -> TelemetryArchiveClearResult {
        guard let directory = telemetryArchiveDirectory, let telemetryArchive else {
            throw CocoaError(.fileNoSuchFile)
        }
        let result = try await telemetryArchive.moveToTrash()
        guard self.telemetryArchive === telemetryArchive else { return result }
        self.telemetryArchive = TelemetryArchive(directory: directory)
        longHistorySaveFailed = false
        historyArchiveRevision &+= 1
        return result
    }

    private func updateStatusAssessment(acceptingSample: Bool = false) {
        let previous = statusAssessment
        let next: StatusWordAssessment?
        if let latestSnapshot {
            let assessment = StatusWordCalculator.evaluate(
                snapshot: latestSnapshot, history: history, previous: previous,
                fanControlStatus: fanControlStatus)
            if !acceptingSample, previous?.recoveryStartedAt == nil,
                assessment.recoveryStartedAt != nil
            {
                // The last sample may predate the hand-back. Only a new sample starts recovery.
                next = .init(word: assessment.word, holdsClearUntilStable: true)
            } else {
                next = assessment
            }
        } else if let word = StatusWordCalculator.fanControlWord(fanControlStatus) {
            next = .init(
                word: word,
                holdsClearUntilStable: word.level >= .elevated
                    || previous?.holdsClearUntilStable == true)
        } else if previous?.holdsClearUntilStable == true {
            next = .init(
                word: .attention(reason: String(localized: "异常信号已消退，正在确认状态稳定。")),
                holdsClearUntilStable: true)
        } else {
            next = nil
        }
        guard next != previous else { return }
        if !acceptingSample { notifyLegacyObservers() }
        statusAssessmentUpdates.update(to: next)
    }

    private func updateRawSMCState(_ next: RawSMCReadState, notifyLegacy: Bool = true) {
        guard next != rawSMCReadState else { return }
        if notifyLegacy { notifyLegacyObservers() }
        rawSMCReadUpdates.update(to: next)
    }

    private func notifyLegacyObservers() {
        // On macOS 14+ SwiftUI tracks reads of the individual values; on 13 the old getters
        // still refresh via the original EnvironmentObject subscription.
        if #unavailable(macOS 14) { objectWillChange.send() }
    }
}

/// App-level commands; fan modes go through `PanelState` directly.
struct AppActions {
    var showMainWindow: @MainActor (SidebarPage?) -> Void = { _ in }
    var quit: @MainActor () -> Void = {}
}

private struct AppActionsKey: EnvironmentKey {
    static var defaultValue: AppActions { AppActions() }
}

extension EnvironmentValues {
    var appActions: AppActions {
        get { self[AppActionsKey.self] }
        set { self[AppActionsKey.self] = newValue }
    }
}
