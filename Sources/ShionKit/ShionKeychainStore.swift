import Foundation
#if canImport(Security)
import Security
#endif

/// Errors emitted by `ShionKeychainStore` and `KeychainBackend` implementations.
public enum ShionKeychainError: Error, Sendable, Equatable, LocalizedError {
    case unexpectedStatus(Int32)
    case invalidData
    case encodingFailed(String)
    case decodingFailed(String)
    case securityFrameworkUnavailable

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain operation failed with OSStatus \(status)."
        case .invalidData:
            return "Keychain returned unexpected data format."
        case .encodingFailed(let detail):
            return "Failed to encode Keychain payload: \(detail)"
        case .decodingFailed(let detail):
            return "Failed to decode Keychain payload: \(detail)"
        case .securityFrameworkUnavailable:
            return "Apple Security framework is unavailable on this platform."
        }
    }
}

/// Pluggable Keychain storage backend supporting both Apple's `Security` framework (with App Group `accessGroup`)
/// and an in-memory thread-safe implementation for unsigned CI test runners and SwiftUI Previews.
public protocol KeychainBackend: Sendable {
    func readData(service: String, account: String, accessGroup: String?) throws -> Data?
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws
    func deleteData(service: String, account: String, accessGroup: String?) throws
}

/// Thread-safe in-memory `KeychainBackend` used for unit testing on unsigned CI runners and SwiftUI Previews.
public final class InMemoryKeychainBackend: KeychainBackend, @unchecked Sendable {
    private struct StorageKey: Hashable {
        let service: String
        let account: String
        let accessGroup: String?
    }

    private let lock = NSLock()
    private var storage: [StorageKey: Data] = [:]

    public init() {}

    public func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        let key = StorageKey(service: service, account: account, accessGroup: normalizedGroup(accessGroup))
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        let key = StorageKey(service: service, account: account, accessGroup: normalizedGroup(accessGroup))
        lock.lock()
        defer { lock.unlock() }
        storage[key] = data
    }

    public func deleteData(service: String, account: String, accessGroup: String?) throws {
        let key = StorageKey(service: service, account: account, accessGroup: normalizedGroup(accessGroup))
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }

    private func normalizedGroup(_ group: String?) -> String? {
        guard let trimmed = group?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

#if canImport(Security)
/// Pluggable low-level `SecItem*` function table enabling deterministic unit testing of `SecurityKeychainBackend`
/// (including unsigned/ad-hoc `errSecMissingEntitlement (-34018)` fallback behavior) without mutating host keychains.
public struct SecurityItemOperations: Sendable {
    public var copyMatching: @Sendable ([String: Any]) -> (OSStatus, Data?, Bool)
    public var add: @Sendable ([String: Any]) -> OSStatus
    public var update: @Sendable ([String: Any], [String: Any]) -> OSStatus
    public var delete: @Sendable ([String: Any]) -> OSStatus

    public init(
        copyMatching: @escaping @Sendable ([String: Any]) -> (OSStatus, Data?, Bool),
        add: @escaping @Sendable ([String: Any]) -> OSStatus,
        update: @escaping @Sendable ([String: Any], [String: Any]) -> OSStatus,
        delete: @escaping @Sendable ([String: Any]) -> OSStatus
    ) {
        self.copyMatching = copyMatching
        self.add = add
        self.update = update
        self.delete = delete
    }

    public static let system = SecurityItemOperations(
        copyMatching: { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data, result != nil)
        },
        add: { query in
            SecItemAdd(query as CFDictionary, nil)
        },
        update: { query, attributes in
            SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        },
        delete: { query in
            SecItemDelete(query as CFDictionary)
        }
    )
}
#endif

/// Native Apple `Security` framework Keychain backend supporting shared App Group `kSecAttrAccessGroup`
/// and `kSecAttrAccessibleAfterFirstUnlock` so background iOS Share & Notification Extensions can authenticate while locked.
/// Automatically falls back to retrying without `kSecAttrAccessGroup` when unsigned/ad-hoc builds return `errSecMissingEntitlement (-34018)`.
public struct SecurityKeychainBackend: KeychainBackend, Sendable {
    /// Apple `errSecMissingEntitlement` status returned when an unsigned/ad-hoc binary queries `kSecAttrAccessGroup`.
    public static let missingEntitlementStatus: Int32 = -34018

