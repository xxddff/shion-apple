import Foundation
import TUSKit
import ShionProtocol
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum ShionRESTError: Error, Sendable, Equatable, LocalizedError {
    case invalidResponse, httpStatus(Int, body: String), fileNotFound(String), uploadFailed(String), decodingFailed(String)
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "Received non-HTTP response."
        case .httpStatus(let c, let b): "HTTP \(c): \(b)"
        case .fileNotFound(let p): "File not found: \(p)"
        case .uploadFailed(let d): "TUS upload failed: \(d)"
        case .decodingFailed(let d): "Decode failed: \(d)"
        }
    }
}

public protocol ShionHTTPExecuting: Sendable {
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPExecutor: ShionHTTPExecuting, Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) {
        if let session { self.session = session } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 60; cfg.timeoutIntervalForResource = 300
            self.session = URLSession(configuration: cfg)
        }
    }
    public func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await (bodyData != nil ? session.upload(for: request, from: bodyData!) : session.data(for: request))
        guard let http = resp as? HTTPURLResponse else { throw ShionRESTError.invalidResponse }
        return (data, http)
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

        let client = try TUSClient(server: config.tusUploadsURL(), storageDirectory: dir, session: URLSession(configuration: .ephemeral), chunkSize: chunkSize)
        var meta: [String: String] = ["filename": filename, "mimeType": mimeType]
        if let sha256 { meta["sha256"] = sha256 }
        if let sourceHint { meta["sourceHint"] = sourceHint.rawValue }

        let bridge = TUSDelegateBridge(totalBytes: size, onProgress: onProgress)
        client.delegate = bridge
        let uploadedURL: URL = try await withCheckedThrowingContinuation { cont in
            bridge.attach(cont)
            do { bridge.setTarget(try client.uploadFileAt(filePath: fileURL, customHeaders: config.authHeaders(), context: meta)) }
            catch { bridge.fail(error) }
        }
        try? client.reset(); try? FileManager.default.removeItem(at: dir)
        let remoteId = uploadedURL.lastPathComponent.isEmpty ? "att-\(UUID().uuidString.lowercased())" : uploadedURL.lastPathComponent
        return AttachmentRef(attachmentId: remoteId, filename: filename, mimeType: mimeType, sizeBytes: size, sha256: sha256, sourceHint: sourceHint)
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
    private let lock = NSLock()
    private let totalBytes: Int
    private let onProgress: (@Sendable (UploadProgress) -> Void)?
    private var targetId: UUID?
    private var cont: CheckedContinuation<URL, any Error>?

    init(totalBytes: Int, onProgress: (@Sendable (UploadProgress) -> Void)?) { self.totalBytes = totalBytes; self.onProgress = onProgress }
    func attach(_ c: CheckedContinuation<URL, any Error>) { lock.withLock { cont = c } }
    func setTarget(_ id: UUID) { lock.withLock { targetId = id } }
    func fail(_ error: any Error) {
        let c = lock.withLock { defer { cont = nil }; return cont }
        c?.resume(throwing: ShionRESTError.uploadFailed(error.localizedDescription))
    }
    func didStartUpload(id: UUID, context: [String: String]?, client: TUSClient) {}
    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient) { complete(id: id, url: url) }
    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient, responseHeaders: [String: String]?) { complete(id: id, url: url) }
    func uploadFailed(id: UUID, error: any Error, context: [String: String]?, client: TUSClient) { fail(error) }
    func fileError(error: TUSClientError, client: TUSClient) { fail(error) }
    func totalProgress(bytesUploaded: Int, totalBytes: Int, client: TUSClient) {}
    func progressFor(id: UUID, context: [String: String]?, bytesUploaded: Int, totalBytes: Int, client: TUSClient) {
        onProgress?(UploadProgress(uploadId: id.uuidString, bytesSent: bytesUploaded, totalBytes: max(totalBytes, self.totalBytes)))
    }
    private func complete(id: UUID, url: URL) {
        let c = lock.withLock { () -> CheckedContinuation<URL, any Error>? in
            guard targetId == nil || targetId == id else { return nil }
            defer { cont = nil }; return cont
        }
        onProgress?(UploadProgress(uploadId: id.uuidString, bytesSent: totalBytes, totalBytes: totalBytes))
        c?.resume(returning: url)
    }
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

    public func fetchBootstrap() async throws -> BootstrapSnapshotResponse { try await request(BootstrapSnapshotResponse.self, url: config.bootstrapURL()) }

    @discardableResult
    public func resolveCard(_ payload: CardResolvePayload) async throws -> ShionCard? {
        let (data, resp) = try await executor.execute(config.authenticatedRequest(url: config.cardResolveURL(cardId: payload.cardId), method: "POST"), bodyData: try JSONEncoder().encode(payload))
        guard (200..<300).contains(resp.statusCode) else { throw ShionRESTError.httpStatus(resp.statusCode, body: String(data: data, encoding: .utf8) ?? "") }
        return try? JSONDecoder().decode(ShionCard.self, from: data)
    }

    @discardableResult
    public func undoSilentAction(_ payload: AuditUndoPayload) async throws -> SilentAuditEntry? {
        let (data, resp) = try await executor.execute(config.authenticatedRequest(url: config.auditUndoURL(auditId: payload.auditId), method: "POST"), bodyData: try JSONEncoder().encode(payload))
        guard (200..<300).contains(resp.statusCode) else { throw ShionRESTError.httpStatus(resp.statusCode, body: String(data: data, encoding: .utf8) ?? "") }
        return try? JSONDecoder().decode(SilentAuditEntry.self, from: data)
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
