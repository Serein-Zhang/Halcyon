import AppKit
import HalcyonCore
import HalcyonUI

extension AppDelegate: NSMenuItemValidation {
    // MARK: Windows

    func installMainMenu() {
        let menu = MainMenu(application: NSApp, commandTarget: self, updateItem: updater.makeMenuItem())
        applicationMenu = menu
        updateViewMenu()
        NSApp.mainMenu = menu.main
        NSApp.servicesMenu = menu.services
        NSApp.windowsMenu = menu.windows
        NSApp.helpMenu = menu.help
    }

    /// Hidden items neither show nor answer their shortcut.
    func updateViewMenu() {
        applicationMenu?.updateVisiblePages(using: model)
    }

    func syncThemeSurfaces() {
        let appearance = themeManager.mode.nsAppearance
        popover.appearance = appearance
        mainWindow?.backgroundColor = DesignTokens.Colors.canvasNSColor
        applicationMenu?.updateThemeMode(themeManager.mode)
    }

    @objc func toggleDayNightThemeFromMenu(_ sender: Any?) {
        let effectiveAppearance =
            mainWindow?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        themeManager.toggleDayNight(currentIsDark: isDark)
    }

    @objc func selectThemeModeFromMenu(_ sender: NSMenuItem) {
        guard AppAppearanceMode.allCases.indices.contains(sender.tag) else { return }
        themeManager.setMode(AppAppearanceMode.allCases[sender.tag])
    }

    func showMainWindow(_ page: SidebarPage?) {
        if let page { model.selection = model.isVisible(page) ? page : .overview }
        if popover.isShown { popover.performClose(nil) }
        guard let mainWindow else { return }
        // 与置前放在同一轮运行循环里，窗口的第一帧就带上详情页内容。
        if !model.mainWindowIsOpen { model.mainWindowIsOpen = true }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        mainWindow.makeKeyAndOrderFront(nil)
        updateMainWindowVisibility()
    }

    @objc func showMainWindowFromMenu(_ sender: Any?) {
        guard navigableMainWindow != nil else { return }
        showMainWindow(nil)
    }
    @objc func showHelpFromMenu(_ sender: Any?) {
        guard navigableMainWindow != nil else { return }
        showMainWindow(.help)
    }

    @objc func showPageFromMenu(_ sender: NSMenuItem) {
        guard navigableMainWindow != nil, let page = sender.representedObject as? SidebarPage,
            model.isVisible(page)
        else { return }
        showMainWindow(page)
    }

    @objc func toggleFullScreenFromMenu(_ sender: Any?) {
        fullScreenMenuWindow?.toggleFullScreen(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(showMainWindowFromMenu(_:)), #selector(showHelpFromMenu(_:)):
            return navigableMainWindow != nil
        case #selector(showPageFromMenu(_:)):
            guard let page = menuItem.representedObject as? SidebarPage else { return false }
            return navigableMainWindow != nil && model.isVisible(page)
        case #selector(toggleFullScreenFromMenu(_:)):
            menuItem.title = mainWindow?.styleMask.contains(.fullScreen) == true
                ? String(localized: "退出全屏") : String(localized: "进入全屏")
            return fullScreenMenuWindow != nil
        default:
            return true
        }
    }

    private var navigableMainWindow: NSWindow? {
        guard let mainWindow, NSApp.modalWindow == nil, mainWindow.attachedSheet == nil else {
            return nil
        }
        return mainWindow
    }

    private var fullScreenMenuWindow: NSWindow? {
        guard let window = navigableMainWindow, NSApp.keyWindow === window, !window.isMiniaturized else {
            return nil
        }
        return window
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
        case .toggleKeepAwake:
            Task { await HotkeysRuntime.shared.toggleKeepAwake(using: dailyToolsCommands) }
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
            case .togglePanel, .toggleKeepAwake:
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
