import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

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
        lock.withLock { recorded.append(RecordedRequest(request: request, bodyData: bodyData)) }
        return try handler(request, bodyData)
    }

    func requests() -> [RecordedRequest] { lock.withLock { recorded } }
}

private final class MockTUSUploader: ShionTUSUploading, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var lastHeaders: [String: String] = [:]
    private(set) var lastUploadsURL: URL?

    func uploadFile(
        at fileURL: URL,
        config: ShionEndpointConfig,
        mimeType: String,
        sourceHint: AttachmentRefSourceHint?,
        onProgress: (@Sendable (UploadProgress) -> Void)?
    ) async throws -> AttachmentRef {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ShionRESTError.fileNotFound(fileURL.path)
        }
        let size = ((try FileManager.default.attributesOfItem(atPath: fileURL.path))[.size] as? NSNumber)?.intValue ?? 0
        let sha = TUSKitFileUploader.computeSHA256(of: fileURL)
        lock.withLock {
            lastHeaders = config.authHeaders()
            lastUploadsURL = config.tusUploadsURL()
        }
        onProgress?(UploadProgress(uploadId: "tus-1", bytesSent: size / 2, totalBytes: size))
        onProgress?(UploadProgress(uploadId: "tus-1", bytesSent: size, totalBytes: size))
        return AttachmentRef(
            attachmentId: "att-tus-001",
            filename: fileURL.lastPathComponent,
            mimeType: mimeType,
            sizeBytes: size,
            sha256: sha,
            sourceHint: sourceHint
        )
    }
}

