import Foundation
import TUSKit
import ShionProtocol

// Service credentials must remain on the configured origin. In particular,
// return a Cloudflare login redirect to the UI rather than following it.
final class ShionRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    static let sharedSession = session()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: ShionRedirectPolicy(), delegateQueue: nil)
    }
}
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum ShionRESTError: Error, Sendable, Equatable, LocalizedError {
    case invalidResponse, httpStatus(Int, body: String), fileNotFound(String), uploadFailed(String), decodingFailed(String)
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "Received non-HTTP response."
        case .httpStatus(let c, _): "HTTP \(c)"
        case .fileNotFound(let p): "File not found: \(p)"
        case .uploadFailed(let d): "TUS upload failed: \(d)"
        case .decodingFailed(let d): "Decode failed: \(d)"
        }
    }
}

public protocol ShionHTTPExecuting: Sendable {
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse)
    func download(_ request: URLRequest, to destinationURL: URL) async throws -> HTTPURLResponse
}

extension ShionHTTPExecuting {
    public func download(_ request: URLRequest, to destinationURL: URL) async throws -> HTTPURLResponse {
        let (data, response) = try await execute(request, bodyData: nil)
        if response.statusCode == 304 { return response }
        guard (200..<300).contains(response.statusCode) else {
            throw ShionRESTError.httpStatus(response.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        try data.write(to: destinationURL, options: .atomic)
        return response
    }
}

public struct URLSessionHTTPExecutor: ShionHTTPExecuting, Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) {
        self.session = session ?? ShionRedirectPolicy.sharedSession
    }
    public func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await (bodyData != nil ? session.upload(for: request, from: bodyData!) : session.data(for: request))
        guard let http = resp as? HTTPURLResponse else { throw ShionRESTError.invalidResponse }
        return (data, http)
    }
    public func download(_ request: URLRequest, to destinationURL: URL) async throws -> HTTPURLResponse {
        let (tempURL, resp) = try await session.download(for: request)
        guard let http = resp as? HTTPURLResponse else { throw ShionRESTError.invalidResponse }
        if http.statusCode == 304 { return http }
        guard (200..<300).contains(http.statusCode) else {
            let errBody = (try? String(contentsOf: tempURL, encoding: .utf8)) ?? ""
            throw ShionRESTError.httpStatus(http.statusCode, body: errBody)
        }
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        }
        return http
    }
}

public struct UploadProgress: Sendable, Equatable {
    public let uploadId: String, bytesSent: Int, totalBytes: Int
    public init(uploadId: String, bytesSent: Int, totalBytes: Int) {
        self.uploadId = uploadId; self.bytesSent = bytesSent; self.totalBytes = totalBytes
    }
    public var fractionCompleted: Double { totalBytes > 0 ? min(1.0, Double(bytesSent) / Double(totalBytes)) : 1.0 }
}

public protocol ShionTUSUploading: Sendable {
    func uploadFile(at fileURL: URL, config: ShionEndpointConfig, mimeType: String, sourceHint: AttachmentRefSourceHint?, onProgress: (@Sendable (UploadProgress) -> Void)?) async throws -> AttachmentRef
}

/// Resumable uploader backed by `TUSKit` (`TUSClient` on `/api/v1/uploads` with App Group storage & Zero-Trust headers).
public struct TUSKitFileUploader: ShionTUSUploading, Sendable {
    public let storageDirectory: URL?
    public let chunkSize: Int

    public init(storageDirectory: URL? = nil, chunkSize: Int = ShionEndpointConfig.defaultTusChunkSizeBytes) {
        self.storageDirectory = storageDirectory; self.chunkSize = chunkSize
    }

