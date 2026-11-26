import MistCore
import SwiftUI

enum SidebarPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case sensors
    case power
    case system
    case fanControl
    case settings
    case help

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: String(localized: "概览")
        case .sensors: String(localized: "传感器")
        case .power: String(localized: "功耗与电池")
        case .system: String(localized: "系统")
        case .fanControl: String(localized: "风扇控制")
        case .settings: String(localized: "设置")
        case .help: String(localized: "帮助")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .sensors: "thermometer.medium"
        case .power: "bolt"
        case .system: "cpu"
        case .fanControl: "fanblades"
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }
}

/// Navigation, visibility and telemetry history shared by the window and the menu-bar panel.
@MainActor
final class AppModel: ObservableObject {
    @Published var selection: SidebarPage = .overview
    @Published private(set) var history: TelemetryHistory
    @Published var mainWindowVisible = false
    @Published var popoverVisible = false
    @Published var showOnboarding = false

    init(settings: AppSettings) {
        history = TelemetryHistory(
            historyMinutes: settings.historyLength.rawValue,
            intervalSeconds: settings.samplingInterval.seconds)
    }

    /// Raw SMC temperature keys cost extra reads; sample them only while they are on screen.
    var wantsRawSensors: Bool { mainWindowVisible && selection == .sensors }

    func record(_ snapshot: HardwareSnapshot) {
        history.record(snapshot)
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

private struct SurfaceIsActiveKey: EnvironmentKey {
    static var defaultValue: Bool { true }
}

extension EnvironmentValues {
    var appActions: AppActions {
        get { self[AppActionsKey.self] }
        set { self[AppActionsKey.self] = newValue }
    }

    /// False while the hosting window or popover is hidden or fully covered; pauses decorative motion.
    var surfaceIsActive: Bool {
        get { self[SurfaceIsActiveKey.self] }
        set { self[SurfaceIsActiveKey.self] = newValue }
    }
}
