@preconcurrency import AVFoundation
import Observation
import ShionKit
import Speech

/// 听写：说话，字一段段出来。只在这台 Mac 上识别，声音不上传，也不存。
///
/// 每个输入框一个。输入框看不见了，或者换到别的讨论，就叫一次 `stop()`。
@MainActor @Observable public final class Dictation {
    public enum State: Equatable, Sendable {
        case off, preparing
        /// 这台 Mac 第一次听这种语言，系统在下识别资源，几百 MB，报不出进度。
        case downloading
        case listening
        /// 不听了，等最后几个字定下来。
        case finishing
    }
    public private(set) var state: State = .off
    /// 还没定的字，随时会变，画淡一点。定了就从这里拿掉，交给 `start` 时给的 `hear`。
    public private(set) var pending = ""
    /// 没开成、断了，或者一直没听到声音的原因。再开一次就清掉。
    public private(set) var problem: Problem?

    @ObservationIgnored private let makeEar: () -> any Ear
    /// 这么久没有新的字，就当是忘了关。
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var ear: (any Ear)?
    @ObservationIgnored private var hear: (String) -> Void = { _ in }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var heardAny = false

    public convenience init() { self.init(patience: .seconds(30)) { Microphone() } }
    init(patience: Duration, ear: @escaping () -> any Ear) { self.patience = patience; makeEar = ear }

    /// 开始听。`hear` 每次收到一段定了的字：只给一次，以后不改，按次序接上就行。
    public func start(in language: Locale, hear: @escaping (String) -> Void) {
        guard state == .off else { return }
        state = .preparing; problem = nil; heardAny = false; self.hear = hear
        work = Task {
            var problem: Problem?
            do { try await listen(in: language) }
            catch let reason as DictationProblem { problem = Problem(reason) }
            catch { let error = error as NSError; problem = Problem(.failed, ["reason": "\(error.domain) \(error.code)"]) }
            if !Task.isCancelled { end(problem) }        // 取消了就是早已收过场，别碰后来那一次的
        }
    }

    /// 不听了。最后几个字定下来以后才算完；还没开始听，或者收尾时又点一次，就不等了。
    public func stop() {
        switch state {
        case .off: break
        case .listening: state = .finishing; silence?.cancel(); ear?.close()
        case .preparing, .downloading, .finishing: work?.cancel(); end()
        }
    }

    private func listen(in language: Locale) async throws {
        let ear = makeEar()
        self.ear = ear
        defer { ear.close() }
        try await ear.ask()
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else { throw DictationProblem.languageUnsupported }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try Task.checkCancellation()
            state = .downloading
            do { try await request.downloadAndInstall() } catch { throw DictationProblem.downloadFailed }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw DictationProblem.failed }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let sound = try await ear.open(as: format)
        try Task.checkCancellation()
        state = .listening; waitForWords()
        async let heardAll: Void = {
            if let end = try await analyzer.analyzeSequence(sound) { try await analyzer.finalizeAndFinish(through: end) }
            else { await analyzer.cancelAndFinishNow() }
        }()
        for try await result in transcriber.results {
            try Task.checkCancellation()
            let words = String(result.text.characters)
            pending = result.isFinal ? "" : words
            if result.isFinal, !words.isEmpty { hear(words) }
            heardAny = true
            if state == .listening { waitForWords() }
        }
        try await heardAll
    }

    private func waitForWords() {
        silence?.cancel()
        silence = Task {
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled else { return }
            if heardAny { stop() } else { work?.cancel(); end(Problem(.nothingHeard)) }
        }
    }

    private func end(_ problem: Problem? = nil) {
        silence?.cancel(); ear?.close(); ear = nil
        if !pending.isEmpty { hear(pending); pending = "" }     // 没来得及定的也是说过的话
        hear = { _ in }; work = nil; self.problem = problem; state = .off
    }
}

/// 听写没开成、或者断了的原因，`rawValue` 就是 `Problem.code`。
public enum DictationProblem: String, CaseIterable, Error {
    case microphoneDenied = "microphone_denied"                     // 用户没让用麦克风
    case microphoneMissing = "microphone_missing"                   // 这台 Mac 没有麦克风
    case languageUnsupported = "dictation_language_unsupported"     // 系统听不懂这种语言
    case downloadFailed = "dictation_download_failed"               // 识别资源没下下来，多半是没联网
    case nothingHeard = "dictation_nothing_heard"                   // 开着麦克风，一个字也没听到
    case failed = "dictation_failed"                                // 系统的识别出错了，`reason` 是它的错误号
}
extension Problem {
    init(_ reason: DictationProblem, _ params: [String: String] = [:]) { self.init(code: reason.rawValue, params: params) }
}

/// 声音从哪里来。App 里是麦克风，测试里是声音文件。
protocol Ear: Sendable {
    /// 问用户让不让听。
    func ask() async throws
    func open(as format: AVAudioFormat) async throws -> AsyncStream<AnalyzerInput>
    /// 到此为止，`open` 给的那一串跟着结束。
    func close()
}

/// 系统现在选着的那个麦克风。别的 App 也在录音时一样能用。
final class Microphone: NSObject, Ear, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "org.shion.microphone")
    private let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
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
        return sound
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
