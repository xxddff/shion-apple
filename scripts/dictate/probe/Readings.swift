// 识别每一次给的结果原样记下来，没定的也记：哪种语言、从第几秒到第几秒、每个词的时刻和把握。
// 拿回去给两版规矩各算一遍：听到的是同一份，差别就全是规矩的。
@preconcurrency import AVFoundation
import Foundation
import Speech

extension Storm {
    /// 环境变量 ETIQUETTE=1：叫系统把脏话换成星号，看换成什么样、别的变不变。
    /// 文件夹里每段声音各听一遍，三种语言一起听，和正式的那份一样的设法。前面空一秒，后面停一秒六，像真的说一句。
    static func readings(_ folder: URL, pace: Double) async throws {
        let storm = try Storm(folder: folder)
        for name in storm.names {
            print("段", name, separator: "\t")
            let watch = Task { try await Task.sleep(for: .seconds(90)); print("卡住了", name, separator: "\t"); exit(4) }
            defer { watch.cancel() }
            let sound = Array(repeating: Int16(0), count: 16000) + storm.sounds[name]! + Array(repeating: Int16(0), count: 25600)
            do { try await storm.write(sound, pace: pace) } catch { print("出错", describe(error), separator: "\t") }
        }
    }

    private func write(_ sound: [Int16], pace: Double) async throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let modules = ["zh_CN", "ja_JP", "en_US"].map {
            DictationTranscriber(locale: Locale(identifier: $0), contentHints: [], transcriptionOptions: ProcessInfo.processInfo.environment["ETIQUETTE"] == nil ? [.punctuation] : [.punctuation, .etiquetteReplacements],
                                 reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
        }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self), (lines, line) = AsyncStream.makeStream(of: String.self)
        try await analyzer.start(inputSequence: inputs)
        let feeder = Task {
            var due = ContinuousClock.now
            for at in stride(from: 0, to: sound.count, by: 1600) {
                let piece = sound[at..<min(at + 1600, sound.count)], buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece.count))!
                buffer.frameLength = AVAudioFrameCount(piece.count)
                for (i, value) in piece.enumerated() { buffer.int16ChannelData![0][i] = value }
                feed.yield(AnalyzerInput(buffer: buffer, bufferStartTime: CMTime(value: Int64(at), timescale: 16000)))
                due += .seconds(0.1 / pace)
                try? await Task.sleep(until: due)
            }
            feed.finish()
        }
        let printer = Task { for await one in lines { print(one) } }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (i, module) in modules.enumerated() {
                group.addTask {
                    for try await result in module.results {
                        var cells = ["来", "\(i)", result.isFinal ? "1" : "0", exact(result.range.start), exact(result.range.end)]
                        for run in result.text.runs {
                            cells.append([String(result.text[run.range].characters), exact(run.audioTimeRange?.start), exact(run.audioTimeRange?.end), run.transcriptionConfidence.map { "\($0)" } ?? "-"].joined(separator: "|"))
                        }
                        line.yield(cells.joined(separator: "\t"))
                    }
                }
            }
            group.addTask { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            try await group.waitForAll()
        }
        line.finish()
        await feeder.value; await printer.value
    }
}

private func exact(_ time: CMTime?) -> String { time.map { String(format: "%.4f", $0.seconds) } ?? "-" }
