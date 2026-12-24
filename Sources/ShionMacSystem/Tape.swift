import AVFoundation
import Accelerate
import CoreAudio
import ShionKit
import Synchronization

/// 现在几点：awake 是开机以来的秒数，Mac 睡着的时候不走，声音设备用的也是它；real 是睡着也走的。
struct Moment: Sendable {
    var awake: Double, real: Double
    static var now: Moment {
        Moment(awake: AVAudioTime.seconds(forHostTime: mach_absolute_time()), real: AVAudioTime.seconds(forHostTime: mach_continuous_time()))
    }
}

/// 一路声音，按录到的时刻一段接一段摆好，等着写进文件。位置都是整段录音里的第几帧。
struct Lane {
    static let rate = 48_000
    /// 摆到哪里了。
    private(set) var end = 0
    private var waiting: [Float] = []       // 摆好了还没写的，最后一帧就在 end 前面
    private var last: Float = 0

    mutating func add(_ samples: [Float], from: Int, to: Int) {
        let off = from - end, broken = off > Self.rate / 200
        if broken { fill(to: from) }        // 差了 5 毫秒以上，是中间断过，空着
        // 设备的时钟和电脑的走得不一样快。差出来的那几帧在这一段里拉匀，听不出来；才差一两帧就先攒着
        let count = broken || abs(off) < 4 ? to - from : to - end
        // 大半已经有了的不要：换设备时，新旧两套会同时交一小会儿
        guard count > (to - from) / 2, let next = samples.last else { return }
        waiting += count == samples.count ? samples : vDSP.linearInterpolate(elementsOf: [last] + samples + [next], using:
            vDSP.ramp(withInitialValue: Float(samples.count) / Float(count), increment: Float(samples.count) / Float(count), count: count))
        last = next; end += count
    }
    mutating func fill(to frame: Int) {
        guard frame > end else { return }
        waiting += [Float](repeating: 0, count: frame - end); last = 0; end = frame
    }
    func first(_ count: Int) -> ArraySlice<Float> { waiting.prefix(count) }
    mutating func drop(_ count: Int) { waiting.removeFirst(count) }
}

