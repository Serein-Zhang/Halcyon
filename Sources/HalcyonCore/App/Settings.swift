import Foundation
import HalcyonPlatform
import ServiceManagement
import UserNotifications

/// UserDefaults keys shared by `@AppStorage` views and the app delegate.
package enum SettingsKey {
    package static let temperatureUnit = "halcyon.settings.temperatureUnit"
    package static let themeID = "halcyon.theme.id"
    package static let appearanceMode = "halcyon.appearance.mode"
    /// Missing means on: a login launch stays in the menu bar.
    package static let loginMenuBarOnly = "halcyon.settings.launchAtLogin.menuBarOnly"
    /// Written by the onboarding sheet (`@AppStorage` in MainWindowView uses this exact literal).
    package static let onboardingCompleted = "halcyon.onboarding.completed.v1"
    static let menuBarDisplay = "halcyon.settings.menuBarDisplay"
    package static let samplingInterval = "halcyon.settings.samplingIntervalSeconds"
    package static let historyLength = "halcyon.settings.historyMinutes"
    package static let chartRange = "halcyon.settings.chartRangeMinutes"
    package static let primaryTemperatureSource = "halcyon.settings.primaryTemperatureSource"
    package static let longHistoryEnabled = "halcyon.settings.longHistoryEnabled"
    package static let highTemperatureAlertEnabled = "halcyon.settings.highTemperatureAlert.enabled"
    package static let highTemperatureThreshold = "halcyon.settings.highTemperatureAlert.thresholdCelsius"
    package static let menuBarSensorID = "halcyon.settings.menuBarSensorID"
    static let favoriteSensorIDs = "halcyon.sensors.favorites"
    static let sensorThresholds = "halcyon.alerts.sensorThresholds"
    package static let fanAnomalyEnabled = "halcyon.alerts.fanAnomaly.enabled"
    package static let lastMode = "halcyon.control.lastMode"
    package static let lastNonAutomaticMode = "halcyon.control.lastNonAutomaticMode"
    package static let extensionsTrusted = "halcyon.extensions.trusted"
    package static let extensionsEnabled = "halcyon.extensions.enabled"
    package static let extensionsInPanel = "halcyon.extensions.inPanel"

    /// Missing means on: every module starts enabled.
    package static func moduleEnabled(_ module: AppModule) -> String {
        "halcyon.settings.module.\(module.rawValue).enabled"
    }
}

package enum AppAppearanceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case light
    case dark

    package var id: Self { self }

    package var title: String {
        switch self {
        case .system: String(localized: "跟随系统")
        case .light: String(localized: "日间")
        case .dark: String(localized: "夜间")
        }
    }

    package var subtitle: String {
        switch self {
        case .system: String(localized: "随 macOS 外观自动切换")
        case .light: String(localized: "明亮纸感底色，适合日间环境")
        case .dark: String(localized: "低眩光深色仪表，适合夜间环境")
        }
    }

    package var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon.stars"
        }
    }

    package func resolvedAppearance(systemIsDark: Bool) -> ResolvedThemeAppearance {
        switch self {
        case .system: systemIsDark ? .night : .day
        case .light: .day
        case .dark: .night
        }
    }

    /// Flips directly between explicit day and night modes based on the currently rendered appearance.
    package func toggledDayNight(currentIsDark: Bool) -> Self {
        currentIsDark ? .light : .dark
    }
}

package enum SamplingInterval: Int, CaseIterable, Identifiable, Sendable {
    case oneSecond = 1
    case twoSeconds = 2
    case fiveSeconds = 5

    package var id: Self { self }
    package var seconds: Double { Double(rawValue) }
    package var title: String { String(localized: "\(rawValue) 秒") }
}

package enum HistoryLength: Int, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60

    package var id: Self { self }
    package var title: String { String(localized: "\(rawValue) 分钟") }
}

package enum ChartRange: Int, CaseIterable, Identifiable, Sendable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    package var id: Self { self }
    package var title: String { String(localized: "\(rawValue) 分钟") }

    /// The displayed window, never longer than the retained history.
    package func seconds(limitedBy history: HistoryLength) -> TimeInterval {
        Double(min(rawValue, history.rawValue)) * 60
    }
}

