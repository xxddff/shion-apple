import Foundation
import ShionProtocol

/// Observable lifecycle state of the WebSocket RPC transport.
public enum ShionConnectionState: String, Codable, Sendable, Equatable {
    case disconnected = "disconnected"
    case connecting = "connecting"
    case connected = "connected"
    case reconnecting = "reconnecting"
}

/// Errors produced by `ShionWebSocketClient`.
public enum ShionWebSocketError: Error, Sendable, Equatable, LocalizedError {
    case notConnected
    case connectionClosed
    case timeout(requestId: String)
    case serverError(ServerErrorPayload)
    case invalidFrame(String)
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "WebSocket client is not connected."
        case .connectionClosed:
            return "WebSocket connection closed before completion."
        case .timeout(let requestId):
            return "Timed out waiting for reply to request \(requestId)."
        case .serverError(let err):
            return "Server error [\(err.code)]: \(err.message)"
        case .invalidFrame(let reason):
            return "Received invalid WebSocket frame: \(reason)"
        case .encodingFailed(let reason):
            return "Failed to encode outbound WebSocket frame: \(reason)"
        }
    }
}

/// Exponential backoff configuration for automatic WebSocket reconnection.
public struct ShionReconnectPolicy: Sendable, Equatable {
    public let enabled: Bool
    public let initialDelaySeconds: Double
    public let maxDelaySeconds: Double
    public let multiplier: Double
    public let maxAttempts: Int?

    public init(
        enabled: Bool = true,
        initialDelaySeconds: Double = 1.0,
        maxDelaySeconds: Double = 30.0,
        multiplier: Double = 2.0,
        maxAttempts: Int? = nil
    ) {
        self.enabled = enabled
        self.initialDelaySeconds = max(0.01, initialDelaySeconds)
        self.maxDelaySeconds = max(self.initialDelaySeconds, maxDelaySeconds)
        self.multiplier = max(1.0, multiplier)
        self.maxAttempts = maxAttempts
    }

    public static let disabled = ShionReconnectPolicy(enabled: false)

    public func delaySeconds(forAttempt attempt: Int) -> Double {
        guard attempt > 1 else { return initialDelaySeconds }
        let exponent = Double(attempt - 1)
        let computed = initialDelaySeconds * pow(multiplier, exponent)
        return min(maxDelaySeconds, computed)
    }
}

/// Low-level duplex WebSocket connection abstraction enabling deterministic unit tests without live sockets.
public protocol ShionWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func receiveText() async throws -> String
    func sendPing() async throws
    func close() async
}

/// Factory creating authenticated `ShionWebSocketConnection` instances.
public protocol ShionWebSocketTransport: Sendable {
    func connect(request: URLRequest) async throws -> any ShionWebSocketConnection
}

/// Production `URLSessionWebSocketTask`-backed connection.
public final class URLSessionWebSocketConnection: ShionWebSocketConnection, Sendable {
    private let task: URLSessionWebSocketTask

    public init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    public func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receiveText() async throws -> String {
        let message = try await task.receive()
        switch message {
        case .string(let text):
            return text
        case .data(let data):
            guard let text = String(data: data, encoding: .utf8) else {
                throw ShionWebSocketError.invalidFrame("Binary frame is not valid UTF-8")
            }
            return text
        @unknown default:
            throw ShionWebSocketError.invalidFrame("Unsupported WebSocket message variant")
        }
    }

