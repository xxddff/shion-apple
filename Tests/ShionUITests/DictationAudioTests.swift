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
            let to = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let count = AVAudioFrameCount(rate / 10)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: from, frameCapacity: count))
            pcm.frameLength = count
            let samples = try XCTUnwrap(pcm.floatChannelData)
            for i in 0..<Int(count) {
                let v = Float(0.35 * sin(2 * Double.pi * 220 * Double(i) / rate))
                samples[0][i] = v; samples[1][i] = v
            }
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(8))
            let sink = try DictationAudioSink(from: from, to: to, continuation: continuation) {
                XCTFail("Could not convert microphone frames")
            }
            sink.accept(pcm); sink.accept(pcm)
            sink.close()
            sink.accept(pcm)
            var seen = 0
            for await element in stream {
                let converted = element.buffer
                XCTAssertEqual(converted.format.channelCount, 1)
                XCTAssertEqual(converted.format.sampleRate, 16_000)
                XCTAssertGreaterThan(Int(converted.frameLength), 1400)
                XCTAssertLessThanOrEqual(Int(converted.frameLength), 1632)
                let vector = try XCTUnwrap(converted.floatChannelData)[0]
                XCTAssertTrue((0..<Int(converted.frameLength)).contains { abs(vector[$0]) > 0.1 })
                seen += 1
            }
            XCTAssertEqual(seen, 2)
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
