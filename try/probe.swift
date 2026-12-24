// 有自己包名的小应用，用 open 打开，看系统问什么、给什么。每一步都写进 -log 指的文件。
// 用法：open Probe.app --args -log <文件> -steps tap,wait:5,…
import AppKit
import AVFoundation
import CoreAudio
import ScreenCaptureKit
import WebKit

func argument(_ name: String) -> String? { CommandLine.arguments.firstIndex(of: name).map { CommandLine.arguments[$0 + 1] } }
let log = FileHandle(forWritingAtPath: argument("-log")!)!, began = Date()
func say(_ line: String) { log.write(Data(String(format: "%6.2f  %@\n", Date().timeIntervalSince(began), line).utf8)) }

// MARK: Core Audio

let system = AudioObjectID(kAudioObjectSystemObject)
func code(_ status: OSStatus) -> String {
    let text = String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: status >> $0) }, encoding: .ascii) ?? ""
    return status == noErr ? "成了" : "\(status)" + (text.allSatisfy { $0.isASCII && !$0.isWhitespace && $0 != "\0" } ? "（\(text)）" : "")
}
func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T) -> T? {
    var at = address(selector), size = UInt32(MemoryLayout<T>.size), value = zero
    return AudioObjectGetPropertyData(object, &at, 0, nil, &size, &value) == noErr ? value : nil
}
func objects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var at = address(selector), size: UInt32 = 0
    AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size)
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    AudioObjectGetPropertyData(system, &at, 0, nil, &size, &ids)
    return ids
}
func myself() -> AudioObjectID {
    var pid = getpid(), at = address(kAudioHardwarePropertyTranslatePIDToProcessObject), id = AudioObjectID(0), size = UInt32(4)
    AudioObjectGetPropertyData(system, &at, 4, &pid, &size, &id)
    return id
}
func playing() -> String {
    objects(kAudioHardwarePropertyProcessObjectList).filter { get($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 }
        .map { "\(get($0, kAudioProcessPropertyPID, pid_t(0)) ?? 0) \(get($0, kAudioProcessPropertyBundleID, "" as CFString).map { $0 as String } ?? "")" }.joined(separator: "，")
}

/// 收到几次、多少帧、最响多少。
final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0, frames = 0, peak: Float = 0, first: Double?, last = 0.0, gaps = 0
    func add(_ list: UnsafePointer<AudioBufferList>, _ time: UnsafePointer<AudioTimeStamp>?) {
        var most: Float = 0, count = 0
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)) {
            guard let data = buffer.mData else { continue }
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4)
            count = max(count, samples.count / Int(max(buffer.mNumberChannels, 1)))
            for sample in samples { most = max(most, abs(sample)) }
        }
        lock.withLock {
            calls += 1; frames += count; peak = max(peak, most)
            if let time { let at = AVAudioTime.seconds(forHostTime: time.pointee.mHostTime); if first == nil { first = at }; last = at }
        }
    }
    func add(_ buffer: AVAudioPCMBuffer) {
        var most: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) { for i in 0..<Int(buffer.frameLength) { most = max(most, abs(buffer.floatChannelData![channel][i])) } }
        lock.withLock { calls += 1; frames += Int(buffer.frameLength); peak = max(peak, most) }
    }
    func take() -> String {
        lock.withLock { defer { calls = 0; frames = 0; peak = 0 }; return "来 \(calls) 次，\(frames) 帧，最响 \(peak == 0 ? "0（一点声音都没有）" : String(format: "%.4f", peak))" }
    }
}
let queue = DispatchQueue(label: "probe.audio", qos: .userInteractive)
let computer = Meter(), microphone = Meter(), screen = Meter()
var tap = AudioObjectID(0), description: CATapDescription?, aggregate = AudioObjectID(0)

