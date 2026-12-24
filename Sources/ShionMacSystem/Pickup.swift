import AVFoundation
import CoreAudio
import Synchronization

/// 收到的一小段：单声道，录于 from 到 to。时刻是开机以来的秒数，Mac 睡着的时候不走。
@_spi(Testing) public struct Heard: Sendable {
    public var samples: [Float], from: Double, to: Double
    @_spi(Testing) public init(samples: [Float], from: Double, to: Double) {
        self.samples = samples
        self.from = from
        self.to = to
    }
}

/// 交来的声音是不是好好的。好声音很少有成片的零；断断续续的、全是死静的，连不满半秒。
struct Health: Sendable {
    /// 最近一次连着好了半秒，是几时。
    var good: Double
    /// 开了以后有没有好过。
    private(set) var heard = false
    /// 到这一刻连着好了几秒。
    private(set) var whole = 0.0
    init(since: Double) { good = since }

    mutating func take(_ heard: Heard) {
        whole = heard.samples.count(where: { $0 == 0 }) * 8 > heard.samples.count ? 0 : whole + heard.to - heard.from
        if whole > 0.5 { good = heard.to; self.heard = true }
    }
}

/// 一路声音从哪里来。App 里是真的设备，测试里是造出来的。
@_spi(Testing) public protocol Pickup: AnyObject, Sendable {
    /// 开始收，来一段交一段。第一次会问权限，用户点了才回来。
    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws
    func close()
    /// 用户换了麦克风，或者设备没了，就不对了，要关掉重开。每 0.1 秒问一次，不能让人等。
    var isCurrent: Bool { get }
}

/// 从系统的声音设备里收：现在选着的那个麦克风，或者这台电脑放出来的全部声音。
final class DevicePickup: Pickup, @unchecked Sendable {
    private let source: Recorder.Source
    /// 开和关都在这里排队：权限还没点就关掉的，等点完再关，不会留下一个没人管的。
    private let queue = DispatchQueue(label: "org.shion.recorder.device")
    private let sound = DispatchQueue(label: "org.shion.recorder.sound", qos: .userInteractive)
    private struct Opened { var rate: Double, health: Health, isCurrent = true }
    private let opened = Mutex<Opened?>(nil)
    /// 接好的一套。录电脑的声音才有 tap。
    private struct Wire { var device: AudioHardwareDevice?, proc: AudioDeviceIOProcID?, tap: AudioHardwareTap? }
    // 这几个只在 queue 上动
    private var hear: @Sendable (Heard) -> Void = { _ in }
    private var wire = Wire(), watch: (any DispatchSourceTimer)?, closed = false
    /// 几秒没好过就重新接一套。
    private var patience = 2.0

    init(_ source: Recorder.Source) { self.source = source }

    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws {
        if source == .microphone, await !AVCaptureDevice.requestAccess(for: .audio) { throw RecorderProblem.microphoneDenied }
        try await withCheckedThrowingContinuation { done in
            // 问权限的时候已经关掉的，点了允许也不能再开，不然麦克风的提示会闪一下
            queue.async { self.hear = hear; done.resume(with: Result { if self.closed { throw CancellationError() }; try self.start() }) }
        }
    }
    func close() { queue.async { self.closed = true; self.stop() } }
    var isCurrent: Bool { opened.withLock { $0?.isCurrent ?? true } }

    private func start() throws {
        do {
            let device = switch source { case .microphone: try microphone(); case .computer: try computer() }
            wire.device = device
            try check(AudioDeviceCreateIOProcIDWithBlock(&wire.proc, device.id, sound) { [hear] _, input, time, _, _ in
                let samples = Self.mono(input), at = AVAudioTime.seconds(forHostTime: time.pointee.mHostTime)
                let heard = self.opened.withLock { opened -> Heard? in
                    guard let rate = opened?.rate else { return nil }
                    let heard = Heard(samples: samples, from: at, to: at + Double(samples.count) / rate)
                    opened?.health.take(heard)
                    return heard
                }
                if let heard { hear(heard) }
            })
            let rate = try device.nominalSampleRate
            opened.withLock { $0 = Opened(rate: rate, health: Health(since: Moment.now.awake)) }
            try device.start(IOProcID: wire.proc)
            watch?.cancel()
            let watch = DispatchSource.makeTimerSource(queue: queue)
            watch.schedule(deadline: .now(), repeating: 0.2)
            watch.setEventHandler { [weak self] in self?.look() }
            watch.resume(); self.watch = watch
        } catch { stop(); throw error }
    }

