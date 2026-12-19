import Foundation
import Valet

/// Thread-safe in-memory Keychain fallback for unsigned CI test runners and SwiftUI Previews.
public final class InMemoryKeychainStorage: @unchecked Sendable {
    public static let sharedUnsignedFallback = InMemoryKeychainStorage()
    private let lock = NSLock()
    private var entries: [String: Data] = [:]
    public init() {}
    public func data(forKey key: String) -> Data? { lock.withLock { entries[key] } }
    public func setData(_ data: Data, forKey key: String) { lock.withLock { entries[key] = data } }
    public func removeData(forKey key: String) { lock.withLock { _ = entries.removeValue(forKey: key) } }
}

/// Concise Valet wrapper (`SharedGroupValet` on `"org.shion.shared"`) with seamless fallback
/// to standard `Valet` and in-memory storage when running unsigned in CI unit tests (`missingEntitlement`).
public struct ShionKeychainStore: Sendable {
    public enum AccountKey {
        public static let endpointConfig = "shion.endpoint_config"
        public static let deviceId = "shion.device_id"
        public static let lastEventCursor = "shion.last_event_cursor"
        public static let apnsDeviceToken = "shion.apns_device_token"
    }

    public let service: String
    public let sharedGroupName: String?
    private let sharedValet: Valet?
    private let standardValet: Valet?
    private let memoryFallback: InMemoryKeychainStorage
    private let memoryOnly: Bool

    public init(
        service: String = ShionEndpointConfig.defaultKeychainService,
        accessGroup: String? = ShionEndpointConfig.defaultAppGroupName,
        memoryStorage: InMemoryKeychainStorage? = nil
    ) {
        self.service = service
        let group = Self.normalizeGroup(accessGroup)
        self.sharedGroupName = group
        self.memoryOnly = (memoryStorage != nil)
        self.memoryFallback = memoryStorage ?? .sharedUnsignedFallback
        if memoryStorage != nil {
            self.sharedValet = nil; self.standardValet = nil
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

    public func saveEndpointConfig(_ config: ShionEndpointConfig) throws { try writeData(try JSONEncoder().encode(config), account: AccountKey.endpointConfig) }
    public func loadEndpointConfig() throws -> ShionEndpointConfig? { try readData(account: AccountKey.endpointConfig).map { try JSONDecoder().decode(ShionEndpointConfig.self, from: $0) } }
    public func deleteEndpointConfig() throws { try deleteValue(account: AccountKey.endpointConfig) }
    public func saveLastEventCursor(_ cursor: String?) throws { if let c = cursor, !c.isEmpty { try saveString(c, account: AccountKey.lastEventCursor) } else { try deleteValue(account: AccountKey.lastEventCursor) } }
    public func loadLastEventCursor() throws -> String? { try loadString(account: AccountKey.lastEventCursor) }
    public func saveApnsDeviceToken(_ token: String?) throws { if let t = token, !t.isEmpty { try saveString(t, account: AccountKey.apnsDeviceToken) } else { try deleteValue(account: AccountKey.apnsDeviceToken) } }
    public func loadApnsDeviceToken() throws -> String? { try loadString(account: AccountKey.apnsDeviceToken) }
    public func saveString(_ value: String, account: String) throws { try writeData(Data(value.utf8), account: account) }
    public func loadString(account: String) throws -> String? { try readData(account: account).flatMap { String(data: $0, encoding: .utf8) } }

    public func loadOrCreateDeviceId() throws -> String {
        if let existing = try loadString(account: AccountKey.deviceId), !existing.isEmpty { return existing }
        let generated = "shion-\(UUID().uuidString.lowercased())"
        try saveString(generated, account: AccountKey.deviceId)
        return generated
    }

    public func deleteValue(account: String) throws {
        memoryFallback.removeData(forKey: scopedKey(account))
        guard !memoryOnly else { return }
        if let sharedValet, (try? sharedValet.removeObject(forKey: account)) != nil { return }
        _ = try? standardValet?.removeObject(forKey: account)
    }

    private func writeData(_ data: Data, account: String) throws {
        let key = scopedKey(account)
        if !memoryOnly {
            if let sharedValet, (try? sharedValet.setObject(data, forKey: account)) != nil { return }
            if let standardValet, (try? standardValet.setObject(data, forKey: account)) != nil { return }
        }
        memoryFallback.setData(data, forKey: key)
    }

    private func readData(account: String) throws -> Data? {
        let key = scopedKey(account)
        guard !memoryOnly else { return memoryFallback.data(forKey: key) }
        for valet in [sharedValet, standardValet].compactMap({ $0 }) {
            do { return try valet.object(forKey: account) }
            catch let err where err == .itemNotFound { return nil }
            catch { continue }
        }
        return memoryFallback.data(forKey: key)
    }

    private func scopedKey(_ account: String) -> String { "\(sharedGroupName ?? "ungrouped")::\(service)::\(account)" }
    private static func normalizeGroup(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.hasPrefix("group.") ? String(t.dropFirst(6)) : t
    }
}