    public func uploadFile(at fileURL: URL, config: ShionEndpointConfig, mimeType: String, sourceHint: AttachmentRefSourceHint?, onProgress: (@Sendable (UploadProgress) -> Void)?) async throws -> AttachmentRef {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { throw ShionRESTError.fileNotFound(fileURL.path) }
        let size = ((try FileManager.default.attributesOfItem(atPath: fileURL.path))[.size] as? NSNumber)?.intValue ?? 0
        let filename = fileURL.lastPathComponent.isEmpty ? "upload.bin" : fileURL.lastPathComponent
        let sha256 = Self.computeSHA256(of: fileURL)

        let dir = (storageDirectory ?? ShionEndpointConfig.sharedContainerURL().appendingPathComponent("Library/Caches/TUSUploads", isDirectory: true))
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let client = try TUSClient(server: config.tusUploadsURL(), storageDirectory: dir, session: ShionRedirectPolicy.session(), chunkSize: chunkSize)
        var meta: [String: String] = ["filename": filename, "mimeType": mimeType]
        if let sha256 { meta["sha256"] = sha256 }
        if let sourceHint { meta["sourceHint"] = sourceHint.rawValue }

        let bridge = TUSDelegateBridge(totalBytes: size, onProgress: onProgress)
        bridge.retain(client)
        client.delegate = bridge
        defer {
            bridge.releaseClient(resetting: true)
            try? client.reset()
            try? FileManager.default.removeItem(at: dir)
        }
        let completed: TUSDelegateBridge.UploadCompletion = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                bridge.attach(cont)
                do {
                    let uploadId = try client.uploadFileAt(filePath: fileURL, customHeaders: config.authHeaders(), context: meta)
                    bridge.setTarget(uploadId)
                } catch {
                    bridge.fail(error)
                }
            }
        } onCancel: {
            bridge.cancel()
        }
        let remoteId = Self.resolveAttachmentId(uploadedURL: completed.url, responseHeaders: completed.headers)
        return AttachmentRef(attachmentId: remoteId, filename: filename, mimeType: mimeType, sizeBytes: size, sha256: sha256, sourceHint: sourceHint)
    }

    public static func resolveAttachmentId(uploadedURL: URL, responseHeaders: [String: String]?) -> String {
        if let headers = responseHeaders {
            for (key, rawValue) in headers where key.caseInsensitiveCompare("x-shion-file-id") == .orderedSame {
                let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        let rawLast = uploadedURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawLast.hasPrefix("lib_"), rawLast.count > 4 {
            return rawLast
        }
        let sanitized = rawLast.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "", options: .regularExpression)
        if !sanitized.isEmpty {
            return "lib_\(sanitized.prefix(16))"
        }
        return "att-\(UUID().uuidString.lowercased())"
    }

    public static func computeSHA256(of fileURL: URL) -> String? {
        #if canImport(CryptoKit)
        guard let h = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let block = try? h.read(upToCount: 512 * 1024), !block.isEmpty { hasher.update(data: block) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        return nil
        #endif
    }
}

private final class TUSDelegateBridge: TUSClientDelegate, @unchecked Sendable {
    typealias UploadCompletion = (url: URL, headers: [String: String]?)

    private let lock = NSLock()
    private let totalBytes: Int
    private let onProgress: (@Sendable (UploadProgress) -> Void)?
    private var targetId: UUID?
    private var retainedClient: TUSClient?
    private var cont: CheckedContinuation<UploadCompletion, any Error>?
    private var terminalResult: Result<UploadCompletion, any Error>?

    init(totalBytes: Int, onProgress: (@Sendable (UploadProgress) -> Void)?) {
        self.totalBytes = totalBytes
        self.onProgress = onProgress
    }

    func retain(_ client: TUSClient) {
        lock.withLock { retainedClient = client }
    }

    func releaseClient(resetting: Bool = true) {
        let client = lock.withLock { () -> TUSClient? in
            defer { retainedClient = nil }
            return retainedClient
        }
        if resetting { try? client?.reset() }
    }

    func attach(_ c: CheckedContinuation<UploadCompletion, any Error>) {
        let immediate = lock.withLock { () -> Result<UploadCompletion, any Error>? in
            if let terminalResult {
                return terminalResult
            }
            cont = c
            return nil
        }
        if let immediate {
            c.resume(with: immediate)
        }
    }

    func setTarget(_ id: UUID) { lock.withLock { targetId = id } }

    func cancel() {
        fail(CancellationError(), resetClient: true)
    }

    func fail(_ error: any Error, resetClient: Bool = false) {
        let mappedError: any Error = (error is CancellationError)
            ? error
            : ShionRESTError.uploadFailed(error.localizedDescription)
        let (c, clientToReset) = lock.withLock { () -> (CheckedContinuation<UploadCompletion, any Error>?, TUSClient?) in
            if terminalResult == nil {
                terminalResult = .failure(mappedError)
            }
            let currentCont = cont
            let currentClient = retainedClient
            cont = nil
            retainedClient = nil
            return (currentCont, resetClient ? currentClient : nil)
        }
        if let clientToReset { try? clientToReset.reset() }
        c?.resume(throwing: mappedError)
    }

    func didStartUpload(id: UUID, context: [String: String]?, client: TUSClient) {}
    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient) {
        complete(id: id, url: url, responseHeaders: nil)
    }
    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient, responseHeaders: [String: String]?) {
        complete(id: id, url: url, responseHeaders: responseHeaders)
    }
    func uploadFailed(id: UUID, error: any Error, context: [String: String]?, client: TUSClient) { fail(error) }
    func fileError(error: TUSClientError, client: TUSClient) { fail(error) }
    func totalProgress(bytesUploaded: Int, totalBytes: Int, client: TUSClient) {}
    func progressFor(id: UUID, context: [String: String]?, bytesUploaded: Int, totalBytes: Int, client: TUSClient) {
        onProgress?(UploadProgress(uploadId: id.uuidString, bytesSent: bytesUploaded, totalBytes: max(totalBytes, self.totalBytes)))
    }

    private func complete(id: UUID, url: URL, responseHeaders: [String: String]?) {
        let c = lock.withLock { () -> CheckedContinuation<UploadCompletion, any Error>? in
            guard targetId == nil || targetId == id else { return nil }
            guard terminalResult == nil else { return nil }
            let val: UploadCompletion = (url: url, headers: responseHeaders)
            terminalResult = .success(val)
            let currentCont = cont
            cont = nil
            retainedClient = nil
            return currentCont
        }
        guard c != nil else { return }
        onProgress?(UploadProgress(uploadId: id.uuidString, bytesSent: totalBytes, totalBytes: totalBytes))
        c?.resume(returning: (url: url, headers: responseHeaders))
    }
}

