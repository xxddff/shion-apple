import Foundation
import ShionProtocol
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Errors raised by `ShionRESTClient` and chunked SHA-256 file upload helpers.
public enum ShionRESTError: Error, Sendable, Equatable, LocalizedError {
    case invalidResponse
    case httpStatus(Int, body: String)
    case fileNotFound(String)
    case invalidChunkSize(Int)
    case sha256Mismatch(expected: String, actual: String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Received non-HTTP response from server."
        case .httpStatus(let code, let body):
            return "HTTP \(code): \(body)"
        case .fileNotFound(let path):
            return "Upload source file does not exist at path: \(path)"
        case .invalidChunkSize(let size):
            return "Chunk size must be positive (got \(size))."
        case .sha256Mismatch(let expected, let actual):
            return "Upload SHA-256 verification failed (expected \(expected), got \(actual))."
        case .decodingFailed(let detail):
            return "Failed to decode server REST response: \(detail)"
        }
    }
}

/// Pluggable HTTP execution layer enabling deterministic unit tests and background extension execution.
public protocol ShionHTTPExecuting: Sendable {
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse)
}

/// Extension-safe `URLSession` HTTP executor usable from main apps, Share Extension, and Notification Service Extension.
public struct URLSessionHTTPExecutor: ShionHTTPExecuting, Sendable {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 300
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    public func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        if let bodyData {
            (data, response) = try await session.upload(for: request, from: bodyData)
        } else {
            (data, response) = try await session.data(for: request)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ShionRESTError.invalidResponse
        }
        return (data, httpResponse)
    }
}

/// Cryptographic SHA-256 hashing utilities backed by Apple `CryptoKit` (with streaming `FileHandle` support).
public enum ShionCrypto: Sendable {
    /// Computes lowercased hex SHA-256 digest of an in-memory `Data` buffer.
    public static func sha256Hex(of data: Data) -> String {
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return PureSwiftSHA256.hexDigest(of: data)
        #endif
    }

    /// Streams a file from disk in fixed-size buffers (default `1 MB`) to compute full-file SHA-256 without loading large audio/PDFs into RAM.
    public static func sha256Hex(
        ofFileAt fileURL: URL,
        bufferSize: Int = 1024 * 1024
    ) throws -> (sha256: String, totalBytes: Int) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ShionRESTError.fileNotFound(fileURL.path)
        }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        let readSize = max(4096, bufferSize)
        #if canImport(CryptoKit)
        var hasher = SHA256()
        var totalBytes = 0
        while true {
            let block = try handle.read(upToCount: readSize) ?? Data()
            if block.isEmpty { break }
            hasher.update(data: block)
            totalBytes += block.count
        }
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (hex, totalBytes)
        #else
        var allBytes = Data()
        while true {
            let block = try handle.read(upToCount: readSize) ?? Data()
            if block.isEmpty { break }
            allBytes.append(block)
        }
        return (PureSwiftSHA256.hexDigest(of: allBytes), allBytes.count)
        #endif
    }
}

/// Byte-range slice metadata for `16 MB` chunked file uploads (`POST /api/v1/uploads/chunk`).
public struct UploadChunkDescriptor: Sendable, Equatable {
    public let uploadId: String
    public let chunkIndex: Int
    public let totalChunks: Int
    public let offsetBytes: UInt64
    public let lengthBytes: Int

    public init(
        uploadId: String,
        chunkIndex: Int,
        totalChunks: Int,
        offsetBytes: UInt64,
        lengthBytes: Int
    ) {
        self.uploadId = uploadId
        self.chunkIndex = chunkIndex
        self.totalChunks = totalChunks
        self.offsetBytes = offsetBytes
        self.lengthBytes = lengthBytes
    }

