import AppKit
import Foundation
import HalcyonPlatform
import ObjectiveC
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Offscreen snapshots of every Settings category, of each card's states, and of the shared select
/// control: light and dark, wide and narrow, and in English. Enabled only with
/// `HALCYON_UI_SNAPSHOT_DIR`; `HALCYON_UI_SNAPSHOT_PAGES` narrows it to a comma-separated list of
/// category raw values, `states`, `english`, `select` and `routed`.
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
            updater: Updater(infoDictionary: [:]))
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
                .environment(\.systemPermissionReader, .snapshotFixture)
                .defaultAppStorage(defaults)
        }

        // Fan Control and Thermals off, Sweep's backend ready: faded rows, no badge for a ready
        // backend, and the sensor-alert hint without a way to a page that is hidden.
        let partialModel = AppModel(settings: settings)
        partialModel.applyModules([.performance, .batteryPower, .sweep, .dailyTools])
        let emptySuite = "\(suite).empty"
        let emptyDefaults = try #require(UserDefaults(suiteName: emptySuite))
        defer { emptyDefaults.removePersistentDomain(forName: emptySuite) }
        let noSensorAlerts = SensorPreferences(defaults: emptyDefaults)
        let hotkeys = try HotkeysFixture(suite: "\(suite).hotkeys")
        defer { hotkeys.remove() }

        _ = NSApplication.shared
        let requested = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_PAGES"].map {
            Set($0.split(separator: ",").map(String.init))
        }
        func wants(_ key: String) -> Bool { requested?.contains(key) ?? true }

        func renderPass(_ appearances: [(String, NSAppearance.Name)], suffix: String) throws {
            for (name, appearance) in appearances {
                let tag = "\(name)\(suffix)"
                for category in SettingsCategory.allCases where wants(category.rawValue) {
                    for (width, variant) in [(CGFloat(960), ""), (620, "-narrow")] {
                        try render(
                            hosted(SettingsView(category: category)),
                            size: NSSize(width: width, height: 1600), appearance: appearance,
                            to: directory.appendingPathComponent(
                                "settings-\(category.rawValue)-\(tag)\(variant).png"))
                    }
                }
                guard wants("states") else { continue }
                let galleries: [(String, AnyView)] = [
                    ("helper", AnyView(HelperStatesGallery())),
                    ("pro", AnyView(ProStatesGallery())),
                    ("update", AnyView(UpdateStatesGallery())),
                    ("hotkeys", AnyView(hotkeys.gallery(enabledModel: model, partialModel: partialModel))),
                    (
                        "modules",
                        AnyView(
                            SettingsView(category: .modules)
                                .environment(\.sweepService, ModuleSnapshotFixtures.sweepService)
                                .environmentObject(partialModel))
                    ),
                    (
                        "notifications-empty",
                        AnyView(
                            SettingsView(category: .notifications)
                                .environmentObject(noSensorAlerts))
                    ),
                    (
                        "notifications-thermals-off",
                        AnyView(
                            SettingsView(category: .notifications)
                                .environmentObject(noSensorAlerts)
                                .environmentObject(partialModel))
                    ),
                ]
                for (gallery, view) in galleries {
                    for (width, variant) in [(CGFloat(960), ""), (620, "-narrow")] {
                        try render(
                            hosted(view), size: NSSize(width: width, height: 2400),
                            appearance: appearance,
                            to: directory.appendingPathComponent(
                                "settings-state-\(gallery)-\(tag)\(variant).png"))
                    }
                }
            }
        }

        try renderPass([("light", .aqua), ("dark", .darkAqua)], suffix: "")

        if wants("routed") {
            model.openSettings(.menuBar)
            model.selection = .overview
            #expect(model.settingsCategory == .menuBar)
            model.selection = .settings
            #expect(model.settingsCategory == .menuBar)
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                try render(
                    hosted(SettingsView()), size: NSSize(width: 960, height: 1600),
                    appearance: appearance,
                    to: directory.appendingPathComponent("settings-routed-menuBar-\(name).png"))
            }
        }
        if wants("select") {
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                try render(
                    SelectGallery(), size: NSSize(width: 520, height: 460), appearance: appearance,
                    to: directory.appendingPathComponent("select-menu-\(name).png"))
            }
        }
        if wants("english") {
            try EnglishMainBundle.rendering {
                try renderPass([("light", .aqua), ("dark", .darkAqua)], suffix: "-en")
                if wants("select") {
                    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                        try render(
                            SelectGallery(), size: NSSize(width: 520, height: 460),
                            appearance: appearance,
                            to: directory.appendingPathComponent("select-menu-\(name)-en.png"))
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

/// A plain fixture label above each state in a gallery; it is not part of the product.
private struct StateCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold).monospaced())
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .padding(.bottom, -16)
    }
}

