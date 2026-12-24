import Foundation

/// 录下来的一段：同一个文件夹里，<id>.m4a 是声音，<id>.json 是这份说明。
/// 声音只有一个文件、一条时间线：左边是麦克风，右边是电脑，同一秒就是同一秒。
public struct Recording: Codable, Identifiable, Equatable, Sendable {
    public struct Sleep: Codable, Equatable, Sendable {
        /// 录到第几秒时睡的，睡了多少秒。
        public var at: Double, seconds: Double
        public init(at: Double, seconds: Double) { self.at = at; self.seconds = seconds }
    }
    public let id: String
    public var started: Date
    /// 真录到了哪几路。没录到的那一边整条是静音，不用转写。
    public var sources: [Recorder.Source] = []
    /// 录的时候 Mac 睡着过。那一阵没录，也不占录音里的时间，要推算是几点钟说的，把它加上。
    public var sleeps: [Sleep] = []
    /// 一共多少秒。空着的是没停好。
    public var seconds: Double?

    @_spi(Testing) public init(
        id: String,
        started: Date,
        sources: [Recorder.Source] = [],
        sleeps: [Sleep] = [],
        seconds: Double? = nil
    ) {
        self.id = id
        self.started = started
        self.sources = sources
        self.sleeps = sleeps
        self.seconds = seconds
    }

    public func sound(in folder: URL) -> URL { folder.appending(path: id + ".m4a") }

    @_spi(Testing) public func save(in folder: URL) throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: folder.appending(path: id + ".json"), options: .atomic)
    }

    /// 用户点了丢弃，或者服务端确认收到之后才能删。
    public func remove(in folder: URL) throws {
        // 声音已经不在的，把说明也收走；声音删不掉的，说明要留着
        do { try FileManager.default.removeItem(at: sound(in: folder)) } catch CocoaError.fileNoSuchFile {}
        try? FileManager.default.removeItem(at: folder.appending(path: id + ".json"))
    }

    /// 文件夹里的全部，从旧到新。说明丢了或者读不懂的，声音还在就还算一段。
    public static func all(in folder: URL) -> [Recording] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "m4a" }.map { file in
            let id = file.deletingPathExtension().lastPathComponent
            return (try? decoder.decode(Recording.self, from: Data(contentsOf: folder.appending(path: id + ".json"))))
                ?? Recording(id: id, started: (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now, sources: Recorder.Source.allCases)
        }.sorted { $0.started < $1.started }
    }
}
