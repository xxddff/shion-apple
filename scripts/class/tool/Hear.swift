@preconcurrency import AVFoundation
import Foundation
import Speech

struct Word: Sendable { var text: String, start: Double, end: Double, sure: Double? }

/// 一段声音，一次听完，不看中间过程。几种语言就各一份。时刻从 `start` 算起。
func listen(to sound: ArraySlice<Float>, at start: Double, in locales: [Locale], hints: Set<DictationTranscriber.ContentHint> = [], retention: SpeechAnalyzer.Options.ModelRetention = .lingering) async throws -> [[Word]] {
    let voices = locales.map { DictationTranscriber(locale: $0, contentHints: hints, transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.transcriptionConfidence, .audioTimeRange]) }
    let analyzer = SpeechAnalyzer(modules: voices, options: .init(priority: .utility, modelRetention: retention))
    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    for at in stride(from: sound.startIndex, to: sound.endIndex, by: 16000) {
        let piece = sound[at..<min(at + 16000, sound.endIndex)], buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece.count))!
        buffer.frameLength = AVAudioFrameCount(piece.count)
        for (i, value) in piece.enumerated() { buffer.int16ChannelData![0][i] = Int16(max(-1, min(1, value)) * 32767) }
        feed.yield(AnalyzerInput(buffer: buffer, bufferStartTime: CMTime(value: Int64((start * 16000).rounded()) + Int64(at - sound.startIndex), timescale: 16000)))
    }
    feed.finish()
    try await analyzer.start(inputSequence: inputs)
    return try await withThrowingTaskGroup(of: (Int, [Word]).self) { group in
        for (i, voice) in voices.enumerated() {
            group.addTask {
                var words: [Word] = []
                for try await result in voice.results where result.isFinal {
                    words += result.text.runs.map { run in
                        let time = run.audioTimeRange ?? result.range
                        return Word(text: String(result.text[run.range].characters), start: time.start.seconds, end: time.end.seconds, sure: run.transcriptionConfidence)
                    }
                }
                return (i, words)
            }
        }
        group.addTask { try await analyzer.finalizeAndFinishThroughEndOfInput(); return (-1, []) }
        var all = [[Word]](repeating: [], count: voices.count)
        for try await (i, words) in group where i >= 0 { all[i] = words }
        return all
    }
}

/// 在哪里断开：最多 `most` 秒，断在后三分之一里最安静的三分之一秒，切不到字。
func cut(_ sound: Sound, from start: Int, most: Double) -> Int {
    let end = start + Int(most * 16000)
    guard end < sound.count else { return sound.count }
    let parts = stride(from: start + Int(most * 16000 * 2 / 3), to: end - 5333, by: 1600)
    return parts.min { loud(sound, $0) < loud(sound, $1) }.map { $0 + 2666 } ?? end
}
private func loud(_ sound: Sound, _ at: Int) -> Float { sound[at..<at + 5333].reduce(0) { $0 + abs($1) } }

/// 平均有几分把握，按时长算。
func sure(_ words: [Word]) -> Double {
    let time = words.reduce(0) { $0 + $1.end - $1.start }
    return time > 0 ? words.reduce(0) { $0 + ($1.sure ?? 0.5) * ($1.end - $1.start) } / time : 0
}
