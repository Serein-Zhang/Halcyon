import Carbon.HIToolbox
import Foundation
import HalcyonCore
import Testing

@testable import HalcyonApp

@Test
func hotkeysDefaultToDisabled() throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let configuration = try HotkeysStore(defaults: defaults).load()
    #expect(HotkeyAction.allCases.allSatisfy { configuration[$0] == nil })
    #expect(configuration.registrableBindings(dailyToolsEnabled: true).isEmpty)
    #expect(defaults.object(forKey: HotkeysStore.storageKey) == nil)
}

@Test
func hotkeysEncodePersistAndRemoveIndividualBindings() throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HotkeysStore(defaults: defaults)
    let panel = HotkeyShortcut(
        keyCode: 12, modifiers: HotkeyShortcut.command | HotkeyShortcut.shift, keyLabel: "q")
    let automatic = HotkeyShortcut(
        keyCode: 0, modifiers: HotkeyShortcut.control | HotkeyShortcut.option, keyLabel: "a")
    let keepAwake = HotkeyShortcut(
        keyCode: 40, modifiers: HotkeyShortcut.control | HotkeyShortcut.option, keyLabel: "k")
    let mainWindow = HotkeyShortcut(
        keyCode: 13, modifiers: HotkeyShortcut.control | HotkeyShortcut.option, keyLabel: "w")
    var configuration = HotkeysConfiguration()
    try configuration.set(panel, for: .togglePanel)
    try configuration.set(automatic, for: .automatic)
    try configuration.set(keepAwake, for: .toggleKeepAwake)
    try configuration.set(mainWindow, for: .showMainWindow)

    let data = try JSONEncoder().encode(configuration)
    #expect(try JSONDecoder().decode(HotkeysConfiguration.self, from: data) == configuration)
    try store.write(configuration)
    #expect(try HotkeysStore(defaults: defaults).load() == configuration)
    #expect(try store.load()[.togglePanel] == panel)
    #expect(try store.load()[.automatic] == automatic)
    #expect(try store.load()[.toggleKeepAwake] == keepAwake)

    try configuration.set(nil, for: .toggleKeepAwake)
    try store.write(configuration)
    let saved = try store.load()
    #expect(saved[.toggleKeepAwake] == nil)
    #expect(saved[.togglePanel] == panel)
    #expect(saved[.automatic] == automatic)
    #expect(saved[.showMainWindow] == mainWindow)
    #expect(saved.registrableBindings(dailyToolsEnabled: false).contains {
        $0.0 == .showMainWindow && $0.1 == mainWindow
    })
}

@Test
func hotkeysRejectDuplicatePhysicalKeysEvenWhenLabelsDiffer() throws {
    let original = HotkeyShortcut(keyCode: 12, modifiers: HotkeyShortcut.command, keyLabel: "q")
    let samePhysicalKey = HotkeyShortcut(keyCode: 12, modifiers: HotkeyShortcut.command, keyLabel: "a")
    let shifted = HotkeyShortcut(
        keyCode: 12, modifiers: HotkeyShortcut.command | HotkeyShortcut.shift, keyLabel: "Q")
    var configuration = HotkeysConfiguration()
    try configuration.set(original, for: .togglePanel)

    #expect(throws: HotkeysError.duplicate(.togglePanel)) {
        try configuration.set(samePhysicalKey, for: .automatic)
    }
    #expect(configuration[.togglePanel] == original)
    #expect(configuration[.automatic] == nil)
    try configuration.set(samePhysicalKey, for: .togglePanel)
    try configuration.set(shifted, for: .automatic)
    #expect(configuration[.togglePanel] == samePhysicalKey)
    #expect(configuration[.automatic] == shifted)
    try configuration.set(nil, for: .togglePanel)
    try configuration.set(original, for: .fullSpeed)
    #expect(configuration[.fullSpeed] == original)
}

@Test
func hotkeysRejectInvalidKeysAndUnsafeModifierCombinations() throws {
    var configuration = HotkeysConfiguration()
    let invalid = [
        HotkeyShortcut(keyCode: 0, modifiers: 0),
        HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.shift),
        HotkeyShortcut(keyCode: 55, modifiers: HotkeyShortcut.command),
        HotkeyShortcut(keyCode: 128, modifiers: HotkeyShortcut.command),
        HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.command | (1 << 31)),
        HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.command, keyLabel: String(repeating: "a", count: 17)),
    ]
    for shortcut in invalid {
        #expect(throws: HotkeysError.invalidShortcut) {
            try configuration.set(shortcut, for: .automatic)
        }
        #expect(configuration[.automatic] == nil)
    }
    let valid = HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.option | HotkeyShortcut.shift)
    try configuration.set(valid, for: .automatic)
    #expect(configuration[.automatic] == valid)
}

