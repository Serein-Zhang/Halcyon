import HalcyonTestSupport
import Foundation
import Testing
@testable import HalcyonPlatform

@MainActor
@Suite
struct DesktopItemsPreferenceTests {
    private static let restoreLedgerKey = "dailyTools.desktopItems.restoreLedger"

    @Test
    func enablingRecordsOriginalValueAndHidesDesktopItems() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.enable(for: nil)

        #expect(fixture.preference.hasResources)
        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == true)
        #expect(fixture.ledger.dictionary(forKey: Self.restoreLedgerKey)?["key"] as? String == "StandardHideDesktopIcons")
        #expect(fixture.ledger.dictionary(forKey: Self.restoreLedgerKey)?["original"] as? Bool == false)
    }

    @Test
    func disablingRemovesKeyThatWasOriginallyAbsent() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }

        try fixture.preference.enable(for: nil)
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == nil)
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func disablingRestoresOriginallyFalseValue() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.enable(for: nil)
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func refreshReleasesOwnershipAfterExternalChange() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        try fixture.preference.enable(for: nil)
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.refresh()
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func existingSystemSettingIsUnavailableWithoutAnOwnedLedger() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = true
        let alreadyHidden = DailyToolsPlatformError.unavailable(String(localized: "桌面项目已在系统设置中隐藏。"))

        #expect(throws: alreadyHidden) { try fixture.preference.readIsActive() }
        #expect(throws: alreadyHidden) { try fixture.preference.enable(for: nil) }
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func initializationRestoresAnOrphanedLedger() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = true
        fixture.ledger.set(["key": "StandardHideDesktopIcons", "original": false], forKey: Self.restoreLedgerKey)

        let recovered = DesktopItemsPreference(store: fixture.store, ledger: fixture.ledger)

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!recovered.hasResources)
        #expect(fixture.ledger.object(forKey: Self.restoreLedgerKey) == nil)
    }

    @Test
    func invalidLedgerKeyIsDiscardedWithoutChangingPreferences() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["GloballyEnabled"] = true
        fixture.store.values["StandardHideDesktopIcons"] = true
        fixture.ledger.set(["key": "GloballyEnabled", "original": false], forKey: Self.restoreLedgerKey)

        let recovered = DesktopItemsPreference(store: fixture.store, ledger: fixture.ledger)

        #expect(fixture.store.values == ["GloballyEnabled": true, "StandardHideDesktopIcons": true])
        #expect(fixture.store.setCalls.isEmpty)
        #expect(!recovered.hasResources)
    }

    @Test
    func invalidOriginalValueIsDiscardedWithoutWritingPreference() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = true
        fixture.ledger.set(["key": "StandardHideDesktopIcons", "original": true], forKey: Self.restoreLedgerKey)

        let recovered = DesktopItemsPreference(store: fixture.store, ledger: fixture.ledger)

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == true)
        #expect(fixture.store.setCalls.isEmpty)
        #expect(!recovered.hasResources)
    }

    @Test
    func failedRestoreVerificationKeepsLedgerAndCanBeRetried() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["StandardHideDesktopIcons"] = false
        try fixture.preference.enable(for: nil)
        fixture.store.ignoresWrites = true
        let unconfirmed = DailyToolsPlatformError.operationFailed(String(localized: "系统未确认桌面项目已恢复。"))

        #expect(throws: unconfirmed) { try fixture.preference.disable() }
        #expect(fixture.preference.hasResources)
        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == true)

        fixture.store.ignoresWrites = false
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!fixture.preference.hasResources)
    }


    @Test
    func frontmostSchedulingUsesItsPreferenceKey() throws {
        let fixture = try makeFixture()
        defer { withExtendedLifetime(fixture) {} }
        fixture.store.values["GloballyEnabled"] = true
        fixture.store.values["HideDesktop"] = false
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.enable(for: nil)

        #expect(fixture.store.bool(forKey: "HideDesktop") == true)
        #expect(fixture.ledger.dictionary(forKey: Self.restoreLedgerKey)?["key"] as? String == "HideDesktop")
        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
    }

    private func makeFixture() throws -> Fixture {
        let isolatedDefaults = IsolatedDefaults(prefix: "HalcyonPlatformTests.DesktopItemsPreference")
        let ledger = isolatedDefaults.defaults
        let store = InMemoryDesktopItemsPreferenceStore()
        return Fixture(
            isolatedDefaults: isolatedDefaults, ledger: ledger, store: store,
            preference: DesktopItemsPreference(store: store, ledger: ledger))
    }

    private struct Fixture {
        let isolatedDefaults: IsolatedDefaults
        let ledger: UserDefaults
        let store: InMemoryDesktopItemsPreferenceStore
        let preference: DesktopItemsPreference

    }
}

@MainActor
private final class InMemoryDesktopItemsPreferenceStore: DesktopItemsPreferenceStore {
    var values: [String: Bool] = [:]
    var setCalls: [(String, Bool?)] = []
    var ignoresWrites = false

    func bool(forKey key: String) -> Bool? { values[key] }

    func set(_ value: Bool?, forKey key: String) throws {
        setCalls.append((key, value))
        if !ignoresWrites { values[key] = value }
    }
}
