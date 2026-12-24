// 不等真时间，用造出来的声音录满三小时：内存涨不涨，费多少 CPU，文件多大，录完和断掉的打开、跳转要多久。
// 只在试验里用：CI 上抄进 Tests/ShionMacSystemTests 再跑。
import AVFoundation
import Testing
@testable import ShionMacSystem

private final class Fake: Pickup, @unchecked Sendable {
    var hear: (@Sendable (Heard) -> Void)?
    let isCurrent = true
    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws { self.hear = hear }
    func close() {}
}
private func memory() -> Double {
    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Double(info.phys_footprint) / 1_048_576
}
private func cpu() -> Double {
    var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

@Suite struct SoakTests {
    @Test func threeHours() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "soak-" + UUID().uuidString), hours = 3
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let microphone = Fake(), computer = Fake()
        let tape = try Tape(Recording(id: "soak", started: .now), in: folder, at: Moment(awake: 0, real: 0)) { $0 == .microphone ? microphone : computer }
        await tape.turn(.microphone, on: true); await tape.turn(.computer, on: true)
        while microphone.hear == nil || computer.hear == nil { try await Task.sleep(for: .milliseconds(5)) }
        // 一边是 44.1k 的麦克风，时钟快万分之一，每一段都要重新摆；一边是 48k 的电脑。声音断断续续，像说话
        var low: Float = 0
        let speech = (0..<48_000).map { i -> Float in low += (Float.random(in: -1...1) - low) * 0.25; return i % 24_000 < 15_000 ? low * 0.5 : 0 }
        let (began, before) = (ContinuousClock.now, cpu())
        print("开始：内存 \(Int(memory())) MB")
        for tick in 1...hours * 36_000 {
            let now = Double(tick) / 10
            for i in 0..<10 {
                let from = now - 0.1 + Double(i) * 0.01
                microphone.hear!(Heard(samples: Array(speech[i * 441..<(i + 1) * 441]), from: from * 0.9999, to: from * 0.9999 + 0.01))
                computer.hear!(Heard(samples: Array(speech[(tick % 10) * 4800 + i * 480..<(tick % 10) * 4800 + (i + 1) * 480]), from: from, to: from + 0.01))
            }
            await tape.step(at: Moment(awake: now, real: now))
            while await tape.look.seconds < tick / 10 - 3 { try await Task.sleep(for: .milliseconds(1)); await tape.step(at: Moment(awake: now, real: now)) }
            if tick % 6000 == 0 { print("录到 \(tick / 600) 分钟：内存 \(String(format: "%.1f", memory())) MB，用掉 CPU \(String(format: "%.1f", cpu() - before)) 秒，真时间 \(began.duration(to: .now))") }
        }
        let sound = folder.appending(path: "soak.m4a"), cut = folder.appending(path: "cut.m4a")
        try FileManager.default.copyItem(at: sound, to: cut)
        let end = Moment(awake: Double(hours) * 3600, real: Double(hours) * 3600), stopping = ContinuousClock.now
        let done = await tape.finish(at: end)
        print("收尾用了 \(stopping.duration(to: .now))，一共 \(done.seconds ?? -1) 秒")
        for file in [sound, cut] {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize!, opening = ContinuousClock.now
            let asset = AVURLAsset(url: file), length = try await asset.load(.duration).seconds, opened = opening.duration(to: .now)
            let plain = ContinuousClock.now, whole = try AVAudioFile(forReading: file), openedPlain = plain.duration(to: .now)
            let buffer = AVAudioPCMBuffer(pcmFormat: whole.processingFormat, frameCapacity: 4800)!, seeking = ContinuousClock.now
            for at in [10_000.0, 60, 5000, 9000] { whole.framePosition = AVAudioFramePosition(at * 48_000); try whole.read(into: buffer) }
            print("\(file.lastPathComponent)：\(String(format: "%.1f", Double(size) / 1e6)) MB，\(length) 秒；AVAsset 打开 \(opened)，AVAudioFile 打开 \(openedPlain)，跳四处 \(seeking.duration(to: .now))")
        }
        try FileManager.default.removeItem(at: folder)
    }
}