    private func stop() {
        opened.withLock { $0 = nil }; watch?.cancel(); watch = nil
        cut(wire); wire = Wire()
    }
    private func cut(_ wire: Wire) {
        if let device = wire.device, let proc = wire.proc { try? device.stop(IOProcID: proc); AudioDeviceDestroyIOProcID(device.id, proc) }
        guard let tap = wire.tap else { return }
        if let device = wire.device { try? AudioHardwareSystem.shared.destroyAggregateDevice(AudioHardwareAggregateDevice(id: device.id)) }
        try? AudioHardwareSystem.shared.destroyProcessTap(tap)
    }

    /// 每 0.2 秒看一眼设备还对不对。只在 queue 上问：另一路的权限询问还在屏幕上时，系统的声音接口谁问都得等。
    private func look() {
        guard let device = wire.device else { return }
        let system = AudioHardwareSystem.shared, now = Moment.now.awake
        // 采样率都问不到，就是设备没了
        guard let rate = try? device.nominalSampleRate, source == .computer || (try? system.defaultInputDevice?.id) == device.id else { return note { $0.isCurrent = false } }
        note { $0.rate = rate }         // 它会自己变，比如蓝牙耳机一开麦克风就变
        guard source == .computer, let health = opened.withLock({ $0?.health }) else { return }
        // macOS 26 的毛病（苹果论坛 825780，真机上也有）：交来的隔一阵就往前错开十几到几十毫秒，只进不退，攒到七十毫秒上下就断断续续，
        // 再就全是死静，重新接一套才归零，录屏的那条路也一样。所以好过以后再坏就赶紧换；27 上没见过，不急。
        // 接了新的还是静，多半真的没人在说，下次等久一倍
        if health.heard { patience = if #available(macOS 27, *) { 2 } else { 0.5 } }
        guard now - health.good > patience, health.whole == 0 else { return }
        guard (try? system.processes.contains { try $0.isRunningOutput && $0.pid != getpid() }) == true else { return note { $0.health.good = now } }
        patience = min(max(patience * 2, 2), 60)
        // 先接新的再拆旧的，万一正好有人开口，一个字也不丢。没接成也不用管，几秒没声音来，外面会再开
        let old = wire
        wire = Wire(); try? start(); cut(old)
    }
    private func note(_ change: (inout Opened) -> Void) { opened.withLock { if $0 != nil { change(&$0!) } } }

    private func microphone() throws -> AudioHardwareDevice {
        guard let device = try AudioHardwareSystem.shared.defaultInputDevice else { throw RecorderProblem.microphoneMissing }
        return device
    }

    /// 除了 Shion 自己，别的程序放出来的都收，混成一个声道，和从哪个喇叭放没有关系。
    private func computer() throws -> AudioHardwareDevice {
        let system = AudioHardwareSystem.shared
        let wanted = CATapDescription(monoGlobalTapButExcludeProcesses: try [system.process(for: getpid())?.id].compactMap(\.self))
        wanted.name = "Shion"; wanted.isPrivate = true
        guard let tap = try system.makeProcessTap(description: wanted) else { throw AudioHardwareError(kAudioHardwareUnspecifiedError) }
        wire.tap = tap
        // 没给权限时别的调用都照样说成功，只是录到的全是静音。改一下它的说明，系统才等用户点完，也才肯说没给
        do { try tap.setDescription(wanted) } catch let error as AudioHardwareError where error.error == kAudioDevicePermissionsError { throw RecorderProblem.computerDenied }
        let made: [String: Any] = [kAudioAggregateDeviceNameKey: "Shion", kAudioAggregateDeviceUIDKey: wanted.uuid.uuidString, kAudioAggregateDeviceIsPrivateKey: true,
                                   kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: wanted.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]]
        guard let device = try system.makeAggregateDevice(description: made) else { throw AudioHardwareError(kAudioHardwareUnspecifiedError) }
        return device
    }

    /// 声道多的声卡只取头两个，平均成一个：麦克风一般插在那里。有的声卡把声道交错放在一块里，有的一个声道一块。
    static func mono(_ list: UnsafePointer<AudioBufferList>) -> [Float] {
        let channels = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).flatMap { buffer -> [(data: UnsafePointer<Float>, step: Int, count: Int)] in
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return [] }
            let step = Int(buffer.mNumberChannels)
            return (0..<step).map { (UnsafePointer(data + $0), step, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / step) }
        }.prefix(2)
        guard let first = channels.first, let last = channels.last else { return [] }
        return (0..<min(first.count, last.count)).map { (first.data[$0 * first.step] + last.data[$0 * last.step]) / 2 }
    }

    private func check(_ status: OSStatus) throws { if status != noErr { throw AudioHardwareError(status) } }
}
