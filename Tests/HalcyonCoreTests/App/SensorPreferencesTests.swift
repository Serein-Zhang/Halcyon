import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonCore

@MainActor
@Test func favoritesToggleInOrderAndPersist() throws {
    let suite = "halcyon.sensors.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = SensorPreferences(defaults: defaults)
    preferences.toggleFavorite("a")
    preferences.toggleFavorite("b")
    preferences.toggleFavorite("a")
    preferences.toggleFavorite("a")
    #expect(preferences.favoriteSensorIDs == ["b", "a"])
    #expect(preferences.isFavorite("a"))
    #expect(defaults.stringArray(forKey: SettingsKey.favoriteSensorIDs) == ["b", "a"])
    #expect(SensorPreferences(defaults: defaults).favoriteSensorIDs == ["b", "a"])
}
