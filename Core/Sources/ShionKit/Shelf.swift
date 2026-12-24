import Foundation
import ShionProtocol
import Synchronization

/// 本机要留住的东西：草稿、没送到的话、上次选的模型。都是能直接打开看的 JSON，一样东西一个文件，
/// 坏了一个不连累别的。写不进磁盘的先拿着最新的那份，读的时候认它，`retry()` 再写。
public struct Shelf: Sendable {
    private let folder: URL?
    private let held: Held
    /// 没写成的：哪个文件，该写什么；空的是该删。各个文件夹共用一份。
    private final class Held: Sendable { let files = Mutex<[String: Data?]>([:]) }

    /// folder 为空就什么都不落盘，给预览和测试用。
    public init(folder: URL?) { self.init(folder: folder, held: Held()) }
    private init(folder: URL?, held: Held) { self.folder = folder; self.held = held }

    /// 有哪几台服务端的，加上没配对时的那份。
    var places: [String] { folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [] }
    /// 文件不分服务端，都放一处。
    var depot: Depot { Depot(folder: folder?.appending(path: "files")) }

    /// 每台服务端各用各的，换服务端时草稿不跟过去。
    func at(_ name: String) -> Shelf { Shelf(folder: folder?.appending(path: name), held: held) }

    func read<Value: Decodable>(_ name: String, as type: Value.Type = Value.self) -> Value? {
        guard let file = file(name) else { return nil }
        if let mine = held.files.withLock({ $0[file.path] }) { return mine.flatMap { try? Wire.decode(type, from: $0) } }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let value = try? Wire.decode(type, from: data) { return value }
        // 读不懂的挪到一边留着，不当成没有，也不覆盖掉
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970))"))
        return nil
    }

    /// 给空值就是删掉。只有编不成 JSON 才报错。
    func write(_ value: (some Encodable)?, to name: String) throws {
        guard let file = file(name) else { return }
        let data = try value.map { try Wire.encode($0) }
        held.files.withLock { _ = $0.updateValue(data, forKey: file.path) }
        retry()
    }

    /// 手上拿着的再写一次。
    func retry() {
        held.files.withLock { files in files = files.filter { (try? Self.put($0.value, at: URL(filePath: $0.key))) == nil } }
    }
    func isWritten(_ name: String) -> Bool {
        guard let file = file(name) else { return true }
        return held.files.withLock { $0[file.path] == nil }
    }
    var isAllWritten: Bool { held.files.withLock { $0.isEmpty } }

    func names(in directory: String) -> [String] {
        guard let folder = folder?.appending(path: directory).path else { return [] }
        var files = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 })
        for (file, data) in held.files.withLock({ $0 }) where file.hasPrefix(folder + "/") {
            if data == nil { files.remove(file) } else { files.insert(file) }
        }
        return files.map { URL(filePath: $0) }.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// 先写在旁边再换名，写到一半断电也不会剩半份。
    private static func put(_ data: Data?, at file: URL) throws {
        guard let data else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
    }
    private func file(_ name: String) -> URL? { folder?.appending(path: name + ".json") }
}
