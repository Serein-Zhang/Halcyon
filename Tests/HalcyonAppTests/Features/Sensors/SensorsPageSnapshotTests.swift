import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Offscreen renders of the Sensors page with a long chip group, folded and unfolded, in both
/// appearances. Enabled only when `HALCYON_UI_SNAPSHOT_DIR` names an output folder.
@Suite(.serialized)
struct SensorsPageSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderSensorsPage() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "halcyon.sensors-snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["hid:PMU tdie3", "hid:PMU2 tdie2"], forKey: SettingsKey.favoriteSensorIDs)
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.mainWindowVisible = true
        let state = PanelState(client: nil, installer: nil, defaults: defaults)
        let preferences = SensorPreferences(defaults: defaults)
        let alerts = TemperatureAlertController(defaults: defaults)
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        _ = NSApplication.shared

        func page() -> some View {
            SensorsView()
                .font(DesignTokens.TypeSize.bodyFont)
                .environmentObject(state)
                .environmentObject(model)
                .environmentObject(preferences)
                .environmentObject(alerts)
                .environment(\.chartRendersFinalSample, true)
                .defaultAppStorage(defaults)
        }
        for (appearanceName, appearance) in [
            ("light", NSAppearance.Name.aqua), ("dark", .darkAqua),
        ] {
            try Self.render(
                page(), size: NSSize(width: 660, height: 900), appearance: appearance,
                to: directory.appendingPathComponent("sensors-before-first-sample-\(appearanceName).png"))
        }

        for index in 0..<180 {
            let sample = Self.fixture(at: end.addingTimeInterval(Double(index - 179) * 2), index: index)
            model.record(sample, includedRawSMC: true)
            state.snapshot = sample
        }


        let folded = SensorGroupDisclosure()
        var unfolded = SensorGroupDisclosure()
        unfolded.setExpanded(true, for: .soc)
        unfolded.setExpanded(true, for: .smcRaw)
        let variants: [(name: String, disclosure: SensorGroupDisclosure, size: NSSize)] = [
            ("folded", folded, NSSize(width: 960, height: 1500)),
            ("unfolded", unfolded, NSSize(width: 960, height: 2700)),
            ("folded-narrow", folded, NSSize(width: 660, height: 1700)),
        ]
        for (appearanceName, appearance) in [
            ("light", NSAppearance.Name.aqua), ("dark", .darkAqua),
        ] {
            for variant in variants {
                defaults.set(variant.disclosure.rawValue, forKey: SensorGroupDisclosure.storageKey)
                try Self.render(
                    page(), size: variant.size, appearance: appearance,
                    to: directory.appendingPathComponent(
                        "sensors-\(variant.name)-\(appearanceName).png"))
            }
        }
        let sensor = try #require(state.snapshot?.sensors.first { $0.id == "hid:PMU2 tdie2" })
        defaults.set(HistoryLength.sixtyMinutes.rawValue, forKey: SettingsKey.historyLength)
        defaults.set(ChartRange.thirtyMinutes.rawValue, forKey: SettingsKey.chartRange)
        for (unitName, unit) in [
            ("celsius", TemperatureUnit.celsius), ("fahrenheit", .fahrenheit),
        ] {
            defaults.set(unit.rawValue, forKey: SettingsKey.temperatureUnit)
            for (appearanceName, appearance) in [
                ("light", NSAppearance.Name.aqua), ("dark", .darkAqua),
            ] {
                if unit == .fahrenheit {
                    defaults.set(folded.rawValue, forKey: SensorGroupDisclosure.storageKey)
                    try Self.render(
                        page(), size: NSSize(width: 660, height: 1700), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "sensors-folded-narrow-fahrenheit-\(appearanceName).png"))
                }
                let detail = SensorDetailView(sensor: sensor)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .environmentObject(state)
                    .environmentObject(model)
                    .environmentObject(preferences)
                    .environmentObject(alerts)
                    .environment(\.chartRendersFinalSample, true)
                    .defaultAppStorage(defaults)
                try Self.render(
                    detail, size: NSSize(width: 700, height: 1050), appearance: appearance,
                    to: directory.appendingPathComponent("sensors-detail-\(unitName)-\(appearanceName).png"))
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderRawSMCReadStates() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "halcyon.sensors-raw-snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var disclosure = SensorGroupDisclosure()
        disclosure.setExpanded(true, for: .smcRaw)
        defaults.set(disclosure.rawValue, forKey: SensorGroupDisclosure.storageKey)
        let preferences = SensorPreferences(defaults: defaults)
        let alerts = TemperatureAlertController(defaults: defaults)
        var model = AppModel(settings: AppSettings(defaults: defaults))
        var state = PanelState(client: nil, installer: nil, defaults: defaults)
        _ = NSApplication.shared

        func page() -> some View {
            SensorsView()
                .font(DesignTokens.TypeSize.bodyFont)
                .environmentObject(state)
                .environmentObject(model)
                .environmentObject(preferences)
                .environmentObject(alerts)
                .environment(\.chartRendersFinalSample, true)
                .defaultAppStorage(defaults)
        }

        func renderPage(_ name: String, appearance: NSAppearance.Name) throws {
            let height: CGFloat = state.snapshot == nil ? 1050 : 2000
            try Self.render(
                page(), size: NSSize(width: 660, height: height), appearance: appearance,
                to: directory.appendingPathComponent("\(name)-\(appearance == .darkAqua ? "dark" : "light").png"))
        }

        let appearances: [NSAppearance.Name] = [.aqua, .darkAqua]
        for appearance in appearances {
            try renderPage("raw-not-requested", appearance: appearance)
        }

        model.beginSample(includingRawSMC: true)
        for appearance in appearances {
            try renderPage(
                "raw-reading-before-first-snapshot", appearance: appearance)
        }

        model = AppModel(settings: AppSettings(defaults: defaults))
        state = PanelState(client: nil, installer: nil, defaults: defaults)
        let noRawKeys = Self.fixture(
            at: Date(timeIntervalSince1970: 1_800_000_000), index: 0, includeRawSMC: false)
        model.record(noRawKeys, includedRawSMC: true)
        state.snapshot = noRawKeys
        for appearance in appearances {
            try renderPage(
                "raw-completed-no-keys", appearance: appearance)
        }

        model = AppModel(settings: AppSettings(defaults: defaults))
        state = PanelState(client: nil, installer: nil, defaults: defaults)
        let partial = Self.fixture(
            at: Date(timeIntervalSince1970: 1_800_000_000), index: 0)
        model.record(partial, includedRawSMC: false)
        state.snapshot = partial
        for appearance in appearances {
            try renderPage(
                "raw-partial-inventory-not-completed", appearance: appearance)
        }

        let noSearchMatches = RawSensorsGroup(
            sensors: [], hasKnownRawSensors: true,
            rawSMCReadUpdates: model.rawSMCReadUpdates,
            isSearching: true, expanded: .constant(true),
            window: SensorWindow(unit: .celsius, compact: false),
            historyUpdates: model.historyUpdates, open: { _ in })
            .font(DesignTokens.TypeSize.bodyFont)
            .environmentObject(preferences)
            .frame(width: 660, height: 240)
            .background(DesignTokens.Colors.canvas)
        for appearance in appearances {
            try Self.render(
                noSearchMatches, size: NSSize(width: 660, height: 240), appearance: appearance,
                to: directory.appendingPathComponent(
                    "raw-search-no-matches-\(appearance == .darkAqua ? "dark" : "light").png"))
        }
    }

    @MainActor
    private static func render<Content: View>(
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
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    /// Fourteen chip sensors spread across the ramp, one of them unreadable, plus the short
    /// groups and two raw SMC keys.
    private static func fixture(at date: Date, index: Int, includeRawSMC: Bool = true) -> HardwareSnapshot {
        let wave = sin(Double(index) / 30) * 0.8 + sin(Double(index) / 7) * 0.2
        let chip: [(String, Double)] = [
            ("PMU tdie1", 52), ("PMU tdie2", 55), ("PMU tdie3", 61), ("PMU tdie4", 58),
            ("PMU tdie5", 66), ("PMU tdie6", 71), ("PMU tdie7", 49), ("PMU tdie8", 63),
            ("PMU2 tdie1", 74), ("PMU2 tdie2", 83), ("PMU2 tdie3", 57), ("PMU2 tdie4", 60),
            ("PMU2 tdie5", 46), ("PMU2 tdie6", .nan),
        ]
        var system = SystemMetrics()
        system.cpuUsage = 0.3 + wave * 0.05
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro", pressure: .nominal,
            // Like HardwareMonitor, the primary reading is the hottest PMU die (PMU2 tdie2 here).
            temperature: TemperatureReading(
                label: String(localized: "PMU tdie 最高读数"), celsius: 83 + wave * 2),
            fans: .available([
                FanReading(id: 0, rpm: 1800 + wave * 100, minimumRPM: 1200, maximumRPM: 6000)
            ]),
            sensors: chip.map { name, celsius in
                TemperatureSensor(
                    id: "hid:\(name)", name: name, source: name, group: .soc,
                    celsius: celsius + wave * 2)
            } + [
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp",
                    group: .storage, celsius: 39),
                TemperatureSensor(
                    id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                    group: .battery, celsius: 32),
                TemperatureSensor(
                    id: "hid:PMU tcal", name: "PMU tcal", source: "PMU tcal", group: .other,
                    celsius: 51),
            ] + (includeRawSMC ? [
                TemperatureSensor(
                    id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 31.5),
                TemperatureSensor(
                    id: "smc:Tp01", name: "Tp01", source: "Tp01", group: .smcRaw, celsius: 58.2),
            ] : []),
            power: PowerReadings(systemWatts: 32 + wave * 3, adapterInputWatts: 48),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}
