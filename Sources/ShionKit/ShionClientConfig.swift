import Foundation
import ShionProtocol
#if os(iOS)
import UIKit
#endif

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

    /// The app resolves the device family on the main actor. Native iPad
    /// apps compile with os(iOS) too, regardless of Split View width.
    @MainActor public static func applicationPlatform() -> ClientPlatform {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? .ipados : .ios
        #else
        return currentPlatform()
        #endif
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
    public static let appGroupIdentifier = defaultAppGroupIdentifier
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

    /// The app sends its credentials only to an HTTPS origin or a loopback tunnel.
    public static func serverURL(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.port.map({ 1...65535 ~= $0 }) ?? true,
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host))
        else { return nil }
        parts.scheme = scheme
        parts.path = ""
        return parts.url
    }

    public static func sharedContainerURL() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: defaultAppGroupIdentifier) {
            return groupURL
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(defaultAppGroupName, isDirectory: true)
    }

    public func authHeaders() -> [String: String] {
        var headers: [String: String] = ["User-Agent": "Shion/1.0 (Apple client)"]
        if let id = cfAccessClientId, !id.isEmpty { headers["CF-Access-Client-Id"] = id }
        if let sec = cfAccessClientSecret, !sec.isEmpty { headers["CF-Access-Client-Secret"] = sec }
        if let tok = deviceBearerToken, !tok.isEmpty { headers["Authorization"] = "Bearer \(tok)" }
        return headers
    }

    public func authenticatedRequest(url: URL, method: String = "GET", contentType: String? = "application/json") -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        if Self.hasSameOrigin(url, baseURL) || url == webSocketURL() {
            for (key, value) in authHeaders() { req.setValue(value, forHTTPHeaderField: key) }
            req.setValue("1", forHTTPHeaderField: "X-Shion-Model-Catalog")
        }
        if let ct = contentType, !ct.isEmpty { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        return req
    }

    public func webSocketURL() -> URL {
        var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        if c?.scheme?.lowercased() == "https" { c?.scheme = "wss" } else if c?.scheme?.lowercased() == "http" { c?.scheme = "ws" }
        c?.path = "/api/v1/ws"
        return c?.url ?? baseURL
    }

    public func bootstrapURL() -> URL { baseURL.appendingPathComponent("api/v1/bootstrap") }
    public func tusUploadsURL() -> URL { baseURL.appendingPathComponent("api/v1/uploads") }
    public func cardResolveURL(cardId: String) -> URL { baseURL.appendingPathComponent("api/v1/cards").appendingPathComponent(cardId).appendingPathComponent("resolve") }
    public func auditUndoURL(auditId: String) -> URL { baseURL.appendingPathComponent("api/v1/audits").appendingPathComponent(auditId).appendingPathComponent("undo") }

    public func threadEntriesURL(threadId: String, branchId: String? = nil) -> URL {
        let endpoint = baseURL
            .appendingPathComponent("api/v1/threads")
            .appendingPathComponent(threadId)
            .appendingPathComponent("entries")
        guard let branchId, !branchId.isEmpty,
              var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return endpoint
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "branch_id", value: branchId))
        components.queryItems = items
        return components.url ?? endpoint
    }

    public func libraryFileContentURL(for item: LibraryFileItem) -> URL {
        let fallback = baseURL
            .appendingPathComponent("api/v1/library/files")
            .appendingPathComponent(item.fileId)
            .appendingPathComponent("content")
        guard let raw = item.downloadPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return fallback
        }
        if raw.hasPrefix("/"), !raw.hasPrefix("//"), !raw.hasPrefix("/\\") {
            if let rel = URLComponents(string: raw),
               rel.scheme == nil,
               rel.host == nil,
               rel.user == nil,
               rel.password == nil,
               var target = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) {
                let basePath = target.path == "/" ? "" : (target.path.hasSuffix("/") ? String(target.path.dropLast()) : target.path)
                if !basePath.isEmpty && !rel.path.hasPrefix(basePath + "/") && rel.path != basePath {
                    target.path = basePath + rel.path
                } else {
                    target.path = rel.path
                }
                target.percentEncodedQuery = rel.percentEncodedQuery
                if let candidate = target.url, Self.hasSameOrigin(candidate, baseURL) {
                    return candidate
                }
            }
            return fallback
        }
        if let candidate = URL(string: raw), Self.hasSameOrigin(candidate, baseURL) {
            return candidate
        }
        return fallback
    }

    private static func hasSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let ls = lhs.scheme?.lowercased(),
              let rs = rhs.scheme?.lowercased(),
              ["http", "https"].contains(ls),
              ls == rs,
              let lh = lhs.host?.lowercased(), !lh.isEmpty,
              let rh = rhs.host?.lowercased(),
              lh == rh,
              lhs.port == rhs.port,
              lhs.user == nil, lhs.password == nil,
              rhs.user == nil, rhs.password == nil else {
            return false
        }
        return true
    }
}