    /// Computes sequential chunk slices of at most `chunkSize` bytes (default `16 MB`).
    public static func planChunks(
        totalBytes: Int,
        chunkSize: Int = ShionEndpointConfig.defaultChunkSizeBytes,
        uploadId: String = UUID().uuidString.lowercased()
    ) throws -> [UploadChunkDescriptor] {
        guard chunkSize > 0 else {
            throw ShionRESTError.invalidChunkSize(chunkSize)
        }
        let clampedTotal = max(0, totalBytes)
        if clampedTotal == 0 {
            return [
                UploadChunkDescriptor(
                    uploadId: uploadId,
                    chunkIndex: 0,
                    totalChunks: 1,
                    offsetBytes: 0,
                    lengthBytes: 0
                )
            ]
        }

        let totalChunks = (clampedTotal + chunkSize - 1) / chunkSize
        var descriptors: [UploadChunkDescriptor] = []
        descriptors.reserveCapacity(totalChunks)

        for index in 0..<totalChunks {
            let start = index * chunkSize
            let length = min(chunkSize, clampedTotal - start)
            descriptors.append(
                UploadChunkDescriptor(
                    uploadId: uploadId,
                    chunkIndex: index,
                    totalChunks: totalChunks,
                    offsetBytes: UInt64(start),
                    lengthBytes: length
                )
            )
        }
        return descriptors
    }
}

/// Progress snapshot emitted after each `16 MB` chunk completes uploading.
public struct UploadProgress: Sendable, Equatable {
    public let uploadId: String
    public let completedChunks: Int
    public let totalChunks: Int
    public let bytesSent: Int
    public let totalBytes: Int

    public init(
        uploadId: String,
        completedChunks: Int,
        totalChunks: Int,
        bytesSent: Int,
        totalBytes: Int
    ) {
        self.uploadId = uploadId
        self.completedChunks = completedChunks
        self.totalChunks = totalChunks
        self.bytesSent = bytesSent
        self.totalBytes = totalBytes
    }

    public var fractionCompleted: Double {
        guard totalBytes > 0 else {
            return completedChunks >= totalChunks ? 1.0 : 0.0
        }
        return min(1.0, Double(bytesSent) / Double(totalBytes))
    }
}

/// Background-extension-safe HTTP client for APNs lock-screen card resolution, silent audit Undo,
/// and `16 MB` chunked file uploads (`POST /api/v1/uploads/chunk`) traversing Cloudflare Access via Service Tokens.
public struct ShionRESTClient: Sendable {
    /// Default `16 MB` (`16 * 1024 * 1024` = `16,777,216` bytes) chunk limit, safely under Cloudflare Tunnel's 100 MB cap.
    public static let defaultChunkSize: Int = ShionEndpointConfig.defaultChunkSizeBytes

    public let config: ShionEndpointConfig
    public let executor: any ShionHTTPExecuting

    public init(
        config: ShionEndpointConfig,
        executor: any ShionHTTPExecuting = URLSessionHTTPExecutor()
    ) {
        self.config = config
        self.executor = executor
    }

    // MARK: - APNs Lock-Screen Card Resolution

    /// Resolves a `ShionCard` via `POST /api/v1/cards/{card_id}/resolve`.
    /// Safe to invoke directly from iOS/macOS background `UNNotification` action handlers.
    @discardableResult
    public func resolveCard(_ payload: CardResolvePayload) async throws -> ShionCard? {
        let url = config.cardResolveURL(cardId: payload.cardId)
        let request = config.authenticatedRequest(url: url, method: "POST", contentType: "application/json")
        let body = try JSONEncoder().encode(payload)
        let (data, response) = try await executor.execute(request, bodyData: body)
        try validateHTTPStatus(response: response, data: data)

        guard !data.isEmpty else { return nil }
        if let card = try? JSONDecoder().decode(ShionCard.self, from: data) {
            return card
        }
        if let wrapped = try? JSONDecoder().decode(CardWrapperResponse.self, from: data) {
            return wrapped.card
        }
        return nil
    }

    // MARK: - Silent Action 1-Click Undo

    /// Rolls back a Tier-1 silent reversible action via `POST /api/v1/audits/{audit_id}/undo`.
    @discardableResult
    public func undoSilentAction(_ payload: AuditUndoPayload) async throws -> SilentAuditEntry? {
        let url = config.auditUndoURL(auditId: payload.auditId)
        let request = config.authenticatedRequest(url: url, method: "POST", contentType: "application/json")
        let body = try JSONEncoder().encode(payload)
        let (data, response) = try await executor.execute(request, bodyData: body)
        try validateHTTPStatus(response: response, data: data)

        guard !data.isEmpty else { return nil }
        if let audit = try? JSONDecoder().decode(SilentAuditEntry.self, from: data) {
            return audit
        }
        if let wrapped = try? JSONDecoder().decode(AuditWrapperResponse.self, from: data) {
            return wrapped.audit
        }
        return nil
    }

    // MARK: - 16 MB Chunked Upload with CryptoKit SHA-256 Verification