/// Every helper availability, with a message under the one that cannot be reached.
private struct HelperStatesGallery: View {
    private let states: [(String, HelperAvailability, Bool, String?)] = [
        ("checking", .checking, false, nil),
        ("notInstalled", .notInstalled, false, nil),
        ("outdated", .outdated, false, nil),
        ("unreachable + message", .unreachable, false, String(localized: "后台助手不可用。")),
        ("ready", .ready, false, nil),
        ("installing (busy)", .installing, true, nil),
        ("ready while fan control is busy", .ready, true, nil),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(states.indices, id: \.self) { index in
                let (caption, helper, busy, message) = states[index]
                StateCaption(caption)
                HelperCard(
                    helper: helper, busy: busy, message: message, install: {},
                    openLoginItems: {}, uninstall: {})
            }
        }
        .padding(24)
    }
}

private struct ProStatesGallery: View {
    private let states: [(String, ProState, String?)] = [
        ("trial, not started", .trial(daysLeft: 14), nil),
        ("trial, last day", .trial(daysLeft: 1), nil),
        ("expired", .expired, nil),
        ("unavailable", .unavailable, nil),
        ("licensed", .licensed(owner: "Serein Zhang"), nil),
        (
            "licensed + deactivation error", .licensed(owner: "Serein Zhang"),
            String(
                localized:
                    "无法停用许可证：\("The operation couldn’t be completed. (OSStatus error -25300.)")")
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(states.indices, id: \.self) { index in
                let (caption, state, error) = states[index]
                StateCaption(caption)
                ProCard(state: state, errorMessage: error, enterLicense: {}, deactivate: {})
            }
        }
        .padding(24)
    }
}

private struct UpdateStatesGallery: View {
    private static let lastCheck = Date(timeIntervalSince1970: 1_800_000_000)
    private let states: [(String, UpdateCard.Status)] = [
        (
            "stable, checks and downloads",
            .init(
                isConfigured: true, channel: .stable, automaticallyChecks: true,
                automaticallyDownloads: true, allowsAutomaticUpdates: true, canCheck: true,
                isChecking: false, lastCheck: UpdateStatesGallery.lastCheck)
        ),
        (
            "beta, automatic checks off, never checked",
            .init(
                isConfigured: true, channel: .beta, automaticallyChecks: false,
                automaticallyDownloads: false, allowsAutomaticUpdates: true, canCheck: true,
                isChecking: false, lastCheck: nil)
        ),
        (
            "beta, downloads not allowed, checking",
            .init(
                isConfigured: true, channel: .beta, automaticallyChecks: true,
                automaticallyDownloads: false, allowsAutomaticUpdates: false, canCheck: false,
                isChecking: true, lastCheck: UpdateStatesGallery.lastCheck)
        ),
        (
            "no update feed",
            .init(
                isConfigured: false, channel: .stable, automaticallyChecks: false,
                automaticallyDownloads: false, allowsAutomaticUpdates: false, canCheck: false,
                isChecking: false, lastCheck: nil)
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(states.indices, id: \.self) { index in
                let (caption, status) = states[index]
                StateCaption(caption)
                UpdateCard(
                    status: status, setAutomaticallyChecks: { _ in },
                    setAutomaticallyDownloads: { _ in }, checkNow: {})
            }
        }
        .padding(24)
    }
}