private struct CardResolveResponse: Decodable {
    let ok: Bool?
    let card: ShionCard?
}

private struct AuditUndoResponse: Decodable {
    let ok: Bool?
    let audit: SilentAuditEntry?
}

public struct ShionRESTClient: Sendable {
    public let config: ShionEndpointConfig
    public let executor: any ShionHTTPExecuting
    public let tusUploader: any ShionTUSUploading

    public init(config: ShionEndpointConfig, executor: any ShionHTTPExecuting = URLSessionHTTPExecutor(), tusUploader: any ShionTUSUploading = TUSKitFileUploader()) {
        self.config = config; self.executor = executor; self.tusUploader = tusUploader
    }

    public func request<Response: Decodable>(_ type: Response.Type, url: URL, method: String = "GET", body: (any Encodable)? = nil) async throws -> Response {
        let req = config.authenticatedRequest(url: url, method: method, contentType: body != nil ? "application/json" : nil)
        let bodyData = try body.map { try JSONEncoder().encode(AnyEncodableBox($0)) }
        let (data, resp) = try await executor.execute(req, bodyData: bodyData)
        guard (200..<300).contains(resp.statusCode) else { throw ShionRESTError.httpStatus(resp.statusCode, body: String(data: data, encoding: .utf8) ?? "") }
        do { return try JSONDecoder().decode(Response.self, from: data) }
        catch { throw ShionRESTError.decodingFailed(error.localizedDescription) }
    }

    public func fetchBootstrap() async throws -> BootstrapSnapshotResponse {
        try await request(BootstrapSnapshotResponse.self, url: config.bootstrapURL())
    }

    public func fetchThreadEntries(threadId: String, branchId: String? = nil) async throws -> ThreadEntriesResponse {
        try await request(ThreadEntriesResponse.self, url: config.threadEntriesURL(threadId: threadId, branchId: branchId))
    }

    public func fetchModelCatalog(force: Bool) async throws -> ModelCatalog {
        let url = config.baseURL.appendingPathComponent("api/v1/models")
            .appending(queryItems: [URLQueryItem(name: "refresh", value: force ? "true" : "false")])
        return try await request(ModelCatalog.self, url: url)
    }

    public func resolveContext(_ input: ContextRouteRequest) async throws -> ContextRoute {
        let url = config.baseURL.appendingPathComponent("api/v1/threads/resolve")
        return try await request(ContextRoute.self, url: url, method: "POST", body: input)
    }

    public func updateWorkspace(threadId: String, edit: ThreadWorkspaceEdit) async throws -> ThreadSummary {
        let url = config.baseURL.appendingPathComponent("api/v1/threads")
            .appendingPathComponent(threadId).appendingPathComponent("workspace")
        return try await request(ThreadSummary.self, url: url, method: "POST", body: edit)
    }

    public func updateContext(threadId: String, change: ContextChange) async throws -> ThreadSummary {
        let url = config.baseURL.appendingPathComponent("api/v1/threads")
            .appendingPathComponent(threadId).appendingPathComponent("context")
        return try await request(ThreadSummary.self, url: url, method: "POST", body: change)
    }

    public func discover(query: String, current: ThreadLocation? = nil, discussionsOnly: Bool = false) async throws -> [ContextPreview] {
        let url = config.baseURL.appendingPathComponent("api/v1/threads/discover")
        return try await request([ContextPreview].self, url: url, method: "POST",
            body: ContextDiscoveryRequest(query: query, current: current, discussionsOnly: discussionsOnly))
    }

