import Foundation
import Valet

/// Thread-safe in-memory Keychain fallback for unsigned CI test runners and SwiftUI Previews.
public final class InMemoryKeychainStorage: @unchecked Sendable {
    public static let sharedUnsignedFallback = InMemoryKeychainStorage()
    private let lock = NSLock()
    private var entries: [String: Data] = [:]
    private var writeCounts: [String: Int] = [:]
    public init() {}
    public func data(forKey key: String) -> Data? { lock.withLock { entries[key] } }
    public func setData(_ data: Data, forKey key: String) {
        lock.withLock {
            entries[key] = data
            writeCounts[key, default: 0] += 1
        }
    }
    public func removeData(forKey key: String) { lock.withLock { _ = entries.removeValue(forKey: key) } }
    public func writeCount(forKeyContaining substring: String) -> Int {
        lock.withLock {
            writeCounts.reduce(0) { sum, entry in
                entry.key.contains(substring) ? sum + entry.value : sum
            }
        }
    }
}

/// Concise Valet wrapper (`SharedGroupValet` on `"org.shion.shared"`) with explicit fallback control
/// when running unsigned in CI unit tests (`missingEntitlement` / `couldNotAccessKeychain`), while
/// storing high-frequency `lastEventCursor` checkpoints in lightweight App Group `UserDefaults`.
public struct ShionKeychainStore: Sendable {
    public enum AccountKey {
        public static let endpointConfig = "shion.endpoint_config"
        public static let deviceId = "shion.device_id"
        public static let lastEventCursor = "shion.last_event_cursor"
        public static let apnsDeviceToken = "shion.apns_device_token"
    }

    public let service: String
    public let sharedGroupName: String?
    public let useMemoryFallbackOnMissingEntitlement: Bool
    private let sharedValet: Valet?
    private let standardValet: Valet?
    private let memoryFallback: InMemoryKeychainStorage
    private let memoryOnly: Bool
    #if os(macOS)
    private var loginKeychain: MacLoginKeychain? {
        guard !memoryOnly, Bundle.main.bundleIdentifier == "org.shion.mac" else { return nil }
        return MacLoginKeychain(service: service)
    }
    #endif

    public init(
        service: String = ShionEndpointConfig.defaultKeychainService,
        accessGroup: String? = ShionEndpointConfig.defaultAppGroupName,
        memoryStorage: InMemoryKeychainStorage? = nil,
        useMemoryFallbackOnMissingEntitlement: Bool = true
    ) {
        self.service = service
        let group = Self.normalizeGroup(accessGroup)
        self.sharedGroupName = group
        self.memoryOnly = (memoryStorage != nil)
        self.useMemoryFallbackOnMissingEntitlement = useMemoryFallbackOnMissingEntitlement
        self.memoryFallback = memoryStorage ?? .sharedUnsignedFallback
        if memoryStorage != nil {
            self.sharedValet = nil
            self.standardValet = nil
        } else {
            let sid = Identifier(nonEmpty: service) ?? Identifier(nonEmpty: ShionEndpointConfig.defaultKeychainService)!
            self.sharedValet = group.flatMap { SharedGroupIdentifier(groupPrefix: "group", nonEmptyGroup: $0) }
                .map { Valet.sharedGroupValet(with: $0, identifier: sid, accessibility: .afterFirstUnlock) }
            self.standardValet = Valet.valet(with: sid, accessibility: .afterFirstUnlock)
        }
    }

    public static func inMemory(
        service: String = ShionEndpointConfig.defaultKeychainService,
        accessGroup: String? = ShionEndpointConfig.defaultAppGroupName,
        storage: InMemoryKeychainStorage = InMemoryKeychainStorage()
    ) -> ShionKeychainStore {
        ShionKeychainStore(service: service, accessGroup: accessGroup, memoryStorage: storage)
    }

    public func saveEndpointConfig(_ config: ShionEndpointConfig) throws {
        try writeData(try JSONEncoder().encode(config), account: AccountKey.endpointConfig)
    }

    public func loadEndpointConfig() throws -> ShionEndpointConfig? {
        try readData(account: AccountKey.endpointConfig).map { try JSONDecoder().decode(ShionEndpointConfig.self, from: $0) }
    }

    public func deleteEndpointConfig() throws {
        try deleteValue(account: AccountKey.endpointConfig)
    }

    public func saveLastEventCursor(_ cursor: String?) throws {
        let key = scopedKey(AccountKey.lastEventCursor)
        if let c = cursor, !c.isEmpty {
            if memoryOnly {
                memoryFallback.setData(Data(c.utf8), forKey: key)
            } else {
                cursorUserDefaults().set(c, forKey: cursorDefaultsKey)
            }
        } else {
            memoryFallback.removeData(forKey: key)
            if !memoryOnly {
                cursorUserDefaults().removeObject(forKey: cursorDefaultsKey)
            }
        }
    }

    public func loadLastEventCursor() throws -> String? {
        let key = scopedKey(AccountKey.lastEventCursor)
        if memoryOnly {
            return memoryFallback.data(forKey: key).flatMap { String(data: $0, encoding: .utf8) }
        }
        if let stored = cursorUserDefaults().string(forKey: cursorDefaultsKey), !stored.isEmpty {
            return stored
        }
        return nil
    }

