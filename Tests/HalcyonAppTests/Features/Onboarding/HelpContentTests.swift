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
    @Test func featuredContentIsAvailableOnlyOutsideSearch() {
        #expect(content.featuredQuestionIDs.allSatisfy { id in
            content.questions.contains { $0.id == id }
        })
        #expect(content.featuredShortcutIDs.allSatisfy { id in
            content.shortcuts.contains { $0.id == id }
        })

        let browsingResults = HelpResults(content, query: "", enabledModules: allModules)
        #expect(browsingResults.featuredQuestions.map(\.id) == content.featuredQuestionIDs)
        #expect(browsingResults.featuredShortcuts.map(\.id) == content.featuredShortcutIDs)

        let searchingResults = HelpResults(content, query: "废纸篓", enabledModules: allModules)
        #expect(searchingResults.featuredQuestions.isEmpty)
        #expect(searchingResults.featuredShortcuts.isEmpty)
    }

    @Test func sectionCountsSumToSearchResultCount() {
        let results = HelpResults(content, query: "废纸篓", enabledModules: allModules)
        #expect(!results.isEmpty)
        let sectionCount = HelpSection.allCases.reduce(0) { total, section in
            total + results.count(in: section)
        }
        #expect(sectionCount == results.count)
    }


    @Test func trashQueryFindsSweepAndRestoration() {
        let results = HelpResults(content, query: "废纸篓", enabledModules: allModules)
        #expect(results.questions.contains { $0.id == "sweep-restore" })
        #expect(results.modules.contains { $0.page == .sweep })
    }

    @Test(arguments: [
        ("exFAT", "sweep-restore"),
        ("应用数据", "sweep-app-data"),
        ("输入监控", "everyday-permissions"),
        ("仅系统", "everyday-awake-desktop"),
        ("已使用的交换", "readings-memory"),
        ("容量保持率", "readings-battery-health"),
        ("读数与历史", "readings-primary-temperature"),
        ("/Volumes", "everyday-instant-actions"),
        ("仅归档", "readings-history-export"),
        ("应用负载", "sweep-workspaces"),
        ("缓存与残留", "sweep-workspaces"),
        ("登录时仅显示菜单栏", "everyday-login"),
        ("查看许可", "privacy-licenses"),
    ])
    func searchFindsAnswersByTheirRealTerms(query: String, questionID: String) {
        let results = HelpResults(content, query: query, enabledModules: allModules)
        #expect(results.questions.contains { $0.id == questionID })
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

    @Test func dailyToolsHelpDocumentsQuickAccessAndAppShortcuts() throws {
        let question = try #require(content.questions.first { $0.id == "everyday-quick-access" })
        let answer = question.answer.joined(separator: " ")
        for term in [
            "菜单栏面板", "剩余时间", "停止", "概览页", "恢复所有生效中的工具",
            "开始保持唤醒", "停止保持唤醒", "获取保持唤醒状态",
        ] {
            #expect(answer.contains(term))
        }
    }
    @Test func extensionsHelpExplainsTrustBoundaryAndShortcut() throws {
        let guide = try #require(content.modules.first { $0.page == .extensions })
        for term in [
            "你自己编写的可执行程序", "启用前需要确认信任", "不是沙盒",
            "docs/development/EXTENSIONS.md",
        ] {
            #expect(guide.summary.contains(term))
        }
        #expect(content.shortcuts.contains {
            $0.page == .extensions && $0.combinations == [["⌘", "8"]]
        })
    }

    @Test func keepAwakeGlobalShortcutFollowsModuleAndRecordedBinding() throws {
        let shortcut = try #require(content.shortcuts.first { $0.id == "global-toggleKeepAwake" })
        #expect(shortcut.title == "开始或停止保持唤醒")
        #expect(shortcut.hotkey == .toggleKeepAwake)
        #expect(shortcut.combinations.isEmpty)

        #expect(content.shortcuts.first { $0.id == "global-togglePanel" }?.title == "打开或关闭菜单栏面板")
        #expect(content.shortcuts.first { $0.id == "global-automatic" }?.title == "切换到系统自动")

        var configuration = HotkeysConfiguration()
        #expect(configuration[.toggleKeepAwake] == nil)
        let recorded = HotkeyShortcut(keyCode: 7, modifiers: HotkeyShortcut.command)
        try configuration.set(recorded, for: .toggleKeepAwake)
        #expect(configuration[.toggleKeepAwake] == recorded)

        let enabled = HelpResults(content, query: "", enabledModules: allModules)
        let disabled = HelpResults(content, query: "", enabledModules: allModules.subtracting([.dailyTools]))
        #expect(enabled.shortcuts.contains { $0.id == "global-toggleKeepAwake" })
        #expect(disabled.shortcuts.contains { $0.id == "global-togglePanel" })
        #expect(!disabled.shortcuts.contains { $0.id == "global-toggleKeepAwake" })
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
        let helpShortcut = content.shortcuts.first { $0.id == "page-help" }
        #expect(helpShortcut?.combinations == [["⌘", "?"]])
        let helpKeys = content.shortcuts.filter {
            switch $0.group {
            case .pages, .window, .editing: true
            case .menuBarItems, .global: false
            }
        }.flatMap(\.combinations).map { $0.joined() }
        #expect(helpKeys.sorted() == menuKeys.sorted())
    }

    @Test func sweepHelpLimitsBoostToNormalQuitAndFilteredSelection() throws {
        let question = try #require(content.questions.first { $0.id == "sweep-workspaces" })
        let answer = question.answer.joined(separator: " ")
        for term in ["缓存与残留", "磁盘图谱", "副本比对", "应用负载", "正常退出", "不强制结束", "当前筛选结果里已勾选", "每次单独确认"] {
            #expect(answer.contains(term))
        }
    }

    @Test func diskQueryShowsWarningsInStatusOrder() {
        let results = HelpResults(content, query: "磁盘", enabledModules: allModules)
        #expect(results.statusWords.map(\.level) == [.attention, .elevated])
    }

    @Test func statusWordHelpDocumentsMissingReadingsAndFanControlStates() throws {
        let attention = try #require(content.statusWords.first { $0.level == .attention })
        let elevated = try #require(content.statusWords.first { $0.level == .elevated })

        #expect(attention.signals.contains {
            $0.contains("系统热压力未知") && $0.contains("固定芯片温度") && $0.contains("微澜")
        })
        #expect(attention.signals.contains("风扇控制因异常交回系统自动"))
        #expect(attention.signals.contains("固定芯片温度持续高于 80 °C 达 1 分钟"))
        #expect(elevated.signals.contains("风扇控制失败"))
        #expect(elevated.signals.contains("固定芯片温度持续达到 95 °C 达 5 秒"))
    }

    @Test func readingsSettingsHelpUsesUpdatedCategory() throws {
        let reading = try #require(content.readings.first { $0.id == "temperature" })
        let question = try #require(content.questions.first { $0.id == "readings-primary-temperature" })
        let answer = question.answer.joined(separator: " ")
        #expect(reading.detail.contains("设置 › 读数与历史"))
        #expect(answer.contains("设置 › 读数与历史"))
        #expect(answer.contains("温度单位"))
        #expect(answer.contains("采样间隔"))
        #expect(answer.contains("历史长度"))
    }

    @Test func diskEjectionHelpDocumentsSupportedTargets() throws {
        let question = try #require(content.questions.first { $0.id == "everyday-instant-actions" })
        let answer = question.answer.joined(separator: " ")
        #expect(answer.contains("外置磁盘"))
        #expect(answer.contains("/Volumes"))
        #expect(answer.contains("磁盘映像"))
        #expect(answer.contains("网络共享"))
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
