// 给用户在自己的 Mac 上试：对着麦克风说，每停一下，几种识别各出一行，看哪个准、语言认不认得出来。
@preconcurrency import AVFoundation
@testable import ShionMacSystem
import Speech

/// `locales`：一种或几种语言，每种都用新旧两种识别各听一遍。
func compare(_ locales: [String], seconds: Double) async throws {
    let microphone = Microphone(), (changes, changed) = AsyncStream.makeStream(of: CMTime?.self)
    try await microphone.ask()
    var modules: [any SpeechModule] = [], listeners: [Task<Void, any Error>] = []
    func add<Module: SpeechModule>(_ module: Module, _ name: String, _ text: KeyPath<Module.Result, AttributedString> & Sendable) {
        modules.append(module)
        listeners.append(Task {
            for try await result in module.results {
                changed.yield(result.isFinal ? nil : result.range.end)
                guard result.isFinal else { continue }
                let words = result[keyPath: text], sure = words.runs.compactMap { run in run.transcriptionConfidence.map { ($0, words[run.range].characters.count) } }
                let count = sure.map(\.1).reduce(0, +)
                print(String(format: "%@  %3.0f%%  ", name, count == 0 ? 0 : 100 * sure.map { $0.0 * Double($0.1) }.reduce(0, +) / Double(count)) + String(words.characters))
            }
        })
    }
    for id in locales {
        let locale = Locale(identifier: id)
        if SpeechTranscriber.isAvailable, let same = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            add(SpeechTranscriber(locale: same, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence]), "新 \(id)", \.text)
        } else { print("新 \(id)  这台 Mac 用不了") }
        if let same = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            add(DictationTranscriber(locale: same, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence]), "旧 \(id)", \.text)
        }
    }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
        print("准备识别资源，第一次要下几百 MB…"); let start = ContinuousClock.now
        try await request.downloadAndInstall()
        print(String(format: "好了，用了 %.0f 秒", (ContinuousClock.now - start) / .seconds(1)))
    }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { print("这几种凑不出同一种声音格式"); return }
    let analyzer = SpeechAnalyzer(modules: modules)
    try await microphone.open(as: format)
    let sound = microphone.sound(from: 0)
    print("说吧，说完一句停一秒。\(Int(seconds)) 秒以后自己结束。\n")
    let settle = Task {
        var pause: Task<Void, Never>?
        for await end in changes {
            pause?.cancel()
            guard let end else { continue }
            pause = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { print(""); try? await analyzer.finalize(through: end) } }
        }
    }
    Task { try await Task.sleep(for: .seconds(seconds)); microphone.close() }
    if let end = try await analyzer.analyzeSequence(sound) { try await analyzer.finalizeAndFinish(through: end) }
    for listener in listeners { try await listener.value }
    settle.cancel()
}
