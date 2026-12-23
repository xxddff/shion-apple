import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ShionProtocol

/// Structured error code and parameters translated by `ShionUI` into zh-Hans, en, or ja.
public struct Problem: Equatable, Sendable {
    public var code: String
    public var values: [String: String]

    public init(code: String, values: [String: String] = [:]) {
        self.code = code
        self.values = values
    }
}

/// Server link state for the Reborn macOS client.
public enum Link: Equatable, Sendable {
    case unpaired(problem: Problem? = nil)
    case connecting
    case online
    case offline(since: Date, problem: Problem? = nil)
    case needsUpdate
}

/// Error thrown by the PR #0 bootstrap stub before M1 wires live HTTP/WebSocket transport.
public enum ShionBootstrapError: Error, Equatable, Sendable {
    case transportNotConnected
}

/// Minimal Reborn root state bootstrap in `Core` (expanded by M1 protocol & state PRs).
/// Zero AppKit / UIKit / SwiftUI dependencies; compiles and tests cleanly on both Linux and macOS.
@MainActor
@Observable
public final class Shion {
    public internal(set) var link: Link
    public internal(set) var serverAddress: URL?
    public internal(set) var pendingActionCount: Int

    public init(link: Link = .unpaired(), serverAddress: URL? = nil, pendingActionCount: Int = 0) {
        self.link = link
        self.serverAddress = serverAddress
        self.pendingActionCount = pendingActionCount
    }

    public func pair(address: URL, code: String) async throws {
        _ = (address, code)
        throw ShionBootstrapError.transportNotConnected
    }

    public func unpair() async {
        self.serverAddress = nil
        self.link = .unpaired()
    }

    public func reconnect() async {}
}
