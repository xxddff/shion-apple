import Foundation
import ShionProtocol

/// 本机要留住的东西：草稿、没送到的话、上次选的模型。都是能直接打开看的 JSON，一样东西一个文件，
/// 坏了一个不连累别的。
public struct Shelf: Sendable {
    private let folder: URL?

    /// folder 为空就什么都不落盘，给预览和测试用。
    public init(folder: URL?) { self.folder = folder }

    /// 每台服务端各用各的，换服务端时草稿不跟过去。
    func at(_ name: String) -> Shelf { Shelf(folder: folder?.appending(path: name)) }

    func read<Value: Decodable>(_ name: String, as type: Value.Type = Value.self) -> Value? {
        guard let file = file(name), let data = try? Data(contentsOf: file) else { return nil }
        if let value = try? Wire.decode(type, from: data) { return value }
        // 读不懂的挪到一边留着，不当成没有，也不覆盖掉
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970))"))
        return nil
    }

    /// 给空值就是删掉。先写在旁边再换名，写到一半断电也不会剩半份。
    func write(_ value: (some Encodable)?, to name: String) throws {
        guard let file = file(name) else { return }
        guard let value else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Wire.encode(value).write(to: file, options: .atomic)
    }

    func names(in directory: String) -> [String] {
        guard let folder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: directory), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    private func file(_ name: String) -> URL? { folder?.appending(path: name + ".json") }
    func path(_ name: String) -> String { file(name)?.path ?? name }
}
