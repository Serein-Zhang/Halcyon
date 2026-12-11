import HalcyonTestSupport
import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI
@testable import HalcyonApp

@Suite(.serialized)
struct UISnapshotRenderer {
    /// Renders in `HALCYON_UI_SNAPSHOT_LANGUAGE` (Chinese when unset); see `SnapshotLanguage`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPages() async throws {
        try await renderPages(in: SnapshotLanguage.requested())
    }

    /// Every main-window page plus the shared extras, with strings looked up in `language`.
    @MainActor
    func renderPages(in language: SnapshotLanguage) async throws {
        try await language.rendering { try await renderEveryPage(in: language) }
    }

    @MainActor
    private func renderEveryPage(in language: SnapshotLanguage) async throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Finish asynchronous fixture loading before AppKit's nested rendering run loops.
        let sweep = SweepViewModel()
        await sweep.start(.startupVolume, service: ModuleSnapshotFixtures.sweepService).value
        let tools = try await ModuleSnapshotFixtures.dailyToolsModel()
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.snapshot")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let extensionSupportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "HalcyonUISnapshotExtensions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: extensionSupportDirectory) }
        let extensionsModel = ExtensionsModel(
            defaults: defaults, paths: ExtensionPaths(supportDirectory: extensionSupportDirectory))
        #if DEBUG
        extensionsModel.showSnapshot(
            records: try ExtensionFixtures.records(in: language), isActive: true)
        #endif
        defaults.set(true, forKey: "halcyon.onboarding.completed.v1")
        let settings = AppSettings(defaults: defaults)
        let model = AppModel(settings: settings)
        model.applyModules(Set(AppModule.allCases))
        model.mainWindowVisible = true
        model.mainWindowIsOpen = true
        model.popoverVisible = true
        let state = PanelState(client: nil, installer: nil, defaults: defaults)
        let draft = FanControlDraft()
        let login = LaunchAtLoginController()
        let alerts = TemperatureAlertController(defaults: defaults)
        let preferences = SensorPreferences(defaults: defaults)
        let automation = AutomationRulesController(defaults: defaults)
        let updater = Updater()
        let themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
        let unavailableSweep = UnavailableSweepService()
        let unavailableTools = UnavailableDailyToolsService()
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let standardBattery = BatteryReadings.parse([
            "CurrentCapacity": 82, "MaxCapacity": 100, "IsCharging": true,
            "ExternalConnected": true, "CycleCount": 128, "DesignCapacity": 6000,
            "AppleRawMaxCapacity": 5700, "Voltage": 12000, "Amperage": 1000,
        ])
        for index in 0..<451 {
            let sample = fixture(
                at: end.addingTimeInterval(Double(index - 450) * 2), index: index,
                battery: standardBattery)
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
        func hosted<Content: View>(
            _ content: Content, panelState: PanelState? = nil, appModel: AppModel? = nil
        ) -> some View {
            content.font(DesignTokens.TypeSize.bodyFont)
                .environmentObject(panelState ?? state)
                .environmentObject(appModel ?? model)
                .environmentObject(draft)
                .environmentObject(login)
                .environmentObject(alerts)
                .environmentObject(preferences)
                .environmentObject(extensionsModel)
                .environmentObject(automation)
                .environmentObject(updater)
                .environmentObject(themeManager)
                .environment(\.halcyonTheme, themeManager.descriptor)
                .environment(\.appActions, AppActions())
                .environment(\.sweepService, unavailableSweep)
                .environment(\.dailyToolsService, unavailableTools)
                .environment(\.chartRendersFinalSample, true)
                .defaultAppStorage(defaults)
        }
        _ = NSApplication.shared
        let requestedPages = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_PAGES"].map {
            Set($0.split(separator: ",").map { String($0) })
        }
        let nativeWindowSnapshots =
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_NATIVE_WINDOW"] == "1"
        func requested(_ page: String, alias: String? = nil) -> Bool {
            guard let requestedPages else { return true }
            return requestedPages.contains(page)
                || alias.map { requestedPages.contains($0) } == true
        }
        let pages = SidebarPage.allCases.filter { page in
            requested(
                page.rawValue,
                alias: page == .sweep || page == .dailyTools ? "module-states" : nil)
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for page in pages {
                model.selection = page
                if page == .fanControl {
                    draft.curveDraft = curve
                }
                try render(
                    hosted(MainWindowView(sidebarInitialWidth: SidebarWidthPreferences.defaultWidth)),
                    size: NSSize(width: 1180, height: 760),
                    appearance: appearance, nativeWindow: nativeWindowSnapshots,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name).png"))
                try render(
                    hosted(MainWindowView(sidebarInitialWidth: SidebarWidthPreferences.defaultWidth)),
                    size: NSSize(width: 1180, height: 2400),
                    appearance: appearance, nativeWindow: nativeWindowSnapshots,
                    to: directory.appendingPathComponent("window-\(page.rawValue)-\(name)-full.png")
                )
                try render(
                    hosted(MainWindowView(sidebarInitialWidth: SidebarWidthPreferences.defaultWidth)),
                    size: NSSize(width: 900, height: 600),
                    appearance: appearance, nativeWindow: nativeWindowSnapshots,
                    to: directory.appendingPathComponent(
                        "window-\(page.rawValue)-\(name)-narrow.png"))
                if page == .fanControl {
                    try render(
                        hosted(MainWindowView(sidebarInitialWidth: SidebarWidthPreferences.defaultWidth)),
                        size: NSSize(width: 900, height: 3000),
                        appearance: appearance, nativeWindow: nativeWindowSnapshots,
                        to: directory.appendingPathComponent(
                            "window-\(page.rawValue)-\(name)-narrow-full.png"))
                }
                draft.curveDraft = nil
            }
            if requested("sidebar-widths", alias: SidebarPage.overview.rawValue) {
                model.selection = .overview
                for (widthName, width) in [
                    ("minimum", SidebarWidthPreferences.minimum),
                    ("default", SidebarWidthPreferences.defaultWidth),
                    ("maximum", SidebarWidthPreferences.maximum),
                ] {
                    try render(
                        hosted(MainWindowView(sidebarInitialWidth: width)),
                        size: NSSize(width: 900, height: 600), appearance: appearance,
                        nativeWindow: nativeWindowSnapshots, expectedSidebarWidth: width,
                        to: directory.appendingPathComponent(
                            "window-sidebar-\(widthName)-\(name).png"))
                }
            }
            if requested("manual-updates") {
                try render(
                    hosted(UpdateSection().padding(24).background(DesignTokens.Colors.canvas)),
                    size: NSSize(width: 520, height: 180), appearance: appearance,
                    to: directory.appendingPathComponent("manual-updates-\(name).png"))
            }
            if requested("panel") {
                try render(
                    hosted(MenuBarPanel()), size: nil, appearance: appearance,
                    to: directory.appendingPathComponent("panel-\(name).png"))
            }
            if requested("components") {
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false)
                        .environment(\.chartRendersFinalSample, true),
                    size: NSSize(width: 1080, height: 1240), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name).png"))
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false)
                        .environment(\.chartRendersFinalSample, true),
                    size: NSSize(width: 1080, height: 1800), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name)-full.png"))
                try render(
                    ScrollView { ComponentGallery() }
                        .background(DesignTokens.Colors.canvas)
                        .environment(\.surfaceIsActive, false)
                        .environment(\.chartRendersFinalSample, true),
                    size: NSSize(width: 660, height: 2200), appearance: appearance,
                    to: directory.appendingPathComponent("components-\(name)-narrow.png"))
            }
            if requested("selection-controls") {
                for width in [CGFloat(760), CGFloat(430)] {
                    try render(
                        SelectionControlsGallery()
                            .environment(\.surfaceIsActive, false)
                            .environment(\.chartRendersFinalSample, true),
                        size: NSSize(width: width, height: 860), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "selection-controls-\(name)-\(Int(width)).png"))
                }
                try render(
                    SelectionControlsGallery()
                        .environment(\.surfaceIsActive, false)
                        .environment(\.locale, Locale(identifier: "en"))
                        .environment(\.chartRendersFinalSample, true),
                    size: NSSize(width: 430, height: 1100), appearance: appearance,
                    to: directory.appendingPathComponent(
                        "selection-controls-\(name)-english-long.png"))
            }
            if requested("settings") {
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
            if requested("module-states", alias: "sweep") {
                try render(
                    hosted(
                        SweepView(model: sweep)
                            .environment(\.sweepService, ModuleSnapshotFixtures.sweepService)),
                    size: NSSize(width: 900, height: 720), appearance: appearance,
                    to: directory.appendingPathComponent("sweep-ready-\(name).png"))
                try render(
                    hosted(
                        SweepView(model: sweep)
                            .environment(\.sweepService, ModuleSnapshotFixtures.sweepService)),
                    size: NSSize(width: 660, height: 720), appearance: appearance,
                    to: directory.appendingPathComponent("sweep-ready-\(name)-narrow.png"))
            }
            if requested("module-states", alias: "dailyTools") {
                try render(
                    hosted(
                        DailyToolsContent(model: tools, now: { ModuleSnapshotFixtures.toolNow })
                            .environment(
                                \.dailyToolsService, ModuleSnapshotFixtures.dailyToolsService)),
                    size: NSSize(width: 900, height: 1_140), appearance: appearance,
                    to: directory.appendingPathComponent("dailyTools-active-\(name).png"))
                try render(
                    hosted(
                        DailyToolsContent(model: tools, now: { ModuleSnapshotFixtures.toolNow })
                            .environment(
                                \.dailyToolsService, ModuleSnapshotFixtures.dailyToolsService)),
                    size: NSSize(width: 660, height: 720), appearance: appearance,
                    to: directory.appendingPathComponent("dailyTools-active-\(name)-narrow.png"))
            }
            if requested("battery-states", alias: SidebarPage.batteryPower.rawValue) {
                for scenario in batteryFixtures {
                    let batteryModel = AppModel(settings: settings)
                    batteryModel.applyModules(Set(AppModule.allCases))
                    let batteryState = PanelState(client: nil, installer: nil, defaults: defaults)
                    for index in 0..<451 {
                        let snapshot = fixture(
                            at: end.addingTimeInterval(Double(index - 450) * 2), index: index,
                            battery: scenario.battery,
                            systemWatts: scenario.name == "invalid-level-watts" ? 24 : nil)
                        batteryModel.record(snapshot)
                        batteryState.snapshot = snapshot
                    }
                    try render(
                        hosted(DashboardView(), panelState: batteryState, appModel: batteryModel),
                        size: NSSize(width: 1180, height: 760), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "battery-\(scenario.name)-dashboard-\(name).png"))
                    try render(
                        hosted(
                            BatteryPowerView(), panelState: batteryState, appModel: batteryModel),
                        size: NSSize(width: 900, height: 900), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "battery-\(scenario.name)-power-\(name).png"))
                }
            }
        }
    }

    /// Isolated fixture: these bindings never reach PanelState or any fan helper.
    /// The same controls can be hosted in a test window for live keyboard and AX checks.
    struct SelectionControlsGallery: View {
        @State private var mode = 0
        @State private var englishMode = 1
        @State private var category = 0
        @State private var englishCategory = 5
        @State private var refusedRequest: Int?

        private let modeOptions: [SegmentedControl<Int>.Option] = [
            .init(String(localized: "系统自动"), value: 0),
            .init(String(localized: "均衡"), value: 1),
            .init(String(localized: "强劲"), value: 2),
            .init(String(localized: "全速"), value: 3),
        ]
        private let categories: [SegmentedControl<Int>.Option] = [
            .init(String(localized: "通用"), value: 0), .init(String(localized: "外观"), value: 1),
            .init(String(localized: "模块"), value: 2), .init(String(localized: "菜单栏"), value: 3),
            .init(String(localized: "快捷键"), value: 4), .init(String(localized: "通知"), value: 5),
            .init(String(localized: "助手"), value: 6), .init(String(localized: "关于"), value: 7),
        ]
        // Long English labels below are deliberate layout-pressure samples, not localized UI text.
        private let englishModeOptions: [SegmentedControl<Int>.Option] = [
            .init(String("System automatic"), value: 0),
            .init(String("Custom curve"), value: 1),
            .init(String("Full speed"), value: 2),
        ]
        private let englishCategories: [SegmentedControl<Int>.Option] = [
            .init(String("General preferences"), value: 0), .init(String("Appearance"), value: 1),
            .init(String("Enabled modules"), value: 2), .init(String("Menu bar items"), value: 3),
            .init(String("Keyboard shortcuts"), value: 4), .init(String("Notifications"), value: 5),
            .init(String("System helper"), value: 6), .init(String("About Halcyon"), value: 7),
        ]

        var body: some View {
            VStack(alignment: .leading, spacing: 24) {
                Text("Selection controls")
                    .font(DesignTokens.TypeSize.pageTitleFont)
                Text("Isolated fixture · no hardware actions")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                row("Fan Mode · AX name: \(String(localized: "风扇模式"))") {
                    SegmentedControl(
                        String(localized: "风扇模式"), options: modeOptions, selection: $mode)
                }
                row("Small") {
                    SegmentedControl("Small mode", options: modeOptions, selection: $mode)
                        .controlSize(.small)
                }
                row("Disabled") {
                    SegmentedControl(
                        "Disabled mode", options: modeOptions, selection: .constant(1)
                    )
                    .disabled(true)
                }
                row("Long English labels") {
                    SegmentedControl(
                        "English mode", options: englishModeOptions, selection: $englishMode)
                }
                row("Rejected setter · selection must remain Automatic") {
                    SegmentedControl(
                        "Confirmation fixture", options: modeOptions,
                        selection: Binding(get: { 0 }, set: { refusedRequest = $0 }))
                    Text(refusedRequest.map { "Rejected request: \($0)" } ?? "No request")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                row("Categories · intrinsic width, left aligned") {
                    CategoryTabs(
                        String(localized: "设置分类"), options: categories, selection: $category)
                }
                row("English wrapping · long selected label spans multiple lines") {
                    CategoryTabs(
                        String("Settings categories"), options: englishCategories,
                        selection: $englishCategory)
                        .frame(width: 320)
                }
                row("Disabled categories") {
                    CategoryTabs(
                        "Disabled categories", options: categories, selection: .constant(0)
                    )
                    .disabled(true)
                }
                Spacer(minLength: 0)
            }
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
        }

        private func row<Content: View>(
            _ title: String, @ViewBuilder content: () -> Content
        ) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                content()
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
                                StatusCapsule(
                                    title: String(localized: "清晏"),
                                    color: DesignTokens.Colors.accent)
                                StatusCapsule(
                                    title: String(localized: "微澜"),
                                    color: DesignTokens.Colors.statusAttention)
                                StatusCapsule(
                                    title: String(localized: "风起"),
                                    color: DesignTokens.Colors.statusElevated)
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
    func render<Content: View>(
        _ view: Content, size: NSSize?, appearance: NSAppearance.Name,
        nativeWindow: Bool = false, expectedSidebarWidth: CGFloat? = nil, to url: URL
    ) throws {
        if nativeWindow {
            let target = try #require(size)
            let fixtureAppearance = try #require(NSAppearance(named: appearance))
            let previousApplicationAppearance = NSApplication.shared.appearance
            NSApplication.shared.appearance = fixtureAppearance
            defer { NSApplication.shared.appearance = previousApplicationAppearance }
            let rootView =
                view
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                // The window sets the size; a fixed root frame would ignore the titlebar inset.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas)
            let hostingController = NSHostingController(rootView: rootView)
            hostingController.sizingOptions = []
            if #available(macOS 14.0, *) {
                hostingController.sceneBridgingOptions = .toolbars
            }

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: target),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.appearance = fixtureAppearance
            MainWindowView.configureWindow(window)
            window.toolbar?.autosavesConfiguration = false
            window.contentViewController = hostingController
            window.setContentSize(target)
            defer {
                window.orderOut(nil)
                window.close()
            }

            hostingController.view.wantsLayer = true
            hostingController.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            hostingController.view.layoutSubtreeIfNeeded()
            try requireSidebarWidth(expectedSidebarWidth, in: hostingController.view)
            window.toolbar?.autosavesConfiguration = false
            let frameView = try #require(window.contentView?.superview)
            frameView.layoutSubtreeIfNeeded()
            let captureRect = frameView.bounds
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(captureRect.width * 2),
                    pixelsHigh: Int(captureRect.height * 2),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = captureRect.size
            fixtureAppearance.performAsCurrentDrawingAppearance {
                frameView.cacheDisplay(in: captureRect, to: bitmap)
            }
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: url)
            return
        }

        let hosting = NSHostingView(
            rootView:
                view
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                .frame(width: size?.width, height: size?.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        if size != nil {
            hosting.sizingOptions = []
        }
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
        try requireSidebarWidth(expectedSidebarWidth, in: hosting)
        try #require(hosting.bounds.size == target)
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

    @MainActor
    private func requireSidebarWidth(_ expected: CGFloat?, in root: NSView) throws {
        guard let expected else { return }
        func findSplitView(in view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView { return split }
            for child in view.subviews {
                if let split = findSplitView(in: child) { return split }
            }
            return nil
        }
        let split = try #require(findSplitView(in: root))
        let sidebar = try #require(split.arrangedSubviews.first)
        try #require(abs(sidebar.frame.width - expected) <= 1)
    }

    private var batteryFixtures: [(name: String, battery: BatteryReadings?)] {
        [
            (
                "full-100",
                BatteryReadings.parse([
                    "CurrentCapacity": 100, "MaxCapacity": 100, "IsCharging": false,
                    "ExternalConnected": true, "FullyCharged": true,
                ])
            ),
            (
                "low-8",
                BatteryReadings.parse([
                    "CurrentCapacity": 8, "MaxCapacity": 100, "IsCharging": false,
                    "ExternalConnected": false,
                ])
            ),
            (
                "charging-50",
                BatteryReadings.parse([
                    "CurrentCapacity": 50, "MaxCapacity": 100, "IsCharging": true,
                    "ExternalConnected": true,
                ])
            ),
            (
                "low-charging-8",
                BatteryReadings.parse([
                    "CurrentCapacity": 8, "MaxCapacity": 100, "IsCharging": true,
                    "ExternalConnected": true,
                ])
            ),
            ("missing", nil),
            (
                "invalid-level-watts",
                BatteryReadings.parse([
                    "CurrentCapacity": 140, "MaxCapacity": 100, "IsCharging": false,
                    "ExternalConnected": false, "Voltage": 12000, "Amperage": -1500,
                ])
            ),
        ]
    }

    private func fixture(
        at date: Date, index: Int, battery: BatteryReadings?, systemWatts: Double? = nil
    ) -> HardwareSnapshot {
        var system = SystemMetrics()
        // A slow swell plus a little jitter, so charts look like a real session rather than a tone.
        let wave = sin(Double(index) / 60) * 0.8 + sin(Double(index) / 7) * 0.2
        // Whole-machine usage is the tick-weighted mean of the logical CPUs (`CPUUsageSampler`);
        // every core here ticks equally, so it is the plain mean.
        let cores = (0..<10).map { 0.15 + Double($0) * 0.035 + wave * 0.08 }
        system.cpuCoreUsage = cores
        system.cpuUsage = cores.reduce(0, +) / Double(cores.count)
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
                systemWatts: systemWatts ?? (32 + wave * 3),
                adapterInputWatts: 48, battery: battery),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}