/// A value snapshot of the persisted settings, with the same defaults the views use.
package struct AppSettings: Equatable, Sendable {
    package static let standard = AppSettings()

    package var temperatureUnit = TemperatureUnit.celsius
    var menuBarDisplay = MenuBarDisplay.temperatureAndRPM
    package var samplingInterval = SamplingInterval.twoSeconds
    package var historyLength = HistoryLength.thirtyMinutes
    package var primaryTemperatureSource = PrimaryTemperatureSource.chipMaximum
    package var longHistoryEnabled = false
    var highTemperatureAlertEnabled = false
    var menuBarSensorID = ""
    var favoriteSensorIDs: [String] = []
    var sensorThresholds: [String: Double] = [:]
    var fanAnomalyEnabled = false
    var highTemperatureThreshold = TemperatureAlertPolicy.defaultThresholdCelsius
    package var enabledModules: Set<AppModule> = Set(AppModule.allCases)

    package init() {}

    package init(defaults: UserDefaults) {
        if let raw = defaults.string(forKey: SettingsKey.temperatureUnit),
            let value = TemperatureUnit(rawValue: raw)
        {
            temperatureUnit = value
        }
        if let raw = defaults.string(forKey: SettingsKey.menuBarDisplay),
            let value = MenuBarDisplay(rawValue: raw)
        {
            menuBarDisplay = value
        }
        if let raw = defaults.object(forKey: SettingsKey.samplingInterval) as? Int,
            let value = SamplingInterval(rawValue: raw)
        {
            samplingInterval = value
        }
        if let raw = defaults.object(forKey: SettingsKey.historyLength) as? Int,
            let value = HistoryLength(rawValue: raw)
        {
            historyLength = value
        }
        if let raw = defaults.string(forKey: SettingsKey.primaryTemperatureSource),
            let source = PrimaryTemperatureSource(rawValue: raw)
        {
            primaryTemperatureSource = source
        }
        longHistoryEnabled = defaults.bool(forKey: SettingsKey.longHistoryEnabled)
        menuBarSensorID = defaults.string(forKey: SettingsKey.menuBarSensorID) ?? ""
        favoriteSensorIDs = defaults.stringArray(forKey: SettingsKey.favoriteSensorIDs) ?? []
        if let stored = defaults.dictionary(forKey: SettingsKey.sensorThresholds) {
            sensorThresholds = stored.reduce(into: [:]) { result, entry in
                if let value = entry.value as? Double, value.isFinite {
                    result[entry.key] = value
                }
            }
        }
        fanAnomalyEnabled = defaults.bool(forKey: SettingsKey.fanAnomalyEnabled)
        highTemperatureAlertEnabled = defaults.bool(forKey: SettingsKey.highTemperatureAlertEnabled)
        if let value = defaults.object(forKey: SettingsKey.highTemperatureThreshold) as? Double,
            TemperatureAlertPolicy.thresholdRange.contains(value)
        {
            highTemperatureThreshold = value
        }
        enabledModules = Set(
            AppModule.allCases.filter {
                defaults.object(forKey: SettingsKey.moduleEnabled($0)) as? Bool ?? true
            })
    }

    /// Raw keys needed while the full sensor page is not visible: those with an alert, and the
    /// favorites while the Sensors module shows them.
    package func referencedSMCKeys(includingFavorites: Bool) -> Set<String> {
        let ids = (includingFavorites ? favoriteSensorIDs : []) + Array(sensorThresholds.keys)
        return Set(ids.filter { $0.hasPrefix("smc:") }.map { String($0.dropFirst(4)) })
    }

    /// Hardware the alerts watch whichever modules are on. The high-temperature alert uses the
    /// fixed chip temperature (`HardwareSnapshot.temperature`), which every sample reads; raw SMC
    /// sensors come from `referencedSMCKeys`.
    var alertSamplingGroups: SamplingGroups {
        var groups: SamplingGroups = []
        if fanAnomalyEnabled { groups.insert(.fans) }
        if sensorThresholds.keys.contains(where: { $0.hasPrefix("hid:") }) {
            groups.insert(.auxiliarySensors)
        }
        return groups
    }
}