    public func sendPing() async throws {
        let wsTask = self.task
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            wsTask.sendPing { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    public func close() async {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

/// Production `URLSession` WebSocket transport attaching Cloudflare Access Service Token headers during upgrade.
public struct URLSessionWebSocketTransport: ShionWebSocketTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func connect(request: URLRequest) async throws -> any ShionWebSocketConnection {
        let task = session.webSocketTask(with: request)
        task.resume()
        return URLSessionWebSocketConnection(task: task)
    }
}

/// Actor-isolated native WebSocket RPC client implementing `ClientEnvelope` / `ServerEnvelope` framing,
/// automatic `client.hello` handshake with `lastEventCursor` catch-up replay, exponential backoff reconnection,
/// request/response `replyTo` correlation, and `AsyncStream<ServerEnvelope>` broadcasting.
public actor ShionWebSocketClient {
    public nonisolated static let protocolVersion = "1.0"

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
    private var isManuallyStopped: Bool = false

    private var envelopeContinuations: [UUID: AsyncStream<ServerEnvelope>.Continuation] = [:]
    private var stateContinuations: [UUID: AsyncStream<ShionConnectionState>.Continuation] = [:]
    private var pendingReplies: [String: CheckedContinuation<ServerEnvelope, any Error>] = [:]

    public init(
        config: ShionEndpointConfig,
        metadata: ShionClientMetadata = ShionClientMetadata(),
        initialCursor: String? = nil,
        keychainStore: ShionKeychainStore? = nil,
        reconnectPolicy: ShionReconnectPolicy = ShionReconnectPolicy(),
        transport: any ShionWebSocketTransport = URLSessionWebSocketTransport()
    ) {
        self.endpointConfig = config
        self.clientMetadata = metadata
        self.keychainStore = keychainStore
        self.reconnectPolicy = reconnectPolicy
        self.transport = transport
        if let initialCursor, !initialCursor.isEmpty {
            self.lastEventCursor = initialCursor
        } else {
            self.lastEventCursor = try? keychainStore?.loadLastEventCursor()
        }
    }

    // MARK: - Event & State Streams

    /// Subscribes to all inbound `ServerEnvelope` frames decoded from the WebSocket connection.
    public func envelopes() -> AsyncStream<ServerEnvelope> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: ServerEnvelope.self)
        envelopeContinuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            guard let strongSelf = self else { return }
            Task {
                await strongSelf.removeEnvelopeContinuation(id: id)
            }
        }
        return stream
    }

