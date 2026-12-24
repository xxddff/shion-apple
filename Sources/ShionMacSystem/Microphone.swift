@preconcurrency import AVFoundation
import Speech

/// 系统现在选着的那个麦克风。别的 App 也在录音时一样能用。
final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "org.shion.microphone")
    /// 开和关排着队来，不然刚关上又被打开。
    private let doors = DispatchQueue(label: "org.shion.microphone.doors")
    // 下面这些只在 `queue` 上碰
    private var format = AVAudioFormat(), heard = Data(), frames: Int64 = 0
    /// 这一句从头录到现在的，十分之一秒一份，和它有多响。
    private var pieces: [Piece] = []
    private typealias Piece = (sound: AnalyzerInput, start: Double, loudness: Int)
    private var feed: AsyncStream<AnalyzerInput>.Continuation?, ending = Ending(), closed = false
    /// 这一句给到第几秒了。
    private var given = 0.0

    /// 问用户让不让听。
    func ask() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw DictationProblem.microphoneMissing }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationProblem.microphoneDenied }
    }

    /// 开始录，换成 `format` 留着。
    @concurrent func open(as format: AVAudioFormat) async throws {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw DictationProblem.microphoneMissing }
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
        // 下面算响度、拷声音，都当它是一个声道、一个数两个字节
        guard format.commonFormat == .pcmFormatInt16, format.channelCount == 1, session.canAddInput(input), session.canAddOutput(output) else { throw DictationProblem.failed }
        try doors.sync {
            guard queue.sync(execute: { self.format = format; return !closed }) else { throw CancellationError() }
            output.audioSettings = format.settings      // 采样率和声道让系统换好，不用自己转
            output.setSampleBufferDelegate(self, queue: queue)
            session.addInput(input); session.addOutput(output)
            // 耳机摘了、麦克风拔了，就停在这里
            NotificationCenter.default.addObserver(self, selector: #selector(close), name: AVCaptureDevice.wasDisconnectedNotification, object: device)
            session.startRunning()
        }
    }

    /// 从第 `time` 秒起的声音，还没录到的随录随给，直到停了一秒，或者 `cut`、`close`。这之前的不留了。
    func sound(from time: Double) -> AsyncStream<AnalyzerInput> {
        queue.sync {
            pieces.removeAll { $0.start < time }
            let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
            self.feed = feed; ending = Ending(); given = time
            pieces.forEach(give)
            if closed { self.feed?.finish(); self.feed = nil }
            return sound
        }
    }

    private func give(_ piece: Piece) {
        guard let feed else { return }
        feed.yield(piece.sound); given = piece.start + 0.1
        if ending.reached(with: piece.loudness) { feed.finish(); self.feed = nil }
    }

    /// 录到第几秒了。
    var seconds: Double { queue.sync { Double(frames) / format.sampleRate } }

    /// 这一句给到现在为止，断在第 `time` 秒以后最安静的一刻：切不到字。下一句从那里要起。已经给完了就不用断，是空的。
    func cut(after time: Double) -> Double? {
        queue.sync {
            guard !closed, feed != nil else { return nil }
            feed?.finish(); feed = nil
            let later = pieces.filter { $0.start >= time }
            return later.map(\.loudness).quietest.map { later[$0].start } ?? time
        }
    }

    /// 下一句从哪里要起：第 `time` 秒以后一秒里最安静的一刻，切不到字，后面没听到的也不漏。空着就从给到的地方接着。
    /// 已经关了、声音都给过、后面又不剩一秒的，不用再听，是空的。
    func next(after time: Double?) -> Double? {
        queue.sync {
            let time = time ?? given, later = pieces.filter { $0.start >= time }
            guard !closed || later.count > 10 || later.last.map({ $0.start >= given }) == true else { return nil }
            return later.prefix(11).map(\.loudness).quietest.map { later[$0].start } ?? time
        }
    }

    /// 关麦克风要等一下，不占着主线程；已经录到的先交完再结束。
    @objc func close() {
        doors.async { [self] in session.stopRunning(); queue.async { self.hand(); self.closed = true; self.feed?.finish() } }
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
        let piece = (sound, start.seconds, loudness); pieces.append(piece); give(piece)
    }
}