    /// Splits large audio recordings & PDFs into `16 MB` (`16 * 1024 * 1024` byte) chunks and uploads them sequentially
    /// to `POST /api/v1/uploads/chunk` with per-chunk and full-file SHA-256 digests.
    public func uploadFileChunked(
        fileURL: URL,
        mimeType: String? = nil,
        sourceHint: AttachmentRefSourceHint? = nil,
        chunkSize: Int = ShionRESTClient.defaultChunkSize,
        onProgress: (@Sendable (UploadProgress) -> Void)? = nil
    ) async throws -> AttachmentRef {
        let (fullSha256, totalBytes) = try ShionCrypto.sha256Hex(ofFileAt: fileURL)
        let uploadId = "att-\(UUID().uuidString.lowercased())"
        let descriptors = try UploadChunkDescriptor.planChunks(
            totalBytes: totalBytes,
            chunkSize: chunkSize,
            uploadId: uploadId
        )

        let filename = fileURL.lastPathComponent.isEmpty ? "upload.bin" : fileURL.lastPathComponent
        let resolvedMime = mimeType ?? Self.inferMimeType(forFilename: filename)
        let encodedFilename = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filename

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var bytesSent = 0
        var lastResponseData = Data()

        for descriptor in descriptors {
            try Task.checkCancellation()
            try handle.seek(toOffset: descriptor.offsetBytes)
            let chunkData: Data
            if descriptor.lengthBytes == 0 {
                chunkData = Data()
            } else {
                chunkData = try handle.read(upToCount: descriptor.lengthBytes) ?? Data()
            }
            let chunkSha256 = ShionCrypto.sha256Hex(of: chunkData)

            var request = config.authenticatedRequest(
                url: config.uploadChunkURL(),
                method: "POST",
                contentType: "application/octet-stream"
            )
            request.setValue(uploadId, forHTTPHeaderField: "X-Shion-Upload-Id")
            request.setValue(String(descriptor.chunkIndex), forHTTPHeaderField: "X-Shion-Chunk-Index")
            request.setValue(String(descriptor.totalChunks), forHTTPHeaderField: "X-Shion-Total-Chunks")
            request.setValue(encodedFilename, forHTTPHeaderField: "X-Shion-Filename")
            request.setValue(resolvedMime, forHTTPHeaderField: "X-Shion-Mime-Type")
            request.setValue(String(totalBytes), forHTTPHeaderField: "X-Shion-Total-Bytes")
            request.setValue(chunkSha256, forHTTPHeaderField: "X-Shion-Chunk-Sha256")
            request.setValue(fullSha256, forHTTPHeaderField: "X-Shion-File-Sha256")
            if let sourceHint {
                request.setValue(sourceHint.rawValue, forHTTPHeaderField: "X-Shion-Source-Hint")
            }

            let (responseData, response) = try await executor.execute(request, bodyData: chunkData)
            try validateHTTPStatus(response: response, data: responseData)

            lastResponseData = responseData
            bytesSent += chunkData.count

            onProgress?(
                UploadProgress(
                    uploadId: uploadId,
                    completedChunks: descriptor.chunkIndex + 1,
                    totalChunks: descriptor.totalChunks,
                    bytesSent: bytesSent,
                    totalBytes: totalBytes
                )
            )
        }

        return try parseCompletedAttachment(
            from: lastResponseData,
            fallbackId: uploadId,
            filename: filename,
            mimeType: resolvedMime,
            totalBytes: totalBytes,
            expectedSha256: fullSha256,
            sourceHint: sourceHint
        )
    }

    // MARK: - Internal Helpers

    private func validateHTTPStatus(response: HTTPURLResponse, data: Data) throws {
        guard (200..<300).contains(response.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw ShionRESTError.httpStatus(response.statusCode, body: bodyText)
        }
    }

