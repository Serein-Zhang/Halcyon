import Foundation
import Testing

@testable import MistCore
@testable import SereinFan

@Test
func presetRenameAndTargetUpdatePreserveIdentityAndOrder() throws {
    let first = FixedRPMPreset(id: UUID(), name: "Quiet", targets: [0: 2000, 1: 2100])
    let second = FixedRPMPreset(id: UUID(), name: "Work", targets: [0: 3000, 1: 3100])
    let presets = [first, second]
    let fans = [
        FanReading(id: 0, rpm: nil, minimumRPM: 1000, maximumRPM: 6000),
        FanReading(id: 1, rpm: nil, minimumRPM: 1000, maximumRPM: 6000),
    ]
    let renamed = try #require(FixedRPMPresetEditing.renaming(id: first.id, to: "  Calm \n", in: presets))
    #expect(renamed.map(\.id) == presets.map(\.id))
    #expect(renamed[0].name == "Calm")
    #expect(renamed[0].targets == first.targets)
    #expect(renamed[1] == second)

    let targets = [0: 2500, 1: 2600]
    let updated = try #require(FixedRPMPresetEditing.updating(
        id: first.id, targets: targets, fans: fans, in: renamed))
    #expect(updated.map(\.id) == presets.map(\.id))
    #expect(updated[0].name == "Calm")
    #expect(updated[0].targets == targets)
    #expect(updated[1] == second)

    let suite = "SereinFan.PresetTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = FixedRPMPresetStore(defaults: defaults)
    try store.write(updated)
    #expect(try store.load() == updated)
}

@Test
func duplicateAndEmptyPresetNamesAreRejectedWithoutChangingOriginals() throws {
    let first = FixedRPMPreset(id: UUID(), name: "Quiet", targets: [0: 2000])
    let second = FixedRPMPreset(id: UUID(), name: "Work", targets: [0: 3000])
    let presets = [first, second]
    let fans = [FanReading(id: 0, rpm: nil, minimumRPM: 1000, maximumRPM: 6000)]

    #expect(FixedRPMPresetEditing.renaming(id: second.id, to: " QUIET ", in: presets) == nil)
    #expect(FixedRPMPresetEditing.renaming(id: second.id, to: " \n ", in: presets) == nil)
    #expect(FixedRPMPresetEditing.adding(
        id: UUID(), name: "quiet", targets: [0: 2500], fans: fans, to: presets) == nil)
    #expect(presets == [first, second])
    let renamed = try #require(FixedRPMPresetEditing.renaming(id: first.id, to: " quiet ", in: presets))
    #expect(renamed[0].id == first.id)
    #expect(renamed[0].name == "quiet")
}

@Test
func presetUpdateRejectsInvalidTargetsAndFanInventories() {
    let preset = FixedRPMPreset(id: UUID(), name: "Quiet", targets: [0: 2000, 1: 2100])
    let presets = [preset]
    let first = FanReading(id: 0, rpm: nil, minimumRPM: 1000, maximumRPM: 6000)
    let second = FanReading(id: 1, rpm: nil, minimumRPM: 1100, maximumRPM: 5500)
    let unknownRange = FanReading(id: 1, rpm: nil, minimumRPM: nil, maximumRPM: 5500)
    let differentFan = FanReading(id: 2, rpm: nil, minimumRPM: 1000, maximumRPM: 6000)

    #expect(FixedRPMPresetEditing.updating(id: preset.id, targets: [0: 999, 1: 2100], fans: [first, second], in: presets) == nil)
    #expect(FixedRPMPresetEditing.updating(id: preset.id, targets: [0: 2000], fans: [first, second], in: presets) == nil)
    #expect(FixedRPMPresetEditing.updating(id: preset.id, targets: [0: 2000, 1: 2100], fans: [first, unknownRange], in: presets) == nil)
    #expect(FixedRPMPresetEditing.updating(id: preset.id, targets: [0: 2000, 2: 2100], fans: [first, differentFan], in: presets) == nil)
    #expect(FixedRPMPresetEditing.updating(id: preset.id, targets: [0: 2000, 1: 2100], fans: [first, first], in: presets) == nil)
    #expect(presets == [preset])
}

@Test
func unreadablePresetDataIsNotOverwritten() throws {
    let suite = "SereinFan.PresetTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let oldData = Data("not JSON".utf8)
    defaults.set(oldData, forKey: FixedRPMPreset.storageKey)
    let store = FixedRPMPresetStore(defaults: defaults)
    let replacement = [FixedRPMPreset(id: UUID(), name: "Quiet", targets: [0: 2000])]

    #expect(throws: FixedRPMPresetStorageError.self) { try store.load() }
    #expect(throws: FixedRPMPresetStorageError.self) { try store.write(replacement) }
    #expect(defaults.data(forKey: FixedRPMPreset.storageKey) == oldData)
}
