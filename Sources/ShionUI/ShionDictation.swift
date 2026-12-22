import Foundation
import Observation
@preconcurrency import AVFoundation
import AudioToolbox
@preconcurrency import Speech
import ShionKit

@MainActor
enum AudioCaptureLease {
    private static var owner: UUID?
    static func take(_ id: UUID) throws {
        guard owner == nil else { throw DictationError.busy }
        owner = id
    }
    static func release(_ id: UUID) {
        guard id == owner else { return }
        owner = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

private enum DictationError: String, LocalizedError {
    case unavailable, microphone, conversion, busy, silence
    var errorDescription: String? { ShionL10n.string("dictation." + rawValue) }
}

// AVAudioConverter pulls synchronously and may request less than a hardware
// tap produced. Advance by the requested number of frames, not by an entire tap.
private final class AudioPacket: @unchecked Sendable {
    let source: AVAudioPCMBuffer
    var offset: AVAudioFrameCount = 0
    var lastChunk: AVAudioPCMBuffer?
    var failed = false
    init(_ buffer: AVAudioPCMBuffer) { source = buffer }

    func read(_ requested: AVAudioPacketCount, status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        status.pointee = .noDataNow
        guard requested > 0, offset < source.frameLength else { return nil }
        let count = min(requested, source.frameLength - offset)
        if count == source.frameLength {
            offset += count; status.pointee = .haveData
            return source
        }
        let stride = Int(source.format.streamDescription.pointee.mBytesPerFrame)
        guard stride > 0, let slice = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: count) else {
            failed = true; return nil
        }
        slice.frameLength = count
        let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let dst = UnsafeMutableAudioBufferListPointer(slice.mutableAudioBufferList)
        let at = Int(offset) * stride, length = Int(count) * stride
        guard src.count == dst.count else { failed = true; return nil }
        for i in src.indices {
            guard let from = src[i].mData, let to = dst[i].mData,
                  at + length <= Int(src[i].mDataByteSize), length <= Int(dst[i].mDataByteSize) else {
                failed = true; return nil
            }
            to.copyMemory(from: from.advanced(by: at), byteCount: length)
        }
        lastChunk = slice
        offset += count
        status.pointee = .haveData
        return slice
    }
}

final class DictationAudioSink: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let failed: @Sendable () -> Void
    private let lock = NSLock()
    private var stopped = false

    init(from format: AVAudioFormat, to output: AVAudioFormat,
         continuation: AsyncStream<AnalyzerInput>.Continuation, failed: @escaping @Sendable () -> Void) throws {
        guard let converter = AVAudioConverter(from: format, to: output) else { throw DictationError.conversion }
        converter.primeMethod = .none
        self.converter = converter; self.output = output; self.continuation = continuation; self.failed = failed
    }

    // Runs on AVFoundation's audio thread. No main-actor calls or file writes.
    func accept(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, buffer.frameLength > 0 else { return }
        guard buffer.format == converter.inputFormat else { fail(); return }
        convert(AudioPacket(buffer))
    }

    private func fail() { stopped = true; failed() }

    // A nil packet denotes the actual end of the stream, not a gap between taps.
    private func convert(_ packet: AudioPacket?) {
        while !stopped {
            let at = packet?.offset
            guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 1024) else { fail(); return }
            var error: NSError?
            let status = converter.convert(to: pcm, error: &error) { requested, flag in
                guard let packet else { flag.pointee = .endOfStream; return nil }
                return packet.read(requested, status: flag)
            }
            guard status != .error, error == nil, packet?.failed != true else { fail(); return }
            if pcm.frameLength > 0 {
                if case .dropped = continuation.yield(AnalyzerInput(buffer: pcm)) { fail(); return }
            } else if packet?.offset == at {
                if let packet, packet.offset < packet.source.frameLength { fail() }
                return
            }
            if status == .endOfStream { return }
            if let packet, packet.offset < packet.source.frameLength { continue }
            if status == .inputRanDry { return }
        }
    }

    func close() {
        lock.lock()
        if !stopped { convert(nil) }
        stopped = true
        lock.unlock()
        continuation.finish()
    }

    func install(on node: AVAudioInputNode, format: AVAudioFormat) {
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { [self] buffer, _ in accept(buffer) }
    }
}