    public func findDiscussions(in location: ThreadLocation, query: String) async throws -> [ContextPreview] {
        let url = config.baseURL.appendingPathComponent("api/v1/threads")
            .appendingPathComponent(location.threadId).appendingPathComponent("context/search")
        return try await request([ContextPreview].self, url: url, method: "POST",
                                 body: ContextSearchRequest(branchId: location.branchId, query: query))
    }

    public func readContext(in location: ThreadLocation, reference: ContextReference) async throws -> ContextPreview {
        let url = config.baseURL.appendingPathComponent("api/v1/threads")
            .appendingPathComponent(location.threadId).appendingPathComponent("context/read")
        return try await request(ContextPreview.self, url: url, method: "POST",
                                 body: ContextReadRequest(branchId: location.branchId, reference: reference))
    }

    public func facts(on day: String? = nil) async throws -> [PersonalFact] {
        var url = config.baseURL.appendingPathComponent("api/v1/facts")
        if let day { url.append(queryItems: [URLQueryItem(name: "on", value: day)]) }
        return try await request([PersonalFact].self, url: url)
    }

    public func saveFact(_ update: FactUpdate) async throws -> PersonalFact {
        try await request(PersonalFact.self, url: config.baseURL.appendingPathComponent("api/v1/facts"), method: "POST", body: update)
    }

    private struct MemoryAcknowledgement: Decodable { let ok: Bool }

    public func removeFact(_ fact: PersonalFact) async throws {
        var url = config.baseURL.appendingPathComponent("api/v1/facts").appendingPathComponent(fact.factId)
        url.append(queryItems: [URLQueryItem(name: "revision", value: String(fact.revision))])
        guard try await request(MemoryAcknowledgement.self, url: url, method: "DELETE").ok else { throw ShionRESTError.invalidResponse }
    }

    public func excludeMemory(_ id: String) async throws {
        let url = config.baseURL.appendingPathComponent("api/v1/facts/exclude")
        guard try await request(MemoryAcknowledgement.self, url: url, method: "POST",
                                body: MemoryExclusion(memoryId: id)).ok else { throw ShionRESTError.invalidResponse }
    }

    @discardableResult
    public func resolveCard(_ payload: CardResolvePayload) async throws -> ShionCard? {
        let (data, resp) = try await executor.execute(config.authenticatedRequest(url: config.cardResolveURL(cardId: payload.cardId), method: "POST"), bodyData: try JSONEncoder().encode(payload))
        guard (200..<300).contains(resp.statusCode) else { throw ShionRESTError.httpStatus(resp.statusCode, body: String(data: data, encoding: .utf8) ?? "") }
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(CardResolveResponse.self, from: data), let card = wrapped.card {
            return card
        }
        return try? decoder.decode(ShionCard.self, from: data)
    }

    @discardableResult
    public func undoSilentAction(_ payload: AuditUndoPayload) async throws -> SilentAuditEntry? {
        let (data, resp) = try await executor.execute(config.authenticatedRequest(url: config.auditUndoURL(auditId: payload.auditId), method: "POST"), bodyData: try JSONEncoder().encode(payload))
        guard (200..<300).contains(resp.statusCode) else { throw ShionRESTError.httpStatus(resp.statusCode, body: String(data: data, encoding: .utf8) ?? "") }
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(AuditUndoResponse.self, from: data), let audit = wrapped.audit {
            return audit
        }
        return try? decoder.decode(SilentAuditEntry.self, from: data)
    }

    public func uploadFile(fileURL: URL, mimeType: String? = nil, sourceHint: AttachmentRefSourceHint? = nil, onProgress: (@Sendable (UploadProgress) -> Void)? = nil) async throws -> AttachmentRef {
        try await tusUploader.uploadFile(at: fileURL, config: config, mimeType: mimeType ?? Self.inferMimeType(forFilename: fileURL.lastPathComponent), sourceHint: sourceHint, onProgress: onProgress)
    }

    public static func inferMimeType(forFilename filename: String) -> String {
        switch (filename as NSString).pathExtension.lowercased() {
        case "m4a": "audio/mp4"
        case "mp3": "audio/mpeg"
        case "wav": "audio/wav"
        case "aac": "audio/aac"
        case "pdf": "application/pdf"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "heic": "image/heic"
        case "md", "markdown": "text/markdown"
        case "txt": "text/plain"
        case "json": "application/json"
        case "csv": "text/csv"
        case "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        default: "application/octet-stream"
        }
    }
}

private struct AnyEncodableBox: Encodable {
    private let run: (Encoder) throws -> Void
    init(_ w: any Encodable) { self.run = w.encode(to:) }
    func encode(to encoder: Encoder) throws { try run(encoder) }
}
