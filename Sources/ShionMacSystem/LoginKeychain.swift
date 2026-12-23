import Foundation
import Security
import ShionKit

/// 配对凭据放在登录钥匙串里，重开 App 还在。
///
/// 不用“数据保护钥匙串”：那个要带权限的正式签名，没签名的构建一写就报错。
public struct LoginKeychain: Keys {
    private let service: String

    /// service：每个 App 用自己的，新旧两个装在一起互不相干。
    public init(service: String = Bundle.main.bundleIdentifier ?? "Shion") { self.service = service }

    public func load() throws -> Access? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item([kSecReturnData: true]), &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return try JSONDecoder().decode(Access.self, from: found as? Data ?? Data())
    }

    public func save(_ access: Access?) throws {
        guard let access else {
            let status = SecItemDelete(item())
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let data = try JSONEncoder().encode(access)
        let status = SecItemUpdate(item(), [kSecValueData: data] as CFDictionary)
        try check(status == errSecItemNotFound ? SecItemAdd(item([kSecValueData: data, kSecAttrLabel: "Shion"]), nil) : status)
    }

    private func item(_ more: [CFString: Any] = [:]) -> CFDictionary {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "pairing", kSecUseDataProtectionKeychain: false]
        return base.merging(more) { $1 } as CFDictionary
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