/// Shared observable settings for sensor favorites and per-sensor alert thresholds.
@MainActor
package final class SensorPreferences: ObservableObject {
    @Published package private(set) var favoriteSensorIDs: [String]
    @Published package private(set) var sensorThresholds: [String: Double]
    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let settings = AppSettings(defaults: defaults)
        favoriteSensorIDs = settings.favoriteSensorIDs
        sensorThresholds = settings.sensorThresholds
    }

    package func isFavorite(_ id: String) -> Bool { favoriteSensorIDs.contains(id) }

    package func toggleFavorite(_ id: String) {
        if let index = favoriteSensorIDs.firstIndex(of: id) {
            favoriteSensorIDs.remove(at: index)
        } else {
            favoriteSensorIDs.append(id)
        }
        defaults.set(favoriteSensorIDs, forKey: SettingsKey.favoriteSensorIDs)
    }

    package func setThreshold(_ value: Double?, for id: String) {
        if let value, value.isFinite {
            sensorThresholds[id] = value
        } else {
            sensorThresholds.removeValue(forKey: id)
        }
        defaults.set(sensorThresholds, forKey: SettingsKey.sensorThresholds)
    }
}

package enum TemperatureAlertPolicy {
    package static let defaultThresholdCelsius = 95.0
    package static let thresholdRange: ClosedRange<Double> = 60...110
    static let cooldown: TimeInterval = 10 * 60

    static func shouldNotify(
        celsius: Double?, threshold: Double, lastNotified: Date?, now: Date,
        cooldown: TimeInterval = cooldown
    ) -> Bool {
        guard let celsius, celsius.isFinite, celsius >= threshold else { return false }
        guard let lastNotified else { return true }
        return now.timeIntervalSince(lastNotified) >= cooldown
    }
}

/// How this process was started, as far as the first window is concerned.
package enum LaunchOrigin: Equatable, Sendable {
    /// Finder, Dock, Spotlight, `open`, a debugger: anything without a reliable login marker.
    case manual
    /// The launch Apple event said the system opened the app as a login item.
    case loginItem
    /// `Halcyon --background` from the command line.
    case backgroundArgument
}

/// Whether the main window opens when the app finishes launching.
package enum LaunchWindowPolicy {
    package static let menuBarOnlyAtLoginDefault = true

    /// Missing or unreadable values fall back to the default; numbers read the way
    /// `UserDefaults.bool(forKey:)` reads them.
    package static func menuBarOnlyAtLogin(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.loginMenuBarOnly) as? Bool ?? menuBarOnlyAtLoginDefault
    }

    /// - manual: always shows the window.
    /// - backgroundArgument: never (existing CLI semantics; onboarding waits for the first open).
    /// - loginItem: hidden only when the user chose menu bar only AND onboarding is completed;
    ///   an unfinished onboarding still shows the window so its first-run sheet can appear.
    package static func showsWindowAtLaunch(
        origin: LaunchOrigin, menuBarOnlyAtLogin: Bool, onboardingCompleted: Bool
    ) -> Bool {
        return switch origin {
        case .manual:
            true
        case .backgroundArgument:
            false
        case .loginItem:
            !menuBarOnlyAtLogin || !onboardingCompleted
        }
    }
}

