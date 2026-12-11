import AppKit
import Foundation
import HalcyonPlatform
import HalcyonTestSupport
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// 中文：`HALCYON_EXTENSION_SNAPSHOT_DIR=.build/extension-snapshots swift test --filter ExtensionsSnapshotTests`
/// English: `HALCYON_EXTENSION_SNAPSHOT_DIR=.build/extension-snapshots HALCYON_UI_SNAPSHOT_LANGUAGE=en swift test --filter ExtensionsSnapshotTests`
/// Without `HALCYON_EXTENSION_SNAPSHOT_DIR`, the snapshot test is disabled and writes no files.
@Suite(.serialized)
struct ExtensionsSnapshotTests {
    private static let outputDirectoryKey = "HALCYON_EXTENSION_SNAPSHOT_DIR"

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_EXTENSION_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderExtensionSnapshots() throws {
        try render(in: SnapshotLanguage.requested())
    }

    @MainActor
    func render(in language: SnapshotLanguage) throws {
        guard let directoryPath = ProcessInfo.processInfo.environment[Self.outputDirectoryKey],
            !directoryPath.isEmpty
        else { return }

        let directory = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try language.rendering {
            try renderScenarios(in: language, to: directory)
        }
    }

    @MainActor
    private func renderScenarios(in language: SnapshotLanguage, to directory: URL) throws {
        _ = NSApplication.shared
        let languageSuffix = language == .english ? "en" : "zh"
        let appearances: [(name: String, value: NSAppearance.Name)] = [
            ("light", .aqua), ("dark", .darkAqua),
        ]
        let records = try ExtensionFixtures.records(in: language)
        let panelRecords = try ExtensionFixtures.panelRecords(in: language)
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.extensions.snapshots")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        defaults.set(true, forKey: "halcyon.onboarding.completed.v1")

        let settings = AppSettings(defaults: defaults)
        let appModel = AppModel(settings: settings)
        appModel.applyModules(Set(AppModule.allCases))
        appModel.selection = .extensions
        appModel.mainWindowVisible = true
        appModel.mainWindowIsOpen = true
        appModel.popoverVisible = true

        let panelState = PanelState(client: nil, installer: nil, defaults: defaults)
        let draft = FanControlDraft()
        let launchAtLogin = LaunchAtLoginController()
        let alerts = TemperatureAlertController(defaults: defaults)
        let preferences = SensorPreferences(defaults: defaults)
        let automation = AutomationRulesController(defaults: defaults)
        let updater = Updater()
        let themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
        let unavailableSweep = UnavailableSweepService()
        let unavailableTools = UnavailableDailyToolsService()
        let supportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonExtensionSnapshotPaths-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: supportDirectory) }
        let extensionsModel = ExtensionsModel(
            defaults: defaults, paths: ExtensionPaths(supportDirectory: supportDirectory))
        let renderer = UISnapshotRenderer()

        func hosted<Content: View>(_ content: Content) -> some View {
            content.font(DesignTokens.TypeSize.bodyFont)
                .environmentObject(panelState)
                .environmentObject(appModel)
                .environmentObject(draft)
                .environmentObject(launchAtLogin)
                .environmentObject(alerts)
                .environmentObject(preferences)
                .environmentObject(automation)
                .environmentObject(updater)
                .environmentObject(themeManager)
                .environmentObject(extensionsModel)
                .environment(\.halcyonTheme, themeManager.descriptor)
                .environment(\.appActions, AppActions())
                .environment(\.sweepService, unavailableSweep)
                .environment(\.dailyToolsService, unavailableTools)
                .environment(\.chartRendersFinalSample, true)
                .defaultAppStorage(defaults)
        }

        func publish(
            _ records: [ExtensionRecord], isActive: Bool,
            scanError: String? = nil, monitorError: String? = nil
        ) {
            #if DEBUG
            extensionsModel.showSnapshot(
                records: records, isActive: isActive,
                scanError: scanError, monitorError: monitorError)
            #endif
        }

        func renderPage(
            _ scene: String,
            records: [ExtensionRecord],
            isActive: Bool,
            scanError: String? = nil,
            monitorError: String? = nil,
            size: NSSize,
            appearance: (name: String, value: NSAppearance.Name)
        ) throws {
            publish(records, isActive: isActive, scanError: scanError, monitorError: monitorError)
            try renderer.render(
                hosted(MainWindowView(sidebarInitialWidth: SidebarWidthPreferences.defaultWidth)),
                size: size, appearance: appearance.value,
                to: directory.appendingPathComponent(
                    "extensions-\(scene)-\(appearance.name)-\(languageSuffix).png"))
        }

        for appearance in appearances {
            try renderPage(
                "empty", records: [], isActive: true,
                size: NSSize(width: 1180, height: 760), appearance: appearance)
            try renderPage(
                "list", records: records, isActive: true,
                size: NSSize(width: 1180, height: 3600), appearance: appearance)
            try renderPage(
                "list-narrow", records: records, isActive: true,
                size: NSSize(width: 900, height: 4200), appearance: appearance)
            try renderPage(
                "inactive", records: records, isActive: false,
                size: NSSize(width: 1180, height: 760), appearance: appearance)
            try renderPage(
                "errors", records: [], isActive: true,
                scanError: ExtensionFixtures.text(
                    "“Extensions”文件夹的访问权限被拒绝。",
                    "Permission denied for the “Extensions” folder.", in: language),
                monitorError: ExtensionFixtures.text(
                    "FSEvents 流无法启动。",
                    "The FSEvents stream couldn’t start.", in: language),
                size: NSSize(width: 1180, height: 920), appearance: appearance)

            let untrustedDefinition = try #require(records[1].candidate.definition)
            try renderTrustSheet(
                "trust-untrusted", definition: untrustedDefinition, isChange: false,
                isOutdated: false, appearance: appearance, languageSuffix: languageSuffix,
                directory: directory, renderer: renderer)
            let changedDefinition = try #require(records[2].candidate.definition)
            try renderTrustSheet(
                "trust-changed", definition: changedDefinition, isChange: true,
                isOutdated: false, appearance: appearance, languageSuffix: languageSuffix,
                directory: directory, renderer: renderer)
            try renderTrustSheet(
                "trust-outdated", definition: changedDefinition, isChange: true,
                isOutdated: true, appearance: appearance, languageSuffix: languageSuffix,
                directory: directory, renderer: renderer)

            publish(panelRecords, isActive: true)
            try renderer.render(
                hosted(MenuBarPanel()).environment(\.surfaceIsActive, false),
                size: nil, appearance: appearance.value,
                to: directory.appendingPathComponent(
                    "extensions-panel-\(appearance.name)-\(languageSuffix).png"))
        }
    }

    @MainActor
    private func renderTrustSheet(
        _ scene: String,
        definition: ExtensionDefinition,
        isChange: Bool,
        isOutdated: Bool,
        appearance: (name: String, value: NSAppearance.Name),
        languageSuffix: String,
        directory: URL,
        renderer: UISnapshotRenderer
    ) throws {
        try renderer.render(
            ExtensionTrustSheet(
                definition: definition,
                isChange: isChange,
                isApproving: false,
                errorMessage: nil,
                isOutdated: isOutdated,
                onConfirm: {}, onRecheck: {}, onCancel: {}),
            size: nil, appearance: appearance.value,
            to: directory.appendingPathComponent(
                "extensions-\(scene)-\(appearance.name)-\(languageSuffix).png"))
    }
}
