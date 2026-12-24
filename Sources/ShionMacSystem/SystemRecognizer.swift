@preconcurrency import AVFoundation
import Speech

/// 系统自带的识别，声音不出这台 Mac。给几种语言就几种一起听，每停一下留最有把握的那种。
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

    private enum Event: Sendable { case reading(Reading, from: Int), pause(at: Double) }

    private nonisolated static func listen(to microphone: Microphone, in languages: [Locale], tell: @Sendable (Heard) -> Void) async throws {
        try await microphone.ask()
        var voices: [Voice] = []
        for language in languages { voices.append(try await Voice(language)) }
        if !voices.allSatisfy(\.installed) { tell(.downloading) }
        // 装好了的也要问一次：每个 App 要自己登记用哪几种语言
        let modules = voices.map(\.module)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            do { try await request.downloadAndInstall() } catch { throw DictationProblem.downloadFailed }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw DictationProblem.failed }
        try Task.checkCancellation()            // 下载的时候就不要了，别再把麦克风打开
        // 先开麦克风再装模型：装的这一两秒里说的话先攒着，不会丢
        let sound = try await microphone.open(as: format)
        defer { microphone.close() }
        tell(.listening)

        let analyzer = SpeechAnalyzer(modules: modules), (events, event) = AsyncStream.makeStream(of: Event.self)
        async let analyzed: Void = { [voices] in
            defer { event.finish() }
            try await withThrowingDiscardingTaskGroup { group in
                for (i, voice) in voices.enumerated() { group.addTask { try await voice.listen { event.yield(.reading($0, from: i)) } } }
                if let end = try await analyzer.analyzeSequence(sound) { try await analyzer.finalizeAndFinish(through: end) }
                else { await analyzer.cancelAndFinishNow() }
            }
        }()
        var settling = Settling(commas: voices.map(\.comma)), pause: Task<Void, Never>?
        for await one in events {
            switch one {
            case .pause(let time): settling.pause(at: time).forEach(tell)
            case .reading(let reading, let i):
                settling.take(reading, from: i).forEach(tell)
                pause?.cancel()
                guard !reading.isFinal else { continue }
                // 系统要到最后才定，用户就一直改不了刚说的那几句。所以停一下就请它先定下来。
                // 再短些就会切在字中间：结果比声音晚半秒，看着像停了，其实又开口了
                pause = Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    try? await analyzer.finalize(through: CMTime(seconds: reading.end, preferredTimescale: 48000))
                    event.yield(.pause(at: reading.end))
                }
            }
        }
        settling.finish().forEach(tell)
        try await analyzed
    }
}

/// 听一种语言的那一份识别。用系统听写的那种：哪台 Mac 都有，还说得出几分把握，拿来比是哪种语言。
private struct Voice: Sendable {
    let module: DictationTranscriber, installed: Bool, comma: String

    init(_ language: Locale) async throws {
        // 只说“英文”不说哪国的，系统会随手给一个，27 上给过印度的。补全了再问
        let language = Locale(identifier: language.language.maximalIdentifier)
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else { throw DictationProblem.languageUnsupported }
        module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
        installed = await DictationTranscriber.installedLocales.contains(locale)
        comma = switch locale.language.languageCode { case .chinese: "，"; case .japanese: "、"; default: "," }
    }

    /// 一直读到识别结束。
    func listen(hear: (Reading) -> Void) async throws {
        for try await result in module.results {
            let known = result.text.runs.compactMap { run in run.transcriptionConfidence.map { (sure: $0, count: Double(result.text[run.range].characters.count)) } }
            let count = known.map(\.count).reduce(0, +)
            hear(Reading(words: String(result.text.characters), start: result.range.start.seconds, end: result.range.end.seconds,
                         sure: count == 0 ? nil : known.map { $0.sure * $0.count }.reduce(0, +) / count, isFinal: result.isFinal))
        }
    }
}

/// 系统现在选着的那个麦克风。别的 App 也在录音时一样能用。
final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "org.shion.microphone")
    private let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    private var format = AVAudioFormat(), heard = Data()

    /// 问用户让不让听。
    func ask() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw DictationProblem.microphoneMissing }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationProblem.microphoneDenied }
    }

    /// 开始录，换成 `format` 一段段交出来，直到 `close()`。
    @concurrent func open(as format: AVAudioFormat) async throws -> AsyncStream<AnalyzerInput> {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw DictationProblem.microphoneMissing }
        self.format = format
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = format.settings      // 采样率和声道让系统换好，不用自己转
        output.setSampleBufferDelegate(self, queue: queue)
        session.addInput(try AVCaptureDeviceInput(device: device)); session.addOutput(output)
        // 耳机摘了、麦克风拔了，就停在这里
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: AVCaptureDevice.wasDisconnectedNotification, object: device)
        session.startRunning()
        return sound
    }

    /// 关麦克风要等一下，不占着主线程；已经录到的先交完再结束。
    @objc func close() {
        DispatchQueue.global().async { [self] in session.stopRunning(); queue.async { self.hand(); self.feed.finish() } }
    }

    /// 系统一次只给百分之一秒，一份份交过去识别会跟不上。攒够十分之一秒再交。
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let bytes = try? sample.dataBuffer?.dataBytes() { heard += bytes }
        if Double(frames) >= format.sampleRate / 10 { hand() }
    }

    private var frames: AVAudioFrameCount { AVAudioFrameCount(heard.count) / format.streamDescription.pointee.mBytesPerFrame }

    private func hand() {
        guard !heard.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = buffer.frameCapacity
        heard.withUnsafeBytes { buffer.mutableAudioBufferList.pointee.mBuffers.mData?.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        heard = Data()
        feed.yield(AnalyzerInput(buffer: buffer))
    }
}
