import Foundation
import Security

/// Stores the Jellyfin access token in the Keychain instead of the plaintext
/// `UserDefaults` plist. Items are `AfterFirstUnlockThisDeviceOnly`: readable
/// by background code after the first unlock, but never migrated to a backup
/// of another device (Apple: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly).
enum TokenStore {
    private static let service = "app.kineto.ios.token"
    private static let account = "jellyfin-access-token"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Returns nil when the item is missing or unreadable (e.g. the keychain
    /// changed after a re-sign) — callers treat that as "not logged in".
    static func read() -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else {
            if status != errSecItemNotFound {
                NSLog("TokenStore.read failed: OSStatus %d", status)
            }
            return nil
        }
        return token
    }

    /// Writes the token, updating an existing item if present. A failed write
    /// is logged and swallowed so login never crashes on a keychain error.
    static func save(_ token: String) {
        guard !token.isEmpty else { delete(); return }
        let data = Data(token.utf8)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            let update: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if status != errSecSuccess {
                NSLog("TokenStore.save update failed: OSStatus %d", status)
            }
        } else if addStatus != errSecSuccess {
            NSLog("TokenStore.save add failed: OSStatus %d", addStatus)
        }
    }

    static func delete() {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            NSLog("TokenStore.delete failed: OSStatus %d", status)
        }
    }
}
