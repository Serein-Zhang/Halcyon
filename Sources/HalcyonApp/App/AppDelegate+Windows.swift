import AppKit
import HalcyonCore
import HalcyonUI

extension AppDelegate {
    // MARK: Windows

    func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: String(localized: "清晏"))
        appItem.submenu = appMenu
        let settingsItem = appMenu.addItem(
            withTitle: String(localized: "设置…"), action: #selector(showPageFromMenu(_:)),
            keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(updater.makeMenuItem())
        settingsItem.tag = SidebarPage.allCases.firstIndex(of: .settings) ?? 0
        appMenu.addItem(.separator())
        let quitItem = appMenu.addItem(
            withTitle: String(localized: "退出清晏"), action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp

        let fileItem = mainMenu.addItem(
            withTitle: String(localized: "文件"), action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: String(localized: "文件"))
        fileItem.submenu = fileMenu
        let showItem = fileMenu.addItem(
            withTitle: String(localized: "显示主窗口"), action: #selector(showMainWindowFromMenu(_:)),
            keyEquivalent: ""
        )
        showItem.target = self
        fileMenu.addItem(
            withTitle: String(localized: "关闭窗口"), action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )

        let editItem = mainMenu.addItem(
            withTitle: String(localized: "编辑"), action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: String(localized: "编辑"))
        editItem.submenu = editMenu
        editMenu.addItem(
            withTitle: String(localized: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(
            withTitle: String(localized: "重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: String(localized: "剪切"), action: #selector(NSText.cut(_:)),
            keyEquivalent: "x")
        editMenu.addItem(
            withTitle: String(localized: "复制"), action: #selector(NSText.copy(_:)),
            keyEquivalent: "c")
        editMenu.addItem(
            withTitle: String(localized: "粘贴"), action: #selector(NSText.paste(_:)),
            keyEquivalent: "v")
        editMenu.addItem(
            withTitle: String(localized: "全选"), action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a")

        let viewItem = mainMenu.addItem(
            withTitle: String(localized: "视图"), action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: String(localized: "视图"))
        viewItem.submenu = viewMenu
        // Explicit numbering remains stable when a module is hidden.
        let shortcuts: [SidebarPage: String] = [
            .overview: "1", .performance: "2", .sensors: "3",
            .batteryPower: "4", .fanControl: "5", .spaceLens: "6", .dailyTools: "7", .help: "8",
        ]
        for (index, page) in SidebarPage.allCases.enumerated() {
            guard let shortcut = shortcuts[page] else { continue }
            let pageItem = viewMenu.addItem(
                withTitle: page.title, action: #selector(showPageFromMenu(_:)),
                keyEquivalent: shortcut)
            pageItem.target = self
            pageItem.tag = index
            viewMenuItems[page] = pageItem
        }
        viewMenu.addItem(.separator())
        let toggleThemeItem = viewMenu.addItem(
            withTitle: String(localized: "切换日间 / 夜间主题"),
            action: #selector(toggleDayNightThemeFromMenu(_:)),
            keyEquivalent: "d")
        toggleThemeItem.keyEquivalentModifierMask = [.command, .shift]
        toggleThemeItem.target = self

        let themeSubmenuItem = viewMenu.addItem(
            withTitle: String(localized: "主题外观"), action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: String(localized: "主题外观"))
        themeSubmenuItem.submenu = themeMenu
        for (index, mode) in AppAppearanceMode.allCases.enumerated() {
            let item = themeMenu.addItem(
                withTitle: mode.title, action: #selector(selectThemeModeFromMenu(_:)),
                keyEquivalent: "")
            item.target = self
            item.tag = index
            themeModeMenuItems[mode] = item
        }

        let windowItem = mainMenu.addItem(
            withTitle: String(localized: "窗口"), action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: String(localized: "窗口"))
        windowItem.submenu = windowMenu
        windowMenu.addItem(
            withTitle: String(localized: "最小化"), action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m")
        windowMenu.addItem(
            withTitle: String(localized: "缩放"), action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: "")
        NSApp.windowsMenu = windowMenu
        let helpItem = mainMenu.addItem(
            withTitle: String(localized: "帮助"), action: nil, keyEquivalent: "")
        let helpMenu = NSMenu(title: String(localized: "帮助"))
        helpItem.submenu = helpMenu
        let showHelp = helpMenu.addItem(
            withTitle: String(localized: "清晏帮助"), action: #selector(showHelpFromMenu(_:)),
            keyEquivalent: "")
        showHelp.target = self
        NSApp.helpMenu = helpMenu
        NSApp.mainMenu = mainMenu
        updateViewMenu()
    }

    /// Hidden items neither show nor answer their shortcut.
    func updateViewMenu() {
        for (page, item) in viewMenuItems { item.isHidden = !model.isVisible(page) }
    }

    func syncThemeSurfaces() {
        let appearance = themeManager.mode.nsAppearance
        popover.appearance = appearance
        mainWindow?.backgroundColor = DesignTokens.Colors.canvasNSColor
        for (mode, item) in themeModeMenuItems {
            item.state = mode == themeManager.mode ? .on : .off
        }
    }

    @objc private func toggleDayNightThemeFromMenu(_ sender: Any?) {
        let effectiveAppearance =
            mainWindow?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        themeManager.toggleDayNight(currentIsDark: isDark)
    }

    @objc private func selectThemeModeFromMenu(_ sender: NSMenuItem) {
        guard AppAppearanceMode.allCases.indices.contains(sender.tag) else { return }
        themeManager.setMode(AppAppearanceMode.allCases[sender.tag])
    }

    func showMainWindow(_ page: SidebarPage?) {
        if let page { model.selection = model.isVisible(page) ? page : .overview }
        if popover.isShown { popover.performClose(nil) }
        guard let mainWindow else { return }
        // 与置前放在同一轮运行循环里，窗口的第一帧就带上详情页内容。
        model.mainWindowIsOpen = true
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        mainWindow.makeKeyAndOrderFront(nil)
        updateMainWindowVisibility()
    }

    @objc private func showMainWindowFromMenu(_ sender: Any?) {
        showMainWindow(nil)
    }
    @objc private func showHelpFromMenu(_ sender: Any?) {
        showMainWindow(.help)
    }

    @objc private func showPageFromMenu(_ sender: NSMenuItem) {
        guard SidebarPage.allCases.indices.contains(sender.tag) else { return }
        showMainWindow(SidebarPage.allCases[sender.tag])
    }

    @objc func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPanel()
        }
    }
    func enforceAccess() async {
        guard !access.canControlFans, !state.isBusy, state.status.isHalcyonControlling else {
            return
        }
        await state.select(.automatic, presets: draft.presets, origin: .automation)
    }

    func performHotkey(_ action: HotkeyAction) {
        switch action {
        case .togglePanel:
            togglePanel()
        case .automatic, .fullSpeed, .toggleLastMode:
            guard model.isEnabled(.fanControl) else { return }
            let requested: FanMode
            switch action {
            case .automatic:
                requested = .automatic
            case .fullSpeed:
                requested = .boost(.full)
            case .toggleLastMode:
                if state.mode != .automatic {
                    requested = .automatic
                } else {
                    let defaults = UserDefaults.standard
                    let data =
                        defaults.data(forKey: SettingsKey.lastNonAutomaticMode)
                        ?? defaults.data(forKey: SettingsKey.lastMode)
                    guard let data,
                        let previous = try? JSONDecoder().decode(FanMode.self, from: data),
                        previous != .automatic
                    else {
                        showMainWindow(.fanControl)
                        return
                    }
                    requested = previous
                }
            case .togglePanel:
                return
            }
            Task {
                await state.select(requested, presets: draft.presets)
                if state.installRequest != nil { showMainWindow(.fanControl) }
            }
        }
    }

    private func showPanel() {
        guard let button = statusItem?.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
