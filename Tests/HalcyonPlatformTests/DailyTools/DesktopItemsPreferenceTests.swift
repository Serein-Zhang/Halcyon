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
        defer { fixture.removeDomain() }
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
        defer { fixture.removeDomain() }

        try fixture.preference.enable(for: nil)
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == nil)
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func disablingRestoresOriginallyFalseValue() throws {
        let fixture = try makeFixture()
        defer { fixture.removeDomain() }
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.enable(for: nil)
        try fixture.preference.disable()

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func refreshReleasesOwnershipAfterExternalChange() throws {
        let fixture = try makeFixture()
        defer { fixture.removeDomain() }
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
        defer { fixture.removeDomain() }
        fixture.store.values["StandardHideDesktopIcons"] = true
        let alreadyHidden = DailyToolsPlatformError.unavailable(String(localized: "桌面项目已在系统设置中隐藏。"))

        #expect(throws: alreadyHidden) { try fixture.preference.readIsActive() }
        #expect(throws: alreadyHidden) { try fixture.preference.enable(for: nil) }
        #expect(!fixture.preference.hasResources)
    }

    @Test
    func initializationRestoresAnOrphanedLedger() throws {
        let fixture = try makeFixture()
        defer { fixture.removeDomain() }
        fixture.store.values["StandardHideDesktopIcons"] = true
        fixture.ledger.set(["key": "StandardHideDesktopIcons", "original": false], forKey: Self.restoreLedgerKey)

        let recovered = DesktopItemsPreference(store: fixture.store, ledger: fixture.ledger)

        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
        #expect(!recovered.hasResources)
        #expect(fixture.ledger.object(forKey: Self.restoreLedgerKey) == nil)
    }

    @Test
    func frontmostSchedulingUsesItsPreferenceKey() throws {
        let fixture = try makeFixture()
        defer { fixture.removeDomain() }
        fixture.store.values["GloballyEnabled"] = true
        fixture.store.values["HideDesktop"] = false
        fixture.store.values["StandardHideDesktopIcons"] = false

        try fixture.preference.enable(for: nil)

        #expect(fixture.store.bool(forKey: "HideDesktop") == true)
        #expect(fixture.ledger.dictionary(forKey: Self.restoreLedgerKey)?["key"] as? String == "HideDesktop")
        #expect(fixture.store.bool(forKey: "StandardHideDesktopIcons") == false)
    }

    private func makeFixture() throws -> Fixture {
        let domain = "HalcyonPlatformTests.DesktopItemsPreference.\(UUID().uuidString)"
        let ledger = try #require(UserDefaults(suiteName: domain))
        ledger.removePersistentDomain(forName: domain)
        let store = InMemoryDesktopItemsPreferenceStore()
        return Fixture(
            domain: domain, ledger: ledger, store: store,
            preference: DesktopItemsPreference(store: store, ledger: ledger))
    }

    private struct Fixture {
        let domain: String
        let ledger: UserDefaults
        let store: InMemoryDesktopItemsPreferenceStore
        let preference: DesktopItemsPreference

        func removeDomain() { ledger.removePersistentDomain(forName: domain) }
    }
}

@MainActor
private final class InMemoryDesktopItemsPreferenceStore: DesktopItemsPreferenceStore {
    var values: [String: Bool] = [:]

    func bool(forKey key: String) -> Bool? { values[key] }

    func set(_ value: Bool?, forKey key: String) throws {
        values[key] = value
    }
}
