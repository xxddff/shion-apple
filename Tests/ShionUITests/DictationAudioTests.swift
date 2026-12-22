#if os(macOS)
import XCTest
@preconcurrency import Speech
@preconcurrency import AVFoundation
@testable import ShionUI
@testable import ShionKit

@MainActor final class DictationAudioTests: XCTestCase {
    // Use real AVFoundation PCM conversion with a short, synthetic 220 Hz
    // signal, not the runner's microphone or an uploaded recording.
    func testMicrophoneFramesBecomeFiniteSpeechAnalyzerInput() async throws {
        for rate in [44_100.0, 48_000.0] {
            let from = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
            // The app asks SpeechAnalyzer for its supported target format.
            // The synthetic test cannot rely on installed dictation assets;
            // use the signed 16-bit samples required by AnalyzerInput on 27.
            let to = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16,
                                                sampleRate: 16_000, channels: 1, interleaved: false))
            let count = AVAudioFrameCount(rate / 10)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: from, frameCapacity: count))
            pcm.frameLength = count
            let samples = try XCTUnwrap(pcm.floatChannelData)
            for i in 0..<Int(count) {
                let v: Float = Double(i) > 0.94 * Double(count) ? Float(0.35 * sin(2 * Double.pi * 220 * Double(i) / rate)) : 0
                samples[0][i] = v; samples[1][i] = v
            }
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(8))
            let sink = try DictationAudioSink(from: from, to: to, continuation: continuation) {
                XCTFail("Could not convert microphone frames")
            }
            sink.accept(pcm); sink.accept(pcm)
            sink.close()
            sink.accept(pcm)
            var received: [Float] = []
            for await element in stream {
                let converted = element.buffer
                XCTAssertEqual(converted.format.channelCount, 1)
                XCTAssertEqual(converted.format.sampleRate, 16_000)
                XCTAssertGreaterThan(converted.frameLength, 0)
                let vector = try XCTUnwrap(converted.int16ChannelData)[0]
                let frames = UnsafeBufferPointer(start: vector, count: Int(converted.frameLength))
                received.append(contentsOf: frames.map { Float($0) / 32_768 })
            }
            // Two 100 ms taps. Per-call sizes vary, but neither tap's tail may disappear.
            XCTAssertEqual(Double(received.count), 3200, accuracy: 24)
            XCTAssertTrue(received.prefix(1400).allSatisfy { abs($0) < 0.05 })
            XCTAssertTrue(received.dropFirst(1460).prefix(140).contains { abs($0) > 0.1 })
            XCTAssertTrue(received.suffix(140).contains { abs($0) > 0.1 })
        }
    }

    func testMemosAndDictationCannotCaptureConcurrently() throws {
        let first = UUID(), second = UUID()
        try AudioCaptureLease.take(first)
        defer { AudioCaptureLease.release(first); AudioCaptureLease.release(second) }
        XCTAssertThrowsError(try AudioCaptureLease.take(second))
        AudioCaptureLease.release(second)
        XCTAssertThrowsError(try AudioCaptureLease.take(second))
        AudioCaptureLease.release(first)
        try AudioCaptureLease.take(second)
    }
}
#endif
