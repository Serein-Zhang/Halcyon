import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonUI
@testable import HalcyonApp

@Suite @MainActor
struct ThemeManagerTests {
    @Test func settingAndTogglingDayNightUpdatesStatePersistenceAndApplicationHook() throws {
        let suite = "halcyon.theme.manager.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var applied: [AppAppearanceMode] = []
        let manager = ThemeManager(defaults: defaults) { applied.append($0) }
        #expect(manager.mode == .system)
        #expect(manager.themeID == .halcyon)
        #expect(manager.descriptor == ThemeRegistry.halcyon)

        manager.toggleDayNight(currentIsDark: true)
        #expect(manager.mode == .light)
        #expect(applied == [.light])
        #expect(ThemeSettings(defaults: defaults).mode == .light)

        manager.toggleDayNight(currentIsDark: false)
        #expect(manager.mode == .dark)
        #expect(applied == [.light, .dark])
        #expect(ThemeSettings(defaults: defaults).mode == .dark)

        manager.setMode(.system)
        #expect(manager.mode == .system)
        #expect(applied == [.light, .dark, .system])
    }

    @Test func refreshFromDefaultsSynchronizesExternalUpdates() throws {
        let suite = "halcyon.theme.refresh.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var applied: [AppAppearanceMode] = []
        let manager = ThemeManager(defaults: defaults) { applied.append($0) }
        ThemeSettings(themeID: .halcyon, mode: .dark).save(to: defaults)
        manager.refreshFromDefaults()
        #expect(manager.mode == .dark)
        #expect(applied == [.dark])
    }
}