func startTap(exclude: [AudioObjectID], bundles: [String] = []) {
    let tapped = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
    if !bundles.isEmpty { tapped.bundleIDs = bundles; tapped.isProcessRestoreEnabled = true }
    tapped.isPrivate = true; tapped.name = "Probe"; description = tapped
    say("建 tap，不收 \(exclude) \(bundles)：\(code(AudioHardwareCreateProcessTap(tapped, &tap)))，编号 \(tap)")
    writeBack()
    let format = get(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
    say("tap 的格式：\(format?.mSampleRate ?? 0) Hz，\(format?.mChannelsPerFrame ?? 0) 声道")
    let made: [String: Any] = [kAudioAggregateDeviceNameKey: "Probe", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true,
                               kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapped.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]]
    say("建聚合设备：\(code(AudioHardwareCreateAggregateDevice(made as CFDictionary, &aggregate)))，编号 \(aggregate)")
    listen(aggregate, computer, "电脑")
}
/// 论坛上说没给权限时这一步会报错。
func writeBack() {
    guard var description else { return }
    var at = address(kAudioTapPropertyDescription)
    say("把 tap 的说明原样写回去：\(code(AudioObjectSetPropertyData(tap, &at, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), &description)))")
}
func listen(_ device: AudioObjectID, _ meter: Meter, _ name: String) {
    var proc: AudioDeviceIOProcID?
    say("\(name) 挂回调：\(code(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, time, _, _ in meter.add(input, time) }))")
    let before = Date()
    say("\(name) 开始：\(code(AudioDeviceStart(device, proc)))，等了 \(String(format: "%.2f", Date().timeIntervalSince(before))) 秒")
}

// MARK: 哪种接法不容易坏。别的程序一直在放噪声，每一种接法各开一个 tap，一秒一秒数有多少个样本是零

final class Counter: @unchecked Sendable {
    let name: String
    private let lock = NSLock()
    private var zeros = 0, total = 0, cuts = 0, last: Float = 0, run = 0
    var overloads = 0, stop: () -> Void = {}
    init(_ name: String) { self.name = name }
    func add(_ data: UnsafePointer<Float>, _ count: Int, _ stride: Int) {
        lock.withLock {
            total += count
            for i in 0..<count {
                let x = data[i * stride]
                if x == 0 { zeros += 1; if run == 0, abs(last) > 0.01 { cuts += 1 }; run += 1 } else { if run >= 32, abs(x) > 0.01 { cuts += 1 }; run = 0 }
                last = x
            }
        }
    }
    /// 这一秒里零占百分之几，被硬切断几次。
    func take() -> (zero: Int, cuts: Int, calls: Bool) { lock.withLock { defer { zeros = 0; total = 0; cuts = 0 }; return (total == 0 ? 100 : zeros * 100 / total, cuts, total > 0) } }
}
func variant(_ name: String, drift: Bool = true, anchored: Bool = false, realtime: Bool = false, frames: UInt32? = nil, latency: Int? = nil) -> Counter {
    let counter = Counter(name), tapped = CATapDescription(monoGlobalTapButExcludeProcesses: [myself()])
    tapped.isPrivate = true; tapped.name = name
    var tap = AudioObjectID(0), device = AudioObjectID(0), proc: AudioDeviceIOProcID?
    AudioHardwareCreateProcessTap(tapped, &tap)
    var sub: [String: Any] = [kAudioSubTapUIDKey: tapped.uuid.uuidString, kAudioSubTapDriftCompensationKey: drift]
    if let latency { sub[kAudioSubTapExtraInputLatencyKey] = latency }
    var made: [String: Any] = [kAudioAggregateDeviceNameKey: name, kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapListKey: [sub]]
    if anchored, let output = get(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), let uid = get(output, kAudioDevicePropertyDeviceUID, "" as CFString) {
        made[kAudioAggregateDeviceMainSubDeviceKey] = uid; made[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
    }
    let status = AudioHardwareCreateAggregateDevice(made as CFDictionary, &device)
    if var frames { var at = address(kAudioDevicePropertyBufferFrameSize); AudioObjectSetPropertyData(device, &at, 0, nil, 4, &frames) }
    var at = address(kAudioDeviceProcessorOverload)
    AudioObjectAddPropertyListenerBlock(device, &at, DispatchQueue.global()) { _, _ in counter.overloads += 1 }
    AudioDeviceCreateIOProcIDWithBlock(&proc, device, realtime ? nil : DispatchQueue(label: name, qos: .userInteractive)) { _, input, _, _, _ in
        // 接了喇叭的，tap 排在最后
        guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last, let data = buffer.mData else { return }
        let channels = Int(buffer.mNumberChannels); counter.add(data.assumingMemoryBound(to: Float.self), Int(buffer.mDataByteSize) / 4 / max(channels, 1), max(channels, 1))
    }
    counter.stop = { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc!); AudioHardwareDestroyAggregateDevice(device); AudioHardwareDestroyProcessTap(tap) }
    say("\(name)：\(code(status))，\(code(AudioDeviceStart(device, proc)))，一次 \(get(device, kAudioDevicePropertyBufferFrameSize, UInt32(0)) ?? 0) 帧")
    return counter
}

