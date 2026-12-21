import Foundation
import ShionProtocol

public enum ShionConnectionState: String, Codable, Sendable, Equatable {
    case disconnected, connecting, connected, reconnecting
}

public enum ShionWebSocketError: Error, Sendable, Equatable, LocalizedError {
    case notConnected, connectionClosed, timeout(requestId: String), serverError(ServerErrorPayload), invalidFrame(String), encodingFailed(String)
    public var errorDescription: String? {
        switch self {
        case .notConnected: "WebSocket not connected."
        case .connectionClosed: "WebSocket closed."
        case .timeout(let id): "Timed out waiting for \(id)."
        case .serverError(let e): "Server error [\(e.code)]: \(e.message)"
        case .invalidFrame(let r): "Invalid frame: \(r)"
        case .encodingFailed(let r): "Encode failed: \(r)"
        }
    }
}

public struct ShionReconnectPolicy: Sendable, Equatable {
    public let enabled: Bool, initialDelaySeconds: Double, maxDelaySeconds: Double, multiplier: Double, maxAttempts: Int?
    public init(enabled: Bool = true, initialDelaySeconds: Double = 1.0, maxDelaySeconds: Double = 30.0, multiplier: Double = 2.0, maxAttempts: Int? = nil) {
        self.enabled = enabled
        self.initialDelaySeconds = max(0.01, initialDelaySeconds)
        self.maxDelaySeconds = max(self.initialDelaySeconds, maxDelaySeconds)
        self.multiplier = max(1.0, multiplier)
        self.maxAttempts = maxAttempts
    }
    public static let disabled = ShionReconnectPolicy(enabled: false)
    public func delaySeconds(forAttempt attempt: Int) -> Double {
        attempt > 1 ? min(maxDelaySeconds, initialDelaySeconds * pow(multiplier, Double(attempt - 1))) : initialDelaySeconds
    }
}

public protocol ShionWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func receiveText() async throws -> String
    func sendPing() async throws
    func close() async
}

public protocol ShionWebSocketTransport: Sendable {
    func connect(request: URLRequest) async throws -> any ShionWebSocketConnection
}

public final class URLSessionWebSocketConnection: ShionWebSocketConnection, Sendable {
    private let task: URLSessionWebSocketTask
    public init(task: URLSessionWebSocketTask) { self.task = task }
    public func sendText(_ text: String) async throws { try await task.send(.string(text)) }
    public func receiveText() async throws -> String {
        switch try await task.receive() {
        case .string(let s): return s
        case .data(let d):
            guard let s = String(data: d, encoding: .utf8) else { throw ShionWebSocketError.invalidFrame("UTF-8") }
            return s
        @unknown default: throw ShionWebSocketError.invalidFrame("Unknown")
        }
    }
    public func sendPing() async throws {
        let t = task
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            t.sendPing { if let e = $0 { c.resume(throwing: e) } else { c.resume(returning: ()) } }
        }
    }
    public func close() async { task.cancel(with: .normalClosure, reason: nil) }
}

public struct URLSessionWebSocketTransport: ShionWebSocketTransport, Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) { self.session = session ?? ShionRedirectPolicy.sharedSession }
    public func connect(request: URLRequest) async throws -> any ShionWebSocketConnection {
        let t = session.webSocketTask(with: request); t.resume(); return URLSessionWebSocketConnection(task: t)
    }
}

