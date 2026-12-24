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

    /// 编号是服务端给的，先看是不是 64 位十六进制，不然能拼出别处的路径来。
    func place(of id: String) -> URL? { Self.isHash(id) ? folder?.appending(path: id) : nil }
    private static func isHash(_ id: String) -> Bool { id.utf8.count == 64 && id.utf8.allSatisfy { 0x30...0x39 ~= $0 || 0x61...0x66 ~= $0 } }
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
    /// 模型读不了的，另转一份。转不了就没有，照样能发，只是她读不到。
    @concurrent func readable(_ id: String, _ mediaType: String, _ convert: @Sendable (URL, String, URL) -> ReadableImageMediaType?) async -> ReadableImage? {
        guard let folder, let original = place(of: id) else { return nil }
        let new = folder.appending(path: "new-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: new) }
        guard let type = convert(original, mediaType, new), let copy = try? await take({ try FileManager.default.moveItem(at: new, to: $0) }) else { return nil }
        return ReadableImage(id: copy.id, mediaType: type)
    }
    /// 选的是个链接，就拷它指着的那份。文件夹不收。
    static func copy(_ file: URL, to place: URL) throws {
        let file = file.resolvingSymlinksInPath()
        guard try FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.copyItem(at: file, to: place)
    }

    /// 带着原来名字的一份。放在临时的地方，系统会收拾；几个用户同用一台机器，各放各的。
    @concurrent func named(_ file: Attached) async throws -> URL {
        guard let place = place(of: file.hash) else { throw CocoaError(.fileNoSuchFile) }
        touch(file.hash)
        let copy = FileManager.default.temporaryDirectory.appending(path: "shion-files-\(getuid())/\(file.hash)/\(Self.clean(file.name))")
        if !FileManager.default.fileExists(atPath: copy.path) { try Self.put(at: copy) { try FileManager.default.copyItem(at: place, to: $0) } }
        return copy
    }

    /// 先放到旁边再换名：别人看不到放了一半的；放不成，原来那份还在；那里是个文件夹，也不会动它。
    static func put(at place: URL, _ make: (URL) throws -> Void) throws {
        let folder = place.deletingLastPathComponent(), beside = folder.appending(path: "new-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: beside) }
        try make(beside)
        guard rename(beside.path, place.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// 没人要用的，从最久没碰的删起，一共留 cap 个字节。
    func tidy(keeping used: Set<String>, cap: Int) {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        var spare: [(URL, Date, Int)] = []
        for name in names where !used.contains(name) {
            let file = folder.appending(path: name), facts = try? FileManager.default.attributesOfItem(atPath: file.path), touched = facts?[.modificationDate] as? Date ?? .distantPast
            if Self.isHash(name) { spare.append((file, touched, facts?[.size] as? Int ?? 0)) }
            // 名字不是编号的，是正在放进来的；放了一天还在，就是上次没放完的
            else if touched.timeIntervalSinceNow < -86_400 { try? FileManager.default.removeItem(at: file) }
        }
        var left = spare.reduce(0) { $0 + $1.2 }
        for (file, _, size) in spare.sorted(by: { $0.1 < $1.1 }) where left > cap { try? FileManager.default.removeItem(at: file); left -= size }
    }
    /// 内容从来不改，改动时间就拿来记最近一次用到。
    private func touch(_ id: String) { if let place = place(of: id) { try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: place.path) } }

    /// 协议不收斜杠、反斜杠和控制字符，Mac 上的文件名却可以有。日文名字在有的磁盘上是拆开存的，合起来才搜得到。
    /// 网页的标题能有几百个字，磁盘上的名字最多 255 个字节，后缀留着。
    static func clean(_ name: String) -> String {
        let name = String(name.map { "/\\".contains($0) || $0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } ? "_" : $0 }).precomposedStringWithCanonicalMapping
        guard !name.allSatisfy(\.isWhitespace), ![".", ".."].contains(name) else { return "file" }
        let dot = name.lastIndex(of: ".").flatMap { name[$0...].utf8.count <= 16 ? $0 : nil } ?? name.endIndex
        var stem = name[..<dot]
        while stem.utf8.count + name[dot...].utf8.count > 255 { stem.removeLast() }
        return String(stem + name[dot...])
    }
    /// 协议只收不带参数的写法，别的都当不知道是什么。
    static func clean(mediaType: String) -> String {
        let type = String(mediaType.prefix { $0 != ";" }).trimmingCharacters(in: .whitespaces)
        return type.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]{0,126}\/[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]{0,126}/) == nil ? "application/octet-stream" : type
    }
    static func mediaType(of name: String) -> String {
        #if canImport(CryptoKit)
        if let type = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType { return type }
        #endif
        return "application/octet-stream"
    }
}
