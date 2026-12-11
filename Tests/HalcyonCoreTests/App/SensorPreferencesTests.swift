import HalcyonTestSupport
import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonCore

@MainActor
@Test func favoritesToggleInOrderAndPersist() throws {
    let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.sensors.tests")
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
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
