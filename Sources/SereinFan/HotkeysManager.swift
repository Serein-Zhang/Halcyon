import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

private let hotkeySignature: OSType = 0x46414E46 // FANF

enum HotkeyRegistrationState: Equatable {
    case registered
    case paused
    case reservedBySystem
    case registrationFailed(OSStatus)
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
    weak var manager: HotkeysManager?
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

private final class CarbonHotkeyResources {
    let callback: HotkeyCallbackBox
    var handler: EventHandlerRef?
    var registrations: [HotkeyAction: EventHotKeyRef] = [:]

    init(callback: HotkeyCallbackBox) { self.callback = callback }

    func installHandler() -> OSStatus {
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
    private let store = HotkeysStore()
    private let carbon: CarbonHotkeyResources
    private var observers: Set<AnyCancellable> = []
    private var observed: LoadSnapshot?
    private var suspended: Bool
    private var active: Set<HotkeyAction> = []
    private var pressed: Set<HotkeyAction> = []

    init(onAction: @escaping @MainActor (HotkeyAction) -> Void) {
        self.onAction = onAction
        let box = HotkeyCallbackBox()
        carbon = CarbonHotkeyResources(callback: box)
        suspended = HotkeysRuntime.shared.recording
        box.manager = self
        HotkeysRuntime.shared.manager = self

        Publishers.Merge(
            NotificationCenter.default.publisher(for: .hotkeysConfigurationDidChange),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            MainActor.assumeIsolated { self?.configurationDidChange() }
        }
        .store(in: &observers)

        HotkeysRuntime.shared.$recording
            .dropFirst()
            .sink { [weak self] recording in
                MainActor.assumeIsolated { self?.setSuspended(recording) }
            }
            .store(in: &observers)
        reload()
    }

    deinit {
        Task { @MainActor in
            if HotkeysRuntime.shared.manager == nil { HotkeysRuntime.shared.report = nil }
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

        if let error = carbon.unregisterAll() {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration, states: [:],
                error: String(localized: "无法停用原快捷键（系统状态码 \(String(error))），请重试。"))
            return
        }
        guard let configuration else {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: nil, states: [:],
                error: String(localized: "快捷键配置无法读取；未注册任何快捷键。"))
            return
        }
        let enabled = configuration.enabled(in: AppEdition.current)
        guard !enabled.isEmpty else {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration, states: [:], error: nil)
            return
        }
        if suspended {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration,
                states: Dictionary(uniqueKeysWithValues: enabled.map { ($0.0, .paused) }), error: nil)
            return
        }

        let reserved: Set<HotkeyIdentity>
        do {
            reserved = try systemHotkeys()
        } catch SystemHotkeysError.unavailable(let status) {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration,
                states: Dictionary(uniqueKeysWithValues: enabled.map { ($0.0, .systemCheckFailed(status)) }),
                error: nil)
            return
        } catch {
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration,
                states: Dictionary(uniqueKeysWithValues: enabled.map { ($0.0, .systemCheckFailed(OSStatus(paramErr))) }),
                error: nil)
            return
        }

        let handlerStatus = carbon.installHandler()
        guard handlerStatus == noErr, carbon.handler != nil else {
            let state: HotkeyRegistrationState = handlerStatus == noErr ? .missingReference : .registrationFailed(handlerStatus)
            HotkeysRuntime.shared.report = HotkeysRegistrationReport(
                configuration: configuration,
                states: Dictionary(uniqueKeysWithValues: enabled.map { ($0.0, state) }), error: nil)
            return
        }

        var states: [HotkeyAction: HotkeyRegistrationState] = [:]
        for (action, shortcut) in enabled {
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
                carbon.registrations[action] = reference
                active.insert(action)
                states[action] = .registered
            } else {
                states[action] = .missingReference
            }
        }
        HotkeysRuntime.shared.report = HotkeysRegistrationReport(
            configuration: configuration, states: states, error: nil)
    }

    fileprivate func handleCarbonEvent(id: UInt32, kind: UInt32) -> OSStatus {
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
