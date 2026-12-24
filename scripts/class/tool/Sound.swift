@preconcurrency import AVFoundation
import Accelerate
import Foundation

/// 一段声音：16000 赫兹，单声道，-1 到 1。
typealias Sound = [Float]

/// 从录音里读一段。录音可以还在写。`side`：双声道的取哪一边；空着就混成一路。
func read(_ url: URL, side: Int? = nil, from start: Double = 0, to end: Double = .infinity) async throws -> Sound {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
    let reader = try AVAssetReader(asset: asset), channels = side == nil ? 1 : 2
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
    reader.add(output)
    if start > 0 || end.isFinite { reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48000), end: end.isFinite ? CMTime(seconds: end, preferredTimescale: 48000) : .positiveInfinity) }
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    var all = Data()
    while let sample = output.copyNextSampleBuffer() { if let bytes = try sample.dataBuffer?.dataBytes() { all += bytes } }
    if let error = reader.error { throw error }
    let samples = all.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    guard let side else { return samples }
    return stride(from: side, to: samples.count, by: 2).map { samples[$0] }
}

func write(_ sound: Sound, to url: URL) throws {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
    buffer.frameLength = AVAudioFrameCount(sound.count)
    sound.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count) }
    try file.write(from: buffer)
}

/// 教室里听到的样子：有回声，有一直响的底噪，后面还有人小声说话。
/// 底噪比老师轻 `noise` 分贝，那个人轻 `other` 分贝。
func classroom(_ teacher: Sound, _ murmur: Sound, noise: Float = 20, other: Float = 15) -> Sound {
    var seed: UInt64 = 7
    func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max) }
    // 回声：直接来的一声，再加上半秒里越来越轻的一片
    let length = 8000
    var echo = (0..<length).map { i in random() * exp(-6.9 * Float(i) / Float(length)) * 0.12 }
    echo[0] = 1
    let padded = Sound(repeating: 0, count: length - 1) + teacher
    var room = Sound(repeating: 0, count: teacher.count)
    echo.withUnsafeBufferPointer { vDSP_conv(padded, 1, $0.baseAddress! + length - 1, -1, &room, 1, vDSP_Length(teacher.count), vDSP_Length(length)) }
    // 底噪：低的重高的轻，像空调
    var low: Float = 0
    let hum = room.indices.map { _ in low = low * 0.97 + random() * 0.03; return low }
    let level = loudness(room), quiet = level * pow(10, -noise / 20) / loudness(hum), back = level * pow(10, -other / 20) / max(loudness(murmur), 1e-6)
    return room.indices.map { i in max(-1, min(1, room[i] + hum[i] * quiet + (murmur.isEmpty ? 0 : murmur[i % murmur.count] * back))) }
}
/// 说话的时候有多响：去掉安静的那些再平均。
func loudness(_ sound: Sound) -> Float {
    let parts = stride(from: 0, to: max(1, sound.count - 1600), by: 1600).map { vDSP.rootMeanSquare(sound[$0..<min($0 + 1600, sound.count)]) }.sorted()
    let loud = parts.suffix(max(1, parts.count / 2))
    return max(1e-6, vDSP.rootMeanSquare(loud))
}
