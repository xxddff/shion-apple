import Foundation
import ShionProtocol

public enum ShionTimestamp: Sendable {
    public static func nowString() -> String { string(from: Date()) }

    public static func string(from date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    public static func date(from string: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: string) { return d }
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        return std.date(from: string)
    }
}

public struct ShionClientMetadata: Codable, Sendable, Equatable {
    public var deviceId: String
    public var platform: ClientPlatform
    public var appVersion: String
    public var apnsDeviceToken: String?
    public var apnsEnvironment: ClientHelloPayloadApnsEnvironment?

    public init(
        deviceId: String = UUID().uuidString,
        platform: ClientPlatform = ShionClientMetadata.currentPlatform(),
        appVersion: String = "1.0.0",
        apnsDeviceToken: String? = nil,
        apnsEnvironment: ClientHelloPayloadApnsEnvironment? = nil
    ) {
        self.deviceId = deviceId; self.platform = platform; self.appVersion = appVersion
        self.apnsDeviceToken = apnsDeviceToken; self.apnsEnvironment = apnsEnvironment
    }

    public static func currentPlatform() -> ClientPlatform {
        #if os(macOS)
        return .macos
        #else
        return .ios
        #endif
    }
}

public struct ShionEndpointConfig: Codable, Sendable, Equatable {
    public static let defaultAppGroupName = "org.shion.shared"
    public static let defaultAppGroupIdentifier = "group.org.shion.shared"
    public static let defaultKeychainService = "org.shion.client"
    public static let defaultTusChunkSizeBytes = 4 * 1024 * 1024

    public let baseURL: URL
    public let cfAccessClientId: String?
    public let cfAccessClientSecret: String?
    public let deviceBearerToken: String?

    public init(baseURL: URL, cfAccessClientId: String? = nil, cfAccessClientSecret: String? = nil, deviceBearerToken: String? = nil) {
        self.baseURL = baseURL
        self.cfAccessClientId = cfAccessClientId
        self.cfAccessClientSecret = cfAccessClientSecret
        self.deviceBearerToken = deviceBearerToken
    }

    public static func sharedContainerURL() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: defaultAppGroupIdentifier) {
            return groupURL
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(defaultAppGroupName, isDirectory: true)
    }

    public func authHeaders() -> [String: String] {
        var headers: [String: String] = [:]
        if let id = cfAccessClientId, !id.isEmpty { headers["CF-Access-Client-Id"] = id }
        if let sec = cfAccessClientSecret, !sec.isEmpty { headers["CF-Access-Client-Secret"] = sec }
        if let tok = deviceBearerToken, !tok.isEmpty { headers["Authorization"] = "Bearer \(tok)" }
        return headers
    }

    public func authenticatedRequest(url: URL, method: String = "GET", contentType: String? = "application/json") -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in authHeaders() { req.setValue(v, forHTTPHeaderField: k) }
        if let ct = contentType, !ct.isEmpty { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        return req
    }

    public func webSocketURL() -> URL {
        var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        if c?.scheme == "https" { c?.scheme = "wss" } else if c?.scheme == "http" { c?.scheme = "ws" }
        c?.path = "/api/v1/ws"
        return c?.url ?? baseURL
    }

    public func bootstrapURL() -> URL { baseURL.appendingPathComponent("api/v1/bootstrap") }
    public func tusUploadsURL() -> URL { baseURL.appendingPathComponent("api/v1/uploads") }
    public func cardResolveURL(cardId: String) -> URL { baseURL.appendingPathComponent("api/v1/cards/\(cardId)/resolve") }
    public func auditUndoURL(auditId: String) -> URL { baseURL.appendingPathComponent("api/v1/audits/\(auditId)/undo") }

    public func libraryFileContentURL(for item: LibraryFileItem) -> URL {
        if let raw = item.downloadPath, !raw.isEmpty {
            if let abs = URL(string: raw), abs.scheme != nil { return abs }
            return baseURL.appendingPathComponent(raw.hasPrefix("/") ? String(raw.dropFirst()) : raw)
        }
        return baseURL.appendingPathComponent("api/v1/library/files/\(item.fileId)/content")
    }
}
