import AppKit
import Foundation
@testable import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Offscreen renders of the power page across the machines and states it has to explain:
/// a laptop on battery, charging, full on the adapter, critically low, a desktop without a
/// battery, a battery whose readings are unreadable, and the first moment before any sample.
///
/// `HALCYON_UI_SNAPSHOT_DIR=… HALCYON_UI_SNAPSHOT_LANGUAGE=en swift test --filter PowerPageSnapshots`
@Suite(.serialized)
struct PowerPageSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPowerPage() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = try SnapshotLanguage.requested()
        let suite = "halcyon.power-snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = NSApplication.shared

        try language.rendering {
            for scenario in Self.scenarios {
                let model = AppModel(settings: AppSettings(defaults: defaults))
                model.mainWindowVisible = true
                let state = PanelState(client: nil, installer: nil, defaults: defaults)
                if scenario.name != "loading" {
                    let end = Date(timeIntervalSince1970: 1_800_000_000)
                    for index in 0..<451 {
                        let sample = Self.fixture(
                            at: end.addingTimeInterval(Double(index - 450) * 2), index: index,
                            scenario: scenario)
                        model.record(sample)
                        state.snapshot = sample
                    }
                }
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    for width in [900, 620] {
                        let size = NSSize(width: width, height: 1500)
                        let view = BatteryPowerView()
                            .font(DesignTokens.TypeSize.bodyFont)
                            .environmentObject(state)
                            .environmentObject(model)
                            .environment(\.chartRendersFinalSample, true)
                            .defaultAppStorage(defaults)
                            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                            .background(DesignTokens.Colors.canvas)
                        try Self.render(
                            view, size: size, appearance: appearance,
                            to: directory.appendingPathComponent(
                                "power-\(scenario.name)-\(width)-\(name).png"))
                    }
                }
            }
        }
    }

    @MainActor
    private static func render<Content: View>(
        _ view: Content, size: NSSize, appearance: NSAppearance.Name, to url: URL
    ) throws {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private struct Scenario {
        let name: String
        /// IORegistry `AppleSmartBattery` properties; nil for a Mac without a battery.
        let battery: [String: Any]?
        let systemWatts: Double?
        let adapterInputWatts: Double?
        let batteryTemperature: Double?
    }

    @MainActor private static let scenarios: [Scenario] = [
        Scenario(
            name: "discharging",
            battery: [
                "CurrentCapacity": 64, "MaxCapacity": 100, "IsCharging": false,
                "ExternalConnected": false, "FullyCharged": false, "CycleCount": 214,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 5590, "Voltage": 12_180,
                "Amperage": -1_150, "TimeRemaining": 252,
            ],
            systemWatts: 14.2, adapterInputWatts: 0, batteryTemperature: 31.4),
        Scenario(
            name: "charging",
            battery: [
                "CurrentCapacity": 41, "MaxCapacity": 100, "IsCharging": true,
                "ExternalConnected": true, "FullyCharged": false, "CycleCount": 214,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 5590, "Voltage": 12_640,
                "Amperage": 2_240, "TimeRemaining": 52,
                "AdapterDetails": ["Watts": 96, "AdapterVoltage": 20_000, "Current": 4_800],
            ],
            systemWatts: 33.6, adapterInputWatts: 62.1, batteryTemperature: 34.8),
        Scenario(
            name: "full",
            battery: [
                "CurrentCapacity": 100, "MaxCapacity": 100, "IsCharging": false,
                "ExternalConnected": true, "FullyCharged": true, "CycleCount": 612,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 4310, "Voltage": 13_020,
                "Amperage": 0,
                "AdapterDetails": ["Watts": 140, "AdapterVoltage": 28_000, "Current": 5_000],
            ],
            systemWatts: 21.0, adapterInputWatts: 21.4, batteryTemperature: 30.2),
        Scenario(
            name: "low",
            battery: [
                "CurrentCapacity": 8, "MaxCapacity": 100, "IsCharging": false,
                "ExternalConnected": false, "FullyCharged": false, "CycleCount": 980,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 3420, "Voltage": 10_910,
                "Amperage": -1_640, "TimeRemaining": 21,
            ],
            systemWatts: 17.9, adapterInputWatts: 0, batteryTemperature: 38.6),
        Scenario(
            name: "plugged-hold",
            battery: [
                "CurrentCapacity": 80, "MaxCapacity": 100, "IsCharging": false,
                "ExternalConnected": true, "FullyCharged": false, "CycleCount": 340,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 5230, "Voltage": 12_900,
                "Amperage": 0,
                "AdapterDetails": ["Watts": 70, "AdapterVoltage": 20_000, "Current": 3_500],
            ],
            systemWatts: 18.6, adapterInputWatts: 19.1, batteryTemperature: 29.8),
        Scenario(
            name: "heavy-load",
            battery: [
                "CurrentCapacity": 57, "MaxCapacity": 100, "IsCharging": false,
                "ExternalConnected": true, "FullyCharged": false, "CycleCount": 214,
                "DesignCapacity": 6075, "AppleRawMaxCapacity": 5590, "Voltage": 11_840,
                "Amperage": -2_300, "TimeRemaining": 95,
                "AdapterDetails": ["Watts": 67, "AdapterVoltage": 20_000, "Current": 3_350],
            ],
            systemWatts: 88.0, adapterInputWatts: 61.5, batteryTemperature: 41.2),
        Scenario(
            name: "desktop", battery: nil, systemWatts: 22.4, adapterInputWatts: nil,
            batteryTemperature: nil),
        Scenario(
            name: "unknown", battery: ["BatteryInstalled": true], systemWatts: nil,
            adapterInputWatts: nil, batteryTemperature: nil),
        Scenario(
            name: "loading", battery: nil, systemWatts: nil, adapterInputWatts: nil,
            batteryTemperature: nil),
    ]

    private static func fixture(at date: Date, index: Int, scenario: Scenario) -> HardwareSnapshot {
        let wave = sin(Double(index) / 60) * 0.8 + sin(Double(index) / 7) * 0.2
        var system = SystemMetrics()
        system.cpuUsage = 0.24 + wave * 0.05
        let battery = scenario.battery.flatMap { BatteryReadings.parse($0) }
        let adapter = scenario.battery.flatMap { AdapterReadings.parse($0) }
        let sensors: [TemperatureSensor] = scenario.batteryTemperature.map {
            [TemperatureSensor(
                id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                group: .battery, celsius: $0)]
        } ?? []
        return HardwareSnapshot(
            model: scenario.battery == nil ? "Mac mini · Apple M4 Pro" : "MacBook Pro · Apple M3 Pro",
            pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 52 + wave * 3),
            fans: .available([]), sensors: sensors,
            power: PowerReadings(
                systemWatts: scenario.systemWatts.map { $0 + wave * 3 },
                adapterInputWatts: scenario.adapterInputWatts.map { $0 > 0 ? $0 + wave * 3 : 0 },
                battery: battery, adapter: adapter),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}
