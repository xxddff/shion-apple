// 哪种文件在强行结束以后还能用。写的人每 0.1 秒写 0.1 秒的声音，和真录音一样快，一直写到被 kill -9。
// 用法：format write <种类> <文件> [秒数]     给了秒数就正常收尾
//       format check <文件…>                   还剩多少、能不能从中间开始听、听到的是不是那一刻
import AVFoundation
import AudioToolbox

let rate = 48000.0, step = 4800
/// 一段谁也不重样的噪声，按位置对得出是哪一刻。左右两边不一样。
func noise(seconds: Int, seed: UInt64) -> [Float] {
    var state = seed, low: Float = 0
    return (0..<seconds * Int(rate)).map { _ in
        state = state &* 6364136223846793005 &+ 1442695040888963407
        low += (Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max) - low) * 0.25      // 去掉高频，像说话
        return low * 0.6
    }
}
let left = noise(seconds: 180, seed: 1), right = noise(seconds: 180, seed: 2)
let pcm = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
func piece(_ from: Int) -> AVAudioPCMBuffer {
    let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(step))!
    buffer.frameLength = AVAudioFrameCount(step)
    for i in 0..<step { buffer.floatChannelData![0][i] = left[from + i]; buffer.floatChannelData![1][i] = right[from + i] }
    return buffer
}

// MARK: 写

protocol Writer { func write(_ buffer: AVAudioPCMBuffer, at frame: Int) throws; func finish() async throws }

final class Plain: Writer {                                    // AVAudioFile 按扩展名认格式
    var file: AVAudioFile?
    init(_ url: URL, _ settings: [String: Any]) throws { file = try AVAudioFile(forWriting: url, settings: settings.merging([AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]) { $1 }, commonFormat: .pcmFormatFloat32, interleaved: false) }
    func write(_ buffer: AVAudioPCMBuffer, at frame: Int) throws { try file!.write(from: buffer) }
    func finish() async throws { file = nil }
}
final class Ext: Writer {                                      // 指定容器
    var file: ExtAudioFileRef?
    init(_ url: URL, type: AudioFileTypeID, format: AudioFormatID, bits: UInt32) throws {
        var out = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: format, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 0, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        var size = UInt32(MemoryLayout.size(ofValue: out))
        try check(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &out), "FormatInfo")
        try check(ExtAudioFileCreateWithURL(url as CFURL, type, &out, nil, AudioFileFlags.eraseFile.rawValue, &file), "Create")
        var client = pcm.streamDescription.pointee
        try check(ExtAudioFileSetProperty(file!, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client), "ClientFormat")
        var converter: AudioConverterRef?, pointerSize = UInt32(MemoryLayout<AudioConverterRef>.size), bitRate = bits
        try check(ExtAudioFileGetProperty(file!, kExtAudioFileProperty_AudioConverter, &pointerSize, &converter), "Converter")
        if let converter { AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, 4, &bitRate); var none: CFArray?; ExtAudioFileSetProperty(file!, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<CFArray?>.size), &none) }
    }
    func write(_ buffer: AVAudioPCMBuffer, at frame: Int) throws { try check(ExtAudioFileWrite(file!, buffer.frameLength, buffer.audioBufferList), "Write") }
    func finish() async throws { ExtAudioFileDispose(file!) }
}
final class Movie: NSObject, Writer, AVAssetWriterDelegate {   // AVAssetWriter，隔一秒落一段
    let writer: AVAssetWriter, input: AVAssetWriterInput
    var handle: FileHandle?
    init(_ url: URL, type: AVFileType, segments: Bool) throws {
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64000])
        input.expectsMediaDataInRealTime = true
        if segments {
            writer = AVAssetWriter(contentType: UTType(type.rawValue)!)
            writer.outputFileTypeProfile = .mpeg4AppleHLS
            writer.preferredOutputSegmentInterval = CMTime(value: 1, timescale: 1)
            writer.initialSegmentStartTime = .zero
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try FileHandle(forWritingTo: url)
        } else {
            writer = try AVAssetWriter(outputURL: url, fileType: type)
            writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
        }
        super.init()
        if segments { writer.delegate = self }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
    }
    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType) { try! handle!.write(contentsOf: data) }
    func write(_ buffer: AVAudioPCMBuffer, at frame: Int) throws {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)), presentationTimeStamp: CMTime(value: Int64(frame), timescale: CMTimeScale(rate)), decodeTimeStamp: .invalid), sample: CMSampleBuffer?
        try check(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription, sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample), "Sample")
        try check(CMSampleBufferSetDataBufferFromAudioBufferList(sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList), "Data")
        while !input.isReadyForMoreMediaData { usleep(1000) }
        guard input.append(sample!) else { throw writer.error! }
    }
    func finish() async throws { input.markAsFinished(); await writer.finishWriting(); if let error = writer.error { throw error } }
}
func check(_ status: OSStatus, _ what: String) throws {
    if status != noErr { throw NSError(domain: what, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(what) \(status) \(String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: status >> $0) }, encoding: .ascii) ?? "")"]) }
}
func writer(_ kind: String, _ url: URL) throws -> any Writer {
    let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 64000]
    switch kind {
    case "caf-aac", "m4a", "adts": return try Plain(url, aac)
    case "caf-pcm", "wav": return try Plain(url, [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16])
    case "flac": return try Plain(url, [AVFormatIDKey: kAudioFormatFLAC])
    case "caf-opus": return try Plain(url, [AVFormatIDKey: kAudioFormatOpus, AVEncoderBitRateKey: 64000])
    case "ogg-opus": return try Ext(url, type: 0x4f676766, format: kAudioFormatOpus, bits: 64000)                  // 'Oggf'
    case "m4a-frag": return try Movie(url, type: .m4a, segments: false)
    case "mp4-frag": return try Movie(url, type: .mp4, segments: false)
    case "mov-frag": return try Movie(url, type: .mov, segments: false)
    case "mp4-seg": return try Movie(url, type: .mp4, segments: true)
    default: fatalError("没有这一种：\(kind)")
    }
}

