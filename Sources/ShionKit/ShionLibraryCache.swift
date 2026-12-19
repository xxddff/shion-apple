import Foundation
import ShionProtocol

/// `ETag`-validated local file cache into `AppGroup/Library/Caches/LibraryFiles/` for native `PDFKit` and `QuickLook`,
/// while providing authenticated HTTP `Range` stream options for `AVURLAsset` audio streaming.
public actor ShionLibraryCache {
    public static let shared = ShionLibraryCache()

    private let cacheDirectory: URL
    private let executor: any ShionHTTPExecuting

    public init(
        cacheDirectory: URL? = nil,
        executor: any ShionHTTPExecuting = URLSessionHTTPExecutor()
    ) {
        self.cacheDirectory = cacheDirectory
            ?? ShionEndpointConfig.sharedContainerURL()
                .appendingPathComponent("Library/Caches/LibraryFiles", isDirectory: true)
        self.executor = executor
    }

    /// Returns a local `file://` URL for `PDFKit` / `QuickLook`, validating `ETag` (`If-None-Match`) when cached.
    public func localFileURL(for item: LibraryFileItem, config: ShionEndpointConfig) async throws -> URL {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let safeId = item.fileId.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
        let safeName = item.filename.replacingOccurrences(of: "/", with: "_")
        let targetURL = cacheDirectory.appendingPathComponent("\(safeId)-\(safeName)")
        let etagSidecarURL = targetURL.appendingPathExtension("etag")

        let cachedETag = (try? String(contentsOf: etagSidecarURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if FileManager.default.fileExists(atPath: targetURL.path),
           let itemETag = item.etag, !itemETag.isEmpty,
           cachedETag == itemETag {
            return targetURL
        }

        var request = config.authenticatedRequest(
            url: config.libraryFileContentURL(for: item),
            method: "GET",
            contentType: nil
        )
        if FileManager.default.fileExists(atPath: targetURL.path),
           let cachedETag, !cachedETag.isEmpty {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await executor.execute(request, bodyData: nil)
        if response.statusCode == 304, FileManager.default.fileExists(atPath: targetURL.path) {
            return targetURL
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ShionRESTError.httpStatus(response.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }

        try data.write(to: targetURL, options: .atomic)
        if let responseETag = response.value(forHTTPHeaderField: "ETag") ?? item.etag, !responseETag.isEmpty {
            try? responseETag.write(to: etagSidecarURL, atomically: true, encoding: .utf8)
        }
        return targetURL
    }

    /// Builds `AVURLAsset` initialization options carrying Zero-Trust Cloudflare Access and Bearer headers.
    public nonisolated static func audioStreamAssetOptions(config: ShionEndpointConfig) -> [String: Any] {
        ["AVURLAssetHTTPHeaderFieldsKey": config.authHeaders()]
    }
}
