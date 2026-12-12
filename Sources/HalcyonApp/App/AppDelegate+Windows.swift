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

    func showMainWindow(
        _ page: SidebarPage?, source: MainWindowRevealPolicy.Source = .request
    ) {
        if let page { model.selection = model.isVisible(page) ? page : .overview }
        guard mainWindowPresentation.show() == .present, let mainWindow else { return }
        presentMainWindow(mainWindow, source: source)
    }

    private func presentMainWindow(
        _ mainWindow: NSWindow, source: MainWindowRevealPolicy.Source = .request
    ) {
        if popover.isShown { popover.performClose(nil) }
        syncWindowActivationPolicy()
        // 已打开窗口的入场由 unhide 回调负责；窗口已可见时再计算样式会得到 .none。
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        var context = MainWindowRevealPolicy.Context(
            window: mainWindow,
            source: source,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        context.isFullScreen = context.isFullScreen || !mainWindowPresentation.isWindowed
        let style = MainWindowRevealPolicy.style(for: context)
        if !model.mainWindowIsOpen {
            let pointer = NSEvent.mouseLocation
            let screens = NSScreen.screens
            let current = screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
            if let frame = mainWindowFrames.restoredFrame(
                visibleFrames: screens.map(\.visibleFrame), current: current?.visibleFrame)
            {
                mainWindow.minSize = NSSize(
                    width: min(frame.width, MainWindowFrameStore.minimumSize.width),
                    height: min(frame.height, MainWindowFrameStore.minimumSize.height))
                mainWindow.setFrame(frame, display: false)
            }
            // 在置前的同一轮挂载详情页，不先显示空白页。
            model.mainWindowIsOpen = true
        }
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        mainWindowReveal.prepare(mainWindow, style: style)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        mainWindow.makeKeyAndOrderFront(nil)
        mainWindowReveal.start(mainWindow)
        updateMainWindowVisibility()
    }

    @objc func hideToMenuBarFromMenu(_ sender: Any?) {
        guard NSApp.modalWindow == nil else { return }
        if let action = mainWindowPresentation.hide() {
            performWindowAction(action)
        } else if !model.mainWindowIsOpen {
            finishHidingWindows()
        }
    }

    @objc func closeWindowFromMenu(_ sender: Any?) {
        guard let keyWindow = NSApp.keyWindow else { return }
        if keyWindow === mainWindow {
            hideToMenuBarFromMenu(sender)
        } else {
            keyWindow.performClose(sender)
        }
    }

    func performWindowAction(_ action: MainWindowPresentation.Action) {
        guard let mainWindow else { return }
        switch action {
        case .present:
            guard mainWindowPresentation.wantsWindow else { return }
            presentMainWindow(mainWindow)
        case .close:
            guard !mainWindowPresentation.wantsWindow, model.mainWindowIsOpen else { return }
            dismissSheet(on: mainWindow)
            mainWindow.close()
        case .leaveFullScreen:
            mainWindow.toggleFullScreen(nil)
        }
    }

    func finishHidingWindows() {
        if popover.isShown { popover.performClose(nil) }
        for window in NSApp.windows where window !== mainWindow && window.sheetParent == nil
            && window.styleMask.contains(.titled) && (window.isVisible || window.isMiniaturized)
        {
            dismissSheet(on: window)
            window.close()
        }
        // windowWillClose is sent before AppKit actually orders the main window out.
        Task { @MainActor [weak self] in
            guard let self, !mainWindowPresentation.wantsWindow else { return }
            syncWindowActivationPolicy()
        }
    }

    private func dismissSheet(on window: NSWindow) {
        if let panel = window.attachedSheet as? NSSavePanel {
            panel.cancel(nil)
        } else if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
    }

    private func syncWindowActivationPolicy() {
        let policy = mainWindowPresentation.activationPolicy
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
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
        case #selector(hideToMenuBarFromMenu(_:)):
            return NSApp.modalWindow == nil && NSApp.activationPolicy() == .regular
        case #selector(closeWindowFromMenu(_:)):
            return NSApp.keyWindow?.styleMask.contains(.closable) == true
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
        guard !mainWindowPresentation.isTransitioning else { return nil }
        return window
    }

    @objc func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPanel()
        }
    }
    func performHotkey(_ action: HotkeyAction) {
        switch action {
        case .showMainWindow:
            showMainWindow(nil)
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
            case .showMainWindow, .togglePanel, .toggleKeepAwake:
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
