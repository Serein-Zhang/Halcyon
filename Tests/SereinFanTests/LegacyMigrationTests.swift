import Foundation
import Testing
@testable import SereinFan

@Test func legacySettingsMigration() throws {
    let legacyName = "fanfold.tests.legacy.\(UUID().uuidString)"
    let newName = "fanfold.tests.new.\(UUID().uuidString)"
    let legacy = try #require(UserDefaults(suiteName: legacyName))
    let defaults = try #require(UserDefaults(suiteName: newName))
    defer {
        legacy.removePersistentDomain(forName: legacyName)
        defaults.removePersistentDomain(forName: newName)
    }

    let expectedKeys = [
        "mistwhisper.settings.temperatureUnit": SettingsKey.temperatureUnit,
        "mistwhisper.settings.menuBarDisplay": SettingsKey.menuBarDisplay,
        "mistwhisper.settings.samplingIntervalSeconds": SettingsKey.samplingInterval,
        "mistwhisper.settings.historyMinutes": SettingsKey.historyLength,
        "mistwhisper.settings.chartRangeMinutes": SettingsKey.chartRange,
        "mistwhisper.settings.highTemperatureAlert.thresholdCelsius": SettingsKey.highTemperatureThreshold,
        "mistwhisper.fixedRPMPresets.v1": FixedRPMPreset.storageKey,
    ]
    #expect(LegacyMigration.keyMap.count == expectedKeys.count)
    for (old, new) in LegacyMigration.keyMap {
        #expect(expectedKeys[old] == new)
        legacy.set("legacy-\(old)", forKey: old)
    }
    defaults.set("already set", forKey: SettingsKey.temperatureUnit)
    legacy.set(true, forKey: "mistwhisper.settings.highTemperatureAlert.enabled")

    LegacyMigration.migrateIfNeeded(into: defaults, from: legacy)
    for (old, new) in LegacyMigration.keyMap {
        #expect(defaults.string(forKey: new) == (new == SettingsKey.temperatureUnit ? "already set" : "legacy-\(old)"))
    }
    #expect(defaults.object(forKey: SettingsKey.highTemperatureAlertEnabled) == nil)
    #expect(defaults.bool(forKey: LegacyMigration.doneKey))

    defaults.removeObject(forKey: SettingsKey.menuBarDisplay)
    LegacyMigration.migrateIfNeeded(into: defaults, from: legacy)
    #expect(defaults.object(forKey: SettingsKey.menuBarDisplay) == nil)
}

@Test func legacyMigrationMarksDoneWhenDomainUnavailable() throws {
    let name = "fanfold.tests.new.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    LegacyMigration.migrateIfNeeded(into: defaults, from: nil)
    #expect(defaults.bool(forKey: LegacyMigration.doneKey))
}
