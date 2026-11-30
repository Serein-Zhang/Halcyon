import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Offscreen snapshots of every Settings category and of the shared select control, light and
/// dark, wide and narrow. Enabled only with `HALCYON_UI_SNAPSHOT_DIR`.
@Suite(.serialized)
struct SettingsSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderSettings() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "halcyon.settings-snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        StatusItemsConfiguration(
            items: [
                .init(kind: .temperature),
                .init(kind: .sensor, sensorID: "hid:PMU tdie2"),
                .init(kind: .fan, fanID: 1),
                .init(kind: .cpu),
            ], showIcons: true
        ).save(defaults: defaults)
        let settings = AppSettings(defaults: defaults)
        let model = AppModel(settings: settings)
        model.applyModules(Set(AppModule.allCases))
        let state = PanelState(client: nil, installer: nil, defaults: defaults)
        state.snapshot = Self.snapshot()
        let preferences = SensorPreferences(defaults: defaults)
        preferences.setThreshold(80, for: "hid:PMU tdie1")
        let themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
        let access = ProAccess(
            storage: SettingsSnapshotLicenseStorage(), publicKey: ProAccess.publicKey,
            now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let environment = (
            draft: FanControlDraft(), login: LaunchAtLoginController(),
            alerts: TemperatureAlertController(defaults: defaults),
            automation: AutomationRulesController(defaults: defaults, controlRefusal: { nil }),
            updater: Updater())
        func hosted<Content: View>(_ content: Content) -> some View {
            content.font(DesignTokens.TypeSize.bodyFont)
                .environmentObject(state)
                .environmentObject(model)
                .environmentObject(environment.draft)
                .environmentObject(environment.login)
                .environmentObject(environment.alerts)
                .environmentObject(preferences)
                .environmentObject(environment.automation)
                .environmentObject(environment.updater)
                .environmentObject(access)
                .environmentObject(themeManager)
                .environment(\.halcyonTheme, themeManager.descriptor)
                .environment(\.appActions, AppActions())
                .defaultAppStorage(defaults)
        }
        _ = NSApplication.shared
        let requested = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_PAGES"].map {
            Set($0.split(separator: ",").map(String.init))
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for category in SettingsCategory.allCases
            where requested?.contains(category.rawValue) ?? true {
                try render(
                    hosted(SettingsView(category: category)), size: NSSize(width: 960, height: 1500),
                    appearance: appearance,
                    to: directory.appendingPathComponent("settings-\(category.rawValue)-\(name).png"))
                try render(
                    hosted(SettingsView(category: category)), size: NSSize(width: 620, height: 1700),
                    appearance: appearance,
                    to: directory.appendingPathComponent(
                        "settings-\(category.rawValue)-\(name)-narrow.png"))
            }
            try render(
                SelectGallery(), size: NSSize(width: 520, height: 460), appearance: appearance,
                to: directory.appendingPathComponent("select-menu-\(name).png"))
        }
    }

    @MainActor
    private func render<Content: View>(
        _ view: Content, size: NSSize, appearance: NSAppearance.Name, to url: URL
    ) throws {
        let hosting = NSHostingView(
            rootView:
                view
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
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

    private static func snapshot() -> HardwareSnapshot {
        var system = SystemMetrics()
        system.cpuUsage = 0.34
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = 18 * 1_073_741_824
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 54),
            fans: .available([
                FanReading(id: 0, rpm: 1800, minimumRPM: 1200, maximumRPM: 6000),
                FanReading(id: 1, rpm: 1900, minimumRPM: 1200, maximumRPM: 6000),
            ]),
            sensors: (1...6).map { die in
                TemperatureSensor(
                    id: "hid:PMU tdie\(die)", name: "PMU tdie\(die)", source: "PMU tdie\(die)",
                    group: .soc, celsius: 50 + Double(die))
            } + [
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp", group: .storage,
                    celsius: 39),
                TemperatureSensor(
                    id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 31.5),
            ],
            power: PowerReadings(systemWatts: 32, adapterInputWatts: 48, battery: nil),
            cpuUsage: system.cpuUsage, system: system,
            sampledAt: Date(timeIntervalSince1970: 1_800_000_000))
    }
}

/// The closed control in each state and the open list, which a popover cannot show offscreen.
private struct SelectGallery: View {
    @State private var value = "b"

    private let sections: [SelectMenu<String>.Section] = [
        .init(id: 0, options: [.init("未选择", value: "")]),
        .init(
            "芯片", id: 1,
            options: [
                .init("PMU tdie1", value: "a"), .init("PMU tdie2", value: "b"),
                .init("PMU tdie3", value: "c"),
            ]),
        .init("存储", id: 2, options: [.init("NAND CH0 temp", value: "d", detail: "NAND CH0 temp · IOHID")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SelectMenu("传感器", selection: $value, sections: sections).frame(width: 200)
                SelectMenu("传感器", selection: $value, sections: sections)
                    .controlSize(.small).frame(width: 160)
                SelectMenu("传感器", selection: $value, sections: sections)
                    .disabled(true).frame(width: 120)
            }
            HStack(spacing: 12) {
                SelectMenuTrigger(text: "PMU tdie2", isOpen: false, isHovered: true, compact: false)
                    .frame(width: 200)
                SelectMenuTrigger(text: "PMU tdie2", isOpen: true, isHovered: false, compact: false)
                    .frame(width: 200)
            }
            SelectMenuList(
                title: "传感器", sections: sections, selection: "b", width: 260,
                choose: { _ in }, dismiss: {}
            )
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .fill(DesignTokens.Colors.surfaceRaised))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1))
        }
        .padding(24)
    }
}

private final class SettingsSnapshotLicenseStorage: LicenseStorage {
    private var values: [String: Data] = [:]
    func read(_ account: String) throws -> Data? { values[account] }
    func write(_ data: Data, account: String) throws { values[account] = data }
    func delete(_ account: String) throws { values.removeValue(forKey: account) }
}
