import AVFoundation
import CoreAudio
import ShionKit
import Testing
@testable import ShionMacSystem

/// 造出来的一路声音：什么时候来了什么，由测试说。
private final class FakePickup: Pickup, @unchecked Sendable {
    var hear: (@Sendable (Heard) -> Void)?, isCurrent = true, opened = false, closing = false, closed = false
    /// 放了它，关设备就卡在那里，直到测试放行：收尾停在半路是什么样，靠它看。
    var gate: DispatchSemaphore?
    private let refusal: (any Error)?, asks: Bool, asked = AsyncStream.makeStream(of: Void.self)
    /// asks：权限的询问留在屏幕上，answer() 才算点了允许。
    init(_ refusal: (any Error)? = nil, asks: Bool = false) { self.refusal = refusal; self.asks = asks }
    func answer() { asked.continuation.finish() }
    var isSettled: Bool { hear != nil || refusal != nil || closed }
    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws {
        if asks { for await _ in asked.stream {} }
        if let refusal { throw refusal }
        self.hear = hear; opened = true
    }
    func close() { closing = true; gate?.wait(); closed = true; hear = nil }
}

/// 造出来的设备们，按打开的次序留着。
private final class Studio: @unchecked Sendable {
    var opened: [Recorder.Source: [FakePickup]] = [:], refusals: [Recorder.Source: [any Error]] = [:]
    func make(_ source: Recorder.Source) -> any Pickup {
        let refusal = refusals[source, default: []].isEmpty ? nil : refusals[source]!.removeFirst()
        let pickup = FakePickup(refusal)
        opened[source, default: []].append(pickup)
        return pickup
    }
}

/// 一个麦克风或者声卡。它自以为一秒收 rate 个，其实时钟快慢差 drift。
private struct Device {
    var rate = 48_000.0, drift = 0.0, taken = 0

    /// 每个整秒过半时响一声，20 毫秒，中间最响。别的时候没有声音。
    static func sound(_ time: Double) -> Float {
        let off = time - time.rounded(.down) - 0.5
        guard abs(off) < 0.01 else { return 0 }
        let tone = sin(off * 1000 * 2 * Double.pi), swell = 1 + cos(off * 100 * Double.pi)
        return Float(tone * swell * 0.4)
    }
    /// 到 time 为止新来的，10 毫秒一段。
    mutating func arrive(until time: Double, from began: Double) -> [Heard] {
        let real = rate * (1 + drift), n = Int(rate / 100)
        var all: [Heard] = []
        while Double(taken + n) / real <= time - began {
            let start = began + Double(taken) / real
            all.append(Heard(samples: (0..<n).map { Self.sound(start - began + Double($0) / real) }, from: start, to: start + Double(n) / rate))
            taken += n
        }
        return all
    }
}

/// macOS 26 上，系统交来的电脑声音会突然断断续续，再就全是死静。认得出来才能重开；正常说话的停顿不能算坏。
@Suite struct HealthTests {
    /// 一秒 100 段，每段 10 毫秒。sound：第几段到第几毫秒为止有声音，后面是零。
    private func good(after seconds: Double, _ sound: (Int) -> Int) -> Double {
        var health = Health(since: 0)
        for i in 0..<Int(seconds * 100) {
            let samples = (0..<480).map { $0 < sound(i) * 48 ? Float(0.3) : 0 }
            health.take(Heard(samples: samples, from: Double(i) / 100, to: Double(i + 1) / 100))
        }
        return health.good
    }
    @Test func tellsBrokenSoundFromPauses() {
        #expect(good(after: 10) { _ in 10 } > 9.9)
        #expect(good(after: 10) { $0 % 200 < 120 ? 10 : 0 } > 9, "说 1.2 秒停 0.8 秒，是正常说话")
        #expect(good(after: 10) { $0 < 500 ? 10 : 0 } < 5.1, "全是死静")
        #expect(good(after: 10) { $0 < 500 ? 10 : [0, 10, 4, 0, 10, 10, 0, 1, 10, 0][$0 % 10] } < 5.1, "断断续续")
    }
}

