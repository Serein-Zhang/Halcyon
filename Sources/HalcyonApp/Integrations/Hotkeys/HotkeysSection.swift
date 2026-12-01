import AppKit
import Carbon.HIToolbox
import Combine
import HalcyonCore
import HalcyonUI
import SwiftUI

/// The global shortcuts card on the Settings page; reads the same store as HotkeysManager.
@MainActor
struct HotkeysSection: View {
    private static var groups: [(title: String, actions: [HotkeyAction], module: AppModule?)] {
        [
            (String(localized: "窗口"), [.showMainWindow, .togglePanel], nil),
            (String(localized: "风扇模式"), [.automatic, .fullSpeed, .toggleLastMode], .fanControl),
            (String(localized: "日常工具"), [.toggleKeepAwake], .dailyTools),
        ]
    }

    @EnvironmentObject private var model: AppModel
    @ObservedObject private var runtime: HotkeysRuntime
    @State private var configuration = HotkeysConfiguration()
    @State private var configurationUnreadable = false
    @State private var recording: HotkeyAction?
    @State private var message: String?
    @State private var confirmingReset = false
    private let store: HotkeysStore

    init(store: HotkeysStore = HotkeysStore(), runtime: HotkeysRuntime = .shared) {
        self.store = store
        _runtime = ObservedObject(wrappedValue: runtime)
    }

