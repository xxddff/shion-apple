#if os(macOS)
import Foundation
import Security

/// Ad-hoc builds do not have a provisioned keychain access group. The
/// macOS login keychain keeps their device identity across launches.
struct MacLoginKeychain: Sendable {
    let service: String

    private func attributes(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: service + ".login",
            kSecUseDataProtectionKeychain as String: false
        ]
    }

    private func requireSuccess(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func read(_ account: String) throws -> Data? {
        var query = attributes(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        try requireSuccess(status)
        return value as? Data
    }

    func write(_ data: Data, account: String) throws {
        var query = attributes(account)
        let change = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData as String] = data
            try requireSuccess(SecItemAdd(query as CFDictionary, nil))
        } else {
            try requireSuccess(status)
        }
    }

    func delete(_ account: String) throws {
        let status = SecItemDelete(attributes(account) as CFDictionary)
        if status != errSecItemNotFound { try requireSuccess(status) }
    }
}
#endif
