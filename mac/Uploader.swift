import CryptoKit
import Foundation

/// 把文件送到服务器。编号是内容的 SHA-256，所以不用存进度：什么时候再叫一次，都从服务器已有的地方接着送。
struct Uploader: Sendable {
    let files: URL
    let session: URLSession

    enum Failure: Error { case refused(Int), changed }
    private struct State: Decodable { let received: Int, complete: Bool }
    private struct Busy: Error {}

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 30  // 三十秒一个字节都没动，就当断了
        return URLSession(configuration: configuration)
    }()

    /// `file` 要是应用自己的那份拷贝：传的时候不能被别人改短。返回内容的编号。
    @concurrent func send(_ file: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> String {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        var part = Data(), from = 0, step = 1 << 20, wait = 1.0
        while true {
            do {
                // 第一次送空的，等于问一句“有多少了”；断线之后也这样问
                let start = from
                let state = try await post(part, id: id, from: start, size: data.count) { progress(start + $0, data.count) }
                if state.complete { progress(data.count, data.count); return id }
                if !part.isEmpty { step = min(step * 2, 16 << 20); wait = 1 }
                from = state.received
                part = data[from..<min(from + step, data.count)]
            } catch where !Task.isCancelled && (error is URLError || error is Busy) {
                try await Task.sleep(for: .seconds(wait))
                part = Data(); step = max(step / 2, 1 << 18); wait = min(wait * 2, 30)
            }
        }
    }

    private func post(_ part: Data, id: String, from: Int, size: Int, sent: @escaping @Sendable (Int) -> Void) async throws -> State {
        var request = URLRequest(url: files.appending(path: id).appending(queryItems: [
            .init(name: "from", value: "\(from)"), .init(name: "size", value: "\(size)"),
        ]))
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (answer, response) = try await session.upload(for: request, from: part, delegate: Sent(report: sent))
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try JSONDecoder().decode(State.self, from: answer)
        case 422: throw Failure.changed
        case 408, 429, 500...: throw Busy()
        case let status: throw Failure.refused(status)
        }
    }
}

private final class Sent: NSObject, URLSessionTaskDelegate {
    let report: @Sendable (Int) -> Void
    init(report: @escaping @Sendable (Int) -> Void) { self.report = report }
    func urlSession(_: URLSession, task _: URLSessionTask, didSendBodyData _: Int64, totalBytesSent: Int64, totalBytesExpectedToSend _: Int64) {
        report(Int(totalBytesSent))
    }
}

/// 一个文件夹就是队列：放进来的都要送到，送到了才删。应用重开时再叫一次 `run` 就接上了。
struct UploadQueue: Sendable {
    let folder: URL
    let uploader: Uploader

    func add(_ file: URL) throws {
        let place = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: place.appending(path: file.lastPathComponent))  // 同一块盘上是克隆，不占地方
    }

    /// 同时送四个；哪个不成只说哪个，不耽误别的。
    func run(progress: @escaping @Sendable (URL, Int, Int) -> Void, finished: @escaping @Sendable (URL, Result<String, any Error>) -> Void) async {
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        await withTaskGroup(of: Void.self) { group in
            for (index, place) in places.enumerated() {
                if index >= 4 { await group.next() }
                group.addTask {
                    guard let file = try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil).first else { return }
                    do {
                        let id = try await uploader.send(file) { progress(file, $0, $1) }
                        try FileManager.default.removeItem(at: place)
                        finished(file, .success(id))
                    } catch { finished(file, .failure(error)) }
                }
            }
        }
    }
}
