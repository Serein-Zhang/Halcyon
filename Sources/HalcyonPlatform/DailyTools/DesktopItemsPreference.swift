import CoreFoundation
import Foundation

@MainActor
package protocol DesktopItemsPreferenceStore: AnyObject {
    func bool(forKey key: String) -> Bool?
    func set(_ value: Bool?, forKey key: String) throws
}

@MainActor
package final class WindowManagerPreferenceStore: DesktopItemsPreferenceStore {
    private static let domain = "com.apple.WindowManager" as CFString

    package init() {}

    package func bool(forKey key: String) -> Bool? {
        guard let value = CFPreferencesCopyAppValue(key as CFString, Self.domain) else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    package func set(_ value: Bool?, forKey key: String) throws {
        let propertyList: CFPropertyList? = value.map { NSNumber(value: $0) }
        CFPreferencesSetAppValue(key as CFString, propertyList, Self.domain)
        guard CFPreferencesAppSynchronize(Self.domain) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法保存桌面项目设置。"))
        }
    }
}

@MainActor
package final class DesktopItemsPreference: DailyTemporaryEffectSystem {
    private struct RestoreRecord {
        let key: String
        let original: Bool?
    }

    private static let restoreLedgerKey = "dailyTools.desktopItems.restoreLedger"
    private let store: any DesktopItemsPreferenceStore
    private let ledger: UserDefaults

    package init(store: any DesktopItemsPreferenceStore = WindowManagerPreferenceStore(), ledger: UserDefaults = .standard) {
        self.store = store
        self.ledger = ledger
        if hasResources { try? disable() }
    }

    package var hasResources: Bool { ledger.object(forKey: Self.restoreLedgerKey) != nil }

    package func readIsActive() throws -> Bool {
        if hasResources {
            guard let record = restoreRecord else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "无法读取桌面项目恢复记录。"))
            }
            return store.bool(forKey: record.key) == true
        }

        guard store.bool(forKey: preferenceKey) == true else { return false }
        throw Self.alreadyHidden
    }

    package func enable(for _: TimeInterval?) throws {
        guard !hasResources else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "桌面项目设置已由清晏管理。"))
        }
        let key = preferenceKey
        let original = store.bool(forKey: key)
        guard original != true else { throw Self.alreadyHidden }

        var entry: [String: Any] = ["key": key]
        if let original { entry["original"] = original }
        ledger.set(entry, forKey: Self.restoreLedgerKey)

        try store.set(true, forKey: key)
        guard store.bool(forKey: key) == true else {
            try? disable()
            throw DailyToolsPlatformError.operationFailed(String(localized: "系统未确认桌面项目已隐藏。"))
        }
    }

    package func disable() throws {
        guard hasResources else { return }
        guard let record = restoreRecord else {
            ledger.removeObject(forKey: Self.restoreLedgerKey)
            return
        }
        if store.bool(forKey: record.key) == true {
            try store.set(record.original, forKey: record.key)
            guard store.bool(forKey: record.key) != true else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "系统未确认桌面项目已恢复。"))
            }
        }
        ledger.removeObject(forKey: Self.restoreLedgerKey)
    }

    package func refresh() throws {
        guard hasResources, let record = restoreRecord else { return }
        if store.bool(forKey: record.key) != true {
            ledger.removeObject(forKey: Self.restoreLedgerKey)
        }
    }

    private var restoreRecord: RestoreRecord? {
        guard let entry = ledger.dictionary(forKey: Self.restoreLedgerKey),
              let key = entry["key"] as? String,
              key == "StandardHideDesktopIcons" || key == "HideDesktop"
        else { return nil }
        let original: Bool?
        if let storedOriginal = entry["original"] {
            guard let value = storedOriginal as? Bool, value == false else { return nil }
            original = false
        } else {
            original = nil
        }
        return RestoreRecord(key: key, original: original)
    }

    private var preferenceKey: String {
        store.bool(forKey: "GloballyEnabled") == true ? "HideDesktop" : "StandardHideDesktopIcons"
    }

    private static var alreadyHidden: DailyToolsPlatformError {
        .unavailable(String(localized: "桌面项目已在系统设置中隐藏。"))
    }
}
