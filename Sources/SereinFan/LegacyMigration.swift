import Foundation

enum LegacyMigration {
    static let legacyDomain = "com.serein.mistwhisper"
    static let doneKey = "fanfold.legacyMigrationDone"
    static let keyMap: [(old: String, new: String)] = [
        ("mistwhisper.settings.temperatureUnit", SettingsKey.temperatureUnit),
        ("mistwhisper.settings.menuBarDisplay", SettingsKey.menuBarDisplay),
        ("mistwhisper.settings.samplingIntervalSeconds", SettingsKey.samplingInterval),
        ("mistwhisper.settings.historyMinutes", SettingsKey.historyLength),
        ("mistwhisper.settings.chartRangeMinutes", SettingsKey.chartRange),
        ("mistwhisper.settings.highTemperatureAlert.thresholdCelsius", SettingsKey.highTemperatureThreshold),
        ("mistwhisper.fixedRPMPresets.v1", FixedRPMPreset.storageKey),
    ]

    static func migrateIfNeeded(into defaults: UserDefaults, from legacy: UserDefaults?) {
        guard !defaults.bool(forKey: doneKey) else { return }
        if let legacy {
            for (old, new) in keyMap where defaults.object(forKey: new) == nil {
                if let value = legacy.object(forKey: old) {
                    defaults.set(value, forKey: new)
                }
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