// MARK: 坏了以后怎么少丢。几种看护的办法听同一段不停的噪声，每 10 毫秒记一格收到没有

func uptime() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
final class Keeper: @unchecked Sendable {
    let name: String, wait: Double, every: Double, overload: Bool, device: Bool, anchored: Bool, talks: Bool
    private let lock = NSLock(), origin = uptime(), work: DispatchQueue
    private var cells = [Int32](repeating: 0, count: 360_000), good = 0.0, whole = 0.0, born = 0.0, number = 0, patience: Double, alive = false, over = false
    private var why: [String: Int] = [:], close: () -> Void = {}, lastSample = 0.0, lastCount = 0, lastGap: Double?
    init(_ name: String, wait: Double, every: Double = 0, overload: Bool = false, device: Bool = false, anchored: Bool = false, talks: Bool = false) {
        self.name = name; self.wait = wait; self.every = every; self.overload = overload; self.device = device; self.anchored = anchored; self.talks = talks
        patience = wait; work = DispatchQueue(label: name); work.sync { open() }
    }
    private func open() {
        number += 1; let me = number, output = get(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
        let uid = get(output, kAudioDevicePropertyDeviceUID, "" as CFString).map { $0 as String } ?? ""
        let tapped = device ? CATapDescription(excludingProcesses: [myself()], deviceUID: uid, stream: 0) : CATapDescription(monoGlobalTapButExcludeProcesses: [myself()])
        tapped.isPrivate = true; tapped.name = name
        var tap = AudioObjectID(0), made = AudioObjectID(0), proc: AudioDeviceIOProcID?
        let a = AudioHardwareCreateProcessTap(tapped, &tap)
        var wanted: [String: Any] = [kAudioAggregateDeviceNameKey: name, kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true,
                                     kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapped.uuid.uuidString, kAudioSubTapDriftCompensationKey: !anchored]]]
        if anchored { wanted[kAudioAggregateDeviceMainSubDeviceKey] = uid; wanted[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]] }
        let b = AudioHardwareCreateAggregateDevice(wanted as CFDictionary, &made)
        var at = address(kAudioDeviceProcessorOverload)
        AudioObjectAddPropertyListenerBlock(made, &at, DispatchQueue.global()) { _, _ in
            self.lock.withLock { self.over = true }; if self.talks { say(String(format: "%.3f 过载：%@", uptime(), self.name)) }
        }
        lock.withLock { good = uptime(); born = good; whole = 0; alive = false; over = false; lastGap = nil }
        AudioDeviceCreateIOProcIDWithBlock(&proc, made, DispatchQueue(label: name + "\(me)", qos: .userInteractive)) { _, input, time, _, _ in
            guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last, let data = buffer.mData else { return }
            let channels = max(Int(buffer.mNumberChannels), 1)
            self.take(data.assumingMemoryBound(to: Float.self), Int(buffer.mDataByteSize) / 4 / channels, channels, time.pointee, me)
        }
        let c = AudioDeviceStart(made, proc)
        if a != 0 || b != 0 || c != 0 || me == 1 { say(String(format: "%.3f ", uptime()) + "\(name) 第 \(me) 个：\(code(a))，\(code(b))，\(code(c))") }
        close = { AudioDeviceStop(made, proc); AudioDeviceDestroyIOProcID(made, proc!); AudioHardwareDestroyAggregateDevice(made); AudioHardwareDestroyProcessTap(tap) }
    }
    private func take(_ data: UnsafePointer<Float>, _ count: Int, _ channels: Int, _ time: AudioTimeStamp, _ me: Int) {
        let at = AVAudioTime.seconds(forHostTime: time.mHostTime), late = uptime() - at
        lock.withLock {
            var zeros = 0
            for i in 0..<count { if data[i * channels] == 0 { zeros += 1 } else { let cell = Int((at - origin + Double(i) / 48_000) * 100); if cell >= 0, cell < cells.count { cells[cell] += 1 } } }
            guard me == number else { return }
            // 出事的那一刻，时刻上看不看得出来
            let gap = at - time.mSampleTime / 48_000
            if talks {
                if lastCount > 0, time.mSampleTime != lastSample + Double(lastCount) { say(String(format: "%.3f 第几个样本跳了 %.0f", at, time.mSampleTime - lastSample - Double(lastCount))) }
                if let lastGap, abs(gap - lastGap) > 0.0005 { say(String(format: "%.3f 时刻跳了 %+.2f 毫秒", at, 1000 * (gap - lastGap))) }
                if late > 0.04 { say(String(format: "%.3f 晚交了 %.0f 毫秒", at, late * 1000)) }
            }
            lastSample = time.mSampleTime; lastCount = count; lastGap = gap
            whole = zeros * 8 > count ? 0 : whole + Double(count) / 48_000
            if whole > 0.5 { good = at + Double(count) / 48_000; alive = true }
        }
    }
    /// 每 0.05 秒看一次。换的时候先接新的，0.1 秒后再拆旧的。
    func look() {
        work.async { [self] in
            let now = uptime(), reason = lock.withLock { () -> String? in
                if alive { patience = wait }
                if now - good > patience { patience = min(max(patience * 2, 2), 60); return "坏了" }
                if every > 0, now - born > every { return "到点" }
                return overload && over && now - born > 1 ? "过载" : nil
            }
            guard let reason else { return }
            if reason == "坏了" { say(String(format: "%.3f 坏了：%@", now, name)) }
            why[reason, default: 0] += 1; let old = close; lastCount = 0; open(); work.asyncAfter(deadline: .now() + 0.1) { old() }
        }
    }
    func report(from: Double, to: Double) -> String {
        lock.withLock {
            var holes: [(Double, Int)] = []
            for cell in Int((from - origin) * 100)..<Int((to - origin) * 100) where cells[cell] < 400 {
                if let last = holes.last, abs(last.0 + Double(last.1) / 100 - Double(cell) / 100) < 0.015 { holes[holes.count - 1].1 += 1 } else { holes.append((Double(cell) / 100, 1)) }
            }
            return "\(name)：丢 \(holes.map(\.1).reduce(0, +) * 10) 毫秒，\(holes.count) 处，换了 \(why)。长的 \(holes.filter { $0.1 >= 5 }.map { String(format: "%.2f 起 %d", $0.0 + origin, $0.1 * 10) })"
        }
    }
}

