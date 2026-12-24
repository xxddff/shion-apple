import AVFoundation
import ShionKit
import Testing
@testable import ShionMacSystem

/// 只在试验分支上：在一个小磁盘上录，录到满。FULL 是挂好的小磁盘。
private final class Tone: Pickup, @unchecked Sendable {
    var hear: (@Sendable (Heard) -> Void)?
    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws { self.hear = hear }
    func close() { hear = nil }
    var isCurrent: Bool { true }
}
@Suite(.serialized) struct FullDiskTests {
    let disk = ProcessInfo.processInfo.environment["FULL"].map { URL(filePath: $0) }
    func left(_ disk: URL) -> Int { (try? FileManager.default.attributesOfFileSystem(forPath: disk.path)[.systemFreeSize] as? Int) ?? -1 }
    /// 把磁盘填到只剩 room 个字节
    func fill(_ disk: URL, room: Int) throws -> URL {
        let file = disk.appending(path: "filler"); try? FileManager.default.removeItem(at: file)
        let size = max(0, left(disk) - room); #expect(FileManager.default.createFile(atPath: file.path, contents: Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })))
        return file
    }

    @Test(arguments: [100_000, 160_000, 220_000, 300_000]) func recordsUntilFull(room: Int) async throws {
        guard let disk else { return }
        let folder = disk.appending(path: "rec-\(room)"), filler = try fill(disk, room: room), tone = Tone(), began = Moment(awake: 1000, real: 5000)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tape = try Tape(Recording(id: "one", started: .now), in: folder, at: began) { _ in tone }
        await tape.turn(.computer, on: true)
        while tone.hear == nil { try await Task.sleep(for: .milliseconds(5)) }
        var seconds = 0.0
        for tick in 1...3000 {
            let from = Double(tick - 1) / 10
            tone.hear?(Heard(samples: (0..<4800).map { _ in Float.random(in: -0.5...0.5) }, from: 1000 + from, to: 1000 + from + 0.1))
            seconds = Double(tick) / 10
            await tape.step(at: Moment(awake: 1000 + seconds, real: 5000 + seconds))
            if await tape.look.trouble != nil { break }
            try await Task.sleep(for: .milliseconds(3))
        }
        let free = left(disk), found = await tape.look.trouble
        let done = await tape.finish(at: Moment(awake: 1000 + seconds, real: 5000 + seconds))
        print("满盘 留 \(room)：录到 \(seconds) 秒，\(found == nil ? "没发现" : "发现写不进")，剩 \(free) 字节；收尾后 seconds=\(String(describing: done.seconds)) trouble=\(await tape.look.trouble?.code ?? "没有")")
        #expect(done.seconds == nil)
        try FileManager.default.removeItem(at: filler)
        let back = await Recorder().unfinished(in: folder)
        print("  腾出地方以后找回 \(back.map { String(describing: $0.seconds) })，sources \(back.first?.sources.map(\.rawValue) ?? [])")
        #expect(back.count == 1 && (back.first?.seconds ?? 0) > seconds - 12)
        try FileManager.default.removeItem(at: folder)
    }

    /// 从头到尾用 Recorder：录着录着满了，自己停，说出来，找得回。
    @MainActor @Test func theRecorderStopsItself() async throws {
        guard let disk else { return }
        let folder = disk.appending(path: "rec-all"), filler = try fill(disk, room: 90_000), tone = Tone(), recorder = Recorder { _ in tone }
        await recorder.start([.computer], in: folder)
        let id = recorder.recording?.id, t0 = Date.now
        while recorder.trouble == nil, t0.timeIntervalSinceNow > -60 {
            let now = Moment.now.awake
            tone.hear?(Heard(samples: (0..<4800).map { _ in Float.random(in: -0.5...0.5) }, from: now - 0.1, to: now))
            try await Task.sleep(for: .milliseconds(100))
        }
        print("满盘 整个 Recorder：\(-t0.timeIntervalSinceNow) 秒后 trouble=\(recorder.trouble?.code ?? "没有")，recording=\(recorder.recording == nil ? "空" : "还在")")
        #expect(recorder.trouble?.code == "recording_unwritable" && recorder.recording == nil)
        try FileManager.default.removeItem(at: filler)
        let back = await recorder.unfinished(in: folder)
        print("  找回 \(back.map { String(describing: $0.seconds) })")
        #expect(back.map(\.id) == [id])
        try? FileManager.default.removeItem(at: folder)
    }
}
