@preconcurrency import AVFoundation
import Speech

/// 系统自带的识别，声音不出这台 Mac。给几种语言就几种一起听，哪一截哪种更有把握就用哪种。
@MainActor final class SystemRecognizer: Recognizer {
    let steps: AsyncThrowingStream<Heard, any Error>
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

    private nonisolated static func listen(to microphone: Microphone, in languages: [Locale], tell: @Sendable (Heard) -> Void) async throws {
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
        let modules = locales.map(Self.transcriber)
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

    /// 听一句：从第 `start` 秒起，停够一秒半就收。返回下一句从第几秒听起；声音到头了就是空的。
    ///
    /// 系统自己要到最后才定，用户就一直改不了刚说的那几句。叫它中途定一次又会丢字：它已经收下、还没认出来的那一小段不见了。
    /// 所以一句换一个，后一个从前一句说完的地方重新听起。
    private nonisolated static func sentence(in locales: [Locale], from start: Double, of microphone: Microphone, _ settling: inout Settling, _ tell: (Heard) -> Void) async throws -> Double? {
        let voices = locales.map(Self.transcriber), (events, event) = AsyncStream.makeStream(of: Event.self)
        let analyzer = SpeechAnalyzer(modules: voices, options: .init(priority: .userInitiated, modelRetention: .lingering))
        try await analyzer.start(inputSequence: microphone.sound(from: start))
        async let heardAll: Void = {
            defer { event.finish() }
            try await withThrowingDiscardingTaskGroup { group in
                for (i, voice) in voices.enumerated() { group.addTask { for try await result in voice.results { event.yield(.reading(Reading(result), from: i)) } } }
                group.addTask { try? await analyzer.finalizeAndFinishThroughEndOfInput() }      // 麦克风关了，就定到最后
            }
        }()
        var end = start, cut: Double?, pause: Task<Void, Never>?
        for await one in events {
            switch one {
            case .reading(let reading, let i) where cut == nil || reading.isFinal:
                if let heard = settling.take(reading, from: i) { tell(heard) }
                guard cut == nil, !reading.isFinal else { break }
                end = max(end, reading.end)
                pause?.cancel()
                pause = Task { [end] in
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { event.yield(.pause(at: end)) }
                }
            case .pause(let time) where cut == nil:
                let quiet = microphone.quietest(after: time)
                cut = quiet
                Task { try? await analyzer.finalizeAndFinish(through: CMTime(seconds: quiet, preferredTimescale: 48000)) }
            default: break
            }
        }
        pause?.cancel()
        if let heard = settling.settle(before: cut ?? .infinity) { tell(heard) }
        try await heardAll
        return cut
    }

    /// 用系统听写的那种：哪台 Mac 都有，每个词还说得出几分把握，拿来比是哪种语言。
    private nonisolated static func transcriber(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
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

/// 系统现在选着的那个麦克风。别的 App 也在录音时一样能用。
final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "org.shion.microphone")
    // 下面这些只在 `queue` 上碰
    private var format = AVAudioFormat(), heard = Data(), frames: Int64 = 0
    /// 这一句从头录到现在的，十分之一秒一份，和它有多响。
    private var pieces: [(sound: AnalyzerInput, start: Double, loudness: Int)] = []
    private var feed: AsyncStream<AnalyzerInput>.Continuation?, closed = false

    /// 问用户让不让听。
    func ask() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw DictationProblem.microphoneMissing }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationProblem.microphoneDenied }
    }

    /// 开始录，换成 `format` 留着。
    @concurrent func open(as format: AVAudioFormat) async throws {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw DictationProblem.microphoneMissing }
        queue.sync { self.format = format }
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = format.settings      // 采样率和声道让系统换好，不用自己转
        output.setSampleBufferDelegate(self, queue: queue)
        session.addInput(try AVCaptureDeviceInput(device: device)); session.addOutput(output)
        // 耳机摘了、麦克风拔了，就停在这里
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: AVCaptureDevice.wasDisconnectedNotification, object: device)
        session.startRunning()
    }

    /// 从第 `time` 秒起的声音，还没录到的随录随给，直到 `close()`。这之前的不留了，上一次要的那一串也到此为止。
    func sound(from time: Double) -> AsyncStream<AnalyzerInput> {
        queue.sync {
            feed?.finish()
            pieces.removeAll { $0.start < time }
            let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
            pieces.forEach { feed.yield($0.sound) }
            if closed { feed.finish() } else { self.feed = feed }
            return sound
        }
    }

    /// 第 `time` 秒以后最安静的一刻：前后各十分之一秒也算进去比。在那里断开，切不到字。
    func quietest(after time: Double) -> Double {
        queue.sync {
            let later = pieces.filter { $0.start >= time }
            let middle = later.indices.dropFirst().dropLast().min { a, b in
                later[a - 1...a + 1].map(\.loudness).reduce(0, +) < later[b - 1...b + 1].map(\.loudness).reduce(0, +)
            }
            return middle.map { later[$0].start } ?? time
        }
    }

    /// 关麦克风要等一下，不占着主线程；已经录到的先交完再结束。
    @objc func close() {
        DispatchQueue.global().async { [self] in session.stopRunning(); queue.async { self.hand(); self.closed = true; self.feed?.finish() } }
    }

    /// 系统一次只给百分之一秒，一份份交过去识别会跟不上。攒够十分之一秒再交。
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let bytes = try? sample.dataBuffer?.dataBytes() { heard += bytes }
        if Double(heard.count) >= format.sampleRate / 10 * Double(format.streamDescription.pointee.mBytesPerFrame) { hand() }
    }

    private func hand() {
        guard !heard.isEmpty else { return }
        let count = AVAudioFrameCount(heard.count) / format.streamDescription.pointee.mBytesPerFrame
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        let loudness = heard.withUnsafeBytes { bytes in
            buffer.mutableAudioBufferList.pointee.mBuffers.mData?.copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            return bytes.bindMemory(to: Int16.self).reduce(0) { $0 + abs(Int($1)) }
        }
        heard = Data()
        let start = CMTime(value: frames, timescale: CMTimeScale(format.sampleRate)), sound = AnalyzerInput(buffer: buffer, bufferStartTime: start)
        frames += Int64(count)
        pieces.append((sound, start.seconds, loudness)); feed?.yield(sound)
    }
}