@Test
func hotkeysFilterDailyToolsFromRegistrationWithoutRemovingTheBinding() throws {
    var configuration = HotkeysConfiguration()
    let mainWindow = HotkeyShortcut(keyCode: 13, modifiers: HotkeyShortcut.control)
    let panel = HotkeyShortcut(keyCode: 12, modifiers: HotkeyShortcut.command)
    let fan = HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.control)
    let automatic = HotkeyShortcut(keyCode: 1, modifiers: HotkeyShortcut.control)
    let lastMode = HotkeyShortcut(keyCode: 2, modifiers: HotkeyShortcut.control)
    let keepAwake = HotkeyShortcut(keyCode: 40, modifiers: HotkeyShortcut.control)
    try configuration.set(mainWindow, for: .showMainWindow)
    try configuration.set(panel, for: .togglePanel)
    try configuration.set(fan, for: .fullSpeed)
    try configuration.set(automatic, for: .automatic)
    try configuration.set(lastMode, for: .toggleLastMode)
    try configuration.set(keepAwake, for: .toggleKeepAwake)

    let enabled = configuration.registrableBindings(dailyToolsEnabled: true)
    #expect(enabled.map(\.0) == HotkeyAction.allCases)
    #expect(enabled.map(\.1) == [mainWindow, panel, automatic, fan, lastMode, keepAwake])
    let disabled = configuration.registrableBindings(dailyToolsEnabled: false)
    #expect(disabled.map(\.0) == [.showMainWindow, .togglePanel, .automatic, .fullSpeed, .toggleLastMode])
    #expect(disabled.map(\.1) == [mainWindow, panel, automatic, fan, lastMode])
    #expect(configuration[.toggleKeepAwake] == keepAwake)
}

@Test
func hotkeysRejectUnreadableAndDuplicateSavedDataWithoutOverwritingIt() throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HotkeysStore(defaults: defaults)
    let samples = [
        Data("not JSON".utf8),
        Data("{\"bindings\":{\"futureAction\":{\"keyCode\":12,\"modifiers\":\(HotkeyShortcut.command)}}}".utf8),
        Data("{\"bindings\":{\"togglePanel\":{\"keyCode\":12,\"modifiers\":\(HotkeyShortcut.command)},\"automatic\":{\"keyCode\":12,\"modifiers\":\(HotkeyShortcut.command)}}}".utf8),
        Data("{\"bindings\":{\"togglePanel\":{\"keyCode\":12,\"modifiers\":0}}}".utf8),
    ]
    for sample in samples {
        defaults.set(sample, forKey: HotkeysStore.storageKey)
        #expect(throws: HotkeysError.unreadable) { try store.load() }
        #expect(throws: HotkeysError.unreadable) { try store.write(HotkeysConfiguration()) }
        #expect(defaults.data(forKey: HotkeysStore.storageKey) == sample)
        try store.removeUnreadable()
        #expect(try store.load() == HotkeysConfiguration())
    }
    #expect(throws: HotkeysError.writeNotAccepted) { try store.removeUnreadable() }
}

@Test
func hotkeysKeepLegacyStorageNamesAndCarbonIDs() throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let data = Data("""
        {"bindings":{"togglePanel":{"keyCode":1,"modifiers":\(HotkeyShortcut.command)},
        "automatic":{"keyCode":2,"modifiers":\(HotkeyShortcut.command)},
        "fullSpeed":{"keyCode":3,"modifiers":\(HotkeyShortcut.command)},
        "toggleLastMode":{"keyCode":4,"modifiers":\(HotkeyShortcut.command)}}}
        """.utf8)
    defaults.set(data, forKey: "halcyon.hotkeys.configuration")

    let configuration = try HotkeysStore(defaults: defaults).load()
    let bindings = configuration.registrableBindings(dailyToolsEnabled: true)
    #expect(bindings.map(\.0) == [.togglePanel, .automatic, .fullSpeed, .toggleLastMode])
    #expect(bindings.map(\.1.keyCode) == [1, 2, 3, 4])
    let carbonIDs = Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.map { ($0, $0.carbonID) })
    #expect(carbonIDs == [
        .togglePanel: 1, .automatic: 2, .fullSpeed: 3, .toggleLastMode: 4,
        .toggleKeepAwake: 5, .showMainWindow: 6,
    ])
    #expect(configuration[.toggleKeepAwake] == nil)
}

