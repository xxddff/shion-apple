// 一句接一句不停地认，看系统的识别什么时候把整个程序带崩。每一句开始前先写下它是怎么来的，崩了就知道是哪一句、哪种断法。
@preconcurrency import AVFoundation
import Foundation
import Speech

/// 同一个种子，每次都是同一串数。
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct Storm {
    /// 一句怎么收：`cut` 叫它定到停顿那里，后面的声音照样给着，直到它完了；`end` 声音给到那时为止，让它自己定到最后。
    enum Ending: String { case cut, end }
    struct Round { let seed: UInt64, name: String, next: String; var locales: [String]; let ending: Ending, base: Double, cut: Double, stopAt: Double, sound: [Int16] }
    let sounds: [String: [Int16]], names: [String]

    init(folder: URL) throws {
        var sounds: [String: [Int16]] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "wav" {
            let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)) else { continue }
            try audio.read(into: buffer)
            sounds[file.deletingPathExtension().lastPathComponent] = Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
        }
        self.sounds = sounds; names = sounds.keys.sorted()
    }

    /// 一个种子就是一句：说什么、谁来听、怎么收、停多久、停完有没有接着说，都从它来。
    func round(_ seed: UInt64) -> Round {
        var dice = Dice(state: seed)
        func pick(_ range: ClosedRange<Double>) -> Double { (Double.random(in: range, using: &dice) * 10).rounded() / 10 }
        let name = names.randomElement(using: &dice)!, next = names.randomElement(using: &dice)!
        let locales = [["zh_CN", "ja_JP", "en_US"], ["zh_CN", "ja_JP", "en_US"], ["zh_CN", "ja_JP", "en_US"], ["zh_CN"], ["ja_JP"], ["en_US"]].randomElement(using: &dice)!
        let ending: Ending = Bool.random(using: &dice) ? .cut : .end
        let lead = pick(0...0.6), gap = pick(0.6...1.4), more = Bool.random(using: &dice) ? pick(0.3...1.2) : 0, base = pick(0...500)
        func silence(_ seconds: Double) -> [Int16] { Array(repeating: 0, count: Int(seconds * 16000)) }
        var sound = silence(lead)
        sound += sounds[name]!; sound += silence(gap); sound += sounds[next]!.prefix(Int(more * 16000)); sound += silence(0.3)
        let spoken = lead + Double(sounds[name]!.count) / 16000
        return Round(seed: seed, name: name, next: more > 0 ? next : "-", locales: locales, ending: ending, base: base, cut: ((spoken + 0.2) * 10).rounded() / 10, stopAt: spoken + gap + more, sound: sound)
    }

    func run(_ round: Round, ending: Ending, pace: Double) async throws -> [String] {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let modules = round.locales.map {
            DictationTranscriber(locale: Locale(identifier: $0), contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
        }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: inputs)
        var sound = round.sound
        if ending == .cut { while sound.count < round.sound.count + 90 * 16000 { sound += sounds[round.next] ?? sounds[round.name]!; sound += Array(repeating: 0, count: 16000) } }
        let feeder = Task { [sound] in
            var due = ContinuousClock.now, asked = false
            for at in stride(from: 0, to: sound.count, by: 1600) {
                if Double(at) / 16000 >= round.stopAt, !asked {
                    asked = true
                    if ending == .end { break }
                    Task { try? await analyzer.finalizeAndFinish(through: CMTime(seconds: round.base + round.cut, preferredTimescale: 48000)) }
                }
                let piece = sound[at..<min(at + 1600, sound.count)]
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece.count))!
                buffer.frameLength = AVAudioFrameCount(piece.count)
                for (i, value) in piece.enumerated() { buffer.int16ChannelData![0][i] = value }
                if case .terminated = feed.yield(AnalyzerInput(buffer: buffer, bufferStartTime: CMTime(value: Int64((round.base * 16000).rounded()) + Int64(at), timescale: 16000))) { break }
                due += .seconds(0.1 / pace)
                try? await Task.sleep(until: due)
            }
            if ending == .end { feed.finish() }
        }
        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (i, module) in modules.enumerated() {
                group.addTask { var text = ""; for try await result in module.results where result.isFinal { text += String(result.text.characters) }; return (i, text) }
            }
            group.addTask { try? await analyzer.finalizeAndFinishThroughEndOfInput(); return (-1, "") }
            var texts = Array(repeating: "", count: modules.count)
            for try await (i, text) in group {
                if i >= 0 { texts[i] = text }
                if i >= 0, ending == .cut { feed.finish() }        // 真的那份也是这样：这一句完了才换下一句
            }
            _ = await feeder.value
            return texts
        }
    }

    /// 从 `seed` 起一句句往后，三种语言一起听，直到时间到。
    static func storm(_ folder: URL, from seed: UInt64, seconds: Double, pace: Double) async throws {
        let storm = try Storm(folder: folder), end = ContinuousClock.now + .seconds(seconds)
        let ending = ProcessInfo.processInfo.environment["ENDING"].flatMap(Ending.init)
        var seed = seed
        while ContinuousClock.now < end {
            var round = storm.round(seed); seed += 1
            round.locales = ["zh_CN", "ja_JP", "en_US"]
            try await storm.one(round, ending: ending, pace: pace)
        }
    }

    /// 指定的一句，按指定的断法来一遍。
    static func again(_ folder: URL, _ seed: UInt64, _ ending: String, pace: Double) async throws {
        let storm = try Storm(folder: folder)
        try await storm.one(storm.round(seed), ending: Ending(rawValue: ending)!, pace: pace)
    }

    private func one(_ round: Round, ending: Ending? = nil, pace: Double) async throws {
        let ending = ending ?? round.ending, start = ContinuousClock.now
        say("开始", round.seed, ending.rawValue, round.locales.count == 1 ? round.locales[0] : "三种", round.name, round.next, show(round.base), show(round.cut), show(round.stopAt))
        let watch = Task { try await Task.sleep(for: .seconds(25)); say("卡住了", round.seed); exit(4) }
        defer { watch.cancel() }
        do {
            let texts = try await run(round, ending: ending, pace: pace)
            say("好", round.seed, show(seconds(since: start)), texts.joined(separator: "¦"))
        } catch { say("出错", round.seed, describe(error)) }
    }
}
