import AppKit
import Carbon.HIToolbox
import Combine
import Foundation
import HalcyonCore

private let hotkeySignature: OSType = 0x46414E46 // FANF

enum HotkeyRegistrationState: Equatable {
    case registered
    case paused
    case reservedBySystem
    case registrationFailed(OSStatus)
    case unregistrationFailed(OSStatus)
    case missingReference
    case systemCheckFailed(OSStatus)
}

struct HotkeysRegistrationReport: Equatable {
    let configuration: HotkeysConfiguration?
    let states: [HotkeyAction: HotkeyRegistrationState]
    let error: String?
}

/// Shared only between the settings section and the application's one manager.
@MainActor
final class HotkeysRuntime: ObservableObject {
    static let shared = HotkeysRuntime()
    @Published var report: HotkeysRegistrationReport?
    @Published var recording = false
    @Published fileprivate(set) var keepAwakeError: String?
    weak var manager: HotkeysManager?

    func toggleKeepAwake(
        using commands: DailyToolsCommands, onFailure: @MainActor () -> Void = { NSSound.beep() }
    ) async {
        guard commands.isModuleEnabled else { return }
        do {
            try await commands.toggleKeepAwake()
            keepAwakeError = nil
        } catch {
            guard commands.isModuleEnabled else { return }
            keepAwakeError = String(localized: "无法切换保持唤醒：\(error.localizedDescription)")
            onFailure()
        }
    }
}

@MainActor
private final class HotkeyCallbackBox {
    weak var manager: HotkeysManager?
}

/// Carbon requires all registration and removal to happen on the event thread. If an owner is
/// released elsewhere, retain the callback context until cleanup runs on the main queue.
private final class CarbonHotkeyCleanup: @unchecked Sendable {
    let handler: EventHandlerRef?
    let registrations: [EventHotKeyRef]
    let callback: HotkeyCallbackBox

    init(handler: EventHandlerRef?, registrations: [EventHotKeyRef], callback: HotkeyCallbackBox) {
        self.handler = handler
        self.registrations = registrations
        self.callback = callback
    }

    func run() {
        for registration in registrations { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        // `callback` stays alive through removal of the handler's unretained context.
        withExtendedLifetime(callback) {}
    }
}

protocol HotkeyRegistrationBackend: AnyObject {
    @MainActor func register(_ bindings: [(HotkeyAction, HotkeyShortcut)]) -> [HotkeyAction: HotkeyRegistrationState]
    @MainActor func unregister(_ action: HotkeyAction) -> OSStatus?
    @MainActor func unregisterAll() -> OSStatus?
}

private final class CarbonHotkeyResources: HotkeyRegistrationBackend {
    private let callback: HotkeyCallbackBox
    private var handler: EventHandlerRef?
    private var registrations: [HotkeyAction: EventHotKeyRef] = [:]

    init(callback: HotkeyCallbackBox) { self.callback = callback }

    private func installHandler() -> OSStatus {
        if handler != nil { return noErr }
        let events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        return events.withUnsafeBufferPointer { buffer in
            InstallEventHandler(
                GetEventDispatcherTarget(), hotkeysCarbonEventHandler, 2, buffer.baseAddress,
                Unmanaged.passUnretained(callback).toOpaque(), &handler)
        }
    }

    func register(_ bindings: [(HotkeyAction, HotkeyShortcut)]) -> [HotkeyAction: HotkeyRegistrationState] {
        let reserved: Set<HotkeyIdentity>
        do {
            reserved = try systemHotkeys()
        } catch SystemHotkeysError.unavailable(let status) {
            return Dictionary(uniqueKeysWithValues: bindings.map { ($0.0, .systemCheckFailed(status)) })
        } catch {
            return Dictionary(uniqueKeysWithValues: bindings.map { ($0.0, .systemCheckFailed(OSStatus(paramErr))) })
        }

        let handlerStatus = installHandler()
        guard handlerStatus == noErr, handler != nil else {
            let state: HotkeyRegistrationState = handlerStatus == noErr ? .missingReference : .registrationFailed(handlerStatus)
            return Dictionary(uniqueKeysWithValues: bindings.map { ($0.0, state) })
        }

        var states: [HotkeyAction: HotkeyRegistrationState] = [:]
        for (action, shortcut) in bindings {
            guard !reserved.contains(shortcut.identity) else {
                states[action] = .reservedBySystem
                continue
            }
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers,
                EventHotKeyID(signature: hotkeySignature, id: action.carbonID),
                GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &reference)
            if status != noErr {
                states[action] = .registrationFailed(status)
            } else if let reference {
                registrations[action] = reference
                states[action] = .registered
            } else {
                states[action] = .missingReference
            }
        }
        return states
    }

