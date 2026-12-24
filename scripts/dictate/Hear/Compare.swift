// 给用户在自己的 Mac 上试：对着麦克风说，每停一下，几种识别各出一行，看哪个准、语言认不认得出来。
@preconcurrency import AVFoundation
@testable import ShionMacSystem
import Foundation
import Speech

/// 一种识别听一种语言。识别只能用一次，一句换一个，和正式的那份一样。
private struct Ear: Sendable {
    let name: String
    /// 新的一个，和怎么读它的字：每次给出这一截到第几秒、定没定、字和把握。
    let make: @Sendable () -> (module: any SpeechModule, read: @Sendable (@Sendable (Double, Bool, AttributedString) -> Void) async throws -> Void)
}

/// `locales`：一种或几种语言，每种都用新旧两种识别各听一遍。
func compare(_ locales: [String], seconds: Double) async throws {
    let microphone = Microphone()
    try await microphone.ask()
    var ears: [Ear] = []
    for id in locales {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) {
            ears.append(Ear(name: "新 \(id)") {
                let voice = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
                return (voice, { heard in for try await one in voice.results { heard(one.range.end.seconds, one.isFinal, one.text) } })
            })
        } else { print("新 \(id)  这台 Mac 用不了") }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) {
            ears.append(Ear(name: "旧 \(id)") {
                let voice = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
                return (voice, { heard in for try await one in voice.results { heard(one.range.end.seconds, one.isFinal, one.text) } })
            })
        }
    }
    let modules = ears.map { $0.make().module }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
        print("准备识别资源，第一次要下几百 MB…"); let start = ContinuousClock.now
        try await request.downloadAndInstall()
        print(String(format: "好了，用了 %.0f 秒", (ContinuousClock.now - start) / .seconds(1)))
    }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { print("这几种凑不出同一种声音格式"); return }
    try await microphone.open(as: format)
    print("说吧，说完一句停两秒。\(Int(seconds)) 秒以后自己结束。\n")
    Task { try? await Task.sleep(for: .seconds(seconds)); microphone.close() }
    var start: Double? = 0
    while let from = start { start = try await sentence(ears, from: from, of: microphone) }
}

private func sentence(_ ears: [Ear], from start: Double, of microphone: Microphone) async throws -> Double? {
    enum Event: Sendable { case heard(Int, Double, Bool, AttributedString), pause(Double) }
    let voices = ears.map { $0.make() }, (events, event) = AsyncStream.makeStream(of: Event.self)
    let analyzer = SpeechAnalyzer(modules: voices.map(\.module))
    try await analyzer.start(inputSequence: microphone.sound(from: start))
    let reading = Task {
        defer { event.finish() }
        try await withThrowingTaskGroup { group in
            for (i, voice) in voices.enumerated() { group.addTask { try await voice.read { event.yield(.heard(i, $0, $1, $2)) } } }
            group.addTask { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            try await group.waitForAll()
        }
    }
    var said = ears.map { _ in AttributedString() }, cut: Double?, pause: Task<Void, Never>?
    for await one in events {
        switch one {
        case .heard(let i, let end, let isFinal, let text):
            if isFinal { said[i] += text; continue }
            guard cut == nil else { continue }
            pause?.cancel()
            pause = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { event.yield(.pause(end)) } }
        case .pause(let end): if cut == nil { cut = microphone.cut(after: end) }
        }
    }
    pause?.cancel()
    try await reading.value
    for (ear, words) in zip(ears, said) where !words.characters.isEmpty {
        var sure = 0.0, count = 0.0             // 把握按字数平均
        for run in words.runs { if let one = run.transcriptionConfidence { let n = Double(words[run.range].characters.count); sure += one * n; count += n } }
        print(ear.name, count == 0 ? "  ?" : String(format: "%3.0f%%", 100 * sure / count), String(words.characters), separator: "  ")
    }
    print("")
    return microphone.next(after: cut, before: cut)
}