/// 正在录的这一段：两路声音从设备里收来，摆到同一条时间线上，边摆边写进一个文件，左边是麦克风，右边是电脑。
/// 全在后台，界面卡住也照录。
actor Tape {
    /// 给界面看的样子。
    struct Look: Equatable, Sendable { var seconds = 0, tracks: [Recorder.Source: Recorder.Track] = [:], levels: [Recorder.Source: Double] = [:], trouble: Problem? }

    private final class Line {
        var isOn = false, lane = Lane(), pickup: (any Pickup)?, problem: Problem?
        /// 用户开过、关过几次。关掉以后旧设备还会交来一点，哪怕马上又开了也不要。
        var turns = 0
        /// 最近一次来声音、最近一次听得见，都是开机以来的秒数。
        var heard = 0.0, loud = 0.0, level = 0.0
    }
    /// 写盘会卡住线程，断电也不丢的那种一次要几十毫秒：自己占一条队列，不和别的活互相等。
    private nonisolated let queue = DispatchSerialQueue(label: "org.shion.recorder.tape", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private(set) var recording: Recording
    private(set) var look = Look()
    nonisolated let folder: URL
    private let pickup: @Sendable (Recorder.Source) -> any Pickup
    private let inbox = Mutex<[(source: Recorder.Source, turns: Int, heard: Heard)]>([])
    private let lines = [Recorder.Source: Line](uniqueKeysWithValues: Recorder.Source.allCases.map { ($0, Line()) })
    private let writer: AVAssetWriter, track: AVAssetWriterInput.SampleBufferReceiver, format: CMAudioFormatDescription
    private let began: Moment
    private var now: Moment, written = 0, synced = 0, slept = 0.0

    init(_ recording: Recording, in folder: URL, at now: Moment, pickup: @escaping @Sendable (Recorder.Source) -> any Pickup) throws {
        self.recording = recording; self.folder = folder; self.pickup = pickup; began = now; self.now = now
        writer = try AVAssetWriter(url: recording.sound(in: folder), fileType: .m4a)
        // 每秒落一小段。被强行结束也只丢最后一秒，前面的不用修就能放
        writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
        track = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Lane.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64_000]))
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Lane.rate), channels: 2, interleaved: true)!.formatDescription
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        try recording.save(in: folder)
    }

    /// 建文件要碰磁盘，不占着主线程。
    @concurrent static func begin(_ recording: Recording, in folder: URL, pickup: @escaping @Sendable (Recorder.Source) -> any Pickup) async throws -> Tape {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try Tape(recording, in: folder, at: .now, pickup: pickup)
    }

    // MARK: 开关

    func turn(_ source: Recorder.Source, on: Bool) {
        let line = lines[source]!
        guard line.isOn != on else { return }
        line.pickup?.close(); line.pickup = nil; line.problem = nil
        collect(until: now)             // 关之前已经交来的，还没轮到收，也不能丢
        line.isOn = on; line.turns += 1; line.loud = now.awake
        if on { open(source) }
    }

    private func open(_ source: Recorder.Source) {
        let line = lines[source]!, pickup = pickup(source), turns = line.turns
        line.pickup?.close(); line.pickup = pickup
        line.heard = .infinity          // 用户可能正对着权限的询问，先不催
        Task {
            var problem: Problem?, refused = false
            do { try await pickup.open { heard in self.inbox.withLock { $0.append((source, turns, heard)) } } }
            catch let reason as RecorderProblem { problem = Problem(reason); refused = reason == .microphoneDenied || reason == .computerDenied }
            catch { problem = Problem(RecorderProblem.deviceFailed, ["reason": "\((error as? AudioHardwareError)?.error ?? kAudioHardwareUnspecifiedError)"]) }
            // 等的时候又关掉、换掉了，现在才开成的不能留着
            guard line.pickup === pickup else { pickup.close(); return }
            line.problem = problem; line.heard = now.awake
            // 没给权限，再开也没用，等用户改了设置自己来开
            if refused { line.isOn = false; line.pickup = nil }
            if problem == nil, !recording.sources.contains(source) { recording.sources.append(source); save() }
        }
    }

    // MARK: 一轮一轮地写

    /// 每 0.1 秒一轮，直到取消，或者写不进磁盘了。写不进的，最后一轮要让界面看到。
    func run(_ show: @Sendable (Look) -> Void) async {
        while !Task.isCancelled {
            step(at: .now); show(look)
            if look.trouble != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func step(at now: Moment) {
        collect(until: now)
        let on = lines.values.filter(\.isOn), current = frame(now.awake)
        // 设备总要晚一点才交，等两边都到齐再写；有一边迟迟不来，最多等它一秒
        do { try write(to: max(on.map(\.lane.end).min() ?? current, current - Lane.rate)); try sync() } catch { look.trouble = Problem(RecorderProblem.unwritable) }
        // 换了麦克风、拔了耳机、睡醒、系统的声音服务重启，都是同一个办法：重新打开
        for (source, line) in lines where line.isOn && line.heard.isFinite && (now.awake - line.heard > 3 || line.pickup?.isCurrent == false) { open(source) }
        look.seconds = written / Lane.rate
        look.levels = lines.mapValues(\.level)
        look.tracks = lines.mapValues { Recorder.Track(isOn: $0.isOn, silent: $0.isOn ? max(0, Int(now.awake - $0.loud)) : 0, problem: $0.problem) }
    }

    /// 收尾：来了的都写完，文件变成普通的 m4a。中途或者收尾写不成的，`seconds` 空着，和被强行结束的一样找回。
    func finish(at now: Moment) async -> Recording {
        for line in lines.values { line.pickup?.close(); line.pickup = nil }
        collect(until: now)
        do {
            // 平常一两轮就写完。编码器要是一直不收，十秒以后也收尾，前面写进去的都在
            for _ in 0..<2000 where written < frame(now.awake) { try write(to: frame(now.awake)); try? await Task.sleep(for: .milliseconds(5)) }
            // 磁盘满了，它过一会儿才在后台发现。已经失败的就不用再收尾了
            guard writer.status == .writing else { throw writer.error ?? RecorderProblem.unwritable }
            track.finish()
            await withCheckedContinuation { done in writer.finishWriting { done.resume() } }
            if let error = writer.error { throw error }
            if look.trouble == nil { recording.seconds = Double(written) / Double(Lane.rate) }
            try recording.save(in: folder)
        } catch { recording.seconds = nil; look.trouble = Problem(RecorderProblem.unwritable) }
        return recording
    }

    /// 录音里的第几帧。
    private func frame(_ time: Double) -> Int { Int(((time - began.awake) * Double(Lane.rate)).rounded()) }

    /// 把设备交来的都摆好，顺便量音量，看看中间有没有睡着过。
    private func collect(until now: Moment) {
        self.now = now
        for line in lines.values { line.level = 0 }
        for (source, turns, heard) in inbox.withLock({ let all = $0; $0 = []; return all }) {
            let line = lines[source]!
            guard line.isOn, line.turns == turns else { continue }
            line.lane.add(heard.samples, from: frame(heard.from), to: frame(heard.to)); line.heard = now.awake
            let peak = vDSP.maximumMagnitude(heard.samples)
            line.level = max(line.level, min(1, max(0, 1 + 20 * log10(Double(peak)) / 60)))      // 零下 60 分贝是 0，满格是 1
            if peak > 0.001 { line.loud = now.awake }
        }
        let away = (now.real - began.real) - (now.awake - began.awake)
        if away - slept > 1 {
            recording.sleeps.append(.init(at: Double(frame(now.awake)) / Double(Lane.rate), seconds: away - slept))
            slept = away; save()
        }
    }

    private func write(to end: Int) throws {
        while written < end {
            let count = min(end - written, Lane.rate)
            var mixed = [Float](repeating: 0, count: count * 2)
            for (i, source) in Recorder.Source.allCases.enumerated() {
                lines[source]!.lane.fill(to: written + count)
                for (j, sample) in lines[source]!.lane.first(count).enumerated() { mixed[j * 2 + i] = sample }
            }
            let piece = CMReadySampleBuffer(audioDataBuffer: CMReadOnlyDataBlockBuffer(mixed.withUnsafeBytes { Data($0) }), formatDescription: format, sampleCount: count,
                                            presentationTimeStamp: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(Lane.rate)))
            guard try track.appendImmediately(CMReadySampleBuffer(piece)) else { return }        // 上一块还没压完，下一轮再给
            for line in lines.values { line.lane.drop(count) }
            written += count
        }
    }

    /// 每 5 秒真的落到磁盘上，断电也还在。
    private func sync() throws {
        guard written - synced > 5 * Lane.rate else { return }
        synced = written
        let file = try FileHandle(forReadingFrom: recording.sound(in: folder))
        _ = fcntl(file.fileDescriptor, F_FULLFSYNC)
        try file.close()
    }

    private func save() { do { try recording.save(in: folder) } catch { look.trouble = Problem(RecorderProblem.unwritable) } }
}
