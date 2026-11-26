import AppKit
import Brand
import Combine
import MistCore
import SwiftUI

private actor Sampler {
    private let monitor = HardwareMonitor()

    func read(includeSMCSensors: Bool, smcSensorKeys: Set<String>) -> HardwareSnapshot {
        monitor.snapshot(includeSMCSensors: includeSMCSensors, smcSensorKeys: smcSensorKeys)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private static let windowFrameName = "FanfoldMainWindow"
    private static let statusImage: NSImage = {
        let image = NSImage(size: NSSize(width: 22, height: 14), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(BrandMark.glyphPath(fitting: rect.insetBy(dx: 0, dy: 0.5)))
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }()

    private let activateOnLaunch: Bool
    private let state: PanelState
    private let model: AppModel
    private let draft = FanControlDraft()
    private let launchAtLogin = LaunchAtLoginController()
    private let alerts = TemperatureAlertController()
    private let sensorPreferences = SensorPreferences()
    private let access = ProAccess.shared
    private let automationRules = AutomationRulesController()
    private let widgetBridge = WidgetBridge()
    #if !APP_STORE
    private let updater = Updater()
    #endif
    private lazy var hotkeys = HotkeysManager { [weak self] action in
        self?.performHotkey(action)
    }
    private let sampler = Sampler()
    private let popover = NSPopover()
    private var settings: AppSettings
    private var statusItems = StatusItemsConfiguration.load()
    private var renderedStatusItems: StatusItemsConfiguration?
    private var renderedStatusText: String?
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var statusItemShowsControl: Bool?
    private var samples: Task<Void, Never>?
    private var observers: Set<AnyCancellable> = []

    init(activateOnLaunch: Bool = true) {
        self.activateOnLaunch = activateOnLaunch
        #if APP_STORE
        state = PanelState()
        #else
        state = PanelState(
            client: FanHelperClient(), installer: LiveHelperInstaller(),
            controlAllowed: { ProAccess.shared.fanControlRefusal() })
        #endif
        let settings = AppSettings(defaults: .standard)
        self.settings = settings
        model = AppModel(settings: settings)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        IntentBridgeRegistry.bridge = self
        _ = hotkeys
        let actions = AppActions(
            showMainWindow: { [weak self] page in self?.showMainWindow(page) },
            quit: { NSApp.terminate(nil) }
        )

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
        updateStatusItem()

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let panel = NSHostingController(rootView: hosted(MenuBarPanel(), actions: actions))
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel

        let hostingController = NSHostingController(
            rootView: hosted(MainWindowView(), actions: actions))
        hostingController.sizingOptions = []
        if #available(macOS 14.0, *) {
            hostingController.sceneBridgingOptions = [.toolbars]
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "折扇 · Fanfold")
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentViewController = hostingController
        window.contentMinSize = NSSize(width: 760, height: 520)
        window.setContentSize(NSSize(width: 920, height: 640))
        window.center()
        window.setFrameUsingName(Self.windowFrameName)
        window.setFrameAutosaveName(Self.windowFrameName)
        window.delegate = self
        mainWindow = window
        installMainMenu()

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.settingsDidChange() }
            }
            .store(in: &observers)
        // Showing the sensors page should not wait a whole interval for raw SMC keys.
        model.$selection.combineLatest(model.$mainWindowVisible)
            .map { $0 == .sensors && $1 }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] wanted in
                MainActor.assumeIsolated {
                    if wanted { self?.restartSampling() }
                }
            }
            .store(in: &observers)

        #if !APP_STORE
        // Recheck after a request finishes as well as when the licence changes: expiry can occur
        // while a helper reply is in flight. Failure remains visible in PanelState.
        access.$state.combineLatest(state.$status, state.$isBusy)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, status, busy in
                MainActor.assumeIsolated {
                    guard let self, !busy, status.isFanfoldControlling, !self.access.canControlFans else { return }
                    Task { await self.enforceAccess() }
                }
            }
            .store(in: &observers)
        Task { await state.checkHelper() }
        #endif
        restartSampling()
        if activateOnLaunch {
            showMainWindow(nil)
        } else {
            mainWindow?.orderFront(nil)
            updateMainWindowVisibility()
        }
    }

    private func hosted<Content: View>(_ content: Content, actions: AppActions) -> some View {
        let base = content
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(launchAtLogin)
            .environmentObject(alerts)
            .environmentObject(sensorPreferences)
            .environmentObject(automationRules)
            .environment(\.appActions, actions)
        #if !APP_STORE
        return base.environmentObject(updater)
        #else
        return base
        #endif
    }

    // MARK: Sampling

    /// Samples off the main actor; a restart takes a fresh sample immediately.
    private func restartSampling() {
        samples?.cancel()
        samples = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let snapshot = await sampler.read(
                    includeSMCSensors: model.wantsRawSensors,
                    smcSensorKeys: settings.referencedSMCKeys
                        .union(state.curveSMCKeys)
                        .union(statusItems.referencedSMCKeys)
                        .union(automationRules.referencedSMCKeys))
                guard !Task.isCancelled else { return }
                state.snapshot = snapshot
                model.record(snapshot)
                alerts.evaluate(snapshot.temperature, settings: settings)
                alerts.evaluateSensorsAndFans(snapshot, settings: settings)
                #if !APP_STORE
                // Trial expiry can occur while a fixed or curve mode is already active. Check
                // before curve re-targeting; licensed and monitoring-only sessions do not repeat
                // Keychain reads.
                if case .trial = access.state, state.status.isFanfoldControlling {
                    access.refresh()
                }
                await enforceAccess()
                await state.refresh(presets: draft.presets)
                // Only the first call resumes; it waits until the fan ranges are known.
                if !snapshot.fanList.isEmpty {
                    await state.resumeAtLaunch(presets: draft.presets)
                }
                await enforceAccess()
                await automationRules.evaluate(snapshot: snapshot, state: state, presets: draft.presets)
                #endif
                widgetBridge.publish(
                    snapshot: snapshot, status: state.status,
                    presets: draft.presets, curves: state.curves)
                updateStatusItem()
                try? await Task.sleep(for: .seconds(settings.samplingInterval.seconds))
            }
        }
    }

    private func settingsDidChange() {
        let updated = AppSettings(defaults: .standard)
        let updatedItems = StatusItemsConfiguration.load()
        guard updated != settings || updatedItems != statusItems else { return }
        let previous = settings
        let previousItems = statusItems
        settings = updated
        statusItems = updatedItems
        if updated.historyLength != previous.historyLength
            || updated.samplingInterval != previous.samplingInterval
        {
            model.configureHistory(updated)
        }
        if updated.samplingInterval != previous.samplingInterval
            || updated.referencedSMCKeys != previous.referencedSMCKeys
            || updatedItems.referencedSMCKeys != previousItems.referencedSMCKeys
        {
            restartSampling()
        }
        updateStatusItem()
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let presentation = StatusItemsText.make(
            state.snapshot, configuration: statusItems, unit: settings.temperatureUnit)
        let controlling = state.status.isFanfoldControlling
        if statusItemShowsControl != controlling {
            statusItemShowsControl = controlling
            button.toolTip =
                controlling
                ? String(localized: "折扇 · Fanfold — 正在控制风扇")
                : String(localized: "折扇 · Fanfold")
        }
        if renderedStatusText != presentation.text || renderedStatusItems != statusItems {
            button.image = StatusItemsRenderer.image(presentation, brandImage: Self.statusImage)
            button.imagePosition = .imageOnly
            button.title = ""
            renderedStatusText = presentation.text
            renderedStatusItems = statusItems
        }
        let spoken = presentation.accessibilityText
        button.setAccessibilityLabel(
            spoken.isEmpty
                ? String(localized: "折扇 · Fanfold")
                : String(localized: "折扇 · Fanfold, \(spoken)"))
    }

    // MARK: Windows

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: String(localized: "折扇"))
        appItem.submenu = appMenu
        let settingsItem = appMenu.addItem(
            withTitle: String(localized: "设置…"), action: #selector(showPageFromMenu(_:)), keyEquivalent: ",")
        settingsItem.target = self
        #if !APP_STORE
        appMenu.addItem(updater.makeMenuItem())
        #endif
        settingsItem.tag = SidebarPage.allCases.firstIndex(of: .settings) ?? 0
        appMenu.addItem(.separator())
        let quitItem = appMenu.addItem(
            withTitle: String(localized: "退出折扇"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        quitItem.target = NSApp

        let fileItem = mainMenu.addItem(withTitle: String(localized: "文件"), action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: String(localized: "文件"))
        fileItem.submenu = fileMenu
        let showItem = fileMenu.addItem(
            withTitle: String(localized: "显示主窗口"), action: #selector(showMainWindowFromMenu(_:)), keyEquivalent: ""
        )
        showItem.target = self
        fileMenu.addItem(
            withTitle: String(localized: "关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"
        )

        let editItem = mainMenu.addItem(withTitle: String(localized: "编辑"), action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: String(localized: "编辑"))
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: String(localized: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(
            withTitle: String(localized: "重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: String(localized: "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let viewItem = mainMenu.addItem(withTitle: String(localized: "视图"), action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: String(localized: "视图"))
        viewItem.submenu = viewMenu
        for (index, page) in SidebarPage.allCases.enumerated() where page != .settings {
            let pageItem = viewMenu.addItem(
                withTitle: page.title, action: #selector(showPageFromMenu(_:)),
                keyEquivalent: "\(index + 1)")
            pageItem.target = self
            pageItem.tag = index
        }

        let windowItem = mainMenu.addItem(withTitle: String(localized: "窗口"), action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: String(localized: "窗口"))
        windowItem.submenu = windowMenu
        windowMenu.addItem(
            withTitle: String(localized: "最小化"), action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m")
        windowMenu.addItem(
            withTitle: String(localized: "缩放"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu
        let helpItem = mainMenu.addItem(
            withTitle: String(localized: "帮助"), action: nil, keyEquivalent: "")
        let helpMenu = NSMenu(title: String(localized: "帮助"))
        helpItem.submenu = helpMenu
        let showHelp = helpMenu.addItem(
            withTitle: String(localized: "折扇帮助"), action: #selector(showHelpFromMenu(_:)), keyEquivalent: "")
        showHelp.target = self
        NSApp.helpMenu = helpMenu
        NSApp.mainMenu = mainMenu
    }

    private func showMainWindow(_ page: SidebarPage?) {
        if let page { model.selection = page }
        if popover.isShown { popover.performClose(nil) }
        guard let mainWindow else { return }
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

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPanel()
        }
    }
    #if !APP_STORE
    private func enforceAccess() async {
        guard !access.canControlFans, !state.isBusy, state.status.isFanfoldControlling else { return }
        await state.select(.automatic, presets: draft.presets, origin: .automation)
    }
    #endif

    private func performHotkey(_ action: HotkeyAction) {
        switch action {
        case .togglePanel:
            togglePanel()
        #if !APP_STORE
        case .automatic, .fullSpeed, .toggleLastMode:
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
                    let data = defaults.data(forKey: SettingsKey.lastNonAutomaticMode)
                        ?? defaults.data(forKey: SettingsKey.lastMode)
                    guard let data, let previous = try? JSONDecoder().decode(FanMode.self, from: data),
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
        #else
        case .automatic, .fullSpeed, .toggleLastMode:
            break
        #endif
        }
    }


    private func showPanel() {
        guard let button = statusItem?.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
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
        model.mainWindowVisible = false
    }

    private func updateMainWindowVisibility() {
        guard let mainWindow else { return }
        let visible =
            mainWindow.isVisible && !mainWindow.isMiniaturized
            && mainWindow.occlusionState.contains(.visible)
        if model.mainWindowVisible != visible { model.mainWindowVisible = visible }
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
                alert.informativeText = String(localized: "\(failure)\n建议重启 Mac，不要继续增加负载。")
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

private enum IntentSelectionFailure: LocalizedError {
    case busy, needsHelper, missingName, ambiguousName, failed(String)

    var errorDescription: String? {
        switch self {
        case .busy: String(localized: "风扇控制正在处理其他请求，请稍后再试。")
        case .needsHelper: String(localized: "请先在折扇中安装并启用后台助手。")
        case .missingName: String(localized: "找不到指定名称的预设或曲线。")
        case .ambiguousName: String(localized: "有多个同名预设或曲线，请先改用不同名称。")
        case .failed(let reason): reason
        }
    }
}

extension AppDelegate: IntentBridge {
    var snapshot: HardwareSnapshot? { state.snapshot }

    #if !APP_STORE
    func selectMode(_ selection: IntentFanMode, named name: String?) async throws {
        guard !state.isBusy else { throw IntentSelectionFailure.busy }
        guard state.installRequest == nil else { throw IntentSelectionFailure.needsHelper }
        let mode: FanMode
        switch selection {
        case .automatic: mode = .automatic
        case .balanced: mode = .boost(.balanced)
        case .strong: mode = .boost(.strong)
        case .full: mode = .boost(.full)
        case .preset, .curve:
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                throw IntentSelectionFailure.missingName
            }
            let matches: [UUID]
            if selection == .preset {
                matches = draft.presets.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.id)
            } else {
                matches = state.curves.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.id)
            }
            guard !matches.isEmpty else { throw IntentSelectionFailure.missingName }
            guard matches.count == 1, let id = matches.first else { throw IntentSelectionFailure.ambiguousName }
            mode = selection == .preset ? .preset(id) : .curve(id)
        }
        await state.select(mode, presets: draft.presets)
        if state.installRequest != nil { throw IntentSelectionFailure.needsHelper }
        if let message = state.message { throw IntentSelectionFailure.failed(message) }
        guard state.mode == mode,
            mode == .automatic ? state.status == .automatic : state.status.isFanfoldControlling
        else {
            throw IntentSelectionFailure.failed(
                state.status.detail(presets: draft.presets, curves: state.curves))
        }
    }
    #endif
}