/// Recorded shortcuts with each registration outcome, the same with Fan Control off, and a
/// stored configuration that cannot be read. Each uses its own defaults suite.
@MainActor
private struct HotkeysFixture {
    let suite: String
    let recorded: HotkeysStore
    let unreadable: HotkeysStore
    let runtime = HotkeysRuntime()

    init(suite: String) throws {
        self.suite = suite
        let recordedDefaults = try #require(UserDefaults(suiteName: "\(suite).recorded"))
        let unreadableDefaults = try #require(UserDefaults(suiteName: "\(suite).unreadable"))
        recorded = HotkeysStore(defaults: recordedDefaults)
        unreadable = HotkeysStore(defaults: unreadableDefaults)
        var configuration = HotkeysConfiguration()
        let modifiers = HotkeyShortcut.control | HotkeyShortcut.option
        try configuration.set(
            HotkeyShortcut(keyCode: 35, modifiers: modifiers, keyLabel: "p"), for: .togglePanel)
        try configuration.set(
            HotkeyShortcut(keyCode: 0, modifiers: modifiers, keyLabel: "a"), for: .automatic)
        try configuration.set(
            HotkeyShortcut(keyCode: 3, modifiers: modifiers | HotkeyShortcut.command, keyLabel: "f"),
            for: .fullSpeed)
        try recorded.write(configuration)
        unreadableDefaults.set(Data("not a configuration".utf8), forKey: HotkeysStore.storageKey)
        runtime.report = HotkeysRegistrationReport(
            configuration: configuration,
            states: [
                .togglePanel: .registered, .automatic: .registrationFailed(-9878),
                .fullSpeed: .reservedBySystem,
            ],
            error: nil)
    }

    func gallery(enabledModel: AppModel, partialModel: AppModel) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            StateCaption("recorded: registered, failed, reserved by the system, not set")
            HotkeysSection(store: recorded, runtime: runtime)
                .environmentObject(enabledModel)
            StateCaption("Fan Control off")
            HotkeysSection(store: recorded, runtime: runtime)
                .environmentObject(partialModel)
            StateCaption("unreadable configuration")
            HotkeysSection(store: unreadable, runtime: runtime)
                .environmentObject(enabledModel)
        }
        .padding(24)
    }

    func remove() {
        UserDefaults.standard.removePersistentDomain(forName: "\(suite).recorded")
        UserDefaults.standard.removePersistentDomain(forName: "\(suite).unreadable")
    }
}

/// Routes `Bundle.main` string lookups to the app's English table while a pass renders, which is
/// what the built app does when English is the preferred language. The test runner itself has no
/// localizations, so without it every string renders in the Chinese source language. Foundation
/// and SwiftUI reach the table through several `NSBundle` entry points; each one is answered here.
private final class EnglishMainBundle: Bundle {
    nonisolated(unsafe) private static var english: Bundle?
    nonisolated(unsafe) private static var installed = false

    private static func lookup(_ key: NSString, _ value: NSString?, _ table: NSString?) -> NSString {
        let key = key as String
        guard let english else { return (value as String? ?? key) as NSString }
        return english.localizedString(
            forKey: key, value: value as String?, table: table as String?) as NSString
    }

    override func localizedString(forKey key: String, value: String?, table tableName: String?)
        -> String
    {
        Self.lookup(key as NSString, value as NSString?, tableName as NSString?) as String
    }

