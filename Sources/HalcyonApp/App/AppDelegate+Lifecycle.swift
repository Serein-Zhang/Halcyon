import AppKit
import Combine
import HalcyonCore

extension AppDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // AppKit otherwise adds its own full-screen command after launch. The Window menu owns it.
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])
    }

    func popoverDidShow(_ notification: Notification) {
        model.popoverVisible = true
    }

    func popoverDidClose(_ notification: Notification) {
        model.popoverVisible = false
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func windowWillMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        mainWindowReveal.finish(window)
        saveMainWindowFrame()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === mainWindow else { return true }
        let action = mainWindowPresentation.hide()
        if action == .close { return true }
        if let action { performWindowAction(action) }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        mainWindowReveal.finish(window)
        saveMainWindowFrame()
        mainWindowPresentation.windowClosed()
        // AppKit 在实际 order-out 之前送出通知；之后的可见性回调不能重新挂载详情页。
        model.mainWindowIsOpen = false
        finishHidingWindows()
    }

    func windowWillMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
            window === mainWindow,
            mainWindowReveal.isActive,
            let event = NSApp.currentEvent,
            event.window === window,
            event.type == .leftMouseDown || event.type == .leftMouseDragged
        else { return }
        mainWindowReveal.finish(window, keepingCurrentFrame: true)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        mainWindowReveal.finish(window, keepingCurrentFrame: true)
    }

    func windowDidMove(_ notification: Notification) {
        saveMainWindowFrame()
    }

    func windowDidResize(_ notification: Notification) {
        if mainWindow?.inLiveResize != true { saveMainWindowFrame() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveMainWindowFrame()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        if let mainWindow { mainWindowReveal.finish(mainWindow) }
        saveMainWindowFrame()
        mainWindowPresentation.willEnterFullScreen()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        finishFullScreenTransition(isFullScreen: true)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        finishFullScreenTransition(isFullScreen: false)
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        mainWindowPresentation.willLeaveFullScreen()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        finishFullScreenTransition(isFullScreen: false)
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        finishFullScreenTransition(isFullScreen: true)
    }

    private func finishFullScreenTransition(isFullScreen: Bool) {
        guard let action = mainWindowPresentation.finishedFullScreenTransition(isFullScreen: isFullScreen)
        else { return }
        // The notification is delivered while AppKit is unwinding its full-screen transition.
        Task { @MainActor [weak self] in self?.performWindowAction(action) }
    }

    private func saveMainWindowFrame() {
        guard let window = mainWindow, model.mainWindowIsOpen, !mainWindowReveal.isActive,
            mainWindowPresentation.isWindowed, !window.styleMask.contains(.fullScreen)
        else { return }
        mainWindowFrames.save(window.frame)
    }

    func applicationWillHide(_ notification: Notification) {
        if let mainWindow { mainWindowReveal.finish(mainWindow) }
    }

    func applicationDidHide(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func applicationWillUnhide(_ notification: Notification) {
        guard let mainWindow, model.mainWindowIsOpen else { return }
        var context = MainWindowRevealPolicy.Context(
            window: mainWindow,
            source: .unhide,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        context.isFullScreen = context.isFullScreen || !mainWindowPresentation.isWindowed
        mainWindowReveal.prepare(mainWindow, style: MainWindowRevealPolicy.style(for: context))
    }

    func applicationDidUnhide(_ notification: Notification) {
        if let mainWindow { mainWindowReveal.start(mainWindow) }
        updateMainWindowVisibility()
    }

    func updateMainWindowVisibility() {
        guard let mainWindow else { return }
        model.updateMainWindowActivity(
            appHidden: NSApp.isHidden,
            orderedIn: mainWindow.isVisible,
            miniaturized: mainWindow.isMiniaturized,
            occluded: !mainWindow.isOnActiveSpace || !mainWindow.occlusionState.contains(.visible))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let restoration = state.restoreForQuit() else { return .terminateLater }
        Task {
            if let failure = await restoration.value {
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = String(localized: "无法确认风扇已交回系统")
                alert.informativeText = String(
                    localized: "\(DisplayText.sentences(failure))\n建议重启 Mac，不要继续增加负载。")
                alert.addButton(withTitle: String(localized: "保持打开"))
                alert.addButton(withTitle: String(localized: "仍然退出"))
                if alert.runModal() != .alertSecondButtonReturn {
                    state.keepOpenAfterFailedQuit()
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            samples?.cancel()
            await extensionsModel.stopAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor
func bindExtensionsActivation(
    model: AppModel,
    extensionsModel: ExtensionsModel
) -> AnyCancellable {
    extensionsModel.setActive(model.isEnabled(.extensions))
    return model.$enabledModules
        .map { $0.contains(.extensions) }
        .removeDuplicates()
        .dropFirst()
        .sink { [weak extensionsModel] isEnabled in
            MainActor.assumeIsolated {
                extensionsModel?.setActive(isEnabled)
            }
        }
}
