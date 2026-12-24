@preconcurrency import AVFoundation
import Speech

/// 系统自带的识别。声音不出这台 Mac。
@MainActor final class SystemRecognizer: Recognizer {
    let steps: AsyncThrowingStream<Heard, any Error>
    private let sound: any Sound

    init(language: Locale, sound: any Sound) {
        self.sound = sound
        steps = AsyncThrowingStream { steps in
            let work = Task {
                do { try await Self.listen(to: sound, in: language) { steps.yield($0) }; steps.finish() }
                catch { steps.finish(throwing: error) }
            }
            steps.onTermination = { _ in work.cancel(); sound.close() }
        }
    }

    func finish() { sound.close() }

    /// 新的那种识别更准，但要看机器；这台用不了，就用系统听写的那种。
    private nonisolated static func listen(to sound: any Sound, in language: Locale, tell: @Sendable (Heard) -> Void) async throws {
        try await sound.ask()
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            if await !SpeechTranscriber.installedLocales.contains(locale) { tell(.downloading) }
            try await listen(to: sound, with: SpeechTranscriber(locale: locale, preset: .progressiveTranscription), \.text, tell)
        } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            if await !DictationTranscriber.installedLocales.contains(locale) { tell(.downloading) }
            try await listen(to: sound, with: DictationTranscriber(locale: locale, preset: .progressiveLongDictation), \.text, tell)
        } else { throw DictationProblem.languageUnsupported }
    }

    private nonisolated static func listen<Module: SpeechModule>(to sound: any Sound, with module: Module, _ text: KeyPath<Module.Result, AttributedString>, _ tell: @Sendable (Heard) -> Void) async throws {
        // 装好了的也要问一次：每个 App 要自己登记用哪几种语言
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            do { try await request.downloadAndInstall() } catch { throw DictationProblem.downloadFailed }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw DictationProblem.failed }
        // 先开麦克风再装模型：装的这一两秒里说的话先攒着，不会丢
        let inputs = try await sound.open(as: format)
        tell(.listening)
        let analyzer = SpeechAnalyzer(modules: [module])
        async let analyzed: Void = {
            if let end = try await analyzer.analyzeSequence(inputs) { try await analyzer.finalizeAndFinish(through: end) }
            else { await analyzer.cancelAndFinishNow() }
        }()
        var pause: Task<Void, Never>?
        for try await result in module.results {
            pause?.cancel()
            let words = String(result[keyPath: text].characters), end = result.range.end
            tell(result.isFinal ? .settled(words) : .pending(words))
            // 系统要等到最后才定，用户就一直改不了刚说的那几句。所以停一下就叫它把认出来的定下来
            if !result.isFinal { pause = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { try? await analyzer.finalize(through: end) } } }
        }
        try await analyzed
    }
}

/// 声音从哪里来。App 里是麦克风，测试里是声音文件。
protocol Sound: Sendable {
    /// 问用户让不让听。
    func ask() async throws
    func open(as format: AVAudioFormat) async throws -> AsyncStream<AnalyzerInput>
    /// 到此为止，`open` 给的那一串跟着结束。
    func close()
}

/// 系统现在选着的那个麦克风。别的 App 也在录音时一样能用。
final class Microphone: NSObject, Sound, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "org.shion.microphone")
    private let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    private var format = AVAudioFormat()

    func ask() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw DictationProblem.microphoneMissing }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationProblem.microphoneDenied }
    }

    @concurrent func open(as format: AVAudioFormat) async throws -> AsyncStream<AnalyzerInput> {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw DictationProblem.microphoneMissing }
        self.format = format
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = format.settings      // 采样率和声道让系统换好，不用自己转
        output.setSampleBufferDelegate(self, queue: queue)
        session.addInput(try AVCaptureDeviceInput(device: device)); session.addOutput(output)
        // 耳机摘了、麦克风拔了，就停在这里
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in self?.close() }
        session.startRunning()
        return inputs
    }

    /// 关麦克风要等一下，不占着主线程；已经录到的先交完再结束。
    func close() {
        DispatchQueue.global().async { [self] in session.stopRunning(); queue.async { self.feed.finish() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        buffer.frameLength = buffer.frameCapacity
        guard (try? sample.copyPCMData(fromRange: 0..<sample.numSamples, into: buffer.mutableAudioBufferList)) != nil else { return }
        feed.yield(AnalyzerInput(buffer: buffer))
    }
}
