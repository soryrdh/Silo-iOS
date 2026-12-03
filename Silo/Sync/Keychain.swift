import Foundation
import Security

/// A small keychain store, used for the one secret the app keeps between
/// launches: the account's session. Preferences are a plist inside the app
/// container, copied into every backup and readable by anything that gets the
/// container, which is no place for a token that is a password in all but name.
enum Keychain {
    /// Names this app's items; items of another app never answer to it.
    private static let service = "org.iadvocacy.silo.account"

    private static func query(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Writes the value, replacing what was there. False when this build cannot
    /// use the keychain at all — an unsigned build on some devices has no
    /// entitlements to store an item under — so the caller can keep its old copy.
    /// Updates the item in place, and only adds one when there is none. The
    /// old order — delete, then add — threw the only copy away before it knew
    /// the write would work, so a keychain that refuses the add (an unsigned
    /// build without the entitlement) silently lost the session it was asked
    /// to keep.
    @discardableResult
    static func save(_ data: Data, account: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updated = SecItemUpdate(query(account: account) as CFDictionary,
                                    attributes as CFDictionary)
        if updated == errSecSuccess { return true }
        // Any other failure means this build cannot write here at all; the
        // caller keeps its old copy rather than losing it.
        guard updated == errSecItemNotFound else { return false }
        var item = query(account: account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func read(account: String) -> Data? {
        var item = query(account: account)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        SecItemDelete(query(account: account) as CFDictionary)
    }
}
