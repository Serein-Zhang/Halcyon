import HalcyonTestSupport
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
/// `HALCYON_UI_SNAPSHOT_DIR=.build/ui-snapshots/power/zh-Hans HALCYON_UI_SNAPSHOT_LANGUAGE=zh-Hans swift test --filter PowerPageSnapshots`
/// `HALCYON_UI_SNAPSHOT_DIR=.build/ui-snapshots/power/en HALCYON_UI_SNAPSHOT_LANGUAGE=en swift test --filter PowerPageSnapshots`
@Suite(.serialized)
struct PowerPageSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPowerPage() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = try SnapshotLanguage.requested()
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.power-snapshot")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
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
                        let size = NSSize(width: width, height: 600)
                        let view = BatteryPowerView(lowPowerModeOverride: scenario.lowPowerMode)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .environmentObject(state)
                            .environmentObject(model)
                            .environment(\.chartRendersFinalSample, true)
                            .defaultAppStorage(defaults)
                            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                            .frame(width: size.width, alignment: .topLeading)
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
        // The page is a ScrollView, whose fitting height says nothing about its content. Render a
        // tall canvas, then trim the trailing rows that are plain canvas (keeping a 24 pt margin).
        let renderSize = NSSize(width: size.width, height: 2_000)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: renderSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(renderSize)
        hosting.frame = NSRect(origin: .zero, size: renderSize)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(renderSize.width * 2),
            pixelsHigh: Int(renderSize.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = renderSize
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let pixels = try #require(bitmap.bitmapData)
        let rowBytes = bitmap.bytesPerRow
        let height = bitmap.pixelsHigh
        let background = Array(UnsafeBufferPointer(
            start: pixels + (height - 1) * rowBytes, count: 4))
        var lastContentRow = 0
        rows: for row in stride(from: height - 1, through: 0, by: -1) {
            let start = pixels + row * rowBytes
            for column in 0..<bitmap.pixelsWide {
                let pixel = start + column * 4
                for channel in 0..<4 where abs(Int(pixel[channel]) - Int(background[channel])) > 2 {
                    lastContentRow = row
                    break rows
                }
            }
        }
        let keptRows = min(height, max(lastContentRow + 1 + 48, Int(size.height) * 2))
        let cropped = try #require(
            bitmap.cgImage?.cropping(
                to: CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: keptRows)))
        let output = NSBitmapImageRep(cgImage: cropped)
        output.size = NSSize(width: renderSize.width, height: CGFloat(keptRows) / 2)
        let data = try #require(output.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private struct Scenario {
        let name: String
        /// IORegistry properties that differ from the real full-charge MacBook sample.
        let battery: [String: Any]?
        var batteryPresence: BatteryPresence? = nil
        var lowPowerMode: Bool = false
        let systemWatts: Double?
        let adapterInputWatts: Double?
        let batteryTemperature: Double?
    }

    @MainActor private static let realMacBookBattery: [String: Any] = [
        "BatteryInstalled": true,
        "CurrentCapacity": 100,
        "MaxCapacity": 100,
        "CycleCount": 84,
        "Voltage": 13_191,
        "Amperage": 0,
        "TimeRemaining": 65_535,
        "AtCriticalLevel": false,
        "IsCharging": false,
        "ExternalConnected": true,
        "FullyCharged": true,
        "AdapterDetails": ["Watts": 100, "AdapterVoltage": 20_000, "Current": 4_990],
        "BatteryData": [
            "CurrentCapacity": 100,
            "AppleRawMaxCapacity": 5_906,
            "AppleRawCurrentCapacity": 5_906,
            "DesignCapacity": 6_249,
            "NominalChargeCapacity": 6_058,
            "FullChargeCapacity": 5_906,
            "MaxCapacity": 100,
            "FullyCharged": true,
            "RemainingCapacity": 5_906,
        ],
    ]

    @MainActor private static let scenarios: [Scenario] = [
        Scenario(
            name: "discharging-95-minutes",
            battery: [
                "CurrentCapacity": 64, "IsCharging": false, "ExternalConnected": false,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": -1_000,
                "TimeRemaining": 95, "AtCriticalLevel": false, "AdapterDetails": NSNull(),
            ],
            systemWatts: 14.8, adapterInputWatts: 0, batteryTemperature: 31.4),
        Scenario(
            name: "charging-30",
            battery: [
                "CurrentCapacity": 30, "IsCharging": true, "ExternalConnected": true,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": 2_123,
                "TimeRemaining": 102, "AtCriticalLevel": false,
            ],
            systemWatts: 27.4, adapterInputWatts: 55.4, batteryTemperature: 34.8),
        Scenario(
            name: "charging-80",
            battery: [
                "CurrentCapacity": 80, "IsCharging": true, "ExternalConnected": true,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": 2_123,
                "TimeRemaining": 35, "AtCriticalLevel": false,
            ],
            systemWatts: 27.4, adapterInputWatts: 55.4, batteryTemperature: 34.8),
        Scenario(
            name: "full", battery: [:],
            systemWatts: 21.0, adapterInputWatts: 21.4, batteryTemperature: 30.2),
        Scenario(
            name: "charge-paused-with-hint",
            battery: [
                "CurrentCapacity": 80, "IsCharging": false, "ExternalConnected": true,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": 0,
                "TimeRemaining": 65_535, "AtCriticalLevel": false,
            ],
            systemWatts: 18.6, adapterInputWatts: 19.1, batteryTemperature: 29.8),
        Scenario(
            name: "low",
            battery: [
                "CurrentCapacity": 8, "IsCharging": false, "ExternalConnected": false,
                "FullyCharged": false, "CycleCount": 980, "Voltage": 12_000,
                "Amperage": -1_400, "TimeRemaining": 11, "AtCriticalLevel": true,
                "AdapterDetails": NSNull(),
                "BatteryData": [
                    "AppleRawMaxCapacity": 3_500, "AppleRawCurrentCapacity": 280,
                    "NominalChargeCapacity": 3_500, "FullChargeCapacity": 3_500,
                    "RemainingCapacity": 280,
                ],
            ],
            systemWatts: 18.5, adapterInputWatts: 0, batteryTemperature: 38.6),
        Scenario(
            name: "low-charging",
            battery: [
                "CurrentCapacity": 8, "IsCharging": true, "ExternalConnected": true,
                "FullyCharged": false, "Voltage": 13_000, "Amperage": 769,
                "TimeRemaining": 384, "AtCriticalLevel": false,
            ],
            systemWatts: 14.0, adapterInputWatts: 24.0, batteryTemperature: 34.0),
        Scenario(
            name: "low-power-mode",
            battery: [
                "CurrentCapacity": 35, "IsCharging": false, "ExternalConnected": false,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": -550,
                "TimeRemaining": 203, "AtCriticalLevel": false, "AdapterDetails": NSNull(),
            ],
            lowPowerMode: true,
            systemWatts: 9.2, adapterInputWatts: 0, batteryTemperature: 30.5),
        Scenario(
            name: "adapter-unknown",
            battery: [
                "CurrentCapacity": 54, "IsCharging": true, "ExternalConnected": true,
                "FullyCharged": false, "Voltage": 13_191, "Amperage": 2_123,
                "TimeRemaining": 52, "AtCriticalLevel": false, "AdapterDetails": NSNull(),
            ],
            systemWatts: 27.4, adapterInputWatts: nil, batteryTemperature: 34.2),
        Scenario(
            name: "desktop", battery: nil, batteryPresence: .absent,
            systemWatts: 22.4, adapterInputWatts: nil, batteryTemperature: nil),
        Scenario(
            name: "battery-unreadable", battery: nil, batteryPresence: .unreadable,
            systemWatts: 18.4, adapterInputWatts: nil, batteryTemperature: nil),
        Scenario(
            name: "missing", battery: nil, batteryPresence: .present,
            systemWatts: nil, adapterInputWatts: nil, batteryTemperature: nil),
        Scenario(
            name: "heavy-load",
            battery: [
                "CurrentCapacity": 57, "IsCharging": false, "ExternalConnected": true,
                "FullyCharged": false, "CycleCount": 214, "Voltage": 11_840,
                "Amperage": -2_300, "TimeRemaining": 95, "AtCriticalLevel": false,
                "AdapterDetails": ["Watts": 67, "AdapterVoltage": 20_000, "Current": 3_350],
                "BatteryData": [
                    "DesignCapacity": 6_075, "AppleRawMaxCapacity": 5_590,
                    "AppleRawCurrentCapacity": 3_186, "NominalChargeCapacity": 5_590,
                    "FullChargeCapacity": 5_590, "RemainingCapacity": 3_186,
                ],
            ],
            systemWatts: 88.0, adapterInputWatts: 61.5, batteryTemperature: 41.2),
        Scenario(
            name: "loading", battery: nil, batteryPresence: .unsampled,
            systemWatts: nil, adapterInputWatts: nil, batteryTemperature: nil),
    ]

    @MainActor
    private static func batteryProperties(for scenario: Scenario) -> [String: Any]? {
        if scenario.batteryPresence == .absent || scenario.batteryPresence == .unreadable
            || scenario.batteryPresence == .unsampled
        {
            return nil
        }
        guard let overrides = scenario.battery else {
            return ["BatteryInstalled": true]
        }
        var properties = Self.realMacBookBattery
        for (key, value) in overrides {
            if value is NSNull {
                properties.removeValue(forKey: key)
            } else if key == "BatteryData", let updates = value as? [String: Any],
                var data = properties[key] as? [String: Any]
            {
                data.merge(updates) { _, update in update }
                properties[key] = data
            } else {
                properties[key] = value
            }
        }
        return properties
    }

    @MainActor
    private static func fixture(at date: Date, index: Int, scenario: Scenario) -> HardwareSnapshot {
        let wave = sin(Double(index) / 60) * 0.8 + sin(Double(index) / 7) * 0.2
        var system = SystemMetrics()
        system.cpuUsage = 0.24 + wave * 0.05
        let serviceFound = scenario.batteryPresence != .absent
        var properties = Self.batteryProperties(for: scenario)
        if let currentProperties = properties,
            let finalCapacity = currentProperties["CurrentCapacity"] as? NSNumber,
            let maximumCapacity = currentProperties["MaxCapacity"] as? NSNumber,
            maximumCapacity.doubleValue > 0,
            let batteryWatts = BatteryServiceReading.read(
                serviceFound: serviceFound, properties: currentProperties).battery?.watts
        {
            let endingPercent = finalCapacity.doubleValue / maximumCapacity.doubleValue * 100
            let elapsedSeconds = Double(450 - index) * 2
            let chargePercent = min(
                100,
                max(0, endingPercent - batteryWatts * elapsedSeconds / 3_600 / 70 * 100))
            let sampleCapacity = maximumCapacity.doubleValue * chargePercent / 100
            var updatedProperties = currentProperties
            updatedProperties["CurrentCapacity"] = sampleCapacity
            var batteryData = updatedProperties["BatteryData"] as? [String: Any] ?? [:]
            batteryData["CurrentCapacity"] = chargePercent
            if let fullCapacity = batteryData["AppleRawMaxCapacity"] as? NSNumber {
                let rawCurrentCapacity = fullCapacity.doubleValue * chargePercent / 100
                batteryData["AppleRawCurrentCapacity"] = rawCurrentCapacity
                batteryData["RemainingCapacity"] = rawCurrentCapacity
            }
            updatedProperties["BatteryData"] = batteryData
            properties = updatedProperties
        }
        let batteryService = BatteryServiceReading.read(
            serviceFound: serviceFound, properties: properties)
        let sensors: [TemperatureSensor] = scenario.batteryTemperature.map {
            [TemperatureSensor(
                id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                group: .battery, celsius: $0)]
        } ?? []
        return HardwareSnapshot(
            model: scenario.batteryPresence == .absent
                ? "Mac mini · Apple M4 Pro" : "MacBook Pro · Apple M3 Pro",
            pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 52 + wave * 3),
            fans: .available([]), sensors: sensors,
            power: PowerReadings(
                systemWatts: scenario.systemWatts.map { $0 + wave },
                adapterInputWatts: scenario.adapterInputWatts.map {
                    $0 > 0 ? $0 + wave : 0
                },
                battery: batteryService.battery, adapter: batteryService.adapter,
                batteryPresence: scenario.batteryPresence ?? batteryService.presence),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}