    #if canImport(Security)
    private let operations: SecurityItemOperations

    public init(operations: SecurityItemOperations = .system) {
        self.operations = operations
    }
    #else
    public init() {}
    #endif

    public func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        #if canImport(Security)
        let normalizedGroup = Self.normalizedAccessGroup(accessGroup)
        do {
            return try performRead(service: service, account: account, accessGroup: normalizedGroup)
        } catch ShionKeychainError.unexpectedStatus(Self.missingEntitlementStatus) where normalizedGroup != nil {
            return try performRead(service: service, account: account, accessGroup: nil)
        }
        #else
        throw ShionKeychainError.securityFrameworkUnavailable
        #endif
    }

    public func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        #if canImport(Security)
        let normalizedGroup = Self.normalizedAccessGroup(accessGroup)
        do {
            try performWrite(data, service: service, account: account, accessGroup: normalizedGroup)
        } catch ShionKeychainError.unexpectedStatus(Self.missingEntitlementStatus) where normalizedGroup != nil {
            try performWrite(data, service: service, account: account, accessGroup: nil)
        }
        #else
        throw ShionKeychainError.securityFrameworkUnavailable
        #endif
    }

    public func deleteData(service: String, account: String, accessGroup: String?) throws {
        #if canImport(Security)
        let normalizedGroup = Self.normalizedAccessGroup(accessGroup)
        do {
            try performDelete(service: service, account: account, accessGroup: normalizedGroup)
        } catch ShionKeychainError.unexpectedStatus(Self.missingEntitlementStatus) where normalizedGroup != nil {
            try performDelete(service: service, account: account, accessGroup: nil)
        }
        #else
        throw ShionKeychainError.securityFrameworkUnavailable
        #endif
    }

    #if canImport(Security)
    private func performRead(service: String, account: String, accessGroup: String?) throws -> Data? {
        var query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        let (status, data, hasResult) = operations.copyMatching(query)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw ShionKeychainError.unexpectedStatus(status)
        }
        guard let data else {
            if hasResult {
                throw ShionKeychainError.invalidData
            }
            return nil
        }
        return data
    }

    private func performWrite(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        let searchQuery = baseQuery(service: service, account: account, accessGroup: accessGroup)
        var addQuery = searchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = operations.add(addQuery)
        if addStatus == errSecSuccess {
            return
        }
        if addStatus == errSecDuplicateItem {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
            ]
            let updateStatus = operations.update(searchQuery, attributesToUpdate)
            guard updateStatus == errSecSuccess else {
                throw ShionKeychainError.unexpectedStatus(updateStatus)
            }
            return
        }
        throw ShionKeychainError.unexpectedStatus(addStatus)
    }

    private func performDelete(service: String, account: String, accessGroup: String?) throws {
        let query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        let status = operations.delete(query)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ShionKeychainError.unexpectedStatus(status)
        }
    }

    private static func normalizedAccessGroup(_ accessGroup: String?) -> String? {
        guard let trimmed = accessGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func baseQuery(service: String, account: String, accessGroup: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let group = Self.normalizedAccessGroup(accessGroup) {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }
    #endif
}

/// Thread-safe (`Sendable`) Keychain manager shared across macOS/iOS App, Share Extension, and Notification Extension.
public struct ShionKeychainStore: Sendable {
    public enum AccountKey {
        public static let endpointConfig = "shion.endpoint_config"
        public static let deviceId = "shion.device_id"
        public static let lastEventCursor = "shion.last_event_cursor"
        public static let apnsDeviceToken = "shion.apns_device_token"
    }

    public let service: String
    public let accessGroup: String?
    public let backend: any KeychainBackend

    public init(
        service: String = ShionEndpointConfig.defaultKeychainService,
        accessGroup: String? = nil,
        backend: any KeychainBackend = SecurityKeychainBackend()
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.backend = backend
    }

    /// Creates an isolated in-memory `ShionKeychainStore` for unit tests and unsigned SwiftUI Previews.
    public static func inMemory(
        service: String = ShionEndpointConfig.defaultKeychainService,
        accessGroup: String? = ShionEndpointConfig.defaultAppGroupIdentifier
    ) -> ShionKeychainStore {
        ShionKeychainStore(
            service: service,
            accessGroup: accessGroup,
            backend: InMemoryKeychainBackend()
        )
    }

    // MARK: - Endpoint Configuration

    public func saveEndpointConfig(_ config: ShionEndpointConfig) throws {
        try saveCodable(config, account: AccountKey.endpointConfig)
    }

    public func loadEndpointConfig() throws -> ShionEndpointConfig? {
        try loadCodable(ShionEndpointConfig.self, account: AccountKey.endpointConfig)
    }

    public func deleteEndpointConfig() throws {
        try deleteValue(account: AccountKey.endpointConfig)
    }

    // MARK: - Device Identity, Cursor & APNs Token

    public func loadOrCreateDeviceId() throws -> String {
        if let existing = try loadString(account: AccountKey.deviceId), !existing.isEmpty {
            return existing
        }
        let generated = "shion-\(UUID().uuidString.lowercased())"
        try saveString(generated, account: AccountKey.deviceId)
        return generated
    }

    public func saveLastEventCursor(_ cursor: String?) throws {
        if let cursor, !cursor.isEmpty {
            try saveString(cursor, account: AccountKey.lastEventCursor)
        } else {
            try deleteValue(account: AccountKey.lastEventCursor)
        }
    }

    public func loadLastEventCursor() throws -> String? {
        try loadString(account: AccountKey.lastEventCursor)
    }

    public func saveApnsDeviceToken(_ token: String?) throws {
        if let token, !token.isEmpty {
            try saveString(token, account: AccountKey.apnsDeviceToken)
        } else {
            try deleteValue(account: AccountKey.apnsDeviceToken)
        }
    }

    public func loadApnsDeviceToken() throws -> String? {
        try loadString(account: AccountKey.apnsDeviceToken)
    }

    // MARK: - Generic Primitives

    public func saveCodable<T: Encodable>(_ value: T, account: String) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(value)
        } catch {
            throw ShionKeychainError.encodingFailed(error.localizedDescription)
        }
        try writeBackendData(data, account: account)
    }

    public func loadCodable<T: Decodable>(_ type: T.Type, account: String) throws -> T? {
        guard let data = try readBackendData(account: account) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ShionKeychainError.decodingFailed(error.localizedDescription)
        }
    }

    public func saveString(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw ShionKeychainError.encodingFailed("Invalid UTF-8 string")
        }
        try writeBackendData(data, account: account)
    }

    public func loadString(account: String) throws -> String? {
        guard let data = try readBackendData(account: account) else {
            return nil
        }
        guard let string = String(data: data, encoding: .utf8) else {
            throw ShionKeychainError.decodingFailed("Invalid UTF-8 bytes")
        }
        return string
    }

    public func deleteValue(account: String) throws {
        let hasGroup = !(accessGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        do {
            try backend.deleteData(service: service, account: account, accessGroup: accessGroup)
        } catch ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus) where hasGroup {
            try backend.deleteData(service: service, account: account, accessGroup: nil)
        }
    }

    private func readBackendData(account: String) throws -> Data? {
        let hasGroup = !(accessGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        do {
            return try backend.readData(service: service, account: account, accessGroup: accessGroup)
        } catch ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus) where hasGroup {
            return try backend.readData(service: service, account: account, accessGroup: nil)
        }
    }

    private func writeBackendData(_ data: Data, account: String) throws {
        let hasGroup = !(accessGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        do {
            try backend.writeData(data, service: service, account: account, accessGroup: accessGroup)
        } catch ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus) where hasGroup {
            try backend.writeData(data, service: service, account: account, accessGroup: nil)
        }
    }
}
