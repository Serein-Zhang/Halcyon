import AppKit
import Foundation
import MistCore
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI
@testable import SereinFan

@Suite(.serialized)
struct UISnapshotRenderer {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPages() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "halcyon.snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "halcyon.onboarding.completed.v1")
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.applyModules(Set(AppModule.allCases))
        model.mainWindowVisible = true
        model.popoverVisible = true
        let state = PanelState(client: nil, installer: nil, defaults: defaults)
        let draft = FanControlDraft()
        let login = LaunchAtLoginController()
        let alerts = TemperatureAlertController(defaults: defaults)
        let preferences = SensorPreferences(defaults: defaults)
        let automation = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
        let access = ProAccess(
            storage: SnapshotLicenseStorage(), publicKey: ProAccess.publicKey,
            now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let updater = Updater()
        let end = Date()
        for index in 0..<451 {
            let sample = fixture(at: end.addingTimeInterval(Double(index - 450) * 2), index: index)
            model.record(sample)
            state.snapshot = sample
        }
        func hosted<Content: View>(_ content: Content) -> some View {
            content.font(.app(.body))
                .environmentObject(state)
                .environmentObject(model)
                .environmentObject(draft)
                .environmentObject(login)
                .environmentObject(alerts)
                .environmentObject(preferences)
                .environmentObject(automation)
                .environmentObject(updater)
                .environmentObject(access)
                .environment(\.appActions, AppActions())
                .defaultAppStorage(defaults)
        }
        _ = NSApplication.shared
        let requestedPages = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_PAGES"].map {
            Set($0.split(separator: ",").map { String($0) })
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for page in SidebarPage.allCases
            where requestedPages?.contains(page.rawValue) ?? true {
                model.selection = page
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 1100, height: 720),
                    appearance: appearance,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name).png"))
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 1100, height: 2400),
                    appearance: appearance,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name)-full.png")
                )
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 780, height: 720),
                    appearance: appearance,
                    to: directory.appendingPathComponent(
                        "window-\(page.rawValue)-\(name)-narrow.png"))
            }
            try render(
                hosted(TemperatureGaugeBoundaryGallery())
                    .environment(\.surfaceIsActive, false),
                size: NSSize(width: 1080, height: 860), appearance: appearance,
                to: directory.appendingPathComponent(
                    "temperature-gauge-boundaries-\(name).png"))
            if requestedPages?.contains("panel") ?? true {
                try render(
                    hosted(MenuBarPanel()), size: nil, appearance: appearance,
                    to: directory.appendingPathComponent("panel-\(name).png"))
            }
            if requestedPages == nil {
                try render(
                    InteractionGallery(), size: nil, appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name).png"))
            }
            if requestedPages?.contains(SidebarPage.settings.rawValue) ?? true {
                let disclosureIDs = [
                    SettingsDisclosureID.general, SettingsDisclosureID.modules,
                    SettingsDisclosureID.appearance, SettingsDisclosureID.menuBar,
                    SettingsDisclosureID.hotkeys, SettingsDisclosureID.notifications,
                    SettingsDisclosureID.sampling, SettingsDisclosureID.helper,
                    SettingsDisclosureID.pro, SettingsDisclosureID.updates,
                    SettingsDisclosureID.about,
                ]
                let disclosureKeys = disclosureIDs.map {
                    SettingsKey.settingsDisclosureExpanded($0)
                }
                for key in disclosureKeys {
                    defaults.set(true, forKey: key)
                }
                defer {
                    for key in disclosureKeys {
                        defaults.removeObject(forKey: key)
                    }
                }
                model.selection = .settings
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 1100, height: 2400),
                    appearance: appearance,
                    to: directory.appendingPathComponent("settings-expanded-\(name).png"))
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 780, height: 2400),
                    appearance: appearance,
                    to: directory.appendingPathComponent("settings-expanded-\(name)-narrow.png"))
            }
        }
    }

    /// Every button style in every pointer state, side by side: hover and press cannot be captured
    /// from a real pointer offscreen, so the appearances are driven directly.
    private struct InteractionGallery: View {
        private let states: [(String, InteractionState)] = [
            ("rest", InteractionState()),
            ("hover", InteractionState(isHovered: true)),
            ("pressed", InteractionState(isHovered: true, isPressed: true)),
            ("disabled", InteractionState(isHovered: true, isEnabled: false)),
        ]
        @State private var choice: Int? = 1

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(states, id: \.0) { title, state in
                    HStack(spacing: 18) {
                        Text(verbatim: title).font(.caption.monospaced()).frame(
                            width: 60, alignment: .leading)
                        PrimaryButtonAppearance(
                            label: Text(verbatim: "Apply"), state: state, tint: Theme.accentFill)
                        SoftButtonAppearance(label: Text(verbatim: "Edit"), state: state)
                        SoftButtonAppearance(
                            label: Text(verbatim: "Back to auto"), state: state, tint: Theme.accent)
                        SoftButtonAppearance(
                            label: Text(verbatim: "Delete"), state: state, tint: Theme.alarm)
                        QuietButtonAppearance(
                            label: Label {
                                Text(verbatim: "Window")
                            } icon: {
                                Image(systemName: "macwindow")
                            }, state: state)
                        QuietButtonAppearance(
                            label: Text(verbatim: "More…"), state: state, isLink: true)
                        RowButtonAppearance(
                            label: Text(verbatim: "Row").frame(width: 80, alignment: .leading)
                                .padding(6), state: state)
                        CardButtonAppearance(
                            label: VStack(alignment: .leading, spacing: 6) {
                                CardHeader("Card", symbol: "cpu", tint: Theme.cpu)
                                Text(verbatim: "42 %").font(.title2)
                            }
                            .padding(14)
                            .frame(width: 170, alignment: .leading),
                            state: state, selected: title == "rest", tint: Theme.cpu)
                    }
                }
                SegmentedChoice(
                    "Mode",
                    options: [
                        .init(0, title: "Auto"), .init(1, title: "Balanced"),
                        .init(2, title: "Strong"), .init(3, title: "Full"),
                    ],
                    selection: $choice
                )
                .frame(width: 360)
                HStack(spacing: 12) {
                    StatusPill(title: "Normal", color: Theme.normalTemperature)
                    StatusPill(title: "Warm", color: Theme.warning)
                    IconTile("fanblades", tint: Theme.fanColor(0), size: 40)
                    MeterBar(fraction: 0.62, tint: Theme.cpu).frame(width: 160)
                }
            }
            .padding(24)
            .background(PageBackdrop())
        }
    }
    private struct TemperatureGaugeBoundaryGallery: View {
        private static let readings: [(label: String, celsius: Double?)] = [
            ("20", 20), ("79.9", 79.9), ("80", 80), ("88.5", 88.5), ("91.1", 91.1),
            ("94.9", 94.9), ("95", 95), ("95.1", 95.1), ("110", 110), ("—", nil),
        ]

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                group(size: 150, readingSize: 32)
                group(size: 196, readingSize: 42)
            }
            .padding(16)
        }

        private func group(size: CGFloat, readingSize: CGFloat) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "\(Int(size)) pt")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(size), spacing: 8), count: 5),
                    spacing: 8
                ) {
                    ForEach(Array(Self.readings.enumerated()), id: \.offset) { reading in
                        let (label, celsius) = reading.element
                        RingGauge(fraction: celsius.map(TemperatureScale.gaugeFraction)) {
                            VStack(spacing: 1) {
                                RollingReadout(
                                    text: label,
                                    font: .instrumentDigits(size: readingSize, weight: .light),
                                    color: TemperatureScale.readoutNSColor(
                                        celsius, style: Palette.temperatureGaugeStyle))
                                if celsius != nil {
                                    Text(verbatim: "°C")
                                        .font(.app(.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: size, height: size)
                    }
                }
            }
        }
    }

    @MainActor
    private func render<Content: View>(
        _ view: Content, size: NSSize?, appearance: NSAppearance.Name, to url: URL
    ) throws {
        let hosting = NSHostingView(
            rootView:
                view
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size ?? NSSize(width: 414, height: 900)),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        let target = size ?? hosting.fittingSize
        window.setContentSize(target)
        hosting.frame = NSRect(origin: .zero, size: target)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(target.width * 2),
                pixelsHigh: Int(target.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = target
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private func fixture(at date: Date, index: Int) -> HardwareSnapshot {
        var system = SystemMetrics()
        // A slow swell plus a little jitter, so charts look like a real session rather than a tone.
        let wave = sin(Double(index) / 60) * 0.8 + sin(Double(index) / 7) * 0.2
        system.cpuUsage = 0.32 + wave * 0.08
        system.cpuCoreUsage = (0..<10).map { 0.15 + Double($0) * 0.035 + wave * 0.03 }
        system.performanceCoreCount = 8
        system.efficiencyCoreCount = 2
        system.loadAverage1 = 2.1
        system.loadAverage5 = 1.8
        system.loadAverage15 = 1.6
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = 18 * 1_073_741_824
        system.memoryWiredBytes = 4 * 1_073_741_824
        system.memoryCompressedBytes = 2 * 1_073_741_824
        system.memoryCachedBytes = 3 * 1_073_741_824
        system.swapUsedBytes = 512 * 1_048_576
        system.swapTotalBytes = 1_073_741_824
        system.memoryPressure = .normal
        system.diskTotalBytes = 1_000_000_000_000
        system.diskAvailableBytes = 420_000_000_000
        system.diskReadBytesPerSecond = 12_000_000 + wave * 2_000_000
        system.diskWriteBytesPerSecond = 4_000_000 + wave * 1_000_000
        system.networkDownloadBytesPerSecond = 2_000_000 + wave * 500_000
        system.networkUploadBytesPerSecond = 400_000 + wave * 100_000
        system.networkInterfaceName = "en0"
        system.gpuUsagePercent = 26 + wave * 8
        let battery = BatteryReadings.parse([
            "CurrentCapacity": 82, "MaxCapacity": 100, "IsCharging": true,
            "ExternalConnected": true, "CycleCount": 128, "DesignCapacity": 6000,
            "AppleRawMaxCapacity": 5700, "Voltage": 12000, "Amperage": 1000,
        ])
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 54 + wave * 3),
            fans: .available([
                FanReading(id: 0, rpm: 1800 + wave * 100, minimumRPM: 1200, maximumRPM: 6000),
                FanReading(id: 1, rpm: 1900 + wave * 100, minimumRPM: 1200, maximumRPM: 6000),
            ]),
            sensors: (1...6).map { die in
                TemperatureSensor(
                    id: "hid:PMU tdie\(die)", name: "PMU tdie\(die)", source: "PMU tdie\(die)",
                    group: .soc, celsius: 50 + Double(die) * 1.4 + wave * 3)
            } + [
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp", group: .storage,
                    celsius: 39),
                TemperatureSensor(
                    id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                    group: .battery, celsius: 32),
                TemperatureSensor(
                    id: "hid:PMU tcal", name: "PMU tcal", source: "PMU tcal", group: .other,
                    celsius: 51),
                TemperatureSensor(
                    id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 31.5),
                TemperatureSensor(
                    id: "smc:Tp01", name: "Tp01", source: "Tp01", group: .smcRaw, celsius: 58.2),
            ],
            power: PowerReadings(
                systemWatts: 32 + wave * 3, adapterInputWatts: 48, battery: battery),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}

private final class SnapshotLicenseStorage: LicenseStorage {
    private var values: [String: Data] = [:]
    func read(_ account: String) throws -> Data? { values[account] }
    func write(_ data: Data, account: String) throws { values[account] = data }
    func delete(_ account: String) throws { values.removeValue(forKey: account) }
}
