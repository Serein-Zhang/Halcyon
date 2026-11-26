#if !APP_STORE
import Foundation
import Security

/// Where `ProAccess` keeps the licence text and the trial record.
protocol LicenseStorage {
    /// nil when the item does not exist; throws when it exists but cannot be read (for example,
    /// access was denied because a differently signed build created it).
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
    func delete(_ account: String) throws
}

struct KeychainError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return String(localized: "钥匙串\(operation)失败：\(detail)")
    }
}

/// Generic passwords in the user's login keychain under service `com.serein.fanfold.license`.
/// The direct edition is not sandboxed, so no keychain entitlement or access group is involved.
struct KeychainLicenseStorage: LicenseStorage {
    static let service = "com.serein.fanfold.license"

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    func read(_ account: String) throws -> Data? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw KeychainError(operation: String(localized: "读取操作"), status: errSecDecode)
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(operation: String(localized: "读取操作"), status: status)
        }
    }

    func write(_ data: Data, account: String) throws {
        let status = SecItemUpdate(
            query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var item = query(account)
            item[kSecValueData as String] = data
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else {
                throw KeychainError(operation: String(localized: "写入操作"), status: added)
            }
        default:
            throw KeychainError(operation: String(localized: "写入操作"), status: status)
        }
    }

    func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(operation: String(localized: "删除操作"), status: status)
        }
    }
}
#endif