/// Reflects and changes the real `SMAppService.mainApp` registration, only on explicit request.
@MainActor
package final class LaunchAtLoginController: ObservableObject {
    @Published package private(set) var status: SMAppService.Status
    @Published package private(set) var errorMessage: String?

    package init() {
        status = SMAppService.mainApp.status
    }

    package var isEnabled: Bool { status == .enabled || status == .requiresApproval }

    package var statusText: String {
        switch status {
        case .enabled: String(localized: "已启用：登录 Mac 后自动打开清晏。")
        case .requiresApproval: String(localized: "等待批准：请在「系统设置 › 通用 › 登录项」中允许清晏。")
        case .notRegistered, .notFound: String(localized: "未启用。")
        @unknown default: String(localized: "状态未知。")
        }
    }

    package func refresh() {
        status = SMAppService.mainApp.status
    }

    package func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    package func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Opt-in notification when the primary temperature reaches the user's threshold.
@MainActor
package final class TemperatureAlertController: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published package private(set) var message: String?
    @Published package private(set) var isRequestingAuthorization = false

    private let defaults: UserDefaults
    private var lastNotified: Date?
    private var sensorPolicy = SensorThresholdPolicy()
    private var fanPolicy = FanAnomalyPolicy()

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Requests permission only in response to enabling a notification.
    package func requestPermission() async -> Bool {
        guard !isRequestingAuthorization else { return false }
        isRequestingAuthorization = true
        defer { isRequestingAuthorization = false }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            message = granted ? nil : String(localized: "通知权限未开启。请在「系统设置 › 通知」中允许清晏，然后再打开提醒。")
            return granted
        } catch {
            message = String(localized: "无法请求通知权限：\(error.localizedDescription)")
            return false
        }
    }

    package func enable() async {
        let granted = await requestPermission()
        defaults.set(granted, forKey: SettingsKey.highTemperatureAlertEnabled)
    }

    package func disable() {
        defaults.set(false, forKey: SettingsKey.highTemperatureAlertEnabled)
        message = nil
    }

    package func evaluate(_ temperature: TemperatureReading?, settings: AppSettings, now: Date = Date()) {
        guard settings.highTemperatureAlertEnabled, let temperature,
            TemperatureAlertPolicy.shouldNotify(
                celsius: temperature.celsius, threshold: settings.highTemperatureThreshold,
                lastNotified: lastNotified, now: now)
        else { return }
        lastNotified = now
        let unit = settings.temperatureUnit
        let content = UNMutableNotificationContent()
        content.title = String(localized: "清晏：温度偏高")
        content.body = String(localized:
            "\(temperature.label) 当前 \(DisplayFormat.temperature(temperature.celsius, unit: unit))，已达到提醒阈值 \(DisplayFormat.temperature(settings.highTemperatureThreshold, unit: unit, fractionDigits: 0))。")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "halcyon.highTemperature", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            do {
                try await center.add(request)
            } catch {
                message = String(localized: "无法发送高温提醒：\(error.localizedDescription)")
            }
        }
    }

    package func evaluateSensorsAndFans(_ snapshot: HardwareSnapshot, settings: AppSettings) {
        let now = snapshot.sampledAt
        if !settings.sensorThresholds.isEmpty {
            let monitored = snapshot.sensors.filter { settings.sensorThresholds[$0.id] != nil }
            let values = Dictionary(monitored.map { ($0.id, $0.celsius) }, uniquingKeysWith: { first, _ in first })
            let names = Dictionary(monitored.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for id in sensorPolicy.triggered(values: values, thresholds: settings.sensorThresholds, now: now) {
                guard let value = values[id], let threshold = settings.sensorThresholds[id] else { continue }
                let body = String(localized: "\(names[id] ?? id) 当前 \(DisplayFormat.temperature(value, unit: settings.temperatureUnit))，已达到提醒阈值 \(DisplayFormat.temperature(threshold, unit: settings.temperatureUnit))。")
                sendNotification(identifier: "halcyon.sensor.\(id)", title: String(localized: "清晏：传感器温度偏高"), body: body)
            }
        } else {
            sensorPolicy = SensorThresholdPolicy()
        }
        if settings.fanAnomalyEnabled {
            for anomaly in fanPolicy.evaluate(snapshot.fans, now: now, interval: settings.samplingInterval.seconds) {
                let body: String
                switch anomaly {
                case .unavailable(nil):
                    body = String(localized: "连续 30 秒无法读取风扇转速，请检查风扇状态。")
                case .unavailable(let id?):
                    body = String(localized: "风扇 \(id + 1) 连续 30 秒无法读取转速，请检查风扇状态。")
                case .slow(let id):
                    body = String(localized: "风扇 \(id + 1) 转速连续 30 秒低于最低转速的一半，请检查风扇状态。")
                }
                sendNotification(identifier: "halcyon.fanAnomaly.\(anomaly.identifier)", title: String(localized: "清晏：风扇状态异常"), body: body)
            }
        } else {
            fanPolicy = FanAnomalyPolicy()
        }
    }

    private func sendNotification(identifier: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                message = String(localized: "无法发送提醒：\(error.localizedDescription)")
            }
        }
    }

    package nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
