import AppKit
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

    func windowDidMiniaturize(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func windowWillClose(_ notification: Notification) {
        // AppKit 在实际 order-out 之前送出通知；之后的可见性回调不能重新挂载详情页。
        model.mainWindowIsOpen = false
    }

    func applicationDidHide(_ notification: Notification) {
        updateMainWindowVisibility()
    }

    func applicationDidUnhide(_ notification: Notification) {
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
        guard mainWindow != nil else { return true }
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
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
