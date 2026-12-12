import HalcyonTestSupport
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Offscreen snapshots of the help page and each onboarding step, in light and dark.
@Suite(.serialized)
struct HelpSnapshotTests {
    @Test @MainActor
    func disabledModuleHelpActionOpensModulesSettings() throws {
        let model = AppModel(settings: .standard)
        model.selection = .help
        let page = SidebarPage.performance
        model.applyModules([.performance])
        #expect(HelpSettingsLink.forModule(page, model: model) == nil)
        model.applyModules([])
        let link = try #require(HelpSettingsLink.forModule(page, model: model))
        link.open(in: model)
        #expect(model.selection == .settings)
        #expect(model.settingsCategory == .modules)
    }

    @Test @MainActor
    func unassignedGlobalShortcutHelpActionOpensShortcutSettings() throws {
        let model = AppModel(settings: .standard)
        model.selection = .help
        let row = Self.globalShortcut(.togglePanel)
        var configuration = HotkeysConfiguration()
        #expect(HelpSettingsLink.forShortcut(row, hotkeys: nil) == nil)
        let link = try #require(HelpSettingsLink.forShortcut(row, hotkeys: configuration))
        link.open(in: model)
        try configuration.set(.init(keyCode: 49, modifiers: HotkeyShortcut.control), for: .togglePanel)
        #expect(HelpSettingsLink.forShortcut(row, hotkeys: configuration) == nil)
        #expect(model.selection == .settings)
        #expect(model.settingsCategory == .hotkeys)
    }

    private static func globalShortcut(_ action: HotkeyAction) -> HelpShortcut {
        HelpShortcut(
            id: action.rawValue, group: .global, title: action.title, combinations: [], hotkey: action)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderHelpAndOnboarding() throws {
        let language = try SnapshotLanguage.requested()
        try language.rendering {
            let lang = language == .english ? "en" : "zh"
            let directory = URL(
                fileURLWithPath: try #require(
                    ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]),
                isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.help-snapshot")
            defer { isolatedDefaults.remove() }
            let defaults = isolatedDefaults.defaults
            let hotkeysStore = HotkeysStore(defaults: defaults)
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(settings: settings)
            let state = PanelState(client: nil, installer: nil, defaults: defaults)
            let preferences = SensorPreferences(defaults: defaults)
            let themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
            let environment = (
                draft: FanControlDraft(), login: LaunchAtLoginController(),
                alerts: TemperatureAlertController(defaults: defaults),
                automation: AutomationRulesController(defaults: defaults),
                updater: Updater(infoDictionary: [:]))
            @MainActor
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
                    .environmentObject(themeManager)
                    .environment(\.halcyonTheme, themeManager.descriptor)
                    .environment(\.appActions, AppActions())
                    .environment(\.systemPermissionReader, .snapshotFixture)
                    .defaultAppStorage(defaults)
            }
            _ = NSApplication.shared
            let requested = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_PAGES"].map {
                Set($0.split(separator: ",").map(String.init))
            }
            let allModules = Set(AppModule.allCases)
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                if requested?.contains("help") ?? true {
                    model.applyModules(allModules)
                    try render(
                        hosted(HelpShortcutTable(
                            shortcuts: [Self.globalShortcut(.togglePanel)],
                            hotkeysStore: HotkeysStore(defaults: defaults))),
                        size: NSSize(width: 520, height: 180), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "help-unset-hotkey-\(lang)-\(name).png"))
                    for topic in HelpTopic.allCases {
                        try render(
                            hosted(HelpView(initialTopic: topic, hotkeysStore: hotkeysStore)),
                            size: NSSize(width: 960, height: 2400), appearance: appearance,
                            to: directory.appendingPathComponent(
                                "help-\(topic.rawValue)-\(lang)-\(name).png"))
                        try render(
                            hosted(HelpView(initialTopic: topic, hotkeysStore: hotkeysStore)),
                            size: NSSize(width: 680, height: 3000), appearance: appearance,
                            to: directory.appendingPathComponent(
                                "help-\(topic.rawValue)-\(lang)-\(name)-narrow.png"))
                    }
                    try render(
                        hosted(HelpView(initialTopic: .start, hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 960, height: 600), appearance: appearance,
                        to: directory.appendingPathComponent("help-first-\(lang)-\(name).png"))
                    try render(
                        hosted(HelpView(initialTopic: .start, hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 680, height: 600), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "help-first-\(lang)-\(name)-narrow.png"))
                    let searchQuery = language == .english ? "Trash" : "废纸篓"
                    try render(
                        hosted(HelpView(initialQuery: searchQuery, hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 960, height: 1600), appearance: appearance,
                        to: directory.appendingPathComponent("help-search-\(lang)-\(name).png"))
                    try render(
                        hosted(HelpView(initialQuery: searchQuery, hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 680, height: 1600), appearance: appearance,
                        to: directory.appendingPathComponent(
                            "help-search-\(lang)-\(name)-narrow.png"))
                    try render(
                        hosted(HelpView(initialQuery: "zzzz-no-match", hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 960, height: 600), appearance: appearance,
                        to: directory.appendingPathComponent("help-empty-\(lang)-\(name).png"))
                    model.applyModules(allModules.subtracting([.sweep, .dailyTools]))
                    try render(
                        hosted(HelpView(initialTopic: .modules, hotkeysStore: hotkeysStore)),
                        size: NSSize(width: 960, height: 1400), appearance: appearance,
                        to: directory.appendingPathComponent("help-modules-off-\(lang)-\(name).png"))
                }
                if requested?.contains("onboarding") ?? true {
                    for step in 0..<OnboardingView.stepCount {
                        try render(
                            hosted(OnboardingView(initialStep: step) {}),
                            size: NSSize(width: 700, height: 540), appearance: appearance,
                            to: directory.appendingPathComponent("onboarding-step\(step)-\(name).png"))
                    }
                }
            }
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
}