// MARK: 看

/// 声称是 from 开始的这一段，真的是哪一刻：和原来的声音比，差多少毫秒。对不上就是空的。
func lag(_ heard: [Float], from: Int, of original: [Float]) -> Double? {
    let reach = 4800, n = min(heard.count, 4096)
    guard n == 4096, from - reach >= 0, from + reach + n < original.count else { return nil }
    var best = (score: Float(0), at: 0), power: Float = 0
    for i in 0..<n { power += heard[i] * heard[i] }
    for shift in -reach...reach {
        var dot: Float = 0, own: Float = 0
        var i = 0
        while i < n { let x = original[from + shift + i]; dot += heard[i] * x; own += x * x; i += 4 }
        let score = dot * 4 / (power * own * 4).squareRoot()
        if score > best.score { best = (score, shift) }
    }
    return best.score > 0.5 ? Double(best.at) / rate * 1000 : nil
}
func text(_ value: Double?) -> String { value.map { String(format: "%+.1f", $0) } ?? "对不上" }

func look(_ url: URL, given: Int?) async {
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("■ \(url.lastPathComponent)  \(size) 字节" + (given.map { String(format: "，交给它 %.1f 秒", Double($0) / rate) } ?? ""))
    do {
        let file = try AVAudioFile(forReading: url), buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000)!
        var total = 0
        while (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 { total += Int(buffer.frameLength) }
        var seeks: [String] = []
        for at in [2.0, 7.3, 11.0] where Int((at + 0.3) * rate) < total {
            file.framePosition = AVAudioFramePosition(at * rate)
            try file.read(into: buffer, frameCount: 4096)
            let l = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))), r = Array(UnsafeBufferPointer(start: buffer.floatChannelData![1], count: Int(buffer.frameLength)))
            seeks.append("\(at) 秒差 \(text(lag(l, from: Int(at * rate), of: left)))/\(text(lag(r, from: Int(at * rate), of: right))) 毫秒")
        }
        print(String(format: "  AVAudioFile：写着 %.2f 秒，读出 %.2f 秒；", Double(file.length) / rate, Double(total) / rate) + seeks.joined(separator: "，"))
    } catch { print("  AVAudioFile：打不开 \(error.localizedDescription) \((error as NSError).code)") }
    do {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let (length, playable) = try await asset.load(.duration, .isPlayable)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { print("  AVAsset：没有声轨"); return }
        func decode(from: Double) throws -> (first: Double, left: [Float], right: [Float], end: Double) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false])
            reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), duration: .positiveInfinity)
            reader.add(output); reader.startReading()
            var first = -1.0, l: [Float] = [], r: [Float] = [], end = 0.0
            while let sample = output.copyNextSampleBuffer() {
                let at = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                if first < 0 { first = at }
                end = at + CMSampleBufferGetDuration(sample).seconds
                if l.count < 8192, let block = CMSampleBufferGetDataBuffer(sample) {
                    var bytes = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count * 4, destination: &bytes)
                    for i in stride(from: 0, to: bytes.count - 1, by: 2) { l.append(bytes[i]); r.append(bytes[i + 1]) }
                }
            }
            return (first, l, r, end)
        }
        let whole = try decode(from: 0)
        var seeks: [String] = []
        for at in [2.0, 7.3, 11.0] where at + 0.3 < whole.end {
            let some = try decode(from: at)
            seeks.append("\(at) 秒差 \(text(lag(some.left, from: Int(some.first * rate), of: left)))/\(text(lag(some.right, from: Int(some.first * rate), of: right))) 毫秒")
        }
        print(String(format: "  AVAsset：写着 %.2f 秒，能放 %@，读出 %.2f 秒；", length.seconds, playable ? "是" : "否", whole.end) + seeks.joined(separator: "，"))
    } catch { print("  AVAsset：打不开 \(error.localizedDescription) \((error as NSError).code)") }
    do { let player = try AVAudioPlayer(contentsOf: url); print(String(format: "  AVAudioPlayer：%.2f 秒", player.duration)) } catch { print("  AVAudioPlayer：打不开 \((error as NSError).code)") }
}

setvbuf(stdout, nil, _IONBF, 0)
let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "write":
    let url = URL(fileURLWithPath: arguments[3]), limit = arguments.count > 4 ? Int(Double(arguments[4])! * rate) : left.count
    try? FileManager.default.removeItem(at: url)
    do {
        let target = try writer(arguments[2], url)
        let log = open(url.path + ".given", O_WRONLY | O_CREAT | O_TRUNC, 0o644), begin = ContinuousClock.now
        var frame = 0
        while frame + step <= limit {
            try target.write(piece(frame), at: frame)
            frame += step
            var line = "\(frame)\n"; _ = line.withUTF8 { pwrite(log, $0.baseAddress, $0.count, 0) }
            if arguments.count <= 4 || !arguments.contains("fast") { try await Task.sleep(until: begin + .seconds(Double(frame) / rate)) }
        }
        try await target.finish()
    } catch { print("■ \(arguments[2])：写不了 \(error.localizedDescription) \((error as NSError).domain) \((error as NSError).code)"); exit(1) }
case "check":
    for path in arguments.dropFirst(2) {
        let given = (try? String(contentsOfFile: path + ".given", encoding: .utf8)).flatMap { Int($0.split(separator: "\n").first ?? "") }
        await look(URL(fileURLWithPath: path), given: given)
    }
default: print("用法见文件开头")
}
