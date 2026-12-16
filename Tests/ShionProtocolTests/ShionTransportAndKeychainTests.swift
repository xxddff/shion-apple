import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

/// Thread-safe mock HTTP executor capturing chunked upload and background REST requests offline.
private final class MockHTTPExecutor: ShionHTTPExecuting, @unchecked Sendable {
    struct RecordedRequest: Sendable {
        let request: URLRequest
        let bodyData: Data?
    }

    private let lock = NSLock()
    private var recorded: [RecordedRequest] = []
    private let handler: @Sendable (URLRequest, Data?) throws -> (Data, HTTPURLResponse)

    init(handler: @escaping @Sendable (URLRequest, Data?) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        appendRecord(request, bodyData: bodyData)
        return try handler(request, bodyData)
    }

    private func appendRecord(_ request: URLRequest, bodyData: Data?) {
        lock.withLock {
            recorded.append(RecordedRequest(request: request, bodyData: bodyData))
        }
    }

    func requests() -> [RecordedRequest] {
        lock.withLock {
            recorded
        }
    }
}

/// Actor-based mock WebSocket connection & transport for testing handshake, cursor catch-up, and `replyTo` correlation.
private actor MockWebSocketConnection: ShionWebSocketConnection {
    private var sentFrames: [String] = []
    private var inboundQueue: [Result<String, any Error>] = []
    private var waiters: [CheckedContinuation<String, any Error>] = []
    private(set) var isClosed: Bool = false

    func sendText(_ text: String) async throws {
        if isClosed {
            throw ShionWebSocketError.connectionClosed
        }
        sentFrames.append(text)
    }

    func receiveText() async throws -> String {
        if !inboundQueue.isEmpty {
            return try inboundQueue.removeFirst().get()
        }
        if isClosed {
            throw ShionWebSocketError.connectionClosed
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func pushServerEnvelope(_ envelope: ServerEnvelope) throws {
        let data = try JSONEncoder().encode(envelope)
        let text = String(data: data, encoding: .utf8) ?? ""
        if !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            waiter.resume(returning: text)
        } else {
            inboundQueue.append(.success(text))
        }
    }

    func recordedOutboundEnvelopes() throws -> [ClientEnvelope] {
        try sentFrames.map { raw in
            let data = Data(raw.utf8)
            return try JSONDecoder().decode(ClientEnvelope.self, from: data)
        }
    }

    func sendPing() async throws {}

    func close() async {
        isClosed = true
        let activeWaiters = waiters
        waiters.removeAll()
        for waiter in activeWaiters {
            waiter.resume(throwing: ShionWebSocketError.connectionClosed)
        }
    }
}

private actor MockWebSocketTransport: ShionWebSocketTransport {
    private(set) var lastUpgradeRequest: URLRequest?
    let connection = MockWebSocketConnection()

    func connect(request: URLRequest) async throws -> any ShionWebSocketConnection {
        lastUpgradeRequest = request
        return connection
    }
}

final class ShionTransportAndKeychainTests: XCTestCase {
    func testInMemoryKeychainSharedAppGroupRoundtrip() throws {
        let sharedBackend = InMemoryKeychainBackend()
        let mainAppKeychain = ShionKeychainStore(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "group.org.shion.shared",
            backend: sharedBackend
        )
        let shareExtensionKeychain = ShionKeychainStore(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "group.org.shion.shared",
            backend: sharedBackend
        )
        let unrelatedGroupKeychain = ShionKeychainStore(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "group.org.other.isolated",
            backend: sharedBackend
        )

        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "cf-client-id.access",
            cfAccessClientSecret: "cf-client-secret-token",
            deviceBearerToken: "device-bearer-xyz"
        )

        try mainAppKeychain.saveEndpointConfig(config)
        try mainAppKeychain.saveLastEventCursor("cur_888")
        try mainAppKeychain.saveApnsDeviceToken("aabbccddeeff")
        let deviceId = try mainAppKeychain.loadOrCreateDeviceId()

        // Share & Notification Extensions sharing the App Group read identical credentials.
        XCTAssertEqual(try shareExtensionKeychain.loadEndpointConfig(), config)
        XCTAssertEqual(try shareExtensionKeychain.loadLastEventCursor(), "cur_888")
        XCTAssertEqual(try shareExtensionKeychain.loadApnsDeviceToken(), "aabbccddeeff")
        XCTAssertEqual(try shareExtensionKeychain.loadOrCreateDeviceId(), deviceId)

        // Different App Group cannot read credentials.
        XCTAssertNil(try unrelatedGroupKeychain.loadEndpointConfig())

        try mainAppKeychain.deleteEndpointConfig()
        XCTAssertNil(try shareExtensionKeychain.loadEndpointConfig())
    }

    func test16MBChunkPlanningBoundaries() throws {
        let sixteenMB = 16 * 1024 * 1024
        XCTAssertEqual(ShionRESTClient.defaultChunkSize, sixteenMB)
        XCTAssertEqual(ShionEndpointConfig.defaultChunkSizeBytes, sixteenMB)

        // Empty file -> 1 zero-length chunk.
        let emptyPlan = try UploadChunkDescriptor.planChunks(totalBytes: 0, chunkSize: sixteenMB, uploadId: "u-empty")
        XCTAssertEqual(emptyPlan.count, 1)
        XCTAssertEqual(emptyPlan[0].offsetBytes, 0)
        XCTAssertEqual(emptyPlan[0].lengthBytes, 0)

        // Exact 16 MB boundary -> 1 full chunk.
        let exactPlan = try UploadChunkDescriptor.planChunks(totalBytes: sixteenMB, chunkSize: sixteenMB, uploadId: "u-16m")
        XCTAssertEqual(exactPlan.count, 1)
        XCTAssertEqual(exactPlan[0].lengthBytes, sixteenMB)

        // 40 MB seminar audio file -> 3 chunks (16 MB + 16 MB + 8 MB), all safely < 100 MB Cloudflare cap.
        let fortyMB = 40 * 1024 * 1024
        let multiPlan = try UploadChunkDescriptor.planChunks(totalBytes: fortyMB, chunkSize: sixteenMB, uploadId: "u-40m")
        XCTAssertEqual(multiPlan.count, 3)
        XCTAssertEqual(multiPlan[0].offsetBytes, 0)
        XCTAssertEqual(multiPlan[0].lengthBytes, sixteenMB)
        XCTAssertEqual(multiPlan[1].offsetBytes, UInt64(sixteenMB))
        XCTAssertEqual(multiPlan[1].lengthBytes, sixteenMB)
        XCTAssertEqual(multiPlan[2].offsetBytes, UInt64(2 * sixteenMB))
        XCTAssertEqual(multiPlan[2].lengthBytes, 8 * 1024 * 1024)
        XCTAssertEqual(multiPlan.map(\.lengthBytes).reduce(0, +), fortyMB)
    }

    func testCryptoKitSHA256AndChunkedFileUploadVerification() async throws {
        // Verify standard NIST SHA-256 vectors.
        XCTAssertEqual(
            ShionCrypto.sha256Hex(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            ShionCrypto.sha256Hex(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )

        // Create a temporary payload file and slice it across 3 chunks to verify end-to-end streaming reassembly.
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("shion-test-recording-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var originalData = Data(capacity: 250_000)
        for i in 0..<250_000 {
            originalData.append(UInt8((i * 31 + 7) & 0xff))
        }
        try originalData.write(to: fileURL, options: .atomic)

        let expectedFullSha = ShionCrypto.sha256Hex(of: originalData)
        let (streamedSha, streamedSize) = try ShionCrypto.sha256Hex(ofFileAt: fileURL, bufferSize: 16_384)
        XCTAssertEqual(streamedSha, expectedFullSha)
        XCTAssertEqual(streamedSize, originalData.count)

        let reassembledBox = ReassemblyBuffer()
        let executor = MockHTTPExecutor { request, body in
            let chunkBytes = body ?? Data()
            let chunkHeaderSha = request.value(forHTTPHeaderField: "X-Shion-Chunk-Sha256")
            XCTAssertEqual(chunkHeaderSha, ShionCrypto.sha256Hex(of: chunkBytes))
            reassembledBox.append(chunkBytes)

            let idx = Int(request.value(forHTTPHeaderField: "X-Shion-Chunk-Index") ?? "0") ?? 0
            let total = Int(request.value(forHTTPHeaderField: "X-Shion-Total-Chunks") ?? "1") ?? 1
            let responseObj: [String: Any]
            if idx + 1 == total {
                responseObj = [
                    "attachment_id": "att-verified-001",
                    "sha256": expectedFullSha
                ]
            } else {
                responseObj = ["ok": true]
            }
            let data = try JSONSerialization.data(withJSONObject: responseObj)
            let url = try XCTUnwrap(request.url)
            let http = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
            return (data, http)
        }

        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "cf-id",
            cfAccessClientSecret: "cf-secret",
            deviceBearerToken: "bearer-123"
        )
        let restClient = ShionRESTClient(config: config, executor: executor)
        let progressTracker = ProgressRecorder()

        let attachment = try await restClient.uploadFileChunked(
            fileURL: fileURL,
            sourceHint: .voiceMemo,
            chunkSize: 100_000
        ) { progress in
            progressTracker.record(progress)
        }

        XCTAssertEqual(attachment.attachmentId, "att-verified-001")
        XCTAssertEqual(attachment.mimeType, "audio/mp4")
        XCTAssertEqual(attachment.sizeBytes, 250_000)
        XCTAssertEqual(attachment.sha256, expectedFullSha)
        XCTAssertEqual(attachment.sourceHint, .voiceMemo)
        XCTAssertEqual(reassembledBox.data(), originalData)

        let recordedRequests = executor.requests()
        XCTAssertEqual(recordedRequests.count, 3)
        XCTAssertEqual(recordedRequests[0].request.value(forHTTPHeaderField: "CF-Access-Client-Id"), "cf-id")
        XCTAssertEqual(recordedRequests[0].request.value(forHTTPHeaderField: "CF-Access-Client-Secret"), "cf-secret")
        XCTAssertEqual(recordedRequests[0].request.value(forHTTPHeaderField: "Authorization"), "Bearer bearer-123")
        XCTAssertEqual(recordedRequests[0].request.value(forHTTPHeaderField: "X-Shion-Total-Chunks"), "3")

        let snapshots = progressTracker.snapshots()
        XCTAssertEqual(snapshots.count, 3)
        XCTAssertEqual(snapshots.last?.fractionCompleted, 1.0)
    }

    func testWebSocketHandshakeCursorAndReplyCorrelation() async throws {
        let policy = ShionReconnectPolicy(initialDelaySeconds: 1.0, maxDelaySeconds: 10.0, multiplier: 2.0)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 1), 1.0)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 2), 2.0)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 3), 4.0)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 5), 10.0)

        let transport = MockWebSocketTransport()
        let keychain = ShionKeychainStore.inMemory()
        try keychain.saveLastEventCursor("cur_resume_42")

        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "ws-cf-id",
            cfAccessClientSecret: "ws-cf-secret"
        )
        let metadata = ShionClientMetadata(
            deviceId: "mac-test-01",
            platform: .macos,
            appVersion: "1.0.0"
        )
        let client = ShionWebSocketClient(
            config: config,
            metadata: metadata,
            keychainStore: keychain,
            reconnectPolicy: .disabled,
            transport: transport
        )

        try await client.connect()
        let rawUpgradeReq = await transport.lastUpgradeRequest
        let upgradeReq = try XCTUnwrap(rawUpgradeReq)
        XCTAssertEqual(upgradeReq.url?.absoluteString, "wss://shion.example.org/api/v1/ws")
        XCTAssertEqual(upgradeReq.value(forHTTPHeaderField: "CF-Access-Client-Id"), "ws-cf-id")

        let outbound = try await transport.connection.recordedOutboundEnvelopes()
        XCTAssertEqual(outbound.count, 1)
        XCTAssertEqual(outbound[0].type, .clientHello)
        let hello = try outbound[0].payload.decodeModel(ClientHelloPayload.self)
        XCTAssertEqual(hello.lastEventCursor, "cur_resume_42")
        XCTAssertEqual(hello.deviceId, "mac-test-01")

        // Verify request/reply correlation via `replyTo`.
        async let responseEnvelope = client.request(
            type: .threadAbort,
            payload: ThreadAbortPayload(threadId: "thr-1"),
            id: "req-corr-77",
            timeoutSeconds: 5.0
        )

        // Push correlated server reply once the outbound request has been queued.
        try await Task.sleep(nanoseconds: 30_000_000)
        let presencePayload = ServerPresencePayload(presence: .idle, statusLine: "Aborted")
        try await transport.connection.pushServerEnvelope(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_resume_43",
                replyTo: "req-corr-77",
                timestamp: "2026-12-16T12:00:00Z",
                type: .serverPresence,
                payload: try ShionJSONValue.encodeModel(presencePayload)
            )
        )

        let correlated = try await responseEnvelope
        XCTAssertEqual(correlated.replyTo, "req-corr-77")
        let updatedCursor = await client.currentCursor()
        XCTAssertEqual(updatedCursor, "cur_resume_43")
        XCTAssertEqual(try keychain.loadLastEventCursor(), "cur_resume_43")

        await client.disconnect()
    }
}

private final class ReassemblyBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    func data() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UploadProgress] = []

    func record(_ progress: UploadProgress) {
        lock.lock()
        items.append(progress)
        lock.unlock()
    }

    func snapshots() -> [UploadProgress] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
