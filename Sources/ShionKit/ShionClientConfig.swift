import Foundation
import ShionProtocol

/// Connection & Cloudflare Access Service Token configuration shared across App, Share Extension, and Notification Extension via App Group Keychain.
public struct ShionEndpointConfig: Codable, Sendable, Equatable {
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
}
