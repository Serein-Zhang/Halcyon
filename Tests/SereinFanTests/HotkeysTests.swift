import Foundation
import Testing

@testable import SereinFan

@Test
func hotkeysDefaultToDisabled() throws {
    let suite = "SereinFan.HotkeysTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let configuration = try HotkeysStore(defaults: defaults).load()
    #expect(HotkeyAction.allCases.count == 4)
    #expect(HotkeyAction.allCases.allSatisfy { configuration[$0] == nil })
    #expect(configuration.enabled().isEmpty)
    #expect(defaults.object(forKey: HotkeysStore.storageKey) == nil)
}

@Test
func hotkeysEncodePersistAndRemoveIndividualBindings() throws {
    let suite = "SereinFan.HotkeysTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HotkeysStore(defaults: defaults)
    let panel = HotkeyShortcut(
        keyCode: 12, modifiers: HotkeyShortcut.command | HotkeyShortcut.shift, keyLabel: "q")
    let automatic = HotkeyShortcut(
        keyCode: 0, modifiers: HotkeyShortcut.control | HotkeyShortcut.option, keyLabel: "a")
    var configuration = HotkeysConfiguration()
    try configuration.set(panel, for: .togglePanel)
    try configuration.set(automatic, for: .automatic)

    let data = try JSONEncoder().encode(configuration)
    #expect(try JSONDecoder().decode(HotkeysConfiguration.self, from: data) == configuration)
    try store.write(configuration)
    #expect(try HotkeysStore(defaults: defaults).load() == configuration)
    #expect(try store.load()[.togglePanel] == panel)
    #expect(try store.load()[.automatic] == automatic)

    try configuration.set(nil, for: .togglePanel)
    try store.write(configuration)
    let saved = try store.load()
    #expect(saved[.togglePanel] == nil)
    #expect(saved[.automatic] == automatic)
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
func hotkeysEnableAllConfiguredActions() throws {
    var configuration = HotkeysConfiguration()
    let panel = HotkeyShortcut(keyCode: 12, modifiers: HotkeyShortcut.command)
    let fan = HotkeyShortcut(keyCode: 0, modifiers: HotkeyShortcut.control)
    let automatic = HotkeyShortcut(keyCode: 1, modifiers: HotkeyShortcut.control)
    let lastMode = HotkeyShortcut(keyCode: 2, modifiers: HotkeyShortcut.control)
    try configuration.set(panel, for: .togglePanel)
    try configuration.set(fan, for: .fullSpeed)
    try configuration.set(automatic, for: .automatic)
    try configuration.set(lastMode, for: .toggleLastMode)

    let enabled = configuration.enabled()
    #expect(enabled.map(\.0) == HotkeyAction.allCases)
    #expect(enabled.map(\.1) == [panel, automatic, fan, lastMode])
    #expect(configuration[.fullSpeed] == fan)
}

@Test
func hotkeysRejectUnreadableAndDuplicateSavedDataWithoutOverwritingIt() throws {
    let suite = "SereinFan.HotkeysTests.\(UUID().uuidString)"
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
