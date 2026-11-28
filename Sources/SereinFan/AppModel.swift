import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

enum SidebarPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case performance
    case sensors
    case batteryPower
    case fanControl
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
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }

    /// Semantic page color retained while the remaining page call sites migrate to design tokens.
    var tint: Color {
        switch self {
        case .overview: DesignTokens.Colors.accent
        case .performance: DesignTokens.Colors.cpu
        case .sensors: DesignTokens.Colors.textSecondary
        case .batteryPower: DesignTokens.Colors.power
        case .fanControl: DesignTokens.Colors.fan1
        case .settings, .help: DesignTokens.Colors.textPrimary
        }
    }

    /// The module that can hide this page; nil for pages that are always shown.
    var module: AppModule? {
        switch self {
        case .performance: .performance
        case .sensors: .sensors
        case .batteryPower: .batteryPower
        case .fanControl: .fanControl
        case .overview, .settings, .help: nil
        }
    }
}

extension AppModule {
    /// Planned modules retain their settings metadata, but have no navigable page.
    var page: SidebarPage? {
        switch self {
        case .performance: .performance
        case .sensors: .sensors
        case .batteryPower: .batteryPower
        case .fanControl: .fanControl
        case .spaceLens, .dailyTools: nil
        }
    }

    var title: String {
        switch self {
        case .performance: SidebarPage.performance.title
        case .sensors: SidebarPage.sensors.title
        case .batteryPower: SidebarPage.batteryPower.title
        case .fanControl: SidebarPage.fanControl.title
        case .spaceLens: String(localized: "空间透镜")
        case .dailyTools: String(localized: "日常工具")
        }
    }

    var symbol: String {
        switch self {
        case .performance: SidebarPage.performance.symbol
        case .sensors: SidebarPage.sensors.symbol
        case .batteryPower: SidebarPage.batteryPower.symbol
        case .fanControl: SidebarPage.fanControl.symbol
        case .spaceLens: "internaldrive"
        case .dailyTools: "wrench.and.screwdriver"
        }
    }
}

/// Main navigation only. Settings and help remain fixed in the sidebar footer.
enum SidebarSection: CaseIterable, Identifiable {
    case home, monitoring, control

    var id: Self { self }

    var title: String? {
        switch self {
        case .monitoring: String(localized: "监测")
        case .control: String(localized: "控制")
        case .home: nil
        }
    }

    var pages: [SidebarPage] {
        switch self {
        case .home: [.overview]
        case .monitoring: [.performance, .sensors, .batteryPower]
        case .control: [.fanControl]
        }
    }
}

/// Navigation, visibility, enabled modules and telemetry history shared by the window and the
/// menu-bar panel.
@MainActor
final class AppModel: ObservableObject {
    @Published var selection: SidebarPage = .overview
    @Published private(set) var history: TelemetryHistory
    /// Overview and menu-bar status word (清晏／微澜／风起), re-evaluated on every recorded sample.
    @Published private(set) var statusAssessment: StatusWordAssessment?
    @Published private(set) var enabledModules: Set<AppModule>
    @Published var mainWindowVisible = false
    @Published var popoverVisible = false
    @Published var showOnboarding = false

    init(settings: AppSettings) {
        history = TelemetryHistory(
            historyMinutes: settings.historyLength.rawValue,
            intervalSeconds: settings.samplingInterval.seconds)
        enabledModules = settings.enabledModules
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
        enabledModules = modules
        if !isVisible(selection) { selection = .overview }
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

    func record(_ snapshot: HardwareSnapshot) {
        history.record(snapshot)
        statusAssessment = StatusWordCalculator.evaluate(
            snapshot: snapshot, history: history, previous: statusAssessment)
    }

    func configureHistory(_ settings: AppSettings) {
        history.configure(
            historyMinutes: settings.historyLength.rawValue,
            intervalSeconds: settings.samplingInterval.seconds)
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
