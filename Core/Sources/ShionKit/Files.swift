import Foundation
import ShionProtocol
#if canImport(CryptoKit)
import CryptoKit
import UniformTypeIdentifiers
#endif

// 文件的编号就是内容的 SHA-256：传到一半断了，问一句“有多少了”就知道从哪接；内容一样的只存一份。

/// 把一份文件送到服务端。不用记进度，什么时候再叫一次，都从那边已有的地方接着送。
struct Carrier: Sendable {
    let server: any Server, tools: Tools
    static let smallest = 256 << 10, largest = 16 << 20
    /// 下一段送多大。一段一两秒最好：再长，进度就卡着不动；再短，来回的次数太多。
    static func next(_ step: Int, took: Duration) -> Int { took < .seconds(1) ? min(step * 2, largest) : took > .seconds(2) ? max(step / 2, smallest) : step }

    /// - Parameter progress: 每送到一段说一次送到了多少；回 false 就是不要了。
    func carry(_ file: URL, as id: String, name: String = "", progress: @Sendable (Int) async -> Bool) async throws(ServerError) {
        let data: Data
        do { data = try Data(contentsOf: file, options: .alwaysMapped) } catch { throw .refused(status: 0, Problem(.fileUnreadable, ["name": name])) }
        // 开头送空的，就是问一句有多少了；断过以后也这样问
        var part = Data(), at = 0, step = 1 << 20, failures = 0, startedOver = false
        while true {
            if Task.isCancelled { throw .cancelled }
            let began = ContinuousClock.now
            do throws(ServerError) {
                let there = try await server.send(part, of: id, from: at, size: data.count)
                // 自相矛盾的不能信：当成传完了，本机那份就会被删掉
                guard 0...data.count ~= there.received, there.complete == (there.received == data.count) else { throw .unreachable(Problem(.notShion)) }
                if there.complete { return }
                guard part.isEmpty || there.received > at else { throw .unreachable(Problem(.serverFault)) }     // 说收下了却没多，歇一歇再问
                if !part.isEmpty { failures = 0; step = Self.next(step, took: ContinuousClock.now - began) }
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

/// 本机留着的文件：要发的、发过的、取回来看过的，都在一处。名字就是内容的 SHA-256，一样的只有一份。
struct Depot: Sendable {
    let folder: URL?

    func place(of id: String) -> URL? { folder?.appending(path: id) }
    func has(_ id: String) -> Bool { place(of: id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// 先放一份自己的，再算编号：原件边传边改、传完之前删了，都不碍事。同一块盘上拷的是克隆，不多占地方。
    @concurrent func take(_ put: @Sendable (URL) throws -> Void) async throws -> (id: String, size: Int) {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let new = folder.appending(path: "new-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: new) }
        try put(new)
        let id = try Digest.sha256(of: new), size = try FileManager.default.attributesOfItem(atPath: new.path)[.size] as? Int
        if !has(id) { try FileManager.default.moveItem(at: new, to: folder.appending(path: id)) }
        touch(id)
        return (id, size ?? 0)
    }
    static func copy(_ file: URL, to place: URL) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.copyItem(at: file, to: place)
    }

    /// 带着原来名字的一份。放在临时的地方，系统会收拾。
    @concurrent func named(_ file: Attached) async throws -> URL {
        guard let place = place(of: file.hash) else { throw CocoaError(.fileNoSuchFile) }
        touch(file.hash)
        let folder = FileManager.default.temporaryDirectory.appending(path: "shion-files/" + file.hash), copy = folder.appending(path: Self.clean(file.name))
        if FileManager.default.fileExists(atPath: copy.path) { return copy }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.copyItem(at: place, to: copy)
        return copy
    }

    /// 没人要用的，从最久没碰的删起，一共留 cap 个字节。
    func tidy(keeping used: Set<String>, cap: Int) {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let spare = names.filter { !used.contains($0) }.compactMap { name -> (URL, Date, Int)? in
            let file = folder.appending(path: name), facts = try? FileManager.default.attributesOfItem(atPath: file.path)
            return facts.map { (file, $0[.modificationDate] as? Date ?? .distantPast, $0[.size] as? Int ?? 0) }
        }
        var left = spare.reduce(0) { $0 + $1.2 }
        for (file, _, size) in spare.sorted(by: { $0.1 < $1.1 }) where left > cap { try? FileManager.default.removeItem(at: file); left -= size }
    }
    /// 内容从来不改，改动时间就拿来记最近一次用到。
    private func touch(_ id: String) { if let place = place(of: id) { try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: place.path) } }

    /// 协议不收斜杠、反斜杠和控制字符，Mac 上的文件名却可以有。日文名字在有的磁盘上是拆开存的，合起来才搜得到。
    static func clean(_ name: String) -> String {
        let name = String(name.map { "/\\".contains($0) || $0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } ? "_" : $0 }).precomposedStringWithCanonicalMapping
        return name.allSatisfy(\.isWhitespace) || [".", ".."].contains(name) ? "file" : name
    }
    static func mediaType(of name: String) -> String {
        #if canImport(CryptoKit)
        if let type = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType { return type }
        #endif
        return "application/octet-stream"
    }
}