// MARK: ScreenCaptureKit

var steadyScreen: Counter?
final class ScreenSound: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    var stream: SCStream?
    func start() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            say("屏幕录制：看得到 \(content.displays.count) 块屏、\(content.windows.count) 个窗口")
            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = true; configuration.excludesCurrentProcessAudio = true
            configuration.width = 2; configuration.height = 2; configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let stream = SCStream(filter: SCContentFilter(display: content.displays[0], excludingWindows: []), configuration: configuration, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await stream.startCapture(); self.stream = stream
            say("屏幕录制：开始了")
        } catch { say("屏幕录制：没成 \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)") }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { say("屏幕录制：断了 \((error as NSError).code) \(error.localizedDescription)") }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio, let block = sample.dataBuffer, let steady = steadyScreen {
            var bytes = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count * 4, destination: &bytes)
            return steady.add(bytes, sample.numSamples, 1)
        }
        guard type == .audio, let format = sample.formatDescription.map(AVAudioFormat.init(cmAudioFormatDescription:)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        buffer.frameLength = buffer.frameCapacity
        CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: buffer.mutableAudioBufferList)
        screen.add(buffer)
    }
}
let screenSound = ScreenSound()

// MARK: 自己放声音

var kept: [Any] = []
@MainActor func play(_ how: String) {
    let file = URL(fileURLWithPath: argument("-sound")!)
    switch how {
    case "avaudioplayer": let player = try! AVAudioPlayer(contentsOf: file); player.play(); kept = [player]
    case "engine":
        let engine = AVAudioEngine(), node = AVAudioPlayerNode(), sound = try! AVAudioFile(forReading: file)
        engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: sound.processingFormat)
        try! engine.start(); node.scheduleFile(sound, at: nil); node.play(); kept = [engine, node]
    case "avplayer": let player = AVPlayer(url: file); player.play(); kept = [player]
    case "nssound": let sound = NSSound(contentsOf: file, byReference: true)!; sound.play(); kept = [sound]
    case "speech": let voice = AVSpeechSynthesizer(); voice.speak(AVSpeechUtterance(string: "This is the voice of the assistant reading an answer aloud, for a few seconds.")); kept = [voice]
    case "webview":                                                    // 网页里的声音由另一个程序放
        let configuration = WKWebViewConfiguration(); configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 100), configuration: configuration), data = try! Data(contentsOf: file).base64EncodedString()
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false); window.contentView = view; window.orderFront(nil)
        view.loadHTMLString("<audio autoplay src='data:audio/wav;base64,\(data)'></audio>", baseURL: nil); kept = [view, window]
    default: kept = []
    }
}