    private func parseCompletedAttachment(
        from data: Data,
        fallbackId: String,
        filename: String,
        mimeType: String,
        totalBytes: Int,
        expectedSha256: String,
        sourceHint: AttachmentRefSourceHint?
    ) throws -> AttachmentRef {
        if !data.isEmpty {
            if let direct = try? JSONDecoder().decode(AttachmentRef.self, from: data) {
                if let serverSha = direct.sha256, !serverSha.isEmpty, serverSha.lowercased() != expectedSha256.lowercased() {
                    throw ShionRESTError.sha256Mismatch(expected: expectedSha256, actual: serverSha)
                }
                return AttachmentRef(
                    attachmentId: direct.attachmentId,
                    filename: direct.filename,
                    mimeType: direct.mimeType,
                    sizeBytes: direct.sizeBytes,
                    sha256: direct.sha256 ?? expectedSha256,
                    sourceHint: direct.sourceHint ?? sourceHint
                )
            }

            if let ack = try? JSONDecoder().decode(ChunkUploadAckResponse.self, from: data) {
                if let wrapped = ack.attachment {
                    if let serverSha = wrapped.sha256, !serverSha.isEmpty, serverSha.lowercased() != expectedSha256.lowercased() {
                        throw ShionRESTError.sha256Mismatch(expected: expectedSha256, actual: serverSha)
                    }
                    return AttachmentRef(
                        attachmentId: wrapped.attachmentId,
                        filename: wrapped.filename,
                        mimeType: wrapped.mimeType,
                        sizeBytes: wrapped.sizeBytes,
                        sha256: wrapped.sha256 ?? expectedSha256,
                        sourceHint: wrapped.sourceHint ?? sourceHint
                    )
                }

                if let serverSha = ack.sha256, !serverSha.isEmpty, serverSha.lowercased() != expectedSha256.lowercased() {
                    throw ShionRESTError.sha256Mismatch(expected: expectedSha256, actual: serverSha)
                }
                return AttachmentRef(
                    attachmentId: ack.attachmentId ?? ack.uploadId ?? fallbackId,
                    filename: filename,
                    mimeType: mimeType,
                    sizeBytes: totalBytes,
                    sha256: expectedSha256,
                    sourceHint: sourceHint
                )
            }
        }

        return AttachmentRef(
            attachmentId: fallbackId,
            filename: filename,
            mimeType: mimeType,
            sizeBytes: totalBytes,
            sha256: expectedSha256,
            sourceHint: sourceHint
        )
    }

    public static func inferMimeType(forFilename filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "m4a": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "aac": return "audio/aac"
        case "caf": return "audio/x-caf"
        case "flac": return "audio/flac"
        case "ogg", "opus": return "audio/ogg"
        case "pdf": return "application/pdf"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "txt": return "text/plain"
        case "md": return "text/markdown"
        case "json": return "application/json"
        case "csv": return "text/csv"
        case "ics": return "text/calendar"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        default: return "application/octet-stream"
        }
    }
}

private struct CardWrapperResponse: Decodable {
    let card: ShionCard?
}

private struct AuditWrapperResponse: Decodable {
    let audit: SilentAuditEntry?
}

private struct ChunkUploadAckResponse: Decodable {
    let attachmentId: String?
    let uploadId: String?
    let sha256: String?
    let attachment: AttachmentRef?

    enum CodingKeys: String, CodingKey {
        case attachmentId = "attachment_id"
        case uploadId = "upload_id"
        case sha256 = "sha256"
        case attachment = "attachment"
    }
}

#if !canImport(CryptoKit)
/// Fallback pure-Swift SHA-256 implementation used only on platforms without `CryptoKit`.
private enum PureSwiftSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func hexDigest(of data: Data) -> String {
        var bytes = [UInt8](data)
        let bitLen = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLen >> UInt64(shift)) & 0xff))
        }

        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]

        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let idx = chunkStart + i * 4
                w[i] = (UInt32(bytes[idx]) << 24)
                    | (UInt32(bytes[idx + 1]) << 16)
                    | (UInt32(bytes[idx + 2]) << 8)
                    | UInt32(bytes[idx + 3])
            }
            for i in 16..<64 {
                let s0 = rightRotate(w[i - 15], by: 7) ^ rightRotate(w[i - 15], by: 18) ^ (w[i - 15] >> 3)
                let s1 = rightRotate(w[i - 2], by: 17) ^ rightRotate(w[i - 2], by: 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]

            for i in 0..<64 {
                let s1 = rightRotate(e, by: 6) ^ rightRotate(e, by: 11) ^ rightRotate(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rightRotate(a, by: 2) ^ rightRotate(a, by: 13) ^ rightRotate(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }

            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }

        return h.map { String(format: "%08x", $0) }.joined()
    }

    private static func rightRotate(_ value: UInt32, by bits: UInt32) -> UInt32 {
        (value >> bits) | (value << (32 - bits))
    }
}
#endif
