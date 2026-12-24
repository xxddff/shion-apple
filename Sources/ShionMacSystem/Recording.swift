import Foundation
import ShionKit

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

    package init(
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

    package func save(in folder: URL) throws {
        try Wire.encode(self).write(to: folder.appending(path: id + ".json"), options: .atomic)
    }

    /// 用户点了丢弃，或者服务端确认收到之后才能删。
    public func remove(in folder: URL) throws {
        // 声音已经不在的，把说明也收走；声音删不掉的，说明要留着
        do { try FileManager.default.removeItem(at: sound(in: folder)) } catch CocoaError.fileNoSuchFile {}
        try? FileManager.default.removeItem(at: folder.appending(path: id + ".json"))
    }

    /// 交给 `Talk.attach` 的那份说明，时刻都是整毫秒。
    public var info: RecordingInfo {
        // 磁盘满了、说明没改成的，声音在，录了哪几路却空着：两路都算上，不用的那一路是静音
        let sources = sources.isEmpty ? Recorder.Source.allCases : sources
        var info = RecordingInfo(startedAt: started, sources: sources.map { switch $0 { case .microphone: .microphone; case .computer: .computer } }), sleeps: [RecordingSleep] = []
        for sleep in self.sleeps {
            let at = max(0, Int((sleep.at * 1000).rounded())), ms = max(1, Int((sleep.seconds * 1000).rounded()))
            // 协议要一次比一次晚。刚醒一下又睡着的，落在同一毫秒，并成一次
            if let last = sleeps.last, at <= last.atMs { sleeps[sleeps.count - 1].ms += ms } else { sleeps.append(RecordingSleep(atMs: at, ms: ms)) }
        }
        if !sleeps.isEmpty { info.sleeps = sleeps }
        return info
    }

    /// 只有个文件头，一点声音也没写进去：最外层的盒子里没有装声音的 `mdat`。拿不准的都不算。
    static func isBare(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        func number(_ at: Int, _ count: Int) -> Int { data[at..<min(at + count, data.count)].reduce(0) { $0 << 8 | Int($1) } }
        var at = 0
        while at + 8 <= data.count {
            // 大小写 1 的，真的大小在后面 8 个字节里；写 0 的，一直到文件末尾
            var size = number(at, 4), head = 8
            if size == 1, at + 16 <= data.count, data[at + 8] == 0 { size = number(at + 8, 8); head = 16 } else if size == 0 { size = data.count - at }
            let name = String(decoding: data[at + 4..<at + 8], as: UTF8.self)
            guard size >= head, size <= data.count - at, ["ftyp", "free", "wide", "skip", "moov"].contains(name) || name == "mdat" && size == head else { return false }
            at += size
        }
        return at == data.count
    }

    /// 文件夹里的全部，从旧到新。说明丢了或者读不懂的，声音还在就还算一段。
    public static func all(in folder: URL) -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "m4a" }.map { file in
            let id = file.deletingPathExtension().lastPathComponent
            return (try? Wire.decode(Recording.self, from: Data(contentsOf: folder.appending(path: id + ".json"))))
                ?? Recording(id: id, started: (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now, sources: Recorder.Source.allCases)
        }.sorted { $0.started < $1.started }
    }
}
