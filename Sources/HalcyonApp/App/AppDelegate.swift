import AppKit
import Brand
import Combine
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

actor Sampler {
    private let monitor = HardwareMonitor()

    func read(
        groups: SamplingGroups, includeSMCSensors: Bool, smcSensorKeys: Set<String>,
        primaryTemperatureSource: PrimaryTemperatureSource,
        includeSystemDetails: Bool, networkSelection: NetworkInterfaceSelection
    ) -> HardwareSnapshot {
        monitor.snapshot(
            groups: groups, includeSMCSensors: includeSMCSensors, smcSensorKeys: smcSensorKeys,
            primaryTemperatureSource: primaryTemperatureSource, includeSystemDetails: includeSystemDetails,
            networkSelection: networkSelection)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private static let legacyWindowFrameName = "HalcyonMainWindow"
    static let statusImage: NSImage = {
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
    private let defaults: UserDefaults
    let state: PanelState
    let extensionsModel: ExtensionsModel
    let model: AppModel
    private let sweepService: any SweepService
    let dailyToolsCommands: DailyToolsCommands
    let draft = FanControlDraft()
    private lazy var launchAtLogin = LaunchAtLoginController()
    let alerts = TemperatureAlertController()
    private let sensorPreferences = SensorPreferences()
    let automationRules = AutomationRulesController()
    let widgetBridge = WidgetBridge()
    let updater = Updater()
    let themeManager = ThemeManager()
    private lazy var hotkeys = HotkeysManager(model: model) { [weak self] action in
        self?.performHotkey(action)
    }
    let sampler = Sampler()
    let popover = NSPopover()
    var settings: AppSettings
    var statusItems = StatusItemsConfiguration.load()
    var renderedStatusPresentation: StatusItemsPresentation?
    var renderedStatusAccessibilityText: String?
    var mainWindow: NSWindow?
    let mainWindowReveal = MainWindowReveal()
    let mainWindowFrames: MainWindowFrameStore
    var mainWindowPresentation = MainWindowPresentation()
    var statusItem: NSStatusItem?
    var statusItemShowsControl: Bool?
    var applicationMenu: MainMenu?
    var samples: Task<Void, Never>?
    private var observers: Set<AnyCancellable> = []
    private var observedNetworkSelectionStorageValue: String?

    init(
        activateOnLaunch: Bool = true,
        sweepService: any SweepService = LiveSweepService(),
        dailyToolsService: any DailyToolsService = LiveDailyToolsService(),
        defaults: UserDefaults = .standard
    ) {
        self.activateOnLaunch = activateOnLaunch
        self.defaults = defaults
        self.sweepService = sweepService
        mainWindowFrames = MainWindowFrameStore(defaults: defaults)
        let panelState = PanelState(client: FanHelperClient(), installer: LiveHelperInstaller(), defaults: defaults)
        state = panelState
        extensionsModel = ExtensionsModel(defaults: defaults, snapshot: { panelState.snapshot })
        let settings = AppSettings(defaults: defaults)
        self.settings = settings
        let model = AppModel(settings: settings)
        self.model = model
        dailyToolsCommands = DailyToolsCommands(service: dailyToolsService, model: model)
        self.observedNetworkSelectionStorageValue =
            UserDefaults.standard.string(forKey: NetworkInterfaceSelection.defaultsKey)
    }

    func networkSelectionPreferenceDidChange() -> Bool {
        let storageValue = UserDefaults.standard.string(forKey: NetworkInterfaceSelection.defaultsKey)
        guard storageValue != observedNetworkSelectionStorageValue else { return false }
        observedNetworkSelectionStorageValue = storageValue
        return true
    }

    func makeAppActions(
        terminate: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
    ) -> AppActions {
        AppActions(showMainWindow: { [weak self] page in self?.showMainWindow(page) }, quit: terminate)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let origin = LaunchOrigin(launchEvent: launchEvent, backgroundArgument: !activateOnLaunch)
        bindExtensionsActivation(model: model, extensionsModel: extensionsModel)
            .store(in: &observers)
        IntentBridgeRegistry.bridge = self
        ThermalAssistController.shared.start(samples: state.snapshotUpdates, modules: model.$enabledModules)
        themeManager.applyCurrent()
        _ = hotkeys
        let actions = makeAppActions()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
        updateStatusItem()

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let panel = NSHostingController(
            rootView: hosted(MenuBarPanel(), actions: actions))
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel

        let hostingController = NSHostingController(
            rootView: hosted(MainWindowView(), actions: actions))
        hostingController.sizingOptions = []
        if #available(macOS 14.0, *) {
            hostingController.sceneBridgingOptions = [.toolbars]
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: MainWindowFrameStore.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        MainWindowView.configureWindow(window)
        window.isReleasedWhenClosed = false
        // 保存窗口框架，不让系统的状态恢复另外重建一个主窗口。
        window.isRestorable = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.minSize = MainWindowFrameStore.minimumSize
        window.contentViewController = hostingController
        if mainWindowFrames.frame == nil, window.setFrameUsingName(Self.legacyWindowFrameName) {
            mainWindowFrames.save(window.frame)
        }
        window.delegate = self
        mainWindow = window
        installMainMenu()
        syncThemeSurfaces()

        themeManager.$mode.combineLatest(themeManager.$themeID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncThemeSurfaces() }
            }
            .store(in: &observers)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.settingsDidChange() }
            }
            .store(in: &observers)
        // The visible window should not wait a whole interval for detail-only metrics or raw SMC.
        model.$selection.combineLatest(model.$mainWindowVisible)
            .map { page, visible in (visible: visible, raw: visible && page == .sensors) }
            .scan((visible: false, raw: false, refresh: false)) { previous, current in
                (current.visible, current.raw,
                 (current.visible && !previous.visible) || (current.raw && !previous.raw))
            }
            .sink { [weak self] demand in
                MainActor.assumeIsolated {
                    if demand.refresh { self?.restartSampling() }
                }
            }
            .store(in: &observers)

        Task { await state.checkHelper() }
        restartSampling()
        if mainWindowPresentation.wantsWindow {
            showMainWindow(nil)
        } else if LaunchWindowPolicy.showsWindowAtLaunch(
            origin: origin,
            menuBarOnlyAtLogin: LaunchWindowPolicy.menuBarOnlyAtLogin(in: defaults),
            onboardingCompleted: defaults.bool(forKey: SettingsKey.onboardingCompleted)
        ) {
            showMainWindow(nil, source: origin == .loginItem ? .loginLaunch : .request)
        }
    }

    private func hosted<Content: View>(_ content: Content, actions: AppActions) -> some View {
        let base =
            content
            .font(.app(.body))
            .environmentObject(state)
            .environmentObject(extensionsModel)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(launchAtLogin)
            .environmentObject(alerts)
            .environmentObject(sensorPreferences)
            .environmentObject(automationRules)
            .environmentObject(themeManager)
            .environment(\.halcyonTheme, themeManager.descriptor)
            .environment(\.appActions, actions)
            .environment(\.sweepService, sweepService)
            .environment(\.dailyToolsService, dailyToolsCommands)
            .environment(\.turnOffDailyTools, dailyToolsCommands.turnOffModule)
        return base.environmentObject(updater)
    }
}