    func unregister(_ action: HotkeyAction) -> OSStatus? {
        guard let reference = registrations[action] else { return nil }
        let status = UnregisterEventHotKey(reference)
        guard status == noErr else { return status }
        registrations.removeValue(forKey: action)
        return nil
    }

    /// Keep failed references so a later reload can retry removing them.
    func unregisterAll() -> OSStatus? {
        var failed: [HotkeyAction: EventHotKeyRef] = [:]
        var firstError: OSStatus?
        for (action, registration) in registrations {
            let status = UnregisterEventHotKey(registration)
            if status != noErr {
                failed[action] = registration
                if firstError == nil { firstError = status }
            }
        }
        registrations = failed
        return firstError
    }

    deinit {
        let cleanup = CarbonHotkeyCleanup(
            handler: handler, registrations: Array(registrations.values), callback: callback)
        if Thread.isMainThread {
            cleanup.run()
        } else {
            DispatchQueue.main.async { cleanup.run() }
        }
    }
}

private func hotkeysCarbonEventHandler(
    _: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard Thread.isMainThread, let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotkey = EventHotKeyID()
    let status = GetEventParameter(
        event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
    guard status == noErr else { return status }
    guard hotkey.signature == hotkeySignature else { return OSStatus(eventNotHandledErr) }
    let id = hotkey.id
    let kind = GetEventKind(event)
    let box = Unmanaged<HotkeyCallbackBox>.fromOpaque(userData).takeUnretainedValue()
    return MainActor.assumeIsolated {
        box.manager?.handleCarbonEvent(id: id, kind: kind) ?? OSStatus(eventNotHandledErr)
    }
}

private enum SystemHotkeysError: Error {
    case unavailable(OSStatus)
}

/// This public Carbon API includes the enabled system shortcuts in Keyboard settings. Exclusive
/// Carbon registration then detects registrations already held by other applications.
@MainActor
private func systemHotkeys() throws -> Set<HotkeyIdentity> {
    var unmanaged: Unmanaged<CFArray>?
    let status = CopySymbolicHotKeys(&unmanaged)
    guard status == noErr else { throw SystemHotkeysError.unavailable(status) }
    guard let entries = unmanaged?.takeRetainedValue() as? [[String: Any]] else {
        throw SystemHotkeysError.unavailable(OSStatus(paramErr))
    }
    var shortcuts: Set<HotkeyIdentity> = []
    for entry in entries {
        guard let enabled = entry[kHISymbolicHotKeyEnabled] as? Bool else {
            throw SystemHotkeysError.unavailable(OSStatus(paramErr))
        }
        guard enabled else { continue }
        guard let rawKeyCode = entry[kHISymbolicHotKeyCode] as? Int,
            let rawModifiers = entry[kHISymbolicHotKeyModifiers] as? Int
        else { throw SystemHotkeysError.unavailable(OSStatus(paramErr)) }
        // Some system entries are enabled but have an unassigned (-1) key code.
        guard let keyCode = UInt32(exactly: rawKeyCode) else { continue }
        shortcuts.insert(HotkeyIdentity(
            keyCode: keyCode,
            modifiers: UInt32(truncatingIfNeeded: rawModifiers) & HotkeyShortcut.supportedModifiers))
    }
    return shortcuts
}

/// Retain one instance for the lifetime of the app. No accessibility permission is required.
@MainActor
final class HotkeysManager {
    private enum LoadSnapshot: Equatable {
        case configuration(HotkeysConfiguration)
        case unreadable
    }

    private let onAction: @MainActor (HotkeyAction) -> Void
    private let store: HotkeysStore
    private let runtime: HotkeysRuntime
    private let registrationBackend: any HotkeyRegistrationBackend
    private var observers: Set<AnyCancellable> = []
    private var observed: LoadSnapshot?
    private var suspended: Bool
    private var dailyToolsEnabled: Bool
    private var active: Set<HotkeyAction> = []
    private var pressed: Set<HotkeyAction> = []

    convenience init(model: AppModel, onAction: @escaping @MainActor (HotkeyAction) -> Void) {
        let box = HotkeyCallbackBox()
        self.init(
            model: model, store: HotkeysStore(), runtime: .shared,
            registrationBackend: CarbonHotkeyResources(callback: box), onAction: onAction)
        box.manager = self
    }

    init(
        model: AppModel, store: HotkeysStore, runtime: HotkeysRuntime,
        registrationBackend: any HotkeyRegistrationBackend,
        onAction: @escaping @MainActor (HotkeyAction) -> Void
    ) {
        self.store = store
        self.runtime = runtime
        self.registrationBackend = registrationBackend
        self.onAction = onAction
        suspended = runtime.recording
        dailyToolsEnabled = model.isEnabled(.dailyTools)
        runtime.manager = self

        Publishers.Merge(
            NotificationCenter.default.publisher(for: .hotkeysConfigurationDidChange),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            MainActor.assumeIsolated { self?.configurationDidChange() }
        }
        .store(in: &observers)

        runtime.$recording
            .dropFirst()
            .sink { [weak self] recording in
                MainActor.assumeIsolated { self?.setSuspended(recording) }
            }
            .store(in: &observers)

        model.$enabledModules
            .map { $0.contains(.dailyTools) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                // @Published delivers the new value before it can be read back from the model.
                MainActor.assumeIsolated { self?.dailyToolsAvailabilityDidChange(enabled) }
            }
            .store(in: &observers)
        reload()
    }

    deinit {
        Task { @MainActor [runtime] in
            guard runtime.manager == nil else { return }
            runtime.report = nil
            runtime.keepAwakeError = nil
        }
    }

    /// Rechecks both system reservations and Carbon registration, including previous failures.
    func reload() {
        let snapshot = readConfiguration()
        observed = snapshot
        active.removeAll()
        pressed.removeAll()
        let configuration: HotkeysConfiguration?
        if case .configuration(let value) = snapshot { configuration = value }
        else { configuration = nil }

        if runtime.report?.configuration?[.toggleKeepAwake] != configuration?[.toggleKeepAwake] {
            runtime.keepAwakeError = nil
        }
        if let error = registrationBackend.unregisterAll() {
            runtime.report = HotkeysRegistrationReport(
                configuration: configuration, states: [:],
                error: String(localized: "无法停用原快捷键（系统状态码 \(String(error))），请重试。"))
            return
        }
        guard let configuration else {
            runtime.report = HotkeysRegistrationReport(
                configuration: nil, states: [:],
                error: String(localized: "快捷键配置无法读取；未注册任何快捷键。"))
            return
        }
        let bindings = configuration.registrableBindings(dailyToolsEnabled: dailyToolsEnabled)
        guard !bindings.isEmpty else {
            runtime.report = HotkeysRegistrationReport(
                configuration: configuration, states: [:], error: nil)
            return
        }
        if suspended {
            runtime.report = HotkeysRegistrationReport(
                configuration: configuration,
                states: Dictionary(uniqueKeysWithValues: bindings.map { ($0.0, .paused) }), error: nil)
            return
        }

        let states = registrationBackend.register(bindings)
        for (action, state) in states where state == .registered {
            active.insert(action)
        }
        runtime.report = HotkeysRegistrationReport(configuration: configuration, states: states, error: nil)
    }

    private func dailyToolsAvailabilityDidChange(_ enabled: Bool) {
        dailyToolsEnabled = enabled
        runtime.keepAwakeError = nil

        // Leave unrelated Carbon reservations and their key-repeat state untouched.
        let action = HotkeyAction.toggleKeepAwake
        active.remove(action)
        pressed.remove(action)
        let error = registrationBackend.unregister(action)
        guard let report = runtime.report, let shortcut = report.configuration?[action] else { return }
        let state: HotkeyRegistrationState?
        if let error {
            state = .unregistrationFailed(error)
        } else if !enabled {
            state = nil
        } else if suspended {
            state = .paused
        } else {
            state = registrationBackend.register([(action, shortcut)])[action]
        }
        if state == .registered { active.insert(action) }
        var states = report.states
        states[action] = state
        runtime.report = HotkeysRegistrationReport(
            configuration: report.configuration, states: states, error: report.error)
    }

    func handleCarbonEvent(id: UInt32, kind: UInt32) -> OSStatus {
        guard let action = HotkeyAction.allCases.first(where: { $0.carbonID == id }),
            active.contains(action)
        else { return OSStatus(eventNotHandledErr) }
        switch kind {
        case UInt32(kEventHotKeyPressed):
            if pressed.insert(action).inserted { onAction(action) }
        case UInt32(kEventHotKeyReleased):
            pressed.remove(action)
        default:
            return OSStatus(eventNotHandledErr)
        }
        return noErr
    }

    private func readConfiguration() -> LoadSnapshot {
        guard let configuration = try? store.load() else { return .unreadable }
        return .configuration(configuration)
    }

    private func configurationDidChange() {
        guard readConfiguration() != observed else { return }
        reload()
    }

    private func setSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        reload()
    }
}