public actor ShionWebSocketClient {
    public nonisolated static let protocolVersion = shionProtocolVersion

    private var endpointConfig: ShionEndpointConfig
    private var clientMetadata: ShionClientMetadata
    private var lastEventCursor: String?
    private let keychainStore: ShionKeychainStore?
    private let reconnectPolicy: ShionReconnectPolicy
    private let transport: any ShionWebSocketTransport

    public private(set) var connectionState: ShionConnectionState = .disconnected
    private var activeConnection: (any ShionWebSocketConnection)?
    private var activeConnectionId: UUID?
    private var receiveLoopTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var isManuallyStopped = false
    private var generation: UInt64 = 0
    private struct Reply {
        let registration: UUID
        let continuation: CheckedContinuation<ServerEnvelope, any Error>
        var timeout: Task<Void, Never>?
    }
    private var envelopeContinuations: [UUID: AsyncStream<ServerEnvelope>.Continuation] = [:]
    private var stateContinuations: [UUID: AsyncStream<ShionConnectionState>.Continuation] = [:]
    private var pendingReplies: [String: Reply] = [:]

    public init(config: ShionEndpointConfig, metadata: ShionClientMetadata = ShionClientMetadata(), initialCursor: String? = nil, keychainStore: ShionKeychainStore? = nil, reconnectPolicy: ShionReconnectPolicy = ShionReconnectPolicy(), transport: any ShionWebSocketTransport = URLSessionWebSocketTransport()) {
        self.endpointConfig = config; self.clientMetadata = metadata; self.keychainStore = keychainStore
        self.reconnectPolicy = reconnectPolicy; self.transport = transport
        self.lastEventCursor = (initialCursor?.isEmpty == false) ? initialCursor : (try? keychainStore?.loadLastEventCursor())
    }

    public func envelopes() -> AsyncStream<ServerEnvelope> {
        let id = UUID()
        let (s, c) = AsyncStream.makeStream(of: ServerEnvelope.self)
        envelopeContinuations[id] = c
        c.onTermination = { [weak self] _ in Task { await self?.removeEnvCont(id) } }
        return s
    }

    public func connectionStates() -> AsyncStream<ShionConnectionState> {
        let id = UUID()
        let (s, c) = AsyncStream.makeStream(of: ShionConnectionState.self)
        stateContinuations[id] = c; c.yield(connectionState)
        c.onTermination = { [weak self] _ in Task { await self?.removeStateCont(id) } }
        return s
    }

    public func currentCursor() -> String? { lastEventCursor }
    public func updateCursor(_ cursor: String?) { lastEventCursor = cursor }

    private nonisolated static func shouldPersistCursor(for env: ServerEnvelope) -> Bool {
        guard env.type == .threadStream else { return true }
        guard let stream = try? env.payload.decodeModel(ThreadStreamPayload.self) else { return false }
        return stream.eventKind != .textDelta && stream.eventKind != .thinkingDelta &&
            stream.eventKind != .contextUpdated && stream.eventKind != .turnFailed
    }

    public func updateApnsToken(_ token: String?, environment: ClientHelloPayloadApnsEnvironment? = nil) {
        clientMetadata.apnsDeviceToken = token
        if let environment { clientMetadata.apnsEnvironment = environment }
        try? keychainStore?.saveApnsDeviceToken(token)
    }

    public func connect() async throws {
        generation &+= 1
        let attempt = generation
        isManuallyStopped = false; reconnectTask?.cancel(); reconnectTask = nil
        setState(.connecting)
        await tearDown()
        guard attempt == generation else { throw CancellationError() }
        do { try await openAndHello(attempt) }
        catch {
            guard attempt == generation else { throw CancellationError() }
            if reconnectPolicy.enabled && !isManuallyStopped { scheduleReconnect() } else { setState(.disconnected) }
            throw error
        }
    }

    public func start() async { try? await connect() }

    public func disconnect() async {
        generation &+= 1
        isManuallyStopped = true; reconnectTask?.cancel(); reconnectTask = nil
        setState(.disconnected)
        await tearDown()
    }

    public func send(_ envelope: ClientEnvelope) async throws {
        guard let conn = activeConnection, connectionState == .connected else { throw ShionWebSocketError.notConnected }
        try await conn.sendText(try encode(envelope))
    }

    public func request<P: Encodable & Sendable>(type: ClientEnvelopeType, payload: P, id: String = UUID().uuidString, timeoutSeconds: Double = 15.0) async throws -> ServerEnvelope {
        let env = ClientEnvelope(v: Self.protocolVersion, id: id, timestamp: ShionTimestamp.nowString(), type: type, payload: try ShionJSONValue.encodeModel(payload))
        guard let conn = activeConnection, connectionState == .connected else { throw ShionWebSocketError.notConnected }
        return try await awaitResponse(env, via: conn, timeoutSeconds: timeoutSeconds)
    }

    private func awaitResponse(_ env: ClientEnvelope, via conn: any ShionWebSocketConnection, timeoutSeconds: Double) async throws -> ServerEnvelope {
        let id = env.id
        let text = try encode(env)
        try Task.checkCancellation()
        guard pendingReplies[id] == nil else { throw ShionWebSocketError.invalidFrame("Duplicate request id") }
        let registration = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                var pending = Reply(registration: registration, continuation: cont)
                if timeoutSeconds > 0 && timeoutSeconds.isFinite {
                    pending.timeout = Task {
                        do { try await Task.sleep(for: .seconds(timeoutSeconds)) } catch { return }
                        self.failOne(id, registration, ShionWebSocketError.timeout(requestId: id))
                    }
                }
                self.pendingReplies[id] = pending
                Task {
                    guard self.pendingReplies[id]?.registration == registration else { return }
                    do { try await conn.sendText(text) }
                    catch { self.failOne(id, registration, error) }
                }
            }
        } onCancel: { Task { await self.failOne(id, registration, CancellationError()) } }
    }

    private func openAndHello(_ attempt: UInt64) async throws {
        try Task.checkCancellation()
        var upgrade = endpointConfig.authenticatedRequest(url: endpointConfig.webSocketURL(), method: "GET", contentType: nil)
        upgrade.setValue(clientMetadata.platform.rawValue, forHTTPHeaderField: "X-Shion-Platform")
        let conn = try await transport.connect(request: upgrade)
        guard attempt == generation, !isManuallyStopped, !Task.isCancelled else {
            await conn.close()
            throw CancellationError()
        }
        let cid = UUID(); activeConnection = conn; activeConnectionId = cid
        let hello = ClientHelloPayload(deviceId: clientMetadata.deviceId, platform: clientMetadata.platform, appVersion: clientMetadata.appVersion, apnsDeviceToken: clientMetadata.apnsDeviceToken, apnsEnvironment: clientMetadata.apnsEnvironment, lastEventCursor: lastEventCursor)
        let env = ClientEnvelope(v: Self.protocolVersion, id: "hello-\(UUID().uuidString.lowercased())", timestamp: ShionTimestamp.nowString(), type: .clientHello, payload: try ShionJSONValue.encodeModel(hello))
        receiveLoopTask = Task { await self.receiveLoop(cid: cid, conn: conn) }
        do {
            let welcome = try await awaitResponse(env, via: conn, timeoutSeconds: 12)
            guard welcome.type == .serverWelcome, welcome.v == Self.protocolVersion,
                  (try? welcome.payload.decodeModel(ServerWelcomePayload.self)) != nil else {
                throw ShionWebSocketError.invalidFrame("Invalid server greeting")
            }
            guard activeConnectionId == cid, !isManuallyStopped else { throw ShionWebSocketError.connectionClosed }
        } catch {
            if activeConnectionId == cid { await tearDown() }
            throw error
        }
        setState(.connected)
    }

    private func receiveLoop(cid: UUID, conn: any ShionWebSocketConnection) async {
        while !Task.isCancelled {
            do {
                let raw = try await conn.receiveText()
                guard activeConnectionId == cid else { return }
                if let d = raw.data(using: .utf8), let env = try? JSONDecoder().decode(ServerEnvelope.self, from: d) {
                    guard env.v == Self.protocolVersion else { throw ShionWebSocketError.invalidFrame("Unsupported Shion protocol") }
                    if !env.cursor.isEmpty {
                        lastEventCursor = env.cursor
                        if Self.shouldPersistCursor(for: env) {
                            try? keychainStore?.saveLastEventCursor(env.cursor)
                        }
                    }
                    if let r = env.replyTo, let reply = pendingReplies.removeValue(forKey: r) {
                        reply.timeout?.cancel()
                        let w = reply.continuation
                        if env.type == .serverError, let se = try? env.payload.decodeModel(ServerErrorPayload.self) { w.resume(throwing: ShionWebSocketError.serverError(se)) }
                        else { w.resume(returning: env) }
                    }
                    for c in envelopeContinuations.values { c.yield(env) }
                }
            } catch {
                guard activeConnectionId == cid else { return }
                activeConnection = nil; activeConnectionId = nil
                failAll(ShionWebSocketError.connectionClosed)
                if !isManuallyStopped && reconnectPolicy.enabled { scheduleReconnect() } else { setState(.disconnected) }
                await conn.close()
                return
            }
        }
    }

    private func scheduleReconnect() {
        guard reconnectTask == nil, !isManuallyStopped, reconnectPolicy.enabled else { return }
        setState(.reconnecting)
        let reconnectGeneration = generation
        reconnectTask = Task {
            var attempt = 1
            while !Task.isCancelled && !self.isManuallyStopped && self.generation == reconnectGeneration {
                if let max = self.reconnectPolicy.maxAttempts, attempt > max { self.reconnectTask = nil; self.setState(.disconnected); return }
                guard (try? await Task.sleep(nanoseconds: UInt64(self.reconnectPolicy.delaySeconds(forAttempt: attempt) * 1_000_000_000))) != nil, !Task.isCancelled, !self.isManuallyStopped else { return }
                if (try? await self.openAndHello(reconnectGeneration)) != nil,
                   self.generation == reconnectGeneration, self.activeConnectionId != nil {
                    self.reconnectTask = nil
                    return
                }
                attempt += 1
            }
        }
    }

    private func tearDown() async {
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        let previous = activeConnection
        activeConnection = nil
        activeConnectionId = nil
        failAll(ShionWebSocketError.connectionClosed)
        await previous?.close()
    }
    private func encode(_ e: ClientEnvelope) throws -> String {
        guard let s = String(data: try JSONEncoder().encode(e), encoding: .utf8) else { throw ShionWebSocketError.encodingFailed("UTF-8") }
        return s
    }
    private func setState(_ s: ShionConnectionState) { guard connectionState != s else { return }; connectionState = s; for c in stateContinuations.values { c.yield(s) } }
    private func failOne(_ id: String, _ key: UUID, _ error: any Error) {
        guard pendingReplies[id]?.registration == key, let reply = pendingReplies.removeValue(forKey: id) else { return }
        reply.timeout?.cancel()
        reply.continuation.resume(throwing: error)
    }
    private func failAll(_ error: any Error) {
        let all = pendingReplies
        pendingReplies.removeAll()
        for reply in all.values {
            reply.timeout?.cancel()
            reply.continuation.resume(throwing: error)
        }
    }
    private func removeEnvCont(_ id: UUID) { envelopeContinuations.removeValue(forKey: id) }
    private func removeStateCont(_ id: UUID) { stateContinuations.removeValue(forKey: id) }
}