/// 换设备的时候，新旧两套会同时交一小会儿，两套的时刻还差几毫秒。重的不能挤进去，不然那一下会咔哒一声。
@Suite struct LaneTests {
    @Test func dropsWhatItAlreadyHas() {
        func tone(_ from: Int) -> [Float] { (0..<480).map { i -> Float in sinf(Float(from + i) * 0.0576) * 0.5 } }
        var lane = Lane()
        for i in 0..<100 {
            lane.add(tone(i * 480), from: i * 480, to: (i + 1) * 480)
            if (40..<60).contains(i) { lane.add(tone(i * 480 + 200), from: i * 480 + 200, to: (i + 1) * 480 + 200) }
        }
        let all = Array(lane.first(48_000)), jumps = zip(all, all.dropFirst()).map { abs($0 - $1) }
        #expect(lane.end >= 48_000 && jumps.max()! < 0.06, "跳了 \(jumps.max()!)")
    }
}

/// 声卡把声道交错放在一块里，或者一个声道一块，都要听得到：话筒插在第二个口上是常事。
@Suite struct DevicePickupTests {
    /// 每块几个声道。第几个声道就全是几。
    private func mono(_ blocks: [Int]) -> [Float] {
        let list = AudioBufferList.allocate(maximumBuffers: blocks.count); defer { free(list.unsafeMutablePointer) }
        var next: Float = 1, held: [UnsafeMutablePointer<Float>] = []; defer { held.forEach { $0.deallocate() } }
        for (i, channels) in blocks.enumerated() {
            let data = UnsafeMutablePointer<Float>.allocate(capacity: 3 * max(channels, 1)); held.append(data)
            for frame in 0..<3 { for channel in 0..<channels { data[frame * channels + channel] = next + Float(channel) } }
            next += Float(channels)
            list[i] = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(3 * channels * MemoryLayout<Float>.size), mData: channels == 0 ? nil : data)
        }
        return DevicePickup.mono(list.unsafePointer)
    }
    @Test func hearsTheFirstTwoChannelsHoweverTheyAreLaidOut() {
        #expect(mono([1]) == [1, 1, 1] && mono([2]) == [1.5, 1.5, 1.5] && mono([1, 1]) == [1.5, 1.5, 1.5])
        #expect(mono([8]) == [1.5, 1.5, 1.5] && mono([1, 1, 1, 1]) == [1.5, 1.5, 1.5] && mono([1, 2]) == [1.5, 1.5, 1.5])
        #expect(mono([0, 1]) == [1, 1, 1] && mono([0]).isEmpty, "没有内容的那一块跳过")
    }
}

