// 试验用的小 App：自己的包名，用 open 打开，看系统问哪几项权限；再用真的那份听写去听麦克风。
import AppKit
@preconcurrency import AVFoundation
import ShionMacSystem
import ShionKit
import Speech

@main struct Hear {
    @MainActor static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.regular)
        Task { await run(CommandLine.arguments); exit(0) }
        NSApplication.shared.run()
    }

    static let begin = ContinuousClock.now
    static func say(_ items: Any...) { print(String(format: "%.2f", (ContinuousClock.now - begin) / .seconds(1)), items.map { "\($0)" }.joined(separator: " ")) }

    @MainActor static func run(_ a: [String]) async {
        func value(_ key: String) -> String? { a.firstIndex(of: key).map { a[$0 + 1] } }
        let locale = Locale(identifier: value("--in") ?? "en_US")
        say("开", a.dropFirst().joined(separator: " "), "麦克风权限", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
        // 只认文件，不碰麦克风
        if let path = value("--file") {
            for kind in ["dictation", "speech"] {
                do {
                    let file = try AVAudioFile(forReading: URL(filePath: path))
                    if kind == "dictation" {
                        let module = DictationTranscriber(locale: locale, preset: .longDictation)
                        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await request.downloadAndInstall() }
                        let analyzer = SpeechAnalyzer(modules: [module])
                        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                        for try await r in module.results { say(kind, String(r.text.characters)) }
                    } else {
                        guard SpeechTranscriber.isAvailable else { say("SpeechTranscriber 这台用不了"); continue }
                        let module = SpeechTranscriber(locale: locale, preset: .transcription)
                        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await request.downloadAndInstall() }
                        let analyzer = SpeechAnalyzer(modules: [module])
                        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                        for try await r in module.results { say(kind, String(r.text.characters)) }
                    }
                } catch { say(kind, "出错", error as NSError) }
            }
            say("做完了")
            return
        }
        // 真的听写
        var recorder: AVAudioEngine?
        if let path = value("--record") { do { recorder = try record(to: path) } catch { say("录音没开成", error) } }
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.didStopRunningNotification, AVCaptureDevice.wasDisconnectedNotification, AVCaptureDevice.wasConnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { say("  通知", $0.name.rawValue, ($0.object as? AVCaptureDevice)?.localizedName ?? "", $0.userInfo?[AVCaptureSessionErrorKey] ?? "") }
        }
        let dictation = Dictation(), seconds = Double(value("--mic") ?? "10")!
        var last = ""
        dictation.start(in: locale) { say("定了「\($0)」") }
        var stopAt: ContinuousClock.Instant?
        while true {
            let now = "\(dictation.state) 「\(dictation.pending)」 \(dictation.problem.map { "\($0.code) \($0.params)" } ?? "")"
            if now != last { say(now); last = now }
            if dictation.state == .listening, stopAt == nil { stopAt = .now + .seconds(seconds) }
            if let at = stopAt, ContinuousClock.now >= at, dictation.state == .listening { say("点了停"); dictation.stop() }
            if dictation.state == .off { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        recorder?.stop()
        say("做完了")
    }

    /// 同时有另一路在录。
    static func record(to path: String) throws -> AVAudioEngine {
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0)
        let file = try AVAudioFile(forWriting: URL(filePath: path), settings: format.settings)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in try? file.write(from: buffer) }
        try engine.start()
        say("录音开了", format)
        return engine
    }
}