@MainActor
@Test
func hotkeysReleaseKeepAwakeBindingWhenDailyToolsTurnsOffAndRestoreItOnEnable() throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(settings: AppSettings(defaults: defaults))
    model.applyModules([])
    let store = HotkeysStore(defaults: defaults)
    let automatic = HotkeyShortcut(keyCode: 2, modifiers: HotkeyShortcut.control)
    let keepAwake = HotkeyShortcut(keyCode: 40, modifiers: HotkeyShortcut.control)
    var configuration = HotkeysConfiguration()
    try configuration.set(automatic, for: .automatic)
    try configuration.set(keepAwake, for: .toggleKeepAwake)
    try store.write(configuration)
    let registration = HotkeyRegistrationStub()
    let runtime = HotkeysRuntime()
    var dispatched: [HotkeyAction] = []
    let manager = HotkeysManager(
        model: model, store: store, runtime: runtime, registrationBackend: registration
    ) { dispatched.append($0) }
    let pressed = UInt32(kEventHotKeyPressed)
    let actionID = HotkeyAction.toggleKeepAwake.carbonID

    #expect(registration.active == [.automatic: automatic])
    #expect(manager.handleCarbonEvent(id: actionID, kind: pressed) == OSStatus(eventNotHandledErr))
    #expect(dispatched.isEmpty)

    model.applyModules([.dailyTools])
    #expect(registration.active == [.automatic: automatic, .toggleKeepAwake: keepAwake])
    #expect(manager.handleCarbonEvent(id: actionID, kind: pressed) == noErr)
    #expect(dispatched == [.toggleKeepAwake])

    model.applyModules([])
    #expect(registration.active == [.automatic: automatic])
    #expect(try store.load()[.toggleKeepAwake] == keepAwake)
    #expect(manager.handleCarbonEvent(id: actionID, kind: pressed) == OSStatus(eventNotHandledErr))
    #expect(dispatched == [.toggleKeepAwake])

    model.applyModules([.dailyTools])
    #expect(registration.active[.toggleKeepAwake] == keepAwake)
    #expect(registration.attempts == [.automatic, .toggleKeepAwake, .toggleKeepAwake])
    #expect(manager.handleCarbonEvent(id: actionID, kind: pressed) == noErr)
    #expect(dispatched == [.toggleKeepAwake, .toggleKeepAwake])

    runtime.recording = true
    #expect(registration.active.isEmpty)
    #expect(runtime.report?.states[.toggleKeepAwake] == .paused)
    model.applyModules([])
    model.applyModules([.dailyTools])
    #expect(registration.active.isEmpty)
    #expect(runtime.report?.states[.toggleKeepAwake] == .paused)

    runtime.recording = false
    #expect(registration.active == [.automatic: automatic, .toggleKeepAwake: keepAwake])
}

@MainActor
@Test
func hotkeysToggleKeepAwakeStartsSystemForOneHourThenStops() async throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(settings: AppSettings(defaults: defaults))
    model.applyModules([.dailyTools])
    let now = Date(timeIntervalSinceReferenceDate: 10_000)
    let service = DailyToolsServiceStub()
    let commands = DailyToolsCommands(service: service, model: model, defaults: defaults, now: { now })
    let runtime = HotkeysRuntime()
    var failures = 0

    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    let expiry = now.addingTimeInterval(3_600)
    #expect(service.requests == [.activate(.keepAwake(.system), expiry)])
    #expect(service.currentStates[.keepAwake] == .active(effect: .keepAwake(.system), until: expiry))
    #expect(runtime.keepAwakeError == nil)

    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    #expect(service.requests == [.activate(.keepAwake(.system), expiry), .deactivate(.keepAwake)])
    #expect(service.currentStates[.keepAwake] == .inactive)
    #expect(runtime.keepAwakeError == nil)
    #expect(failures == 0)
}

@MainActor
@Test
func hotkeysReportKeepAwakeFailureAndDoNotCallTheServiceWhileDisabled() async throws {
    let suite = "halcyon.tests.hotkeys.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(settings: AppSettings(defaults: defaults))
    model.applyModules([])
    let now = Date(timeIntervalSinceReferenceDate: 10_000)
    let service = DailyToolsServiceStub()
    let error = NSError(domain: "halcyon.tests.hotkeys", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "keep awake denied",
    ])
    service.activationError = error
    let commands = DailyToolsCommands(service: service, model: model, defaults: defaults, now: { now })
    let runtime = HotkeysRuntime()
    var failures = 0

    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    #expect(service.requests.isEmpty)
    #expect(runtime.keepAwakeError == nil)
    #expect(failures == 0)

    model.applyModules([.dailyTools])
    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    let expiry = now.addingTimeInterval(3_600)
    #expect(service.requests == [.activate(.keepAwake(.system), expiry)])
    #expect(runtime.keepAwakeError?.contains(error.localizedDescription) == true)
    #expect(failures == 1)

    service.activationError = nil
    service.updatesReadback = false
    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    #expect(service.currentStates[.keepAwake] == .inactive)
    #expect(runtime.keepAwakeError != nil)
    #expect(failures == 2)

    service.updatesReadback = true
    await runtime.toggleKeepAwake(using: commands, onFailure: { failures += 1 })
    #expect(service.currentStates[.keepAwake] == .active(effect: .keepAwake(.system), until: expiry))
    #expect(runtime.keepAwakeError == nil)
    #expect(failures == 2)
}

@MainActor
private final class HotkeyRegistrationStub: HotkeyRegistrationBackend {
    private(set) var active: [HotkeyAction: HotkeyShortcut] = [:]
    private(set) var attempts: [HotkeyAction] = []

    func register(_ bindings: [(HotkeyAction, HotkeyShortcut)]) -> [HotkeyAction: HotkeyRegistrationState] {
        var states: [HotkeyAction: HotkeyRegistrationState] = [:]
        for (action, shortcut) in bindings {
            attempts.append(action)
            active[action] = shortcut
            states[action] = .registered
        }
        return states
    }

    func unregister(_ action: HotkeyAction) -> OSStatus? {
        active.removeValue(forKey: action)
        return nil
    }

    func unregisterAll() -> OSStatus? {
        active.removeAll()
        return nil
    }
}
