import Foundation
import XCTest
import ShionProtocol
@testable import ShionKit
#if os(macOS)
import AVFoundation
#endif

final class UploadStorageTests: XCTestCase {
    func testTransfersHaveSeparateWritablePrivateDirectories() throws {
        let uploader = TUSKitFileUploader()
        let files = FileManager.default
        let first = try uploader.makeUploadDirectory()
        defer { try? files.removeItem(at: first) }
        let second = try uploader.makeUploadDirectory()
        defer { try? files.removeItem(at: second) }
        XCTAssertNotEqual(first, second)
        for directory in [first, second] {
            XCTAssertEqual(directory.deletingLastPathComponent().resolvingSymlinksInPath().path,
                           files.temporaryDirectory.resolvingSymlinksInPath().path)
            let mode = try files.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
            XCTAssertEqual(mode?.intValue, 0o700)
            try Data("pending".utf8).write(to: directory.appendingPathComponent("metadata"))
        }
    }

    #if os(macOS)
    private func writeFiveSecondMemo(_ url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 120_000))
        pcm.frameLength = pcm.frameCapacity
        let samples = try XCTUnwrap(pcm.floatChannelData)[0]
        for i in 0..<Int(pcm.frameLength) {
            samples[i] = Float(0.25 * sin(2 * Double.pi * 440 * Double(i) / 24_000))
        }
        try file.write(from: pcm)
    }

    // Exercise the real TUS client, with no microphone, App Group or remote account.
    @MainActor func testVoiceMemoRetryAndLibraryPlaybackCache() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let memo = root.appendingPathComponent("shion-voice-\(UUID().uuidString).m4a")
        try writeFiveSecondMemo(memo)
        let original = try Data(contentsOf: memo)
        let chunk = 4096
        XCTAssertGreaterThan(original.count, chunk)

        let endpoint = root.appendingPathComponent("endpoint")
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "memo_server", withExtension: "py", subdirectory: "Fixtures"))
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-I", "-B", fixture.path, endpoint.path]
        try server.run()
        defer { if server.isRunning { server.terminate() } }
        for _ in 0..<200 {
            if files.fileExists(atPath: endpoint.path) || !server.isRunning { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let address = try String(contentsOf: endpoint, encoding: .utf8)
        let config = ShionEndpointConfig(baseURL: try XCTUnwrap(ShionEndpointConfig.serverURL(address)))

        // A regular file cannot hold transfer state. This fails deterministically
        // even on CI machines that can write in a development App Group.
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let unusable = TUSKitFileUploader(storageDirectory: blocked)
        do {
            _ = try await ShionRESTClient(config: config, tusUploader: unusable).uploadFile(fileURL: memo, sourceHint: .voiceMemo)
            XCTFail("An invalid staging directory must not be used")
        } catch is CocoaError {}
        XCTAssertEqual(try Data(contentsOf: memo), original)

        let store = ShionStore(endpointConfig: config, keychainStore: .inMemory(),
                               tusUploader: TUSKitFileUploader(chunkSize: chunk))
        let ref = try await store.uploadAttachment(fileURL: memo, sourceHint: .voiceMemo)
        XCTAssertEqual(ref.sourceHint, .voiceMemo)
        XCTAssertEqual(ref.mimeType, "audio/mp4")
        XCTAssertEqual(ref.sizeBytes, original.count)
        XCTAssertEqual(try Data(contentsOf: memo), original)
        let now = ShionTimestamp.nowString()
        let item = LibraryFileItem(fileId: ref.attachmentId, filename: ref.filename, relativePath: ref.filename,
                                   mimeType: ref.mimeType, sizeBytes: ref.sizeBytes, mediaKind: .audio,
                                   indexStatus: .indexed, createdAt: now, updatedAt: now)
        let preview = try await ShionLibraryCache().localFileURL(for: item, config: config)
        defer { try? files.removeItem(at: preview) }
        let caches = try XCTUnwrap(files.urls(for: .cachesDirectory, in: .userDomainMask).first)
        XCTAssertTrue(preview.resolvingSymlinksInPath().path.hasPrefix(caches.resolvingSymlinksInPath().path + "/"))
        XCTAssertEqual(try Data(contentsOf: preview), original)
    }
    #endif
}