private actor MockWebSocketConnection: ShionWebSocketConnection {
    private var sentFrames: [String] = []
    private var inboundQueue: [Result<String, any Error>] = []
    private var waiters: [CheckedContinuation<String, any Error>] = []
    private(set) var isClosed = false

    func sendText(_ text: String) async throws {
        if isClosed { throw ShionWebSocketError.connectionClosed }
        sentFrames.append(text)
    }

    func receiveText() async throws -> String {
        if !inboundQueue.isEmpty { return try inboundQueue.removeFirst().get() }
        if isClosed { throw ShionWebSocketError.connectionClosed }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func pushServerEnvelope(_ envelope: ServerEnvelope) throws {
        let text = String(data: try JSONEncoder().encode(envelope), encoding: .utf8) ?? ""
        if !waiters.isEmpty { waiters.removeFirst().resume(returning: text) }
        else { inboundQueue.append(.success(text)) }
    }

    func recordedOutboundEnvelopes() throws -> [ClientEnvelope] {
        try sentFrames.map { try JSONDecoder().decode(ClientEnvelope.self, from: Data($0.utf8)) }
    }

    func sendPing() async throws {}

    func close() async {
        isClosed = true
        let active = waiters; waiters.removeAll()
        for w in active { w.resume(throwing: ShionWebSocketError.connectionClosed) }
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
    func testValetKeychainSharedAppGroupIsolationAndUnsignedFallback() throws {
        let sharedStorage = InMemoryKeychainStorage()
        let mainAppKeychain = ShionKeychainStore.inMemory(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "group.org.shion.shared",
            storage: sharedStorage
        )
        let shareExtensionKeychain = ShionKeychainStore.inMemory(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "org.shion.shared",
            storage: sharedStorage
        )
        let isolatedKeychain = ShionKeychainStore.inMemory(
            service: ShionEndpointConfig.defaultKeychainService,
            accessGroup: "group.org.other.isolated",
            storage: sharedStorage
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

        XCTAssertEqual(try shareExtensionKeychain.loadEndpointConfig(), config)
        XCTAssertEqual(try shareExtensionKeychain.loadLastEventCursor(), "cur_888")
        XCTAssertEqual(try shareExtensionKeychain.loadApnsDeviceToken(), "aabbccddeeff")
        XCTAssertEqual(try shareExtensionKeychain.loadOrCreateDeviceId(), deviceId)
        XCTAssertNil(try isolatedKeychain.loadEndpointConfig())

        try mainAppKeychain.deleteEndpointConfig()
        XCTAssertNil(try shareExtensionKeychain.loadEndpointConfig())

        // Verify live Valet-backed store falls back gracefully when unsigned in CI tests.
        let unsignedValetStore = ShionKeychainStore(
            service: "org.shion.tests.valet.\(UUID().uuidString)",
            accessGroup: ShionEndpointConfig.defaultAppGroupName
        )
        try unsignedValetStore.saveEndpointConfig(config)
        XCTAssertEqual(try unsignedValetStore.loadEndpointConfig(), config)
        try unsignedValetStore.deleteEndpointConfig()
        XCTAssertNil(try unsignedValetStore.loadEndpointConfig())
    }

    func testTypedRESTBootstrapTUSUploadAndSHA256Verification() async throws {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("shion-abc-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data("abc".utf8).write(to: fileURL, options: .atomic)

        XCTAssertEqual(
            TUSKitFileUploader.computeSHA256(of: fileURL),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )

        let expectedBootstrap = BootstrapSnapshotResponse(
            welcome: ServerWelcomePayload(
                presence: .idle,
                pendingCardCount: 0,
                activeWatchCount: 0,
                models: [ModelSlotStatus(slotId: .auto, displayName: "Auto", provider: .openaiAcp, available: true)]
            ),
            threads: [],
            insights: [],
            libraryFiles: [],
            audits: [],
            cards: [],
            watches: [],
            extensionPanels: []
        )

        let executor = MockHTTPExecutor { request, _ in
            let data = try JSONEncoder().encode(expectedBootstrap)
            let http = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
            return (data, http)
        }
        let tus = MockTUSUploader()
        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "cf-id",
            cfAccessClientSecret: "cf-secret",
            deviceBearerToken: "bearer-123"
        )
        let rest = ShionRESTClient(config: config, executor: executor, tusUploader: tus)

        let bootstrap = try await rest.fetchBootstrap()
        XCTAssertEqual(bootstrap, expectedBootstrap)
        let req = try XCTUnwrap(executor.requests().first?.request)
        XCTAssertEqual(req.url?.absoluteString, "https://shion.example.org/api/v1/bootstrap")
        XCTAssertEqual(req.value(forHTTPHeaderField: "CF-Access-Client-Id"), "cf-id")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer bearer-123")

        let progressRecorder = ProgressRecorder()
        let attachment = try await rest.uploadFile(fileURL: fileURL, sourceHint: .voiceMemo) { progressRecorder.record($0) }
        XCTAssertEqual(attachment.attachmentId, "att-tus-001")
        XCTAssertEqual(attachment.mimeType, "audio/mp4")
        XCTAssertEqual(attachment.sourceHint, .voiceMemo)
        XCTAssertEqual(attachment.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(tus.lastUploadsURL?.absoluteString, "https://shion.example.org/api/v1/uploads")
        XCTAssertEqual(tus.lastHeaders["CF-Access-Client-Secret"], "cf-secret")
        XCTAssertEqual(progressRecorder.snapshots().last?.fractionCompleted, 1.0)
    }

    func testLibraryCacheETagValidationAndAudioStreamAuthOptions() async throws {
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("shion-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let pdfPayload = Data("%PDF-1.7 cached test".utf8)
        let executor = MockHTTPExecutor { request, _ in
            let url = try XCTUnwrap(request.url)
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-v1\"" {
                let notMod = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 304, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"etag-v1\""]))
                return (Data(), notMod)
            }
            let ok = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"etag-v1\""]))
            return (pdfPayload, ok)
        }

        let cache = ShionLibraryCache(cacheDirectory: cacheDir, executor: executor)
        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "cf-cache-id",
            deviceBearerToken: "tok-cache"
        )
        let itemV1 = LibraryFileItem(
            fileId: "file-pdf-1",
            filename: "Paper.pdf",
            relativePath: "research/Paper.pdf",
            mimeType: "application/pdf",
            sizeBytes: pdfPayload.count,
            etag: "\"etag-v1\"",
            mediaKind: .pdf,
            indexStatus: .indexed,
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:00:00Z"
        )

        // 1st call downloads and writes ETag sidecar.
        let localURL = try await cache.localFileURL(for: itemV1, config: config)
        XCTAssertEqual(try Data(contentsOf: localURL), pdfPayload)
        XCTAssertEqual(executor.requests().count, 1)

        // 2nd call with matching item.etag returns immediately without network roundtrip.
        let instantHit = try await cache.localFileURL(for: itemV1, config: config)
        XCTAssertEqual(instantHit, localURL)
        XCTAssertEqual(executor.requests().count, 1)

        // 3rd call without pre-known item.etag sends If-None-Match and honors 304 Not Modified.
        let itemUnknownETag = LibraryFileItem(
            fileId: "file-pdf-1",
            filename: "Paper.pdf",
            relativePath: "research/Paper.pdf",
            mimeType: "application/pdf",
            sizeBytes: pdfPayload.count,
            etag: nil,
            mediaKind: .pdf,
            indexStatus: .indexed,
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:00:00Z"
        )
        let revalidatedURL = try await cache.localFileURL(for: itemUnknownETag, config: config)
        XCTAssertEqual(revalidatedURL, localURL)
        XCTAssertEqual(executor.requests().count, 2)
        XCTAssertEqual(executor.requests()[1].request.value(forHTTPHeaderField: "If-None-Match"), "\"etag-v1\"")

        let assetOpts = ShionLibraryCache.audioStreamAssetOptions(config: config)
        let headers = try XCTUnwrap(assetOpts["AVURLAssetHTTPHeaderFieldsKey"] as? [String: String])
        XCTAssertEqual(headers["CF-Access-Client-Id"], "cf-cache-id")
        XCTAssertEqual(headers["Authorization"], "Bearer tok-cache")
    }

    func testWebSocketHandshakeCursorAndReplyCorrelation() async throws {
        let policy = ShionReconnectPolicy(initialDelaySeconds: 1.0, maxDelaySeconds: 10.0, multiplier: 2.0)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 1), 1.0)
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
        let client = ShionWebSocketClient(
            config: config,
            metadata: ShionClientMetadata(deviceId: "mac-test-01", platform: .macos, appVersion: "1.0.0"),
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
        XCTAssertEqual(outbound.first?.type, .clientHello)
        let hello = try XCTUnwrap(outbound.first).payload.decodeModel(ClientHelloPayload.self)
        XCTAssertEqual(hello.lastEventCursor, "cur_resume_42")

        async let responseEnvelope = client.request(
            type: .threadAbort,
            payload: ThreadAbortPayload(threadId: "thr-1"),
            id: "req-corr-77",
            timeoutSeconds: 5.0
        )

        try await Task.sleep(nanoseconds: 30_000_000)
        try await transport.connection.pushServerEnvelope(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_resume_43",
                replyTo: "req-corr-77",
                timestamp: "2026-12-19T12:00:00Z",
                type: .serverPresence,
                payload: try ShionJSONValue.encodeModel(ServerPresencePayload(presence: .idle, statusLine: "Aborted"))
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

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UploadProgress] = []
    func record(_ p: UploadProgress) { lock.withLock { items.append(p) } }
    func snapshots() -> [UploadProgress] { lock.withLock { items } }
}