/// Dictation only has a draft destination. No file URLs, network service or send action.
@MainActor @Observable
public final class ShionDictation {
    public enum Phase { case idle, preparing, downloading, listening, finalizing }
    public private(set) var phase: Phase = .idle
    public private(set) var issue: String?
    public var isActive: Bool { phase != .idle }
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var sink: DictationAudioSink?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var resultsTask: Task<Void, Never>?
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var finishing: Task<Void, Never>?
    @ObservationIgnored private var sessionID: UUID?
    @ObservationIgnored private weak var draft: ShionComposerDraft?
    @ObservationIgnored private var transcript = SpokenDraft()
    @ObservationIgnored private var monitor: (any NSObjectProtocol)?

    public init() {}

    public func dismissIssue() { issue = nil }

    public func start(into draft: ShionComposerDraft, locale: Locale) {
        guard !isActive else { return }
        let token = UUID()
        issue = nil
        do { try AudioCaptureLease.take(token) }
        catch { issue = error.localizedDescription; return }
        self.draft = draft
        transcript = SpokenDraft(prefix: draft.promptText)
        sessionID = token; phase = .preparing
        preparation = Task { [weak self] in
            guard let self else { return }
            do { try await self.begin(locale: locale, token: token) }
            catch { self.end(token, error: error) }
        }
    }

    private func check(_ token: UUID) throws {
        guard sessionID == token, !Task.isCancelled else { throw CancellationError() }
    }

    private func begin(locale: Locale, token: UUID) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationError.microphone }
        try check(token)
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw DictationError.unavailable
        }
        try check(token)
        let module = DictationTranscriber(locale: supported, preset: .progressiveLongDictation)
        if let assets = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try check(token); phase = .downloading
            try await assets.downloadAndInstall()
        }
        try check(token)
        phase = .preparing
        guard let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw DictationError.unavailable
        }
        try check(token)
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer
        let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(128))
        try await analyzer.prepareToAnalyze(in: targetFormat)
        try check(token)
        try await analyzer.start(inputSequence: input)
        try check(token)
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [])
        try session.setActive(true)
        #endif
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let hardware = node.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw DictationError.unavailable }
        let sink = try DictationAudioSink(from: hardware, to: targetFormat, continuation: continuation) { [weak self] in
            Task { @MainActor in self?.end(token, error: DictationError.conversion) }
        }
        self.sink = sink
        self.engine = engine
        sink.install(on: node, format: hardware)
        resultsTask = Task { [weak self] in
            do {
                for try await part in module.results {
                    guard let self, self.sessionID == token else { return }
                    self.transcript.update(text: String(part.text.characters), final: part.isFinal)
                    self.draft?.promptText = self.transcript.text
                }
                if let self, self.phase == .listening { self.end(token) }
            } catch { self?.end(token, error: error) }
        }
        engine.prepare()
        try engine.start()
        phase = .listening
        monitor = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            Task { @MainActor in if self?.sessionID == token { self?.stop() } }
        }
    }

    private func stopInput() {
        if let monitor { NotificationCenter.default.removeObserver(monitor); self.monitor = nil }
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
        sink?.close(); sink = nil
    }

    public func stop() {
        guard let token = sessionID, phase != .finalizing else { return }
        guard phase == .listening, let analyzer else { end(token); return }
        phase = .finalizing
        stopInput()
        let results = resultsTask
        finishing = Task { [weak self] in
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                await results?.value
                self?.end(token)
            } catch { self?.end(token, error: error) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.sessionID == token, self.phase == .finalizing else { return }
            self.end(token, error: self.transcript.hasWords ? nil : DictationError.silence)
        }
    }

    public func cancel(discard: Bool = false) {
        guard let token = sessionID else { return }
        if discard { draft?.promptText = transcript.prefix }
        end(token, cancelled: true)
    }

    private func end(_ token: UUID, error: Error? = nil, cancelled: Bool = false) {
        guard sessionID == token else { return }
        let hadInput = phase == .listening || phase == .finalizing
        sessionID = nil
        stopInput()
        preparation?.cancel(); preparation = nil
        resultsTask?.cancel(); resultsTask = nil
        finishing?.cancel(); finishing = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        AudioCaptureLease.release(token)
        if !cancelled {
            if let error, !(error is CancellationError) { issue = error.localizedDescription }
            else if hadInput && !transcript.hasWords { issue = DictationError.silence.localizedDescription }
        }
        draft = nil; transcript = SpokenDraft()
        phase = .idle
    }
}
