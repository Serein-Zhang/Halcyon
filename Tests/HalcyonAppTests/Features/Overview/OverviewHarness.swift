import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Signals that drive the overview into one presentation state. Fixtures never reach a fan helper.
enum OverviewScenario {
    case normal
    /// Every reading the hardware can fail to deliver is missing.
    case unknown
    /// macOS reports raised memory pressure: 微澜.
    case attention
    /// Startup volume below 5% free: 风起 (elevated).
    case elevated
    /// macOS reports critical thermal pressure: 风起 (critical).
    case critical
}

/// The same environment the main window receives, without a helper connection or keychain.
@MainActor
final class OverviewHarness {
    let defaults: UserDefaults
    let model: AppModel
    let state: PanelState
    let draft = FanControlDraft()
    let login = LaunchAtLoginController()
    let alerts: TemperatureAlertController
    let preferences: SensorPreferences
    let automation: AutomationRulesController
    let access: ProAccess
    let updater = Updater()
    let themeManager: ThemeManager
    private let suite = "halcyon.overview.\(UUID().uuidString)"
    static let end = Date(timeIntervalSince1970: 1_800_000_000)

    init(unit: TemperatureUnit = .celsius) throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "halcyon.onboarding.completed.v1")
        defaults.set(unit.rawValue, forKey: SettingsKey.temperatureUnit)
        model = AppModel(settings: AppSettings(defaults: defaults))
        model.applyModules(Set(AppModule.allCases))
        model.selection = .overview
        model.mainWindowVisible = true
        model.mainWindowIsOpen = true
        state = PanelState(client: nil, installer: nil, defaults: defaults)
        alerts = TemperatureAlertController(defaults: defaults)
        preferences = SensorPreferences(defaults: defaults)
        automation = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
        access = ProAccess(
            storage: OverviewLicenseStorage(), publicKey: ProAccess.publicKey,
            now: { OverviewHarness.end })
        themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Records `count` samples two seconds apart that end at `end`.
    func feed(_ count: Int, scenario: OverviewScenario = .normal) {
        for index in 0..<count {
            let sample = Self.snapshot(
                at: Self.end.addingTimeInterval(Double(index - count + 1) * 2), index: index,
                scenario: scenario)
            model.record(sample)
            state.snapshot = sample
        }
    }

    func hosted<Content: View>(_ content: Content) -> some View {
        content.font(DesignTokens.TypeSize.bodyFont)
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(login)
            .environmentObject(alerts)
            .environmentObject(preferences)
            .environmentObject(automation)
            .environmentObject(updater)
            .environmentObject(access)
            .environmentObject(themeManager)
            .environment(\.halcyonTheme, themeManager.descriptor)
            .environment(\.appActions, AppActions())
            .environment(\.sweepService, UnavailableSweepService())
            .environment(\.dailyToolsService, UnavailableDailyToolsService())
            .defaultAppStorage(defaults)
    }

    static func snapshot(at date: Date, index: Int, scenario: OverviewScenario) -> HardwareSnapshot {
        let wave = sin(Double(index) / 9) * 0.8 + sin(Double(index) / 3) * 0.2
        if scenario == .unknown {
            return HardwareSnapshot(
                model: "MacBook Pro · Apple M3 Pro", pressure: .unknown, temperature: nil,
                fans: .unavailable, sensors: [], power: PowerReadings(), cpuUsage: nil,
                system: nil, sampledAt: date)
        }
        var system = SystemMetrics()
        system.cpuUsage = 0.32 + wave * 0.08
        system.cpuCoreUsage = (0..<10).map { 0.15 + Double($0) * 0.035 + wave * 0.03 }
        system.performanceCoreCount = 8
        system.efficiencyCoreCount = 2
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = UInt64((18 + wave) * 1_073_741_824)
        system.memoryPressure = scenario == .attention ? .warning : .normal
        system.diskTotalBytes = 1_000_000_000_000
        system.diskAvailableBytes = scenario == .elevated ? 30_000_000_000 : 420_000_000_000
        system.networkDownloadBytesPerSecond = 2_000_000 + wave * 500_000
        system.networkUploadBytesPerSecond = 400_000 + wave * 100_000
        system.networkInterfaceName = "en0"
        system.networkSelection = .automatic
        system.networkPrimaryInterfaceName = "en0"
        system.networkConnected = true
        system.networkInterfaces = [
            NetworkInterfaceInfo(name: "en0", displayName: "Wi‑Fi", kind: .wifi, isConnected: true),
            NetworkInterfaceInfo(
                name: "en5", displayName: "USB 10/100/1000 LAN", kind: .ethernet,
                isConnected: false),
            NetworkInterfaceInfo(name: "utun3", displayName: nil, kind: .vpn, isConnected: true),
            NetworkInterfaceInfo(name: "awdl0", displayName: nil, kind: .virtual, isConnected: false),
        ]
        system.gpuUsagePercent = 26 + wave * 8
        let celsius = scenario == .critical ? 96 + wave : 54 + wave * 3
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro",
            pressure: scenario == .critical ? .critical : .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: celsius),
            fans: .available([
                FanReading(id: 0, rpm: 1800 + wave * 100, minimumRPM: 1200, maximumRPM: 6000),
                FanReading(id: 1, rpm: 1900 + wave * 100, minimumRPM: 1200, maximumRPM: 6000),
            ]),
            sensors: (1...6).map { die in
                TemperatureSensor(
                    id: "hid:PMU tdie\(die)", name: "PMU tdie\(die)", source: "PMU tdie\(die)",
                    group: .soc, celsius: celsius - 4 + Double(die) * 1.4)
            } + [
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp",
                    group: .storage, celsius: 39),
                TemperatureSensor(
                    id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                    group: .battery, celsius: 32),
            ],
            power: PowerReadings(
                systemWatts: 32 + wave * 3, adapterInputWatts: 48,
                battery: BatteryReadings.parse([
                    "CurrentCapacity": 82, "MaxCapacity": 100, "IsCharging": true,
                    "ExternalConnected": true,
                ])),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }

    /// Offscreen capture at 2x; `appearance` may be a high-contrast name.
    static func render<Content: View>(
        _ view: Content, size: NSSize, appearance: NSAppearance.Name, to url: URL
    ) throws {
        let dark = appearance == .darkAqua || appearance == .accessibilityHighContrastDarkAqua
        let hosting = NSHostingView(
            rootView:
                view
                .environment(\.colorScheme, dark ? .dark : .light)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}

private final class OverviewLicenseStorage: LicenseStorage {
    private var values: [String: Data] = [:]
    func read(_ account: String) throws -> Data? { values[account] }
    func write(_ data: Data, account: String) throws { values[account] = data }
    func delete(_ account: String) throws { values.removeValue(forKey: account) }
}
