import Foundation
import Security

/// For short-lived user credentials only. Never store a service_role key on device.
struct SecureTokenStore {
    private let service = "cg.kutana.session"
    func save(_ value: Data, account: String) -> OSStatus {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrService as String: service,
                                     kSecAttrAccount as String: account]
        let values: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return Self.write(
            update: { SecItemUpdate(query as CFDictionary, values as CFDictionary) },
            insert: { SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) }
        )
    }

    /// Update in place so a failed write never deletes the preceding credential.
    /// Handle an insert race by retrying an update, not by deleting either item.
    static func write(update: () -> OSStatus, insert: () -> OSStatus) -> OSStatus {
        let status = update()
        guard status == errSecItemNotFound else { return status }
        let inserted = insert()
        return inserted == errSecDuplicateItem ? update() : inserted
    }

    func load(account: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrService as String: service,
                                     kSecAttrAccount as String: account,
                                     kSecReturnData as String: true,
                                     kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    func remove(account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service,
                       kSecAttrAccount as String: account] as CFDictionary)
    }
}