// MARK: 一步一步来

@MainActor func run(_ step: String) async {
    let parts = step.split(separator: ":").map(String.init), value = parts.count > 1 ? parts[1] : ""
    switch parts[0] {
    case "tap": startTap(exclude: value == "none" ? [] : [myself()].filter { $0 != 0 })
    case "bundle": startTap(exclude: [], bundles: [Bundle.main.bundleIdentifier!])
    case "back": writeBack()
    case "untap": AudioHardwareDestroyAggregateDevice(aggregate); AudioHardwareDestroyProcessTap(tap); say("拆掉 tap")
    case "mic": listen(get(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)) ?? 0, microphone, "麦克风")
    case "ask":
        say("麦克风权限现在是 \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)（0 没问过，2 拒绝，3 给了）")
        Task { say("问麦克风：\(await AVCaptureDevice.requestAccess(for: .audio) ? "给了" : "没给")") }
    case "screen": Task { await screenSound.start() }
    case "preflight": say("屏幕录制权限（CGPreflight）：\(CGPreflightScreenCaptureAccess())")
    case "heal":                                                       // 坏了以后：旧的不关，另开一个，好不好；全关了再开，好不好
        var one = variant("第一个"), dead = 0
        for second in 1...Int(value)! {
            try? await Task.sleep(for: .seconds(1))
            dead = one.take().zero > 50 ? dead + 1 : 0
            guard dead == 3 else { continue }
            let beside = variant("旧的没关，另开一个"); try? await Task.sleep(for: .seconds(1)); _ = beside.take(); _ = one.take(); try? await Task.sleep(for: .seconds(2))
            say("第 \(second) 秒坏了。旧的没关，另开的那个零占 \(beside.take().zero)%，旧的 \(one.take().zero)%")
            one.stop(); beside.stop(); one = variant("全关了再开"); try? await Task.sleep(for: .seconds(1)); _ = one.take(); try? await Task.sleep(for: .seconds(2))
            say("全关了再开的，零占 \(one.take().zero)%"); dead = 0
        }
    case "steady":
        var all = [variant("现在的"), variant("不补时钟", drift: false), variant("接着喇叭", anchored: true), variant("接着喇叭不补时钟", drift: false, anchored: true),
                   variant("实时线程", realtime: true), variant("一次 4096 帧", frames: 4096), variant("多留 4096 帧", latency: 4096)]
        if CGPreflightScreenCaptureAccess() { let screen = Counter("屏幕录制"); steadyScreen = screen; all.append(screen); await screenSound.start() }
        try? await Task.sleep(for: .seconds(2)); all.forEach { _ = $0.take() }
        var broken = [String: Int](), cut = [String: Int]()
        for second in 1...Int(value)! {
            try? await Task.sleep(for: .seconds(1))
            let now = all.map { ($0.name, $0.take()) }
            for (name, seen) in now where seen.zero > 2 { broken[name, default: 0] += 1; if seen.cuts >= 3 { cut[name, default: 0] += 1 } }
            if now.contains(where: { $0.1.zero > 2 }) { say("第 \(second) 秒 " + now.map { "\($0.0) \($0.1.zero)%/\($0.1.cuts)" }.joined(separator: "｜")) }
        }
        say("一共 \(value) 秒，坏了几秒（其中看得出被硬切的）：" + all.map { "\($0.name) \(broken[$0.name] ?? 0)（\(cut[$0.name] ?? 0)），过载 \($0.overloads) 次" }.joined(separator: "｜"))
    case "keep":
        // 喇叭那边有没有给出什么迹象：不管变了什么都记下来
        let output = get(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
        var whatever = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertySelectorWildcard, mScope: kAudioObjectPropertyScopeWildcard, mElement: kAudioObjectPropertyElementWildcard)
        AudioObjectAddPropertyListenerBlock(output, &whatever, DispatchQueue.global()) { count, changed in
            say(String(format: "%.3f 喇叭变了：", uptime()) + (0..<Int(count)).map { code(OSStatus(bitPattern: changed[$0].mSelector)) }.joined(separator: "、"))
        }
        let all = [Keeper("两秒", wait: 2, talks: true), Keeper("半秒", wait: 0.5), Keeper("半秒，每 30 秒换", wait: 0.5, every: 30), Keeper("半秒，每 10 秒换", wait: 0.5, every: 10),
                   Keeper("半秒，过载就换", wait: 0.5, overload: true), Keeper("只收那个喇叭", wait: 0.5, device: true), Keeper("只收那个喇叭，也接着它", wait: 0.5, device: true, anchored: true)]
        let from = uptime() + 1, to = from + Double(value)!; var told = from + 120
        while uptime() < to {
            try? await Task.sleep(for: .milliseconds(50)); all.forEach { $0.look() }
            if uptime() > told { told += 120; for one in all { say(one.report(from: from, to: uptime() - 1).components(separatedBy: "长的")[0]) } }
        }
        for one in all { say(one.report(from: from, to: to - 1)) }
    case "play": say("自己放声音：\(value)"); play(value)
    case "me": say("自己的声音对象 \(myself())，正在放声音的程序：\(playing())")
    case "wait":
        for _ in 0..<Int(value)! {
            try? await Task.sleep(for: .seconds(1))
            var line: [String] = []
            if aggregate != 0 { line.append("电脑 " + computer.take()) }
            if CommandLine.arguments.contains(where: { $0.contains("mic") }) { line.append("麦克风 " + microphone.take()) }
            if CommandLine.arguments.contains(where: { $0.contains("screen") }) { line.append("屏幕 " + screen.take()) }
            say(line.joined(separator: "；"))
        }
    default: say("不认识 \(step)")
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    say("应用 \(Bundle.main.bundleIdentifier ?? "没有包名")，pid \(getpid())，macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
    for step in argument("-steps")!.split(separator: ",") { await run(String(step)) }
    say("完"); exit(0)
}
app.run()
