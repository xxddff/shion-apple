// 用正式的 Recorder 真录一段。什么都不给就开一个小窗，给人在自己的 Mac 上试；给了步骤就照着走，每秒把界面看得到的写进 -log。
// 用法：open RecordTry.app [--args -log <文件> -folder <文件夹> -steps start:microphone+computer,wait:5,off:microphone,…]
import AppKit
import AVFoundation
import CoreAudio
import ShionMacSystem
import Sound
import SwiftUI

func argument(_ name: String) -> String? { CommandLine.arguments.firstIndex(of: name).map { CommandLine.arguments[$0 + 1] } }
let log = argument("-log").flatMap { FileHandle(forWritingAtPath: $0) } ?? .nullDevice
func now() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
func say(_ line: String) { log.write(Data(String(format: "%.3f  %@\n", now(), line).utf8)) }

let folder = argument("-folder").map { URL(fileURLWithPath: $0) } ?? URL.moviesDirectory.appending(path: "Shion 录音试验")
var players: [Any] = []
/// 麦克风的时钟实际多快，tap 是哪一个。另开一个线程问，免得权限的询问在屏幕上时把界面卡住。
final class Devices: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func read() -> String { lock.withLock { text } }
    func ask() {
        let rate = (try? AudioHardwareSystem.shared.defaultInputDevice?.actualSampleRate) ?? 0, taps = (try? AudioHardwareSystem.shared.taps.map(\.id)) ?? []
        lock.withLock { text = String(format: "麦克风的时钟 %.1f｜tap ", rate) + "\(taps)" }
    }
}
let devices = Devices()
Thread.detachNewThread { while true { devices.ask(); usleep(300_000) } }