@Suite final class RecorderTests: Sendable {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "shion-recorder-" + UUID().uuidString)
    private let studio = Studio()
    private let began = Moment(awake: 1000, real: 5000)
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func at(_ seconds: Double, asleep: Double = 0) -> Moment { Moment(awake: began.awake + seconds, real: began.real + seconds + asleep) }

    private func tape(_ sources: Recorder.Source...) async throws -> Tape {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let studio = studio
        let tape = try Tape(Recording(id: "one", started: Date(timeIntervalSince1970: 1_800_000_000)), in: folder, at: began) { studio.make($0) }
        for source in sources { await tape.turn(source, on: true) }
        try await opened(sources.count)
        return tape
    }
    /// 打开设备是另外一个任务，等它好了再往下。
    private func opened(_ count: Int) async throws {
        let studio = studio
        try await until("设备没打开") { studio.opened.values.joined().filter(\.isSettled).count >= count }
    }
    private func until(_ late: Comment, _ ready: @Sendable () -> Bool) async throws {
        for _ in 0..<1000 { if ready() { return }; try await Task.sleep(for: .milliseconds(5)) }
        Issue.record(late)
    }

    /// 每半声响在文件里的第几毫秒，差多少。没听到的不算。
    private func bells(_ file: URL, channel: Int) throws -> [Int: Double] {
        let file = try AVAudioFile(forReading: file), buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        var found: [Int: Double] = [:]
        for second in 0..<Int(buffer.frameLength) / 48_000 {
            var power = 0.0, moment = 0.0
            for i in second * 48_000 ..< (second + 1) * 48_000 { let x = Double(buffer.floatChannelData![channel][i]); power += x * x; moment += x * x * Double(i) }
            if power > 1 { found[second] = (moment / power / 48 - Double(second) * 1000 - 500) }
        }
        return found
    }

    /// 几个设备一起从 start 录到 end，每 0.1 秒一轮。没开着的设备收了也没人要。
    private func play(_ tape: Tape, _ devices: inout [Recorder.Source: Device], from start: Double = 0, to end: Double) async {
        for tick in Int((start * 10).rounded()) + 1 ... Int((end * 10).rounded()) {
            for source in devices.keys {
                for heard in devices[source]!.arrive(until: began.awake + Double(tick) / 10, from: began.awake) { studio.opened[source]?.last?.hear?(heard) }
            }
            await tape.step(at: at(Double(tick) / 10))
        }
    }

    @Test func bothSidesStayTogetherWhenClocksDrift() async throws {
        let tape = try await tape(.microphone, .computer)
        // 差千分之五，30 秒就差出 150 毫秒，抵得上真设备录三小时
        var devices = [Recorder.Source.microphone: Device(rate: 44_100, drift: 0.005), .computer: Device(drift: -0.003)]
        await play(tape, &devices, to: 30)
        let done = await tape.finish(at: at(30))
        #expect(abs(done.seconds! - 30) < 0.01)
        for channel in 0...1 {
            let bells = try bells(done.sound(in: folder), channel: channel)
            #expect(bells.count == 30 && bells.values.allSatisfy { abs($0) < 2 }, "\(bells)")
        }
    }

    /// 设备总要晚一点才交出来。没等它就写，每一轮都会缺一小块。
    @Test func waitsForSoundThatComesLate() async throws {
        let tape = try await tape(.computer)
        for tick in 1...500 {
            let now = Double(tick) / 100, from = now - 0.05
            let tone = (0..<480).map { i -> Float in Float(sin((from + Double(i) / 48_000) * 440 * 2 * Double.pi) * 0.5) }
            if from >= 0 { studio.opened[.computer]![0].hear!(Heard(samples: tone, from: began.awake + from, to: began.awake + from + 0.01)) }
            if tick % 10 == 0 { await tape.step(at: at(now)) }
        }
        let file = try AVAudioFile(forReading: await tape.finish(at: at(5)).sound(in: folder)), buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let right = Array(UnsafeBufferPointer(start: buffer.floatChannelData![1], count: Int(buffer.frameLength)))
        let quietest = (50..<450).map { i -> Float in right[i * 480..<(i + 1) * 480].map { abs($0) }.max()! }.min()!
        #expect(quietest > 0.4, "中间有一块只有 \(quietest)")
    }

    @Test func turningOneSideOffLeavesTheOtherAlone() async throws {
        let tape = try await tape(.microphone, .computer)
        var devices = [Recorder.Source.microphone: Device(), .computer: Device()]
        await play(tape, &devices, to: 3)
        await tape.turn(.microphone, on: false)
        await play(tape, &devices, from: 3, to: 6)
        #expect(studio.opened[.microphone]![0].closed)
        await tape.turn(.microphone, on: true); try await opened(3)
        await tape.turn(.computer, on: true)
        #expect(studio.opened[.computer]!.count == 1, "本来就开着，不能关了重开")
        await play(tape, &devices, from: 6, to: 9)
        let done = await tape.finish(at: at(9))
        let mine = try bells(done.sound(in: folder), channel: 0), theirs = try bells(done.sound(in: folder), channel: 1)
        #expect(mine.keys.sorted() == [0, 1, 2, 6, 7, 8] && theirs.keys.sorted() == Array(0..<9))
        #expect((Array(mine.values) + Array(theirs.values)).allSatisfy { abs($0) < 2 }, "\(mine) \(theirs)")
    }

    /// 关掉一路之前已经交来、还没轮到收的，一点不能丢；关掉以后旧设备才交来的，哪怕马上又开了，也不能混进去。
    @Test(arguments: [true, false]) func turningOffKeepsWhatCameBefore(again: Bool) async throws {
        let tape = try await tape(.microphone, .computer)
        var devices = [Recorder.Source.microphone: Device(), .computer: Device()]
        await play(tape, &devices, to: 2.4)
        let old = try #require(studio.opened[.microphone]![0].hear)
        for heard in devices[.microphone]!.arrive(until: began.awake + 2.6, from: began.awake) { old(heard) }       // 第三声刚响完
        await tape.turn(.microphone, on: false)
        if again { await tape.turn(.microphone, on: true); try await opened(3) }
        for heard in devices[.microphone]!.arrive(until: began.awake + 3.6, from: began.awake) { old(heard) }       // 旧设备还没关严，又交来一声
        await play(tape, &devices, from: 2.4, to: 5)
        let done = await tape.finish(at: at(5))
        let mine = try bells(done.sound(in: folder), channel: 0), theirs = try bells(done.sound(in: folder), channel: 1)
        #expect(mine.keys.sorted() == (again ? [0, 1, 2, 4] : [0, 1, 2]) && theirs.keys.sorted() == Array(0..<5), "\(mine) \(theirs)")
    }

    /// 换了麦克风，或者设备三秒没动静（系统的声音服务重启、睡醒），都要重新打开，后面的声音还在原来的钟点上。
    @Test(arguments: [true, false]) func aBrokenMicrophoneIsOpenedAgain(replaced: Bool) async throws {
        let tape = try await tape(.microphone)
        var devices = [Recorder.Source.microphone: Device()]
        await play(tape, &devices, to: 2)
        let first = studio.opened[.microphone]![0]
        if replaced { first.isCurrent = false } else { first.hear = nil }
        await play(tape, &devices, from: 2, to: replaced ? 2.1 : 5.2); try await opened(2)
        #expect(studio.opened[.microphone]!.count == 2 && first.closed)
        await play(tape, &devices, from: replaced ? 2.1 : 5.2, to: 9)
        let done = await tape.finish(at: at(9)), bells = try bells(done.sound(in: folder), channel: 0)
        #expect(bells.keys.sorted() == (replaced ? Array(0..<9) : [0, 1, 5, 6, 7, 8]) && bells.values.allSatisfy { abs($0) < 2 }, "\(bells)")
    }

    /// 权限的询问还在屏幕上，用户就又关掉了。等他点完，设备不能自己开着。
    @Test func aSourceTurnedOffWhileAskingStaysOff() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pickup = FakePickup(asks: true)
        let tape = try Tape(Recording(id: "one", started: .now), in: folder, at: began) { _ in pickup }
        await tape.turn(.microphone, on: true); await tape.turn(.microphone, on: false)
        pickup.answer()
        try await until("自己开着了") { pickup.opened && pickup.hear == nil }
    }

    @Test func aRefusedSourceTurnsItselfOffAndSaysWhy() async throws {
        studio.refusals[.computer] = [RecorderProblem.computerDenied]
        let tape = try await tape(.microphone, .computer)
        var devices = [Recorder.Source.microphone: Device()]
        await play(tape, &devices, to: 8)
        #expect(await tape.look.tracks[.computer] == Recorder.Track(isOn: false, problem: Problem(RecorderProblem.computerDenied)))
        #expect(studio.opened[.computer]!.count == 1, "没给权限还反复去开")
        let done = await tape.finish(at: at(8))
        #expect(done.sources == [.microphone], "没录到的那一路不能说录了")
        #expect(try bells(done.sound(in: folder), channel: 0).count == 8)
    }

    /// 没插麦克风，或者设备出错了：说清楚为什么，过三秒自己再试，后面的照样录到。
    @Test(arguments: [true, false]) func aMicrophoneThatDidNotOpenIsTriedAgain(missing: Bool) async throws {
        let refusal: any Error = missing ? RecorderProblem.microphoneMissing : AudioHardwareError(kAudioHardwareNotRunningError)
        studio.refusals[.microphone] = [refusal]
        let why = missing ? Problem(RecorderProblem.microphoneMissing) : Problem(RecorderProblem.deviceFailed, ["reason": "\(kAudioHardwareNotRunningError)"])
        let tape = try await tape(.microphone)
        var devices = [Recorder.Source.microphone: Device()]
        await play(tape, &devices, to: 2)
        #expect(await tape.look.tracks[.microphone] == Recorder.Track(isOn: true, silent: 2, problem: why))
        await play(tape, &devices, from: 2, to: 3.2); try await opened(2)
        await play(tape, &devices, from: 3.2, to: 6)
        #expect(await tape.look.tracks[.microphone]?.problem == nil)
        let done = await tape.finish(at: at(6)), bells = try bells(done.sound(in: folder), channel: 0)
        #expect(bells.keys.sorted() == [3, 4, 5] && bells.values.allSatisfy { abs($0) < 2 }, "\(bells)")
    }

    @Test func aKilledRecordingIsFoundAndPlaysFromAnySecond() async throws {
        let tape = try await tape(.microphone, .computer)
        var devices = [Recorder.Source.microphone: Device(), .computer: Device()]
        await play(tape, &devices, to: 10)
        for _ in 0..<300 {      // 写文件的在后面赶，等它一下
            await tape.step(at: at(10))
            if let written = try? await AVURLAsset(url: folder.appending(path: "one.m4a")).load(.duration).seconds, written > 8.5 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        // 没收尾就把文件夹整个抄走，抄到的就是被强行结束那一刻磁盘上的样子
        let left = folder.appending(path: "left")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        for name in ["one.m4a", "one.json"] { try FileManager.default.copyItem(at: folder.appending(path: name), to: left.appending(path: name)) }
        let recorder = await Recorder(), found = await recorder.unfinished(in: left)
        #expect(found.count == 1 && Set(found[0].sources) == [.microphone, .computer])
        #expect(found[0].seconds! > 8 && found[0].seconds! <= 10)
        for channel in 0...1 {
            let bells = try bells(found[0].sound(in: left), channel: channel)
            #expect(bells.count >= 8 && bells.values.allSatisfy { abs($0) < 2 }, "\(bells)")
        }
        #expect(await recorder.unfinished(in: left).isEmpty)
    }

    /// 刚点开始、权限还没点就被强行结束：什么也没录到，不能每次打开都来问要不要找回。录到两三秒的就要留。
    @Test func anEmptyOneIsNotOffered() async throws {
        let tape = try await tape(), left = folder.appending(path: "left"), recorder = await Recorder()
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        func copy() throws { for name in ["one.m4a", "one.json"] { try FileManager.default.copyItem(at: folder.appending(path: name), to: left.appending(path: name)) } }
        await tape.step(at: at(0.1)); try copy()
        #expect(await recorder.unfinished(in: left).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: left.path).isEmpty, "空文件没收走")

        await tape.turn(.computer, on: true); try await opened(1)
        var devices = [Recorder.Source.computer: Device()]
        await play(tape, &devices, from: 0.1, to: 4)
        for _ in 0..<300 {
            await tape.step(at: at(4))
            if let written = try? await AVURLAsset(url: folder.appending(path: "one.m4a")).load(.duration).seconds, written > 1.5 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try copy()
        #expect(await recorder.unfinished(in: left).first?.seconds ?? 0 > 1.5)
    }

    /// 交给提问的说明：时刻是整毫秒，一次比一次晚；同一毫秒里又睡一次的并成一次。
    @Test func whatGoesWithTheQuestion() {
        var one = Recording(id: "one", started: Date(timeIntervalSince1970: 1_800_000_000), sources: [.computer])
        #expect(one.info == RecordingInfo(startedAt: one.started, sources: [.computer]))
        one.sleeps = [.init(at: 60.0004, seconds: 600.25), .init(at: 60.0003, seconds: 2), .init(at: 90, seconds: 0.0001)]; one.sources = []
        #expect(one.info == RecordingInfo(startedAt: one.started, sources: [.microphone, .computer], sleeps: [RecordingSleep(atMs: 60_000, ms: 602_250), RecordingSleep(atMs: 90_000, ms: 1)]))
    }

    /// 一点声音也没写进去的才收走，拿不准的都留着。
    @Test func onlyBareOnesAreCleared() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func box(_ name: String, _ body: Int = 0, long: Bool = false, size: Int? = nil) -> Data {
            let real = size ?? body + (long ? 16 : 8)
            func bytes(_ n: Int, _ count: Int) -> [UInt8] { (0..<count).reversed().map { UInt8(n >> ($0 * 8) & 255) } }
            return Data(bytes(long ? 1 : real, 4) + Array(name.utf8) + (long ? bytes(real, 8) : []) + [UInt8](repeating: 7, count: body))
        }
        func isBare(_ parts: Data...) throws -> Bool { let file = folder.appending(path: UUID().uuidString); try parts.reduce(Data(), +).write(to: file); return Recording.isBare(file) }
        #expect(try isBare() && isBare(box("ftyp", 20), box("free", 0)) && isBare(box("ftyp", 20), box("wide"), box("mdat")) && isBare(box("ftyp", 20), box("moov", 600)) && isBare(box("ftyp", 20), box("mdat", long: true)))
        #expect(try !isBare(box("ftyp", 20), box("mdat", 100)) && !isBare(box("ftyp", 20), box("moov", 600), box("moof", 90), box("mdat", 100)) && !isBare(box("ftyp", 20), box("mdat", 100, long: true)))
        #expect(try isBare(box("ftyp", 20), box("wide"), box("mdat", 24, size: 0)), "头两三秒的，还没有目录")
        #expect(try !isBare(box("ftyp", 20), box("mdat", 40_000, size: 0)) && !isBare(box("ftyp", 20), box("moov", 600), box("mdat", 24, size: 0)), "写了更久的，或者已经有目录的")
        #expect(try !isBare(Data("不是声音".utf8)) && !isBare(box("ftyp", 20), Data([0, 0, 0])), "看不懂的、头只剩半截的")
        #expect(try !isBare(box("ftyp", 20), box("moov", 10, size: 600)) && !isBare(box("ftyp", 20), box("free", 4, long: true, size: 900)), "正文只写了一半的")
        #expect(!Recording.isBare(folder.appending(path: "没有这个文件")))
    }

    /// 几点开始的留到毫秒：马上发和重开以后再发，说的是同一刻。以前存的只有整秒，也认得。
    @Test func whenItStartedSurvivesReopening() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let one = Recording(id: "one", started: Date(timeIntervalSince1970: 1_800_000_000.873), sources: [.computer], sleeps: [.init(at: 1.5, seconds: 60)])
        try one.save(in: folder); for id in ["one", "old"] { try Data().write(to: folder.appending(path: id + ".m4a")) }
        try Data(#"{"id":"old","started":"2027-01-15T08:00:00Z","sources":["microphone"],"sleeps":[]}"#.utf8).write(to: folder.appending(path: "old.json"))
        let all = Recording.all(in: folder)
        #expect(all.map(\.id) == ["old", "one"] && all[0].started == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(try Wire.encode(all[1].info) == Wire.encode(one.info))
    }

    /// 一时读不出多长，不能就记成 0 秒，不然以后再也找不回来。
    @Test func oneThatCannotBeReadNowIsTriedAgain() async throws {
        let tape = try await tape(.computer)
        var devices = [Recorder.Source.computer: Device()]
        await play(tape, &devices, to: 3)
        var left = await tape.finish(at: at(3))
        left.seconds = nil; try left.save(in: folder)
        let sound = left.sound(in: folder), away = folder.appending(path: "away"), recorder = await Recorder()
        try FileManager.default.moveItem(at: sound, to: away); try Data("不是声音".utf8).write(to: sound)
        #expect(await recorder.unfinished(in: folder) == [left])
        try FileManager.default.removeItem(at: sound); try FileManager.default.moveItem(at: away, to: sound)
        let found = await recorder.unfinished(in: folder)
        #expect(found.count == 1 && abs((found.first?.seconds ?? 0) - 3) < 0.1)
        #expect(await recorder.unfinished(in: folder).isEmpty)
    }

    @Test func sleepTakesNoRoomButIsWrittenDown() async throws {
        let tape = try await tape(.computer)
        var devices = [Recorder.Source.computer: Device()]
        await play(tape, &devices, to: 2)
        await tape.step(at: at(2, asleep: 3600))
        await tape.step(at: at(4, asleep: 3600))
        let done = await tape.finish(at: at(4, asleep: 3600))
        #expect(abs(done.seconds! - 4) < 0.01)
        #expect(done.sleeps == [Recording.Sleep(at: 2, seconds: 3600)])
        #expect(Recording.all(in: folder) == [done])
    }

    @Test func saysHowLoudAndHowLongSilent() async throws {
        let tape = try await tape(.microphone)
        var devices = [Recorder.Source.microphone: Device()], loudest = 0.0
        for tick in 0..<6 { await play(tape, &devices, from: Double(tick) / 10, to: Double(tick + 1) / 10); loudest = max(loudest, await tape.look.levels[.microphone]!) }
        #expect(loudest > 0.9)
        devices = [:]       // 之后一点声音都没有，设备还在交空的
        for tick in 7...40 {
            let now = began.awake + Double(tick) / 10
            studio.opened[.microphone]![0].hear!(Heard(samples: [Float](repeating: 0, count: 4800), from: now - 0.1, to: now))
            await tape.step(at: at(Double(tick) / 10))
        }
        #expect(await tape.look.levels[.microphone] == 0)
        #expect(await tape.look.tracks[.microphone]?.silent == 3)
        #expect(studio.opened[.microphone]!.count == 1, "没声音不等于断了")
    }

    @MainActor @Test func theInterfaceSeesItStartAndStop() async throws {
        let studio = studio, recorder = Recorder { studio.make($0) }
        await recorder.start([.computer], in: folder)
        let first = recorder.recording
        await recorder.start([.microphone], in: folder)
        #expect(first != nil && recorder.recording == first, "正在录，再点一次不能另起一段")
        try await opened(1)
        var loudest = 0.0
        for _ in 0..<50 where recorder.seconds < 1 || loudest < 0.8 {        // 照真的时间走，机器忙的时候慢一点也等
            let now = Moment.now.awake
            let tone = (0..<4800).map { i -> Float in sinf(Float(i) / 8) * 0.5 }
            studio.opened[.computer]![0].hear!(Heard(samples: tone, from: now - 0.1, to: now))
            try await Task.sleep(for: .milliseconds(100)); loudest = max(loudest, recorder.levels[.computer] ?? 0)
        }
        #expect(recorder.seconds >= 1 && loudest > 0.8 && recorder.tracks[.computer]?.isOn == true && recorder.tracks[.microphone]?.isOn == false)
        #expect(await recorder.unfinished(in: folder).isEmpty, "正在录的不算没停好")
        let done = await recorder.stop()
        #expect(done?.id == first?.id && done?.sources == [.computer] && done!.seconds! >= 1)
        #expect(recorder.recording == nil && recorder.tracks.isEmpty)
        // 声音已经不在了也收拾得干净
        try FileManager.default.removeItem(at: done!.sound(in: folder)); try done?.remove(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    /// 刚点开始就点停，权限的询问还在屏幕上：停得下来，不留空文件，等他点完设备也不会自己开着。再点开始是新的一段。
    @MainActor @Test func stoppedRightAfterStarting() async throws {
        let asking = [FakePickup(asks: true), FakePickup(asks: true)], studio = studio
        nonisolated(unsafe) var left = asking
        let recorder = Recorder { source in left.isEmpty ? studio.make(source) : left.removeFirst() }
        let starting = Task { await recorder.start([.microphone, .computer], in: folder) }
        while recorder.recording == nil { await Task.yield() }
        #expect(await recorder.stop() == nil)
        await starting.value
        #expect(recorder.recording == nil && recorder.trouble == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

        await recorder.start([.computer], in: folder); try await opened(1)
        asking.forEach { $0.answer() }
        try await until("停了以后又开起来了") { asking.allSatisfy { $0.opened && $0.hear == nil } }
        #expect(recorder.recording != nil && recorder.tracks[.computer]?.isOn == true && recorder.tracks[.microphone]?.isOn == false)
        #expect(await recorder.stop()?.sources == [.computer])
    }

    /// 上一段迟到的消息，不能把新的一段停掉。
    @MainActor @Test func lateNewsFromTheLastOne() async throws {
        let studio = studio, recorder = Recorder { studio.make($0) }
        await recorder.start([.computer], in: folder)
        let old = try #require(recorder.recording?.id)
        await recorder.stop(); await recorder.start([.computer], in: folder)
        recorder.show(.init(seconds: 99, trouble: Problem(RecorderProblem.unwritable)), of: old)
        #expect(recorder.seconds < 90 && recorder.trouble == nil && recorder.recording != nil)
        await recorder.stop()
    }

    /// 收尾要写一会儿盘。这时候又点了停止，或者要退出程序：都等同一次写完，拿到同一段；再点开始的，等收好了接着录下一段。
    @MainActor @Test func everyoneWaitsForTheSameEnd() async throws {
        let studio = studio, recorder = Recorder { studio.make($0) }, gate = DispatchSemaphore(value: 0)
        await recorder.start([.computer], in: folder); try await opened(1)
        let id = try #require(recorder.recording?.id)
        let first = studio.opened[.computer]![0]; first.gate = gate
        var back = 0
        let stops = (0..<3).map { _ in Task { let done = await recorder.stop(); back += 1; return done } }
        let again = Task { await recorder.start([.computer], in: folder); back += 1 }
        try await until("没在收尾") { first.closing }
        try await Task.sleep(for: .milliseconds(100))
        #expect(back == 0 && recorder.recording?.id == id, "还没写完就说好了")
        gate.signal()
        var all: [Recording?] = []
        for stop in stops { all.append(await stop.value) }
        await again.value
        #expect(all[0]?.id == id && all[0]?.seconds != nil && all.allSatisfy { $0 == all[0] }, "\(all)")
        #expect(recorder.recording != nil && recorder.recording?.id != id)
        await recorder.stop()
    }

    /// 录到一半写不进去，自己停。停好了才说，界面一看到就去找回，得找得到。
    @MainActor @Test func troubleIsSaidOnceItCanBeFound() async throws {
        let pickup = FakePickup(asks: true), recorder = Recorder { _ in pickup }, gate = DispatchSemaphore(value: 0)
        pickup.gate = gate
        await recorder.start([.computer], in: folder)
        let id = try #require(recorder.recording?.id), files = FileManager.default, folder = folder
        // 已经开着的声音文件还写得进，说明写不进了：设备一开就要改说明
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        pickup.answer()
        try await until("没有自己停") { pickup.closing }
        var back = false
        let quit = Task { await recorder.stop(); back = true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!back && recorder.recording?.id == id && recorder.trouble == nil, "还没停好就说了")
        gate.signal(); await quit.value
        #expect(recorder.recording == nil && recorder.trouble == Problem(RecorderProblem.unwritable))
        #expect(await recorder.unfinished(in: folder).map(\.id) == [id])
    }

    /// 收尾的时候写不进去：说出来，也不能说成录好了，以后才找得回。
    @MainActor @Test func saysSoWhenTheEndCannotBeWritten() async throws {
        let studio = studio, recorder = Recorder { studio.make($0) }
        await recorder.start([.computer], in: folder); try await opened(1)
        let note = folder.appending(path: recorder.recording!.id + ".json")
        for _ in 0..<400 where try !String(contentsOf: note, encoding: .utf8).contains("computer") { try await Task.sleep(for: .milliseconds(5)) }
        try FileManager.default.removeItem(at: folder)
        let done = try #require(await recorder.stop())
        #expect(done.seconds == nil && recorder.trouble == Problem(RecorderProblem.unwritable) && recorder.recording == nil)
    }

    @MainActor @Test func saysSoWhenNothingCanBeWritten() async throws {
        try Data().write(to: folder)        // 要放录音的地方是个文件，不是文件夹
        let recorder = Recorder { _ in FakePickup() }
        await recorder.start([.computer], in: folder)
        #expect(recorder.recording == nil && recorder.trouble == Problem(RecorderProblem.unwritable))
    }
}
