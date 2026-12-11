import HalcyonTestSupport
import Foundation
import Testing

@testable import HalcyonCore

@Suite
struct ThemeModelTests {
    @Test func themeSettingsDefaultAndPersistCleanly() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.theme.model")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults

        let initial = ThemeSettings(defaults: defaults)
        #expect(initial == .standard)
        #expect(initial.themeID == .halcyon)
        #expect(initial.mode == .system)

        let updated = ThemeSettings(themeID: .halcyon, mode: .dark)
        updated.save(to: defaults)
        #expect(ThemeSettings(defaults: defaults) == updated)

        defaults.set("unknown-theme", forKey: SettingsKey.themeID)
        defaults.set("unknown-mode", forKey: SettingsKey.appearanceMode)
        #expect(ThemeSettings(defaults: defaults) == .standard)
    }

    @Test func resolvedAppearanceFollowsSystemOrExplicitDayNight() {
        #expect(AppAppearanceMode.system.resolvedAppearance(systemIsDark: false) == .day)
        #expect(AppAppearanceMode.system.resolvedAppearance(systemIsDark: true) == .night)
        #expect(AppAppearanceMode.light.resolvedAppearance(systemIsDark: true) == .day)
        #expect(AppAppearanceMode.dark.resolvedAppearance(systemIsDark: false) == .night)
    }

    @Test func togglingDayNightAlwaysFlipsAwayFromCurrentRenderedAppearance() {
        #expect(AppAppearanceMode.system.toggledDayNight(currentIsDark: true) == .light)
        #expect(AppAppearanceMode.system.toggledDayNight(currentIsDark: false) == .dark)
        #expect(AppAppearanceMode.dark.toggledDayNight(currentIsDark: true) == .light)
        #expect(AppAppearanceMode.light.toggledDayNight(currentIsDark: false) == .dark)
    }
}