    var body: some View {
        SettingsCard(
            String(localized: "全局快捷键"), symbol: "command",
            note: String(localized: "在任何应用中都能使用的组合键；默认全部关闭。"),
            details: String(
                localized:
                    "不需要辅助功能权限。录制时按 Esc 取消，录制期间已设置的快捷键暂停。可组合 Command、Option、Control 和 Shift，不支持 Fn。被系统或其他应用占用的组合无法注册，请换一个。"
            )
        ) {
            if configurationUnreadable {
                SettingsMessage(String(localized: "快捷键配置无法读取，原数据未被覆盖。"))
                Button("删除无法读取的快捷键配置…", role: .destructive) { confirmingReset = true }
                    .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                    .padding(.bottom, 4)
            } else {
                ForEach(Self.groups.indices, id: \.self) { index in
                    let group = Self.groups[index]
                    let moduleInactive = group.module.map { !model.isEnabled($0) } ?? false
                    SettingsGroupHeader(group.title)
                        // The card already provides top padding; reduce the first header's 14 pt to 4.
                        .padding(.top, index == 0 ? -10 : 0)
                    ForEach(group.actions.indices, id: \.self) { rowIndex in
                        if rowIndex > 0 {
                            SettingsDivider()
                        }
                        row(group.actions[rowIndex], moduleInactive: moduleInactive)
                    }
                }
            }
            if let globalError = runtime.report?.error {
                SettingsMessage(globalError)
            }
            if runtime.manager != nil,
                runtime.report?.error != nil
                    || HotkeyAction.allCases.contains(where: { configuration[$0] != nil })
            {
                Button("重新检查快捷键") { runtime.manager?.reload() }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .disabled(recording != nil)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let message {
                SettingsMessage(message)
            }
        }
        .onAppear { loadConfiguration() }
        .onDisappear { cancelRecording() }
        .onChange(of: model.isEnabled(.dailyTools)) { enabled in
            if !enabled, recording == .toggleKeepAwake { cancelRecording() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .hotkeysConfigurationDidChange)
                .receive(on: DispatchQueue.main)
        ) { _ in loadConfiguration() }
        .onReceive(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in loadConfiguration() }
        .confirmationDialog("删除无法读取的快捷键配置？", isPresented: $confirmingReset) {
            Button("删除配置", role: .destructive) {
                do {
                    try store.removeUnreadable()
                    message = nil
                    loadConfiguration()
                } catch {
                    message = errorMessage(error)
                    loadConfiguration()
                }
            }
        } message: {
            Text("这会移除所有快捷键配置，不会更改其他设置。")
        }
    }

    /// The action and its registration state on the left; the recorder on the right, aligned with
    /// the other controls, with the clear button before it once a combination is set.
    private func row(_ action: HotkeyAction, moduleInactive: Bool) -> some View {
        let shortcut = configuration[action]
        let unavailableReason = moduleInactive && action == .toggleKeepAwake
            ? String(localized: "日常工具已关闭，无法录制或使用此快捷键。") : nil
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(action.title).font(DesignTokens.TypeSize.bodyFont)
                if let unavailableReason {
                    stateLabel(
                        Text(unavailableReason), symbol: "pause.circle",
                        tint: DesignTokens.Colors.textTertiary)
                } else if moduleInactive {
                    stateLabel(
                        Text("折扇已关闭，此快捷键暂不生效。"), symbol: "pause.circle",
                        tint: DesignTokens.Colors.textTertiary)
                }
                if shortcut != nil {
                    registrationLabel(for: action, moduleInactive: moduleInactive)
                    if action == .toggleKeepAwake, !moduleInactive, let error = runtime.keepAwakeError {
                        problemLabel(Text(error))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if shortcut != nil {
                RemoveButton(label: Text("删除\(action.title)快捷键")) {
                    save(nil, for: action)
                }
            }
            HotkeyRecorder(
                action: action, shortcut: shortcut,
                recording: recording == action,
                unavailableReason: unavailableReason,
                begin: { beginRecording(action) },
                cancel: { cancelRecording() },
                focusLost: {
                    cancelRecording()
                    message = String(localized: "录制已取消；若组合被系统或其他应用拦截，请换一个组合。")
                },
                capture: { save($0, for: action) },
                invalid: { message = String(localized: "请按至少包含 Command、Option 或 Control 的组合键。") }
            )
            .frame(width: 132, height: 24)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 46)
    }

    @ViewBuilder
    private func registrationLabel(for action: HotkeyAction, moduleInactive: Bool) -> some View {
        if let report = runtime.report, report.configuration == configuration,
            let state = report.states[action]
        {
            switch state {
            case .unregistrationFailed(let status):
                problemLabel(Text("无法停用原快捷键（系统状态码 \(String(status))），请重试。"))
            case _ where moduleInactive:
                EmptyView()
            case .registered:
                stateLabel(
                    Text("已向 macOS 注册"), symbol: "checkmark.circle.fill",
                    tint: DesignTokens.Colors.textSecondary)
            case .paused:
                stateLabel(Text("录制期间暂停"), symbol: "pause.circle.fill", tint: DesignTokens.Colors.textTertiary)
            case .reservedBySystem:
                problemLabel(Text("此组合已被系统快捷键占用，请更换。"))
            case .registrationFailed(let status):
                problemLabel(Text("注册失败（系统状态码 \(String(status))）；组合可能已被其他应用占用。"))
            case .missingReference:
                problemLabel(Text("系统未返回快捷键注册句柄；该快捷键不可用。"))
            case .systemCheckFailed(let status):
                problemLabel(Text("无法检查系统快捷键（状态码 \(String(status))）；未注册此组合。"))
            }
        } else if !moduleInactive {
            if runtime.manager == nil {
                problemLabel(Text("快捷键服务尚未运行；此组合未注册。"))
            } else {
                stateLabel(Text("等待更新注册状态…"), symbol: "clock", tint: DesignTokens.Colors.textTertiary)
            }
        }
    }

    private func stateLabel(_ text: Text, symbol: String, tint: Color) -> some View {
        Label {
            text.foregroundStyle(DesignTokens.Colors.textSecondary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func problemLabel(_ text: Text) -> some View {
        Label {
            text.foregroundStyle(DesignTokens.Colors.statusCritical)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DesignTokens.Colors.statusCritical)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func beginRecording(_ action: HotkeyAction) {
        guard action != .toggleKeepAwake || model.isEnabled(.dailyTools) else { return }
        message = nil
        recording = action
        runtime.recording = true
    }

    private func cancelRecording() {
        guard recording != nil else { return }
        recording = nil
        runtime.recording = false
    }

    private func loadConfiguration() {
        do {
            let loaded = try store.load()
            if configuration != loaded { configuration = loaded }
            configurationUnreadable = false
        } catch {
            configurationUnreadable = true
            cancelRecording()
        }
    }

    private func save(_ shortcut: HotkeyShortcut?, for action: HotkeyAction) {
        if shortcut != nil, action == .toggleKeepAwake, !model.isEnabled(.dailyTools) {
            cancelRecording()
            return
        }
        do {
            var changed = configuration
            try changed.set(shortcut, for: action)
            try store.write(changed)
            configuration = changed
            message = nil
            cancelRecording()
        } catch {
            message = errorMessage(error)
        }
    }

    private func errorMessage(_ error: Error) -> String {
        guard let error = error as? HotkeysError else {
            return String(localized: "无法保存快捷键，请重试。")
        }
        switch error {
        case .invalidShortcut:
            return String(localized: "快捷键无效，请使用包含 Command、Option 或 Control 的组合。")
        case .duplicate(let action):
            return String(localized: "该组合已分配给“\(action.title)”，请使用其他组合。")
        case .unreadable:
            return String(localized: "快捷键配置无法读取；未覆盖原数据。")
        case .writeNotAccepted:
            return String(localized: "系统未保存快捷键设置，请重试。")
        }
    }
}

private struct HotkeyRecorder: NSViewRepresentable {
    let action: HotkeyAction
    let shortcut: HotkeyShortcut?
    let recording: Bool
    let unavailableReason: String?
    let begin: () -> Void
    let cancel: () -> Void
    let focusLost: () -> Void
    let capture: (HotkeyShortcut) -> Void
    let invalid: () -> Void

    func makeNSView(context: Context) -> HotkeyRecorderButton {
        HotkeyRecorderButton(frame: .zero)
    }

    func updateNSView(_ view: HotkeyRecorderButton, context: Context) {
        view.begin = begin
        view.cancel = cancel
        view.focusLost = focusLost
        view.capture = capture
        view.invalid = invalid
        view.configure(
            action: action, shortcut: shortcut, recording: recording, unavailableReason: unavailableReason)
    }

    static func dismantleNSView(_ view: HotkeyRecorderButton, coordinator: ()) {
        view.stopMonitoring()
    }
}

/// A real AppKit button remains keyboard- and VoiceOver-operable while a local event monitor
/// captures the chosen combination before AppKit menu equivalents can consume it.
@MainActor
private final class HotkeyRecorderButton: NSButton {
    var begin: () -> Void = {}
    var cancel: () -> Void = {}
    var focusLost: () -> Void = {}
    var capture: (HotkeyShortcut) -> Void = { _ in }
    var invalid: () -> Void = {}
    private var recording = false
    private var eventMonitor: Any?
    private var resignObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Drawn as a quiet field on the design tokens rather than a system bezel, so the system
        // accent never appears; focus and recording show as the token accent border instead.
        isBordered = false
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = DesignTokens.Corner.control
        layer?.borderWidth = 1
        font = .systemFont(ofSize: 12, weight: .medium)
        target = self
        action = #selector(toggleRecording(_:))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var acceptsFirstResponder: Bool { isEnabled }

    func configure(
        action: HotkeyAction, shortcut: HotkeyShortcut?, recording: Bool, unavailableReason: String?
    ) {
        isEnabled = unavailableReason == nil
        let recording = recording && isEnabled
        title =
            recording
            ? String(localized: "按下组合键…") : (shortcut?.displayName ?? String(localized: "录制快捷键…"))
        isSet = shortcut != nil
        setAccessibilityLabel(String(localized: "\(action.title)快捷键"))
        setAccessibilityValue(
            recording
                ? String(localized: "正在录制")
                : (shortcut?.accessibilityDescription ?? String(localized: "未设置")))
        setAccessibilityHelp(unavailableReason ?? String(localized: "按下按钮开始录制；按 Escape 取消。"))
        if self.recording != recording {
            self.recording = recording
            if recording { startMonitoring() } else { stopMonitoring() }
        }
        refreshAppearance()
    }

    private var isSet = false
    private var isHovered = false
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshAppearance()
    }

    override func becomeFirstResponder() -> Bool {
        defer { refreshAppearance() }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { refreshAppearance() }
        return super.resignFirstResponder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    /// A flat field: the hover fill with a hairline, its border turning to the accent while it is
    /// focused or recording. A set combination reads in the primary ink, an empty slot in the
    /// secondary one, so set and unset differ by their text rather than by the frame.
    private func refreshAppearance() {
        let focused = isEnabled && (recording || window?.firstResponder === self)
        let hovered = isEnabled && isHovered
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let borderColor: NSColor
            if focused {
                borderColor = DesignTokens.Colors.accentFillNSColor
            } else if hovered {
                borderColor = DesignTokens.Colors.textTertiaryNSColor.withAlphaComponent(0.24)
            } else {
                borderColor = DesignTokens.Colors.hairlineNSColor
            }
            layer?.backgroundColor =
                (hovered ? DesignTokens.Colors.pressFillNSColor
                    : DesignTokens.Colors.hoverFillNSColor).cgColor
            layer?.borderColor = borderColor.cgColor
            layer?.borderWidth = focused ? DesignTokens.Focus.ringWidth : 1
        }
        let color: NSColor
        if !isEnabled {
            color = DesignTokens.Colors.textTertiaryNSColor
        } else if focused {
            color = DesignTokens.Colors.accentTextNSColor
        } else {
            color = isSet ? DesignTokens.Colors.textPrimaryNSColor : DesignTokens.Colors.textSecondaryNSColor
        }
        let fontSize: CGFloat = isSet ? 13 : 12
        let buttonFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: buttonFont,
                .foregroundColor: color, .paragraphStyle: paragraph,
            ])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopMonitoring()
        } else if recording {
            startMonitoring()
        }
    }

    @objc private func toggleRecording(_ sender: Any?) {
        guard isEnabled else { return }
        if recording { cancel() } else { begin() }
    }

    private func startMonitoring() {
        guard eventMonitor == nil, let window else { return }
        window.makeFirstResponder(self)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) {
            [weak self] event in
            guard let self else { return event }
            // `assumeIsolated` requires a Sendable result; NSEvent itself is not Sendable.
            let consumed = MainActor.assumeIsolated { self.handle(event) == nil }
            return consumed ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusLost() }
        }
    }

