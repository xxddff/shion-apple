@preconcurrency import AVFoundation
import Speech

/// 系统自带的识别，声音不出这台 Mac。给几种语言就几种一起听，哪一截哪种更有把握就用哪种。
@MainActor final class SystemRecognizer: Recognizer {
    let steps: AsyncThrowingStream<Hearing, any Error>
    private let microphone: Microphone

    init(languages: [Locale]) {
        let microphone = Microphone()
        self.microphone = microphone
        steps = AsyncThrowingStream { steps in
            let work = Task {
                do { try await Self.listen(to: microphone, in: languages) { steps.yield($0) }; steps.finish() }
                catch { steps.finish(throwing: error) }
            }
            steps.onTermination = { _ in work.cancel(); microphone.close() }
        }
    }

    func finish() { microphone.close() }

    @concurrent private nonisolated static func listen(to microphone: Microphone, in languages: [Locale], tell: @Sendable (Hearing) -> Void) async throws {
        try await microphone.ask()
        var locales: [Locale] = []
        for language in languages {
            // 只说“英文”不说哪国的，系统会随手给一个，27 上给过印度的。补全了再问
            let full = Locale(identifier: language.language.maximalIdentifier)
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: full) else { throw DictationProblem.languageUnsupported }
            locales.append(locale)
        }
        if await !Set(locales).isSubset(of: DictationTranscriber.installedLocales) { tell(.downloading) }
        // 装好了的也要问一次：每个 App 要自己登记用哪几种语言
        let modules = locales.map { Self.transcriber($0) }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            do { try await request.downloadAndInstall() } catch { throw DictationProblem.downloadFailed }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw DictationProblem.failed }
        try Task.checkCancellation()            // 下载的时候就不要了，别再把麦克风打开
        try await microphone.open(as: format)   // 先开麦克风再装模型：装的这一会儿里说的话先攒着，不会丢
        defer { microphone.close() }
        tell(.listening)

        var settling = Settling(commas: locales.map { switch $0.language.languageCode { case .chinese: "，"; case .japanese: "、"; default: ", " } })
        var start: Double? = 0
        while let from = start { start = try await sentence(in: locales, from: from, of: microphone, &settling, tell) }
    }

    private enum Event: Sendable { case reading(Reading, from: Int), pause(at: Double) }

    /// 听一句：从第 `start` 秒起，停了一秒就收。返回下一句从第几秒听起：留下的最后一个字后面；声音到头了就是空的。
    ///
    /// 系统自己要到最后才定，用户就一直改不了刚说的那几句。叫它中途定（`finalize(through:)`）又不行：已经收下、还没认出来的
    /// 那一小段会不见；几种语言一起听时，macOS 26 的识别还会崩，整个 App 跟着没。所以一句换一个，后一个从前一句说完的地方重新听起。
    @concurrent private nonisolated static func sentence(in locales: [Locale], from start: Double, of microphone: Microphone, _ settling: inout Settling, _ tell: (Hearing) -> Void) async throws -> Double? {
        // 听别的语言时常常听成脏话，没定的时候也会画出来，换成星号。上一句说的那种照实写：用户真说了的，一个字不改
        let voices = locales.enumerated().map { [lead = settling.lead] in Self.transcriber($1, masksSwearing: $0 != lead) }, (events, event) = AsyncStream.makeStream(of: Event.self)
        let analyzer = SpeechAnalyzer(modules: voices, options: .init(priority: .userInitiated, modelRetention: .lingering))
        try await analyzer.start(inputSequence: microphone.sound(from: start))
        async let heardAll: Void = {
            defer { event.finish() }
            try await withThrowingDiscardingTaskGroup { group in
                for (i, voice) in voices.enumerated() {
                    group.addTask {
                        do { for try await result in voice.results { event.yield(.reading(Reading(result), from: i)) } }
                        catch { microphone.close(); throw error }       // 声音断了，等着声音的那几个才会结束
                    }
                }
                group.addTask { try? await analyzer.finalizeAndFinishThroughEndOfInput() }      // 声音给完了，就都定下来
            }
        }()
        var end = start, cut: Double?, pause: Task<Void, Never>?
        for await one in events {
            switch one {
            case .reading(let reading, let i) where cut == nil || reading.isFinal:
                if let heard = settling.take(reading, from: i) { tell(heard) }
                guard cut == nil else { break }
                end = max(end, reading.end)
                pause?.cancel()
                // 平常听声音停没停就够了。屋里吵，听不出停的时候，靠迟迟没有新字来断；识别跟不上，就多等它落后的那么久，免得断在话中间
                pause = Task { [end, late = max(0, microphone.seconds - end)] in
                    try? await Task.sleep(for: .seconds(1.5 + late))
                    if !Task.isCancelled { event.yield(.pause(at: end)) }
                }
            case .pause(let time) where cut == nil: cut = microphone.cut(after: time)
            default: break
            }
        }
        pause?.cancel()
        try await heardAll                      // 中途出错就到此为止：画着的那几个字由 `Dictation` 留下
        tell(settling.settle(before: cut ?? .infinity) ?? .pending(""))
        if let rest = settling.rest { tell(.pending(rest.words)) }      // 重新听出来之前先画着。收尾时卡住了，也有它在
        return microphone.next(after: settling.end.flatMap { $0 > start ? $0 : nil } ?? cut, before: settling.rest?.start ?? cut)
    }

    /// 用系统听写的那种：哪台 Mac 都有，每个词还说得出几分把握，拿来比是哪种语言。
    private nonisolated static func transcriber(_ locale: Locale, masksSwearing: Bool = false) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: masksSwearing ? [.punctuation, .etiquetteReplacements] : [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
    }
}

private extension Reading {
    init(_ result: DictationTranscriber.Result) {
        let words = result.text.runs.map { run in
            let time = run.audioTimeRange ?? result.range
            return Word(text: String(result.text[run.range].characters), start: time.start.seconds, end: time.end.seconds, sure: run.transcriptionConfidence)
        }
        self.init(words: words, start: result.range.start.seconds, end: result.range.end.seconds, isFinal: result.isFinal)
    }
}
