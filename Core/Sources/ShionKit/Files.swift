import Foundation
import ShionProtocol
#if canImport(CryptoKit)
import CryptoKit
#endif

// 文件的编号就是内容的 SHA-256：传到一半断了，问一句“有多少了”就知道从哪接；内容一样的只存一份。

/// 把一份文件送到服务端。不用记进度，什么时候再叫一次，都从那边已有的地方接着送。
struct Carrier: Sendable {
    let server: any Server, tools: Tools
    static let smallest = 256 << 10, largest = 16 << 20

    /// - Parameter progress: 每送到一段说一次送到了多少；回 false 就是不要了。
    func carry(_ file: URL, as id: String, progress: @Sendable (Int) async -> Bool) async throws(ServerError) {
        let data: Data
        do { data = try Data(contentsOf: file, options: .alwaysMapped) } catch { throw .refused(status: 0, Problem(.fileUnreadable)) }
        // 开头送空的，就是问一句有多少了；断过以后也这样问
        var part = Data(), at = 0, step = 1 << 20, failures = 0, startedOver = false
        while true {
            if Task.isCancelled { throw .cancelled }
            do throws(ServerError) {
                let there = try await server.send(part, of: id, from: at, size: data.count)
                // 自相矛盾的不能信：当成传完了，本机那份就会被删掉
                guard 0...data.count ~= there.received, there.complete == (there.received == data.count) else { throw .unreachable(Problem(.notShion)) }
                if there.complete { return }
                guard part.isEmpty || there.received > at else { throw .unreachable(Problem(.serverFault)) }     // 说收下了却没多，歇一歇再问
                if !part.isEmpty { failures = 0; step = min(step * 2, Self.largest) }
                at = there.received
            } catch {
                switch error {
                // 那边攒的一份对不上编号，已经扔了：从头再来，只来一次
                case .refused(422, _) where !startedOver: startedOver = true; at = 0; part = Data(); continue
                case .unreachable where failures < 5:
                    failures += 1; step = max(step / 2, Self.smallest); part = Data()
                    await tools.sleep(Backoff.delay(after: failures))
                    if Task.isCancelled { throw .cancelled }
                    continue
                default: throw error
                }
            }
            guard await progress(at) else { throw .cancelled }
            part = data[at..<min(at + step, data.count)]
        }
    }
}

enum Digest {
    /// 大文件要算一两秒，不占着界面那条线。
    @concurrent static func matches(_ file: URL, _ id: String) async -> Bool { (try? sha256(of: file)) == id }
    static func sha256(of file: URL) throws -> String {
        #if canImport(CryptoKit)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let piece = try handle.read(upToCount: 4 << 20), !piece.isEmpty { hash.update(data: piece) }
        return hash.finalize().map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
        #else
        // 只有 Linux 上跑测试时才走这里
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/sha256sum"); process.standardInput = try FileHandle(forReadingFrom: file); process.standardOutput = output
        try process.run()
        return String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self).prefix(64).lowercased()
        #endif
    }
}