    private static func installEntryPoints() {
        guard !installed else { return }
        installed = true
        typealias Plain = @convention(block) (AnyObject, NSString, NSString?, NSString?) -> NSString
        typealias OneMore = @convention(block) (AnyObject, NSString, NSString?, NSString?, AnyObject?)
            -> NSString
        typealias Bundled = @convention(block) (
            AnyObject, NSString, NSString?, NSString?, AnyObject?, AnyObject?, ObjCBool
        ) -> NSString
        typealias Uncached = @convention(block) (
            AnyObject, NSString, NSString?, NSString?, AnyObject?, AnyObject?, AnyObject?
        ) -> NSString
        typealias Attributed = @convention(block) (AnyObject, NSString, NSString?, NSString?)
            -> NSAttributedString
        typealias AttributedOneMore = @convention(block) (
            AnyObject, NSString, NSString?, NSString?, AnyObject?
        ) -> NSAttributedString
        let plain: Plain = { _, key, value, table in lookup(key, value, table) }
        let oneMore: OneMore = { _, key, value, table, _ in lookup(key, value, table) }
        let bundled: Bundled = { _, key, value, table, _, _, _ in lookup(key, value, table) }
        let uncached: Uncached = { _, key, value, table, _, _, _ in lookup(key, value, table) }
        let attributed: Attributed = { _, key, value, table in
            NSAttributedString(string: lookup(key, value, table) as String)
        }
        let attributedOneMore: AttributedOneMore = { _, key, value, table, _ in
            NSAttributedString(string: lookup(key, value, table) as String)
        }
        let entries: [(String, AnyObject)] = [
            ("localizedStringForKey:value:table:", plain as AnyObject),
            ("localizedStringForKey:value:table:localization:", oneMore as AnyObject),
            ("localizedStringForKey:value:table:localizations:", oneMore as AnyObject),
            ("_localizedStringForKey:value:table:localizations:", oneMore as AnyObject),
            (
                "_localizedStringForKey:value:table:bundleLocalizations:localization:preventMarkdownParsing:",
                bundled as AnyObject
            ),
            (
                "_localizedStringNoCacheNoMarkdownParsingForKey:value:table:bundleLocalizations:localization:formatSpecifierConfiguration:",
                uncached as AnyObject
            ),
            ("localizedAttributedStringForKey:value:table:", attributed as AnyObject),
            ("localizedAttributedStringForKey:value:table:localization:", attributedOneMore as AnyObject),
        ]
        for (selector, block) in entries {
            let selector = NSSelectorFromString(selector)
            guard let method = class_getInstanceMethod(Bundle.self, selector) else { continue }
            class_replaceMethod(
                EnglishMainBundle.self, selector, imp_implementationWithBlock(block),
                method_getTypeEncoding(method))
        }
    }

    @MainActor
    static func rendering(_ body: () throws -> Void) throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        english = try #require(
            Bundle(url: root.appendingPathComponent("Resources/App/Localization/en.lproj")))
        installEntryPoints()
        let original: AnyClass = try #require(object_getClass(Bundle.main))
        object_setClass(Bundle.main, EnglishMainBundle.self)
        defer {
            object_setClass(Bundle.main, original)
            english = nil
        }
        try body()
    }
}

/// The closed control in each state and the open list, which a popover cannot show offscreen.
private struct SelectGallery: View {
    @State private var value = "b"

    private let sections: [SelectMenu<String>.Section] = [
        .init(id: 0, options: [.init(String(localized: "未选择"), value: "")]),
        .init(
            String(localized: "芯片"), id: 1,
            options: [
                .init("PMU tdie1", value: "a"), .init("PMU tdie2", value: "b"),
                .init("PMU tdie3", value: "c"),
            ]),
        .init(
            String(localized: "存储"), id: 2,
            options: [.init("NAND CH0 temp", value: "d", detail: "IOHID")]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SelectMenu(String(localized: "传感器"), selection: $value, sections: sections).frame(width: 170)
                SelectMenu(String(localized: "传感器"), selection: $value, sections: sections)
                    .controlSize(.small).frame(width: 140)
                SelectMenu(String(localized: "传感器"), selection: $value, sections: sections)
                    .disabled(true).frame(width: 120)
            }
            HStack(spacing: 12) {
                SelectMenuTrigger(text: "PMU tdie2", isOpen: false, isHovered: true, compact: false)
                    .frame(width: 200)
                SelectMenuTrigger(text: "PMU tdie2", isOpen: true, isHovered: false, compact: false)
                    .frame(width: 200)
            }
            SelectMenuList(
                title: String(localized: "传感器"), sections: sections, selection: "b", width: 260,
                initialHighlight: "c", choose: { _ in }, dismiss: {})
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
