import AppKit
import HalcyonCore

@MainActor
struct MainMenu {
    let main: NSMenu
    let services: NSMenu
    let windows: NSMenu
    let help: NSMenu

    private let view: NSMenu
    private let pageItems: [(page: SidebarPage, item: NSMenuItem)]
    private let themeModeItems: [AppAppearanceMode: NSMenuItem]

    init(application: NSApplication, commandTarget: AnyObject, updateItem: NSMenuItem) {
        let main = NSMenu()
        let app = Self.addSubmenu(to: main, title: String(localized: "清晏"))
        Self.addItem(
            to: app, title: String(localized: "关于清晏"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: application)
        app.addItem(.separator())
        let settings = Self.addItem(
            to: app, title: String(localized: "设置…"),
            action: #selector(AppDelegate.showPageFromMenu(_:)), key: ",", target: commandTarget)
        settings.representedObject = SidebarPage.settings
        app.addItem(updateItem)
        app.addItem(.separator())
        let services = Self.addSubmenu(to: app, title: String(localized: "服务"))
        app.addItem(.separator())
        Self.addItem(
            to: app, title: String(localized: "隐藏清晏"),
            action: #selector(NSApplication.hide(_:)), key: "h", target: application)
        Self.addItem(
            to: app, title: String(localized: "隐藏其他"),
            action: #selector(NSApplication.hideOtherApplications(_:)), key: "h",
            modifiers: [.command, .option], target: application)
        Self.addItem(
            to: app, title: String(localized: "全部显示"),
            action: #selector(NSApplication.unhideAllApplications(_:)), target: application)
        app.addItem(.separator())
        Self.addItem(
            to: app, title: String(localized: "收起到菜单栏"),
            action: #selector(AppDelegate.hideToMenuBarFromMenu(_:)), key: "q", target: commandTarget)
        Self.addItem(
            to: app, title: String(localized: "退出清晏"),
            action: #selector(NSApplication.terminate(_:)), target: application)

        let file = Self.addSubmenu(to: main, title: String(localized: "文件"))
        Self.addItem(
            to: file, title: String(localized: "显示主窗口"),
            action: #selector(AppDelegate.showMainWindowFromMenu(_:)), target: commandTarget)
        Self.addItem(
            to: file, title: String(localized: "关闭窗口"),
            action: #selector(AppDelegate.closeWindowFromMenu(_:)), key: "w", target: commandTarget)

        let edit = Self.addSubmenu(to: main, title: String(localized: "编辑"))
        Self.addItem(to: edit, title: String(localized: "撤销"), action: Selector(("undo:")), key: "z")
        Self.addItem(
            to: edit, title: String(localized: "重做"), action: Selector(("redo:")), key: "z",
            modifiers: [.command, .shift])
        edit.addItem(.separator())
        Self.addItem(to: edit, title: String(localized: "剪切"), action: #selector(NSText.cut(_:)), key: "x")
        Self.addItem(to: edit, title: String(localized: "复制"), action: #selector(NSText.copy(_:)), key: "c")
        Self.addItem(to: edit, title: String(localized: "粘贴"), action: #selector(NSText.paste(_:)), key: "v")
        Self.addItem(to: edit, title: String(localized: "全选"), action: #selector(NSText.selectAll(_:)), key: "a")

        let view = Self.addSubmenu(to: main, title: String(localized: "视图"))
        // Keep each shortcut stable when a module is turned off.
        let shortcuts: [(SidebarPage, String)] = [
            (.overview, "1"), (.performance, "2"), (.sensors, "3"), (.batteryPower, "4"),
            (.fanControl, "5"), (.sweep, "6"), (.dailyTools, "7"), (.extensions, "8"),
        ]
        var pageItems: [(page: SidebarPage, item: NSMenuItem)] = []
        for (page, key) in shortcuts {
            let item = Self.addItem(
                to: view, title: page.title, action: #selector(AppDelegate.showPageFromMenu(_:)),
                key: key, target: commandTarget)
            item.representedObject = page
            pageItems.append((page, item))
        }
        view.addItem(.separator())
        Self.addItem(
            to: view, title: String(localized: "显示侧栏"),
            action: #selector(NSSplitViewController.toggleSidebar(_:)), key: "s",
            modifiers: [.command, .control])
        view.addItem(.separator())
        Self.addItem(
            to: view, title: String(localized: "切换日间 / 夜间主题"),
            action: #selector(AppDelegate.toggleDayNightThemeFromMenu(_:)), key: "d",
            modifiers: [.command, .shift], target: commandTarget)
        let theme = Self.addSubmenu(to: view, title: String(localized: "主题外观"))
        var themeModeItems: [AppAppearanceMode: NSMenuItem] = [:]
        for (index, mode) in AppAppearanceMode.allCases.enumerated() {
            let item = Self.addItem(
                to: theme, title: mode.title, action: #selector(AppDelegate.selectThemeModeFromMenu(_:)),
                target: commandTarget)
            item.tag = index
            themeModeItems[mode] = item
        }

        let windows = Self.addSubmenu(to: main, title: String(localized: "窗口"))
        Self.addItem(
            to: windows, title: String(localized: "最小化"),
            action: #selector(NSWindow.performMiniaturize(_:)), key: "m")
        Self.addItem(
            to: windows, title: String(localized: "缩放"), action: #selector(NSWindow.performZoom(_:)))
        Self.addItem(
            to: windows, title: String(localized: "进入全屏"),
            action: #selector(AppDelegate.toggleFullScreenFromMenu(_:)), key: "f",
            modifiers: [.command, .control], target: commandTarget)
        windows.addItem(.separator())
        Self.addItem(
            to: windows, title: String(localized: "前置全部窗口"),
            action: #selector(NSApplication.arrangeInFront(_:)))

        let help = Self.addSubmenu(to: main, title: String(localized: "帮助"))
        Self.addItem(
            to: help, title: String(localized: "清晏帮助"),
            action: #selector(AppDelegate.showHelpFromMenu(_:)), key: "?", target: commandTarget)

        self.main = main
        self.services = services
        self.windows = windows
        self.help = help
        self.view = view
        self.pageItems = pageItems
        self.themeModeItems = themeModeItems
    }

    func updateVisiblePages(using model: AppModel) {
        var visibleCount = 0
        for (page, item) in pageItems {
            if model.isVisible(page) {
                if item.menu !== view {
                    view.insertItem(item, at: visibleCount)
                }
                visibleCount += 1
            } else if item.menu === view {
                view.removeItem(item)
            }
        }
    }

    func updateThemeMode(_ activeMode: AppAppearanceMode) {
        for (mode, item) in themeModeItems { item.state = mode == activeMode ? .on : .off }
    }

    private static func addSubmenu(to menu: NSMenu, title: String) -> NSMenu {
        let submenu = NSMenu(title: title)
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
        return submenu
    }

    @discardableResult
    private static func addItem(
        to menu: NSMenu, title: String, action: Selector, key: String = "",
        modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
