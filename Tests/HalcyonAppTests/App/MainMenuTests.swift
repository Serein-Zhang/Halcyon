import AppKit
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite @MainActor
struct MainMenuTests {
    private static let pageShortcuts: [SidebarPage: String] = [
        .overview: "1", .performance: "2", .sensors: "3", .batteryPower: "4",
        .fanControl: "5", .sweep: "6", .dailyTools: "7", .extensions: "8",
    ]

    @Test func standardShortcutsAreInTheirExpectedMenus() throws {
        let target = MenuCommandRecorder()
        let menu = makeMenu(target: target)
        let app = try #require(menu.main.items.first?.submenu)
        let file = try submenu(String(localized: "文件"), in: menu.main)
        let edit = try submenu(String(localized: "编辑"), in: menu.main)
        let view = try submenu(String(localized: "视图"), in: menu.main)
        #expect(!view.items.contains { $0.representedObject as? SidebarPage == .help })

        let settings = try expectShortcut(",", for: #selector(MenuCommandRecorder.showPageFromMenu(_:)), in: app)
        #expect(settings.representedObject as? SidebarPage == .settings)
        try expectShortcut("h", for: #selector(NSApplication.hide(_:)), in: app)
        try expectShortcut("h", [.command, .option], for: #selector(NSApplication.hideOtherApplications(_:)), in: app)
        let hide = try expectShortcut("q", for: #selector(AppDelegate.hideToMenuBarFromMenu(_:)), in: app)
        #expect(hide.title == String(localized: "收起到菜单栏"))
        #expect(hide.target === target)
        let quit = try expectShortcut("", for: #selector(NSApplication.terminate(_:)), in: app)
        #expect(quit.title == String(localized: "退出清晏"))
        #expect(quit.target === NSApplication.shared)
        try expectShortcut("w", for: #selector(AppDelegate.closeWindowFromMenu(_:)), in: file)
        try expectShortcut("z", for: Selector(("undo:")), in: edit)
        try expectShortcut("z", [.command, .shift], for: Selector(("redo:")), in: edit)
        try expectShortcut("x", for: #selector(NSText.cut(_:)), in: edit)
        try expectShortcut("c", for: #selector(NSText.copy(_:)), in: edit)
        try expectShortcut("v", for: #selector(NSText.paste(_:)), in: edit)
        try expectShortcut("a", for: #selector(NSText.selectAll(_:)), in: edit)
        let sidebar = try expectShortcut(
            "s", [.command, .control], for: #selector(NSSplitViewController.toggleSidebar(_:)), in: view)
        #expect(sidebar.target == nil)
        try expectShortcut(
            "d", [.command, .shift], for: #selector(AppDelegate.toggleDayNightThemeFromMenu(_:)), in: view)
        try expectShortcut("m", for: #selector(NSWindow.performMiniaturize(_:)), in: menu.windows)
        try expectShortcut(
            "f", [.command, .control], for: #selector(AppDelegate.toggleFullScreenFromMenu(_:)), in: menu.windows)
        try expectShortcut("?", for: #selector(AppDelegate.showHelpFromMenu(_:)), in: menu.help)
        #expect(app.items.contains { $0.submenu === menu.services })
        #expect(menu.main.items.contains { $0.submenu === menu.windows })
        #expect(menu.main.items.contains { $0.submenu === menu.help })
    }

    @Test func commandQIsDeliveredOnlyToTheMenuBarCommand() throws {
        let target = MenuCommandRecorder()
        let menu = makeMenu(target: target)
        let app = try #require(menu.main.items.first?.submenu)
        let matches = app.items.filter { $0.keyEquivalent == "q" && $0.keyEquivalentModifierMask == .command }
        try #require(matches.count == 1 && matches.first?.target === target)
        let commandQ = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
            isARepeat: false, keyCode: 12))

        #expect(app.performKeyEquivalent(with: commandQ))
        #expect(target.menuBarRequests == 1)
    }

    @Test func staticShortcutsDoNotConflictAcrossMenus() {
        let target = MenuCommandRecorder()
        let menu = makeMenu(target: target)
        menu.updateVisiblePages(using: AppModel(settings: AppSettings()))
        var used: [String: Set<UInt>] = [:]
        expectUniqueShortcuts(in: menu.main, used: &used)
    }

    @Test(arguments: AppModule.allCases)
    func hidingAndRestoringAModuleKeepsEveryPagesDigit(_ module: AppModule) throws {
        let target = MenuCommandRecorder()
        let menu = makeMenu(target: target)
        let view = try submenu(String(localized: "视图"), in: menu.main)
        let model = AppModel(settings: AppSettings())
        let allModules = Set(AppModule.allCases)
        model.applyModules(allModules.subtracting([module]))
        menu.updateVisiblePages(using: model)
        #expect(!view.items.contains { !$0.isHidden && $0.representedObject as? SidebarPage == module.page })
        expectViewShortcuts(in: view, expected: Self.pageShortcuts.filter { $0.key != module.page })

        model.applyModules(allModules)
        menu.updateVisiblePages(using: model)
        expectViewShortcuts(in: view, expected: Self.pageShortcuts)
    }

    @Test func aHiddenPageDoesNotHandleItsLocalKeyEquivalent() throws {
        let target = MenuCommandRecorder()
        let menu = makeMenu(target: target)
        let view = try submenu(String(localized: "视图"), in: menu.main)
        let model = AppModel(settings: AppSettings())
        let allModules = Set(AppModule.allCases)
        let commandTwo = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: 0, context: nil, characters: "2", charactersIgnoringModifiers: "2",
            isARepeat: false, keyCode: 19))

        // 只把事件交给本地菜单；先用可见页确认这个事件确实能匹配。
        menu.updateVisiblePages(using: model)
        try #require(view.performKeyEquivalent(with: commandTwo))
        try #require(target.openedPages == [.performance])

        model.applyModules(allModules.subtracting([.performance]))
        menu.updateVisiblePages(using: model)
        #expect(!view.performKeyEquivalent(with: commandTwo))
        #expect(target.openedPages == [.performance])

        model.applyModules(allModules)
        menu.updateVisiblePages(using: model)
        #expect(view.performKeyEquivalent(with: commandTwo))
        #expect(target.openedPages == [.performance, .performance])
    }

    private func makeMenu(target: MenuCommandRecorder) -> MainMenu {
        MainMenu(application: NSApplication.shared, commandTarget: target, updateItem: NSMenuItem())
    }

    private func submenu(_ title: String, in menu: NSMenu) throws -> NSMenu {
        try #require(menu.items.compactMap(\.submenu).first { $0.title == title })
    }

    @discardableResult
    private func expectShortcut(
        _ key: String, _ modifiers: NSEvent.ModifierFlags = .command,
        for action: Selector, in menu: NSMenu
    ) throws -> NSMenuItem {
        let item = try #require(menu.items.first { $0.action == action },
                                "菜单 \(menu.title) 缺少 \(NSStringFromSelector(action))")
        #expect(!item.isHidden)
        #expect(item.keyEquivalent == key)
        #expect(item.keyEquivalentModifierMask == modifiers)
        return item
    }

    private func expectViewShortcuts(in view: NSMenu, expected: [SidebarPage: String]) {
        let digitItems = view.items.filter { item in
            (!item.isHidden || item.allowsKeyEquivalentWhenHidden)
                && item.keyEquivalentModifierMask == .command
                && Self.pageShortcuts.values.contains(item.keyEquivalent)
        }
        #expect(digitItems.count == expected.count)
        for (page, key) in expected {
            #expect(digitItems.contains {
                $0.keyEquivalent == key
                    && $0.action == #selector(MenuCommandRecorder.showPageFromMenu(_:))
                    && $0.representedObject as? SidebarPage == page
            }, "\(page.rawValue) 应使用 ⌘\(key)")
        }
    }

    private func expectUniqueShortcuts(in menu: NSMenu, used: inout [String: Set<UInt>]) {
        for item in menu.items {
            if !item.keyEquivalent.isEmpty {
                let modifiers = item.keyEquivalentModifierMask.rawValue
                let unique = used[item.keyEquivalent, default: []].insert(modifiers).inserted
                #expect(unique, "\(menu.title) › \(item.title) 的快捷键 \(item.keyEquivalent)（\(modifiers)）重复")
            }
            if let submenu = item.submenu {
                expectUniqueShortcuts(in: submenu, used: &used)
            }
        }
    }
}

@MainActor
private final class MenuCommandRecorder: NSObject {
    private(set) var openedPages: [SidebarPage] = []
    private(set) var menuBarRequests = 0

    @objc func hideToMenuBarFromMenu(_ sender: Any?) {
        menuBarRequests += 1
    }

    @objc func showPageFromMenu(_ sender: NSMenuItem) {
        if let page = sender.representedObject as? SidebarPage {
            openedPages.append(page)
        }
    }
}
