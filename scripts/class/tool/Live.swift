import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
@testable import ShionMacSystem

/// 照一堂课的样子按真的快慢走一遍：正式的录音在录，一边从它的文件里转；中间听写几次，问几次“到现在为止说了什么”。
/// 用法：live <放哪里> <步骤>。步骤一行一个，第几秒做什么：
///   play <声音>            在这个 App 里放给麦克风听（老师，或者用户自己说话）
///   other <声音>           让别的程序放（网课）
///   dictate <声音> <几秒>   开听写，放这段，几秒以后停；pause 开头的，听写的时候先不转
///   ask                    问：把到这一刻为止的也转完，要多久
///   end
@MainActor enum Live {
    /// 听写的时候先不转；都走完了。
    private static var quiet = false, over = false
    static let begin = ContinuousClock.now
    static func say(_ items: Any...) { print(String(format: "%7.1f", (ContinuousClock.now - begin) / .seconds(1)), items.map { "\($0)" }.joined(separator: " ")) }

    static func run(_ a: [String]) async throws {
        let folder = URL(filePath: a[0]), steps = try String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        let languages = ["zh-Hans-CN", "ja-JP", "en-US"].map(Locale.init(identifier:)), locales = ["zh_CN", "ja_JP", "en_US"].map(Locale.init(identifier:))
        let recorder = Recorder(), speaker = Speaker()
        await recorder.start([.microphone, .computer], in: folder)
        for _ in 0..<240 where recorder.recording?.sources.count != 2 { try await Task.sleep(for: .milliseconds(500)) }       // 等权限点完
        guard let recording = recorder.recording else { return say("没录起来", recorder.trouble?.code ?? "") }
        say("录上了", recording.sources.map(\.rawValue), recorder.seconds, "秒", recorder.tracks.compactMapValues(\.problem))
        let zero = ContinuousClock.now, offset = Double(recorder.seconds), url = recording.sound(in: folder)
        let follower = Follower(url, sides: Recorder.Source.allCases, locales: locales)
        // 每 5 秒看一眼，攒够半分钟就转一段
        let following = Task {
            while !over {
                if !quiet { do { try await follower.reach(Double(recorder.seconds) - 1) } catch { say("转的时候出错", error) } }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        let watching = Task {
            while !over {
                let done = await follower.reached(), count = await follower.pieces.count
                say("看一眼：录了 \(recorder.seconds) 秒，转到 \(done)，\(count) 段；\(Tool.usage())", recorder.tracks.compactMapValues(\.problem))
                try? await Task.sleep(for: .seconds(60))
            }
        }
        say("开头对应录音里的第 \(offset) 秒")
        for step in steps where step.count > 1 {
            try await Task.sleep(until: zero + .seconds(Double(step[0])!))
            switch step[1] {
            case "play": say("放", step[2], "从录音的第 \(recorder.seconds) 秒"); try speaker.play(URL(filePath: step[2]))
            case "other": say("别的程序放", step[2], "从录音的第 \(recorder.seconds) 秒"); let p = Process(); p.executableURL = URL(filePath: "/usr/bin/afplay"); p.arguments = [step[2]]; try p.run()
            case "ask":
                let now = Double(recorder.seconds), start = ContinuousClock.now
                try await follower.reach(now - 1, all: true)
                let waited = (ContinuousClock.now - start) / .seconds(1), latest = await follower.pieces.suffix(2).map { "\($0.start)–\($0.end) \($0.text)" }
                say("问了一次：录到 \(now) 秒，等了", String(format: "%.1f 秒", waited), "，最近的：", latest)
            case let how where how.hasSuffix("dictate"):
                quiet = how.hasPrefix("pause"); let dictation = Dictation(), start = ContinuousClock.now; var words = "", first: Double?, listening: Double?
                func since() -> Double { (ContinuousClock.now - start) / .seconds(1) }
                dictation.start(in: languages) { words += $0 }
                try speaker.play(URL(filePath: step[2]), after: 1)
                while since() < Double(step[3])! { if listening == nil, dictation.state == .listening { listening = since() }; if first == nil, !dictation.pending.isEmpty { first = since() }; try await Task.sleep(for: .milliseconds(50)) }
                dictation.stop(); let stopped = since(); while dictation.state != .off { try await Task.sleep(for: .milliseconds(20)) }
                say(quiet ? "听写（先不转）" : "听写（转的照转）", String(format: "%.1f 秒开始听，%.1f 秒出第一个字，收尾 %.1f 秒", listening ?? -1, first ?? -1, since() - stopped), "「\(words)」", dictation.problem?.code ?? "")
                quiet = false
            case "end": over = true
            default: say("不认识", step)
            }
        }
        following.cancel(); watching.cancel(); await following.value
        let done = await recorder.stop(), start = ContinuousClock.now
        try await follower.reach(done?.seconds ?? 0, all: true)
        say("停了，一共 \(done?.seconds ?? -1) 秒，剩下的转完又用了", String(format: "%.1f 秒", (ContinuousClock.now - start) / .seconds(1)), Tool.usage(), recorder.trouble?.code ?? "")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for piece in await follower.pieces { print("稿", String(decoding: try encoder.encode(piece), as: UTF8.self), separator: "\t") }
        for one in await follower.log { print("段", one.at, one.side.rawValue, String(format: "%.1f\t%.2f", one.sound, one.wall), one.voices, separator: "\t") }
    }
}

extension Follower { func reached() -> String { places.map { "\($0.key.rawValue) \(String(format: "%.0f", $0.value)) 秒" }.sorted().joined(separator: "、") } }

/// 在这个程序里往默认的麦克风那个假声卡里放声音。这个程序自己放的，不会录进“电脑的声音”。
@MainActor final class Speaker {
    private let engine = AVAudioEngine()
    init() {
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        AudioUnitSetProperty(engine.outputNode.audioUnit!, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, size)
        _ = engine.mainMixerNode
    }
    @discardableResult func play(_ url: URL, after: Double = 0) throws -> AVAudioPlayerNode {
        let file = try AVAudioFile(forReading: url), node = AVAudioPlayerNode()
        engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
        if !engine.isRunning { try engine.start() }
        node.scheduleFile(file, at: nil, completionHandler: nil)
        Task { try? await Task.sleep(for: .seconds(after)); node.play() }
        return node
    }
}
