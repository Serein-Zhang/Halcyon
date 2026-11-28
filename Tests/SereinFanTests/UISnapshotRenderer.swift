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
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<451 {
            let sample = fixture(at: end.addingTimeInterval(Double(index - 450) * 2), index: index)
            model.record(sample)
            state.snapshot = sample
        }
        let curve = FanCurve.template(
            id: try #require(UUID(uuidString: "D2E74F49-753D-4998-A34E-53882B04E441")),
            name: "Snapshot curve")
        try #require(state.saveCurve(curve))
        automation.load()
        try #require(
            automation.save(
                AutomationRule(
                    id: try #require(UUID(uuidString: "4159968F-A139-4C8F-AE39-097146431908")),
                    isEnabled: true,
                    condition: .cpu(percent: 80, seconds: 30), action: .boost(.full))))
        try #require(
            automation.save(
                AutomationRule(
                    id: try #require(UUID(uuidString: "614E5734-875E-4736-A7D9-511A15E21625")),
                    isEnabled: true,
                    condition: .temperature(
                        sensorID: FanCurve.primarySensorID, celsius: 85, seconds: 30),
                    action: .automatic)))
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
                if page == .fanControl {
                    draft.curveDraft = curve
                }
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 1180, height: 760),
                    appearance: appearance,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name).png"))
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 1180, height: 2400),
                    appearance: appearance,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name)-full.png")
                )
                try render(
                    hosted(MainWindowView()), size: NSSize(width: 900, height: 600),
                    appearance: appearance,
                    to: directory.appendingPathComponent(
                        "window-\(page.rawValue)-\(name)-narrow.png"))
                if page == .fanControl {
                    try render(
                        hosted(MainWindowView()), size: NSSize(width: 900, height: 3000),
                        appearance: appearance,
                        to: directory.appendingPathComponent(
                            "window-\(page.rawValue)-\(name)-narrow-full.png"))
                }
                draft.curveDraft = nil
            }
            if requestedPages?.contains("panel") ?? true {
                try render(
                    hosted(MenuBarPanel()), size: nil, appearance: appearance,
                    to: directory.appendingPathComponent("panel-\(name).png"))
            }
            if requestedPages?.contains("components") ?? true {
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false),
                    size: NSSize(width: 1080, height: 1240), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name).png"))
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false),
                    size: NSSize(width: 1080, height: 1800), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name)-full.png"))
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false),
                    size: NSSize(width: 660, height: 2200), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name)-narrow.png"))
            }
            if requestedPages?.contains(SidebarPage.settings.rawValue) ?? true {
                for category in SettingsCategory.allCases {
                    try render(
                        hosted(SettingsView(category: category)),
                        size: NSSize(width: 900, height: 2400),
                        appearance: appearance,
                        to: directory.appendingPathComponent(
                            "settings-\(category.rawValue)-\(name).png"))
                    try render(
                        hosted(SettingsView(category: category)),
                        size: NSSize(width: 660, height: 2400),
                        appearance: appearance,
                        to: directory.appendingPathComponent(
                            "settings-\(category.rawValue)-\(name)-narrow.png"))
                }
            }
        }
    }

    /// Static visual coverage only. Hover, keyboard delivery and motion need a live window.
    private struct ComponentGallery: View {
        @State private var choice = 0
        private let start = Date(timeIntervalSince1970: 1_800_000_000)
        private var domain: ClosedRange<Date> { start...start.addingTimeInterval(120) }
        private var points: [SeriesPoint] {
            (0...60).map { index in
                SeriesPoint(
                    date: start.addingTimeInterval(Double(index) * 2),
                    value: 44 + sin(Double(index) * 0.18) * 12 + Double(index) * 0.2,
                    segment: 0)
            }
        }

        var body: some View {
            PageScaffold(
                title: "Design foundations",
                subtitle: "Readouts · absolute temperature · semantic color · continuous history"
            ) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        KeyReadoutTile(
                            title: "CPU", value: "48", numericValue: 48, unit: "%",
                            points: points, domain: domain, tint: DesignTokens.Colors.cpu)
                        DesignCard(hoverable: false) {
                            CardHeaderRow("Readouts", symbol: "gauge.with.dots.needle.33percent")
                        } content: {
                            HStack(spacing: 32) {
                                DesignReadout(value: "62.4", numericValue: 62.4, unit: "W")
                                DesignReadout(value: nil, unit: "RPM")
                            }
                        }
                    }
                    DesignCard(hoverable: false) {
                        CardHeaderRow("Absolute temperature", symbol: "thermometer.medium")
                    } content: {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 140), spacing: 16)],
                            spacing: 16
                        ) {
                            ForEach([30, 50, 61, 70, 85, 90, 95, 105], id: \.self) { value in
                                TemperatureGauge(celsius: Double(value))
                                    .frame(width: 140, height: 140)
                            }
                            TemperatureGauge(celsius: nil)
                                .frame(width: 140, height: 140)
                        }
                    }
                    DesignCard(hoverable: false) {
                        CardHeaderRow("Intensity & state", symbol: "waveform.path")
                    } content: {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(spacing: 16) {
                                LoadIntensityBar(fraction: 0.25, tint: DesignTokens.Colors.cpu)
                                LoadIntensityBar(fraction: 0.65, tint: DesignTokens.Colors.memory)
                                LoadIntensityBar(
                                    fraction: 0.95, tint: DesignTokens.Colors.cpu,
                                    statusColor: DesignTokens.Colors.statusAttention)
                                LoadIntensityBar(fraction: nil, tint: DesignTokens.Colors.cpu)
                            }
                            HStack(spacing: 12) {
                                StatusCapsule(title: "清晏", color: DesignTokens.Colors.accent)
                                StatusCapsule(
                                    title: "微澜", color: DesignTokens.Colors.statusAttention)
                                StatusCapsule(
                                    title: "风起", color: DesignTokens.Colors.statusElevated)
                                StatusCapsule(
                                    title: "Critical", color: DesignTokens.Colors.statusCritical)
                            }
                        }
                    }
                    DesignCard(hoverable: false) {
                        CardHeaderRow("Controls", symbol: "slider.horizontal.3")
                    } content: {
                        VStack(alignment: .leading, spacing: 16) {
                            SegmentedControl(
                                "Mode",
                                options: [
                                    .init("Automatic", value: 0), .init("Custom", value: 1),
                                    .init("Full speed", value: 2),
                                ], selection: $choice
                            )
                            .frame(width: 420)
                            HStack(spacing: 16) {
                                Button("Apply") {}.buttonStyle(.borderedProminent)
                                Button("Edit") {}.buttonStyle(.bordered)
                                Button("Disabled") {}.buttonStyle(.bordered).disabled(true)
                                Button("Press feedback") {}.buttonStyle(PressScaleButtonStyle())
                            }
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                                Text("Sidebar")
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                Button("Selected") {}
                                    .buttonStyle(SidebarRowButtonStyle(selected: true))
                                    .frame(width: 220)
                            }
                        }
                    }
                    DesignCard(hoverable: false) {
                        CardHeaderRow("History", symbol: "chart.xyaxis.line")
                    } content: {
                        LiveChart(
                            title: "Load",
                            series: [
                                LiveChartSeries(
                                    id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                                    points: points)
                            ],
                            domain: domain, format: { String(format: "%.0f %%", $0) },
                            scale: .percentage, threshold: 80, height: 160, startLabel: "−2 min")
                    }
                }
            }
            .background(DesignTokens.Colors.canvas)
            .tint(DesignTokens.Colors.accent)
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
                .background(DesignTokens.Colors.canvas))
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
