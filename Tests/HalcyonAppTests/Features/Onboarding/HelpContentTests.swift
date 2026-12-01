import AppKit
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

struct HelpContentTests {
    private let content = HelpContent.shared
    private let allModules = Set(AppModule.allCases)

    @Test(arguments: ["", " \t\n"])
    func blankQueryShowsAllContent(query: String) {
        let results = HelpResults(content, query: query, enabledModules: allModules)
        #expect(!results.isSearching)
        #expect(results.statusWords.count == content.statusWords.count)
        #expect(results.readings.count == content.readings.count)
        #expect(results.modules.count == content.modules.count)
        #expect(results.questions.count == content.questions.count)
        #expect(results.shortcuts.count == content.shortcuts.count)
        #expect(results.links.count == content.links.count)
    }

    @Test func trashQueryFindsSweepAndRestoration() {
        let results = HelpResults(content, query: "废纸篓", enabledModules: allModules)
        #expect(results.questions.contains { $0.id == "sweep-restore" })
        #expect(results.modules.contains { $0.page == .sweep })
        #expect(!results.questions.contains { $0.id == "fans-pricing" })
    }

    @Test(arguments: [
        ("exFAT", "sweep-restore"),
        ("应用数据", "sweep-app-data"),
        ("输入监控", "everyday-permissions"),
        ("仅系统", "everyday-awake-desktop"),
        ("已使用的交换", "readings-memory"),
        ("容量保持率", "readings-battery-health"),
    ])
    func searchFindsAnswersByTheirRealTerms(query: String, questionID: String) {
        let results = HelpResults(content, query: query, enabledModules: allModules)
        #expect(results.questions.contains { $0.id == questionID })
    }

    @Test func multipleTermsMustMatchTheSameItem() {
        let fanPricing = HelpResults(content, query: "风扇 收费", enabledModules: allModules)
        let trashPricing = HelpResults(content, query: "废纸篓 收费", enabledModules: allModules)
        #expect(fanPricing.questions.map(\.id) == ["fans-pricing"])
        #expect(trashPricing.questions.isEmpty)
    }

    @Test(arguments: ["ＲＰＭ", "rpm"])
    func fanSpeedMatchesAcrossCaseAndWidth(query: String) {
        let results = HelpResults(content, query: query, enabledModules: allModules)
        #expect(results.readings.contains { $0.id == "fan" })
    }

    @Test func unmatchedQueryHidesEverySection() {
        let results = HelpResults(content, query: "zzzz", enabledModules: allModules)
        #expect(results.isEmpty)
        for section in HelpSection.allCases {
            #expect(!results.shows(section))
        }
    }

    @Test func disabledModuleHidesItsShortcutButNotPermanentPages() {
        let enabled = HelpResults(content, query: "", enabledModules: allModules)
        let disabled = HelpResults(content, query: "", enabledModules: allModules.subtracting([.sweep]))
        let disabledShortcutIDs = disabled.shortcuts.map(\.id)
        #expect(enabled.shortcuts.contains { $0.id == "page-sweep" })
        #expect(!disabledShortcutIDs.contains("page-sweep"))
        #expect(disabledShortcutIDs.contains("page-overview"))
        #expect(disabledShortcutIDs.contains("page-help"))
        #expect(disabledShortcutIDs.contains("page-settings"))
    }

    @Test @MainActor func appShortcutsMatchTheMenus() {
        let target = NSObject()
        let menu = MainMenu(application: NSApplication.shared, commandTarget: target, updateItem: NSMenuItem())
        let model = AppModel(settings: AppSettings())
        model.applyModules(allModules)
        menu.updateVisiblePages(using: model)

        let menuKeys = menu.main.items.compactMap(\.submenu).flatMap(\.items).compactMap { item -> String? in
            guard !item.keyEquivalent.isEmpty else { return nil }
            let modifiers: [(NSEvent.ModifierFlags, String)] = [
                (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
            ]
            return modifiers.compactMap { flag, symbol in
                item.keyEquivalentModifierMask.contains(flag) ? symbol : nil
            }.joined() + item.keyEquivalent.uppercased()
        }
        let helpKeys = content.shortcuts.filter {
            switch $0.group {
            case .pages, .window, .editing: true
            case .menuBarItems, .global: false
            }
        }.flatMap(\.combinations).map { $0.joined() }
        #expect(helpKeys.sorted() == menuKeys.sorted())
    }

    @Test func diskQueryShowsWarningsInStatusOrder() {
        let results = HelpResults(content, query: "磁盘", enabledModules: allModules)
        #expect(results.statusWords.map(\.level) == [.attention, .elevated])
    }

    @Test func versionDisplayDoesNotInventMissingValues() {
        let versionKey = "CFBundleShortVersionString"
        let buildKey = "CFBundleVersion"
        #expect(AppVersion(infoDictionary: [versionKey: "0.3.0", buildKey: "4"]).display == "0.3.0 (4)")
        #expect(AppVersion(infoDictionary: [:]).display == "—")
        #expect(AppVersion(infoDictionary: nil).display == "—")
        #expect(AppVersion(infoDictionary: [buildKey: "4"]).display == "— (4)")
        #expect(AppVersion(infoDictionary: [versionKey: " \t\n", buildKey: "4"]).display == "— (4)")
        #expect(AppVersion(infoDictionary: [versionKey: "\n", buildKey: " \t"]).display == "—")
    }

    @Test func shortcutSpokenTextNamesModifierKeysInOrder() {
        #expect(HelpKeys.spoken(["⌃", "⌘", "S"]) == "Control-Command-S")
    }
}
