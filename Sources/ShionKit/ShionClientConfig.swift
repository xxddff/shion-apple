import Foundation
import ShionProtocol

/// Thread-safe ISO-8601 timestamp formatting and parsing helpers for Shion wire frames.
public enum ShionTimestamp: Sendable {
    public static func nowString() -> String {
        string(from: Date())
    }

    public static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func date(from string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: string) {
            return parsed
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
}

/// Device and client metadata sent during the automatic `client.hello` WebSocket handshake.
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
        self.deviceId = deviceId
        self.platform = platform
        self.appVersion = appVersion
        self.apnsDeviceToken = apnsDeviceToken
        self.apnsEnvironment = apnsEnvironment
    }

    public static func currentPlatform() -> ClientPlatform {
        #if os(macOS)
        return .macos
        #elseif os(iOS)
        return .ios
        #else
        return .macos
        #endif
    }
}

/// Connection & Cloudflare Access Service Token configuration shared across App, Share Extension, and Notification Extension via App Group Keychain.
public struct ShionEndpointConfig: Codable, Sendable, Equatable {
    /// Default 16 MB chunk size to stay safely below Cloudflare Tunnel's 100 MB request body limit.
    public static let defaultChunkSizeBytes: Int = 16 * 1024 * 1024
    /// Default generic App Group identifier for shared Keychain access across app & extensions.
    public static let defaultAppGroupIdentifier: String = "group.org.shion.shared"
    /// Default Keychain `kSecAttrService` identifier.
    public static let defaultKeychainService: String = "org.shion.client"

    public let baseURL: URL
    public let cfAccessClientId: String?
    public let cfAccessClientSecret: String?
    public let deviceBearerToken: String?

    public init(
        baseURL: URL,
        cfAccessClientId: String? = nil,
        cfAccessClientSecret: String? = nil,
        deviceBearerToken: String? = nil
    ) {
        self.baseURL = baseURL
        self.cfAccessClientId = cfAccessClientId
        self.cfAccessClientSecret = cfAccessClientSecret
        self.deviceBearerToken = deviceBearerToken
    }

    /// Builds authenticated HTTP headers capable of traversing Cloudflare Access non-interactively in background extensions.
    public func authHeaders() -> [String: String] {
        var headers: [String: String] = [:]
        if let id = cfAccessClientId, !id.isEmpty {
            headers["CF-Access-Client-Id"] = id
        }
        if let secret = cfAccessClientSecret, !secret.isEmpty {
            headers["CF-Access-Client-Secret"] = secret
        }
        if let token = deviceBearerToken, !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }
        return headers
    }

    /// Constructs a `URLRequest` pre-populated with Cloudflare Access Service Token and Bearer headers.
    public func authenticatedRequest(
        url: URL,
        method: String = "GET",
        contentType: String? = "application/json"
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (header, value) in authHeaders() {
            request.setValue(value, forHTTPHeaderField: header)
        }
        if let contentType, !contentType.isEmpty {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public func webSocketURL() -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        if components?.scheme == "https" {
            components?.scheme = "wss"
        } else if components?.scheme == "http" {
            components?.scheme = "ws"
        }
        components?.path = "/api/v1/ws"
        return components?.url ?? baseURL
    }

    public func cardResolveURL(cardId: String) -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("cards")
            .appendingPathComponent(cardId)
            .appendingPathComponent("resolve")
    }

    public func auditUndoURL(auditId: String) -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("audits")
            .appendingPathComponent(auditId)
            .appendingPathComponent("undo")
    }

    public func uploadChunkURL() -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("uploads")
            .appendingPathComponent("chunk")
    }

    public func healthURL() -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("health")
    }
}