    func stopMonitoring() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .leftMouseDown {
            if event.window !== window
                || !bounds.contains(convert(event.locationInWindow, from: nil))
            {
                cancel()
            }
            return event
        }
        guard let window, event.window === window, window.firstResponder === self else {
            focusLost()
            return event
        }
        if event.isARepeat { return nil }
        var modifiers: UInt32 = 0
        if event.modifierFlags.contains(.command) { modifiers |= HotkeyShortcut.command }
        if event.modifierFlags.contains(.option) { modifiers |= HotkeyShortcut.option }
        if event.modifierFlags.contains(.control) { modifiers |= HotkeyShortcut.control }
        if event.modifierFlags.contains(.shift) { modifiers |= HotkeyShortcut.shift }
        if event.keyCode == 53 && modifiers == 0 {
            cancel()
            return nil
        }
        let characters = event.charactersIgnoringModifiers
        let keyLabel = characters.flatMap { text -> String? in
            guard !text.isEmpty,
                text.unicodeScalars.allSatisfy({ scalar in
                    !CharacterSet.controlCharacters.contains(scalar)
                        && !(0xF700...0xF8FF).contains(scalar.value)
                })
            else { return nil }
            return text
        }
        let shortcut = HotkeyShortcut(
            keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: keyLabel)
        guard shortcut.isValid else {
            invalid()
            return nil
        }
        capture(shortcut)
        return nil
    }
}