@MainActor func run(_ step: String, _ recorder: Recorder) async {
    let parts = step.split(separator: ":").map(String.init), value = parts.count > 1 ? parts[1] : ""
    let sources = value.split(separator: "+").compactMap { Recorder.Source(rawValue: String($0)) }
    switch parts[0] {
    case "start": await recorder.start(Set(sources), in: folder); say("开始录 \(value) \(recorder.recording?.id ?? "没录成")")
    case "on": for source in sources { await recorder.turn(source, on: true) }; say("开 \(value)")
    case "off": for source in sources { await recorder.turn(source, on: false) }; say("关 \(value)")
    case "many":                                                       // 反复开关电脑那一路，看有几次开了却没声音
        var dead: [Int] = []
        for i in 1...Int(value)! {
            await recorder.turn(.computer, on: true); try? await Task.sleep(for: .seconds(1))
            if recorder.levels[.computer] ?? 0 == 0 { dead.append(i) }
            await recorder.turn(.computer, on: false); try? await Task.sleep(for: .milliseconds(200))
        }
        say("开关了 \(value) 次，\(dead.count) 次没声音 \(dead)")
    case "words": say("说明文字：\(Bundle.main.localizedInfoDictionary?["NSAudioCaptureUsageDescription"] ?? "没有")｜\(Bundle.main.localizedInfoDictionary?["NSMicrophoneUsageDescription"] ?? "没有")")
    case "stop": let done = await recorder.stop(); say("停下 \(done.map { "\($0)" } ?? "没有")")
    case "find":
        let found = await recorder.unfinished(in: folder)
        say("找回 \(found.map { "\($0.id) \($0.seconds ?? -1) 秒 \($0.sources.map(\.rawValue))" })")
    case "mic", "speaker":
        let device = try! AudioHardwareSystem.shared.devices.first { (try? $0.name.hasPrefix(value)) == true && (try? parts[0] == "mic" ? $0.inputStreamConfiguration.isEmpty : $0.outputStreamConfiguration.isEmpty) == false }!
        try! parts[0] == "mic" ? AudioHardwareSystem.shared.setDefaultInputDevice(device) : AudioHardwareSystem.shared.setDefaultOutputDevice(device)
        say("默认的\(parts[0] == "mic" ? "麦克风" : "喇叭")换成 \(value)，\((try? device.nominalSampleRate) ?? 0) Hz")
    case "rate":                                                       // 设备自己换采样率：rate:<设备名开头>:<Hz>
        let device = try! AudioHardwareSystem.shared.devices.first { (try? $0.name.hasPrefix(value)) == true }!
        do { try device.setNominalSampleRate(Double(parts[2])!); say("\(value) 换成 \(parts[2]) Hz") } catch { say("换不了采样率 \(error)") }
    case "clock":                                                      // BlackHole 能把时钟调快调慢：clock:<设备名开头>:<0 到 1，0.5 是准的，1 是快百分之一>
        let device = try! AudioHardwareSystem.shared.devices.first { (try? $0.name.hasPrefix(value)) == true }!
        func set<T>(_ kind: AudioClassID, _ property: AudioObjectPropertySelector, _ new: T) {
            var at = AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), new = new
            for control in try! device.ownedObjects where (try? control.classID) == kind { say("\(property)：\(AudioObjectSetPropertyData(control.id, &at, 0, nil, UInt32(MemoryLayout<T>.size), &new))") }
        }
        set(kAudioClockSourceControlClassID, kAudioSelectorControlPropertyCurrentItem, UInt32(1)); try? await Task.sleep(for: .seconds(1))
        set(kAudioStereoPanControlClassID, kAudioStereoPanControlPropertyValue, Float32(parts[2])!); try? await Task.sleep(for: .seconds(1))
        say("\(value) 的时钟调到 \(parts[2])")
    case "play":                                                       // 应用自己放：play:<文件>:<设备名开头>
        let player = try! DevicePlayer(URL(fileURLWithPath: value), on: parts[2], at: now() + 1)
        while player.began == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        players.append(player); say(String(format: "自己放 %@，%.6f 响起", (value as NSString).lastPathComponent, player.began))
    case "wait":
        for _ in 0..<Int(value)! {
            try? await Task.sleep(for: .seconds(1))
            let lines = Recorder.Source.allCases.map { source -> String in
                let track = recorder.tracks[source] ?? .init()
                return "\(source.rawValue) \(track.isOn ? "开" : "关") 响度 \(String(format: "%.2f", recorder.levels[source] ?? 0)) 静了 \(track.silent) 秒 \(track.problem.map { "\($0.code) \($0.params)" } ?? "")"
            }
            say("录了 \(recorder.seconds) 秒｜\(lines.joined(separator: "｜"))｜\(devices.read()) \(recorder.trouble?.code ?? "")")
        }
    default: say("不认识 \(step)")
    }
}
/// 给人试的小窗，不是正式的界面。
struct Desk: View {
    @State private var recorder = Recorder()
    @State private var wanted = Set(Recorder.Source.allCases)
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Recorder.Source.allCases, id: \.self) { source in
                let track = recorder.tracks[source] ?? .init(), recording = recorder.recording != nil
                HStack {
                    Toggle(source == .microphone ? "麦克风" : "电脑的声音", isOn: Binding { recording ? track.isOn : wanted.contains(source) } set: { on in
                        if on { wanted.insert(source) } else { wanted.remove(source) }
                        Task { await recorder.turn(source, on: on) }
                    }).frame(width: 120, alignment: .leading)
                    ProgressView(value: recorder.levels[source] ?? 0)
                    Text(track.problem?.code ?? (track.silent > 3 ? "\(track.silent) 秒没声音" : "")).frame(width: 190, alignment: .leading)
                }
            }
            HStack {
                Button(recorder.recording == nil ? "开始录" : "停") {
                    Task {
                        if recorder.recording == nil { await recorder.start(wanted, in: folder); note = "" }
                        else if let done = await recorder.stop() { note = "录好一段，\(Int(done.seconds ?? 0)) 秒" }
                    }
                }.keyboardShortcut(.defaultAction)
                Text(Duration.seconds(recorder.seconds), format: .time(pattern: .hourMinuteSecond)).monospacedDigit()
                Spacer()
                Button("录音在哪") { NSWorkspace.shared.open(folder) }
            }
            Text(recorder.trouble?.code ?? note).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 520)
        .task {
            let found = await recorder.unfinished(in: folder)
            if !found.isEmpty { note = "找回上次没停好的 \(found.count) 段：" + found.map { "\(Int($0.seconds ?? 0)) 秒" }.joined(separator: "、") }
        }
    }
}

let app = NSApplication.shared, window = NSWindow(contentViewController: NSHostingController(rootView: Desk()))
app.setActivationPolicy(.regular)
if let steps = argument("-steps") {
    Task { @MainActor in
        let recorder = Recorder()
        say("应用 \(Bundle.main.bundleIdentifier ?? "没有包名")，pid \(getpid())")
        for step in steps.split(separator: ",") { await run(String(step), recorder) }
        say("完"); exit(0)
    }
} else { window.title = "录音试验"; window.setContentSize(window.contentView!.fittingSize); window.center(); window.makeKeyAndOrderFront(nil); app.activate() }
app.run()