    public func saveApnsDeviceToken(_ token: String?) throws {
        if let t = token, !t.isEmpty {
            try saveString(t, account: AccountKey.apnsDeviceToken)
        } else {
            try deleteValue(account: AccountKey.apnsDeviceToken)
        }
    }

    public func loadApnsDeviceToken() throws -> String? {
        try loadString(account: AccountKey.apnsDeviceToken)
    }

    public func saveString(_ value: String, account: String) throws {
        try writeData(Data(value.utf8), account: account)
    }

    public func loadString(account: String) throws -> String? {
        try readData(account: account).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func loadOrCreateDeviceId() throws -> String {
        if let existing = try loadString(account: AccountKey.deviceId), !existing.isEmpty { return existing }
        let generated = "shion-\(UUID().uuidString.lowercased())"
        try saveString(generated, account: AccountKey.deviceId)
        return generated
    }

    public func deleteValue(account: String) throws {
        guard !account.isEmpty else { throw KeychainError.emptyKey }
        memoryFallback.removeData(forKey: scopedKey(account))
        guard !memoryOnly else { return }
        #if os(macOS)
        if let loginKeychain { try loginKeychain.delete(account); return }
        #endif
        var anyValetAccessible = false
        var lastAccessError: (any Error)?
        for valet in [sharedValet, standardValet].compactMap({ $0 }) {
            do {
                try valet.removeObject(forKey: account)
                anyValetAccessible = true
            } catch KeychainError.itemNotFound {
                anyValetAccessible = true
            } catch KeychainError.missingEntitlement {
                lastAccessError = KeychainError.missingEntitlement
            } catch KeychainError.couldNotAccessKeychain {
                lastAccessError = KeychainError.couldNotAccessKeychain
            } catch {
                throw error
            }
        }
        if !anyValetAccessible && !useMemoryFallbackOnMissingEntitlement {
            throw lastAccessError ?? KeychainError.missingEntitlement
        }
    }

    private func writeData(_ data: Data, account: String) throws {
        guard !account.isEmpty else { throw KeychainError.emptyKey }
        guard !data.isEmpty else { throw KeychainError.emptyValue }
        let key = scopedKey(account)
        if memoryOnly {
            memoryFallback.setData(data, forKey: key)
            return
        }
        #if os(macOS)
        if let loginKeychain { try loginKeychain.write(data, account: account); return }
        #endif
        var lastAccessError: (any Error)?
        for valet in [sharedValet, standardValet].compactMap({ $0 }) {
            do {
                try valet.setObject(data, forKey: account)
                memoryFallback.removeData(forKey: key)
                return
            } catch KeychainError.missingEntitlement {
                lastAccessError = KeychainError.missingEntitlement
            } catch KeychainError.couldNotAccessKeychain {
                lastAccessError = KeychainError.couldNotAccessKeychain
            } catch {
                throw error
            }
        }
        guard useMemoryFallbackOnMissingEntitlement else {
            throw lastAccessError ?? KeychainError.missingEntitlement
        }
        memoryFallback.setData(data, forKey: key)
    }

    private func readData(account: String) throws -> Data? {
        guard !account.isEmpty else { throw KeychainError.emptyKey }
        let key = scopedKey(account)
        if memoryOnly {
            return memoryFallback.data(forKey: key)
        }
        #if os(macOS)
        if let loginKeychain { return try loginKeychain.read(account) }
        #endif
        var anyValetAccessible = false
        var lastAccessError: (any Error)?
        for valet in [sharedValet, standardValet].compactMap({ $0 }) {
            do {
                return try valet.object(forKey: account)
            } catch KeychainError.itemNotFound {
                anyValetAccessible = true
            } catch KeychainError.missingEntitlement {
                lastAccessError = KeychainError.missingEntitlement
            } catch KeychainError.couldNotAccessKeychain {
                lastAccessError = KeychainError.couldNotAccessKeychain
            } catch {
                throw error
            }
        }
        if anyValetAccessible {
            return useMemoryFallbackOnMissingEntitlement ? memoryFallback.data(forKey: key) : nil
        }
        guard useMemoryFallbackOnMissingEntitlement else {
            throw lastAccessError ?? KeychainError.missingEntitlement
        }
        return memoryFallback.data(forKey: key)
    }

    private var cursorDefaultsKey: String {
        "last_event_cursor.\(sharedGroupName ?? "ungrouped").\(service)"
    }

    private func cursorUserDefaults() -> UserDefaults {
        if let group = sharedGroupName {
            return UserDefaults(suiteName: "group.\(group)") ?? .standard
        }
        return UserDefaults(suiteName: ShionEndpointConfig.appGroupIdentifier) ?? .standard
    }

    private func scopedKey(_ account: String) -> String { "\(sharedGroupName ?? "ungrouped")::\(service)::\(account)" }
    private static func normalizeGroup(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.hasPrefix("group.") ? String(t.dropFirst(6)) : t
    }
}
