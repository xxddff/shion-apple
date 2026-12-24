import Foundation
import ShionKit

/// 录下来的一段：同一个文件夹里，<id>.m4a 是声音，<id>.json 是这份说明。
/// 声音只有一个文件、一条时间线：左边是麦克风，右边是电脑，同一秒就是同一秒。
public struct Recording: Codable, Identifiable, Equatable, Sendable {
    public struct Sleep: Codable, Equatable, Sendable {
        /// 录到第几秒时睡的，睡了多少秒。
        public var at: Double, seconds: Double
    }
    public let id: String
    public var started: Date
    /// 真录到了哪几路。没录到的那一边整条是静音，不用转写。
    public var sources: [Recorder.Source] = []
    /// 录的时候 Mac 睡着过。那一阵没录，也不占录音里的时间，要推算是几点钟说的，把它加上。
    public var sleeps: [Sleep] = []
    /// 一共多少秒。空着的是没停好。
    public var seconds: Double?

    public func sound(in folder: URL) -> URL { folder.appending(path: id + ".m4a") }

    func save(in folder: URL) throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: folder.appending(path: id + ".json"), options: .atomic)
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