    /// Subscribes to `ShionConnectionState` transitions. Immediately yields the current state.
    public func connectionStates() -> AsyncStream<ShionConnectionState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: ShionConnectionState.self)
        stateContinuations[id] = continuation
        continuation.yield(connectionState)
        continuation.onTermination = { [weak self] _ in
            guard let strongSelf = self else { return }
            Task {
                await strongSelf.removeStateContinuation(id: id)
            }
        }
        return stream
    }

    public func currentCursor() -> String? {
        lastEventCursor
    }

    public func currentConfig() -> ShionEndpointConfig {
        endpointConfig
    }

    // MARK: - Configuration Updates

    public func updateConfiguration(_ config: ShionEndpointConfig) {
        self.endpointConfig = config
    }

    public func updateApnsToken(
        _ token: String?,
        environment: ClientHelloPayloadApnsEnvironment? = nil
    ) {
        self.clientMetadata.apnsDeviceToken = token
        if let environment {
            self.clientMetadata.apnsEnvironment = environment
        }
        try? keychainStore?.saveApnsDeviceToken(token)
    }

    public func updateCursor(_ cursor: String?) {
        self.lastEventCursor = cursor
        try? keychainStore?.saveLastEventCursor(cursor)
    }

    // MARK: - Lifecycle

    /// Opens the WebSocket connection, performs the `client.hello` handshake with `lastEventCursor`,
    /// and starts the continuous receive loop.
    public func connect() async throws {
        isManuallyStopped = false
        reconnectTask?.cancel()
        reconnectTask = nil
        await tearDownActiveSocket()

        transitionState(to: .connecting)
        do {
            try await openSocketAndSendHello()
        } catch {
            if reconnectPolicy.enabled && !isManuallyStopped {
                scheduleReconnectLoop()
            } else {
                transitionState(to: .disconnected)
            }
            throw error
        }
    }

    /// Starts connecting in the background, entering exponential backoff automatically if the initial attempt fails.
    public func start() async {
        do {
            try await connect()
        } catch {
            // Reconnect loop is already scheduled if reconnectPolicy.enabled is true.
        }
    }

    /// Cleanly closes the WebSocket connection and cancels automatic reconnection.
    public func disconnect() async {
        isManuallyStopped = true
        reconnectTask?.cancel()
        reconnectTask = nil
        await tearDownActiveSocket()
        failAllPendingReplies(with: ShionWebSocketError.connectionClosed)
        transitionState(to: .disconnected)
    }

    // MARK: - Sending & Request/Reply Correlation

    /// Encodes and sends a `ClientEnvelope` over the active WebSocket connection.
    public func send(_ envelope: ClientEnvelope) async throws {
        guard let connection = activeConnection, connectionState == .connected else {
            throw ShionWebSocketError.notConnected
        }
        let text = try encodeEnvelope(envelope)
        try await connection.sendText(text)
    }

    /// Wraps a typed payload into a `ClientEnvelope` and sends it, returning the generated `envelope.id`.
    @discardableResult
    public func send<P: Encodable & Sendable>(
        type: ClientEnvelopeType,
        payload: P,
        id: String = UUID().uuidString
    ) async throws -> String {
        let jsonPayload = try ShionJSONValue.encodeModel(payload)
        let envelope = ClientEnvelope(
            v: Self.protocolVersion,
            id: id,
            timestamp: ShionTimestamp.nowString(),
            type: type,
            payload: jsonPayload
        )
        try await send(envelope)
        return id
    }

    /// Sends a `ClientEnvelope` and suspends until the server responds with a `ServerEnvelope` whose `replyTo == envelope.id`.
    public func request(
        _ envelope: ClientEnvelope,
        timeoutSeconds: Double = 15.0
    ) async throws -> ServerEnvelope {
        guard let connection = activeConnection, connectionState == .connected else {
            throw ShionWebSocketError.notConnected
        }
        let text = try encodeEnvelope(envelope)
        let requestId = envelope.id

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ServerEnvelope, any Error>) in
                self.pendingReplies[requestId] = continuation

                Task {
                    do {
                        try await connection.sendText(text)
                    } catch {
                        await self.failPendingReply(id: requestId, error: error)
                    }
                }

                if timeoutSeconds > 0 {
                    Task {
                        let nanos = UInt64(timeoutSeconds * 1_000_000_000)
                        try? await Task.sleep(nanoseconds: nanos)
                        await self.failPendingReply(
                            id: requestId,
                            error: ShionWebSocketError.timeout(requestId: requestId)
                        )
                    }
                }
            }
        } onCancel: {
            Task {
                await self.failPendingReply(id: requestId, error: CancellationError())
            }
        }
    }

    /// Typed convenience wrapper around `request(_:timeoutSeconds:)`.
    public func request<P: Encodable & Sendable>(
        type: ClientEnvelopeType,
        payload: P,
        id: String = UUID().uuidString,
        timeoutSeconds: Double = 15.0
    ) async throws -> ServerEnvelope {
        let jsonPayload = try ShionJSONValue.encodeModel(payload)
        let envelope = ClientEnvelope(
            v: Self.protocolVersion,
            id: id,
            timestamp: ShionTimestamp.nowString(),
            type: type,
            payload: jsonPayload
        )
        return try await request(envelope, timeoutSeconds: timeoutSeconds)
    }

    // MARK: - Internal Connection & Handshake Mechanics

    private func openSocketAndSendHello() async throws {
        let wsRequest = endpointConfig.authenticatedRequest(
            url: endpointConfig.webSocketURL(),
            method: "GET",
            contentType: nil
        )
        let connection = try await transport.connect(request: wsRequest)
        let connectionId = UUID()
        self.activeConnection = connection
        self.activeConnectionId = connectionId

        let helloPayload = ClientHelloPayload(
            deviceId: clientMetadata.deviceId,
            platform: clientMetadata.platform,
            appVersion: clientMetadata.appVersion,
            apnsDeviceToken: clientMetadata.apnsDeviceToken,
            apnsEnvironment: clientMetadata.apnsEnvironment,
            lastEventCursor: lastEventCursor
        )
        let helloEnvelope = ClientEnvelope(
            v: Self.protocolVersion,
            id: "hello-\(UUID().uuidString.lowercased())",
            timestamp: ShionTimestamp.nowString(),
            type: .clientHello,
            payload: try ShionJSONValue.encodeModel(helloPayload)
        )

        do {
            let helloText = try encodeEnvelope(helloEnvelope)
            try await connection.sendText(helloText)
        } catch {
            await connection.close()
            if self.activeConnectionId == connectionId {
                self.activeConnection = nil
                self.activeConnectionId = nil
            }
            throw error
        }

        transitionState(to: .connected)

        receiveLoopTask = Task {
            await self.runReceiveLoop(connectionId: connectionId, connection: connection)
        }
    }

    private func runReceiveLoop(connectionId: UUID, connection: any ShionWebSocketConnection) async {
        while !Task.isCancelled {
            do {
                let rawText = try await connection.receiveText()
                guard self.activeConnectionId == connectionId else { return }
                await handleInboundFrame(rawText)
            } catch {
                guard self.activeConnectionId == connectionId else { return }
                self.activeConnection = nil
                self.activeConnectionId = nil
                await connection.close()
                failAllPendingReplies(with: ShionWebSocketError.connectionClosed)

                if !isManuallyStopped && reconnectPolicy.enabled {
                    scheduleReconnectLoop()
                } else {
                    transitionState(to: .disconnected)
                }
                return
            }
        }
    }

    private func handleInboundFrame(_ rawText: String) async {
        guard let data = rawText.data(using: .utf8) else { return }
        let envelope: ServerEnvelope
        do {
            envelope = try JSONDecoder().decode(ServerEnvelope.self, from: data)
        } catch {
            return
        }

        if !envelope.cursor.isEmpty {
            self.lastEventCursor = envelope.cursor
            try? keychainStore?.saveLastEventCursor(envelope.cursor)
        }

        if let replyTo = envelope.replyTo, let waiting = pendingReplies.removeValue(forKey: replyTo) {
            if envelope.type == .serverError,
               let serverErr = try? envelope.payload.decodeModel(ServerErrorPayload.self) {
                waiting.resume(throwing: ShionWebSocketError.serverError(serverErr))
            } else {
                waiting.resume(returning: envelope)
            }
        }

        for continuation in envelopeContinuations.values {
            continuation.yield(envelope)
        }
    }

    private func scheduleReconnectLoop() {
        guard reconnectTask == nil, !isManuallyStopped, reconnectPolicy.enabled else { return }
        transitionState(to: .reconnecting)

        reconnectTask = Task {
            var attempt = 1
            while !Task.isCancelled && !self.isManuallyStopped {
                if let maxAttempts = self.reconnectPolicy.maxAttempts, attempt > maxAttempts {
                    self.reconnectTask = nil
                    self.transitionState(to: .disconnected)
                    return
                }

                let delay = self.reconnectPolicy.delaySeconds(forAttempt: attempt)
                let nanos = UInt64(delay * 1_000_000_000)
                do {
                    try await Task.sleep(nanoseconds: nanos)
                } catch {
                    return
                }

                guard !Task.isCancelled && !self.isManuallyStopped else { return }

                do {
                    try await self.openSocketAndSendHello()
                    self.reconnectTask = nil
                    return
                } catch {
                    attempt += 1
                }
            }
        }
    }

    private func tearDownActiveSocket() async {
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        let previousConnection = activeConnection
        activeConnection = nil
        activeConnectionId = nil
        if let previousConnection {
            await previousConnection.close()
        }
    }

    private func encodeEnvelope(_ envelope: ClientEnvelope) throws -> String {
        let data: Data
        do {
            data = try JSONEncoder().encode(envelope)
        } catch {
            throw ShionWebSocketError.encodingFailed(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ShionWebSocketError.encodingFailed("UTF-8 string conversion failed")
        }
        return text
    }

    private func transitionState(to newState: ShionConnectionState) {
        guard connectionState != newState else { return }
        connectionState = newState
        for continuation in stateContinuations.values {
            continuation.yield(newState)
        }
    }

    private func failPendingReply(id: String, error: any Error) {
        if let continuation = pendingReplies.removeValue(forKey: id) {
            continuation.resume(throwing: error)
        }
    }

    private func failAllPendingReplies(with error: any Error) {
        let waiting = pendingReplies
        pendingReplies.removeAll()
        for (_, continuation) in waiting {
            continuation.resume(throwing: error)
        }
    }

    private func removeEnvelopeContinuation(id: UUID) {
        envelopeContinuations.removeValue(forKey: id)
    }

    private func removeStateContinuation(id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }
}
