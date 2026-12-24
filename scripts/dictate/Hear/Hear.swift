// 试验用的小 App：自己的包名，用 open 打开，看系统问哪几项权限；再用真的那份听写去听麦克风。
import AppKit
@preconcurrency import AVFoundation
import CoreAudio
@testable import ShionMacSystem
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
        let locales = (value("--in") ?? "en_US").split(separator: ",").map { Locale(identifier: String($0)) }, locale = locales[0]
        say("开", a.dropFirst().joined(separator: " "), "麦克风权限", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
        if let list = value("--compare") {
            do { try await compare(list.split(separator: ",").map(String.init), seconds: Double(value("--seconds") ?? "60")!) } catch { say("出错", error as NSError) }
            return
        }
        // 让自己的子进程去听，子进程崩了不带走这个 App：看系统把麦克风算在谁头上、问不问
        if a.contains("--spawn") {
            let child = Process()
            child.executableURL = Bundle.main.executableURL; child.arguments = ["--mic", "10", "--in", locale.identifier, "--quiet"]
            do { try child.run() } catch { say("子进程开不了", error); return }
            await Task.detached { child.waitUntilExit() }.value
            say("子进程完了", child.terminationStatus)
            return
        }
        // 刚开就停，来回很多次，看最后麦克风是不是真的关着；再开着看一眼，说明这样看是看得出来的
        if let times = value("--toggle").flatMap(Int.init) {
            let waits = [0, 5, 20, 50, 100, 200, 350, 600, 1000, 1800], dictation = Dictation()
            for i in 0..<times {
                dictation.start(in: locales) { _ in }
                try? await Task.sleep(for: .milliseconds(waits[i % waits.count]))
                let was = dictation.state
                dictation.stop()
                if i % 3 != 0 { dictation.stop() }      // 三次里两次不等它收尾，马上再开
                let start = ContinuousClock.now
                while dictation.state != .off { try? await Task.sleep(for: .milliseconds(10)) }
                say("第 \(i + 1) 次，开了 \(waits[i % waits.count]) 毫秒，停的时候 \(was)，收尾用了", String(format: "%.2f", (ContinuousClock.now - start) / .seconds(1)), dictation.problem.map { "\($0.code) \($0.params)" } ?? "")
            }
            for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(500)); say("停完以后，麦克风\(inputIsRunning() ? "开着" : "关着")") }
            dictation.start(in: locales) { _ in }
            try? await Task.sleep(for: .seconds(3)); say("再开一次，\(dictation.state)，麦克风\(inputIsRunning() ? "开着" : "关着")")
            dictation.stop()
            try? await Task.sleep(for: .seconds(2)); say("停了，\(dictation.state)，麦克风\(inputIsRunning() ? "开着" : "关着")")
            return
        }
        // 自己放一段给麦克风听，放完隔一会儿就停，来回几次：短词丢没丢、重没重，收尾要多久
        if let clips = value("--clips") {
            let times = Int(value("--times") ?? "1")!, waits = (value("--after") ?? "0.1").split(separator: ",").compactMap { Double($0) }, dictation = Dictation()
            func now() -> Double { (ContinuousClock.now - begin) / .seconds(1) }
            for i in 0..<times {
                for clip in clips.split(separator: ",") {
                    guard let player = try? AVAudioPlayer(contentsOf: URL(filePath: String(clip))) else { say("放不了", clip); continue }
                    var heard = "", last = 0.0
                    dictation.start(in: locales) { heard += $0; last = now() }
                    for _ in 0..<500 where dictation.state != .listening { try? await Task.sleep(for: .milliseconds(10)) }
                    try? await Task.sleep(for: .milliseconds(300))
                    player.play(); try? await Task.sleep(for: .seconds(player.duration + waits[i % waits.count]))
                    let shown = dictation.pending, stop = now()
                    dictation.stop()
                    while dictation.state != .off { try? await Task.sleep(for: .milliseconds(5)) }
                    print("次", URL(filePath: String(clip)).deletingPathExtension().lastPathComponent, waits[i % waits.count], String(format: "%.2f\t%.2f", max(0, last - stop), now() - stop), heard, shown, dictation.problem?.code ?? "", separator: "\t")
                }
            }
            return
        }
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
        var whole = ""
        dictation.start(in: locales) { words in whole += words; say("定了「\(words)」", dictation.language?.identifier ?? "") }
        var stopAt: ContinuousClock.Instant?
        let quiet = a.contains("--quiet")
        // 还没开始听就不要了，过几秒看麦克风有没有自己打开
        if let wait = value("--cancel").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(wait)); say("状态 \(dictation.state)，不要了"); dictation.stop()
            for _ in 0..<4 { try? await Task.sleep(for: .seconds(2)); say("状态 \(dictation.state)，麦克风\(inputIsRunning() ? "开着" : "关着")") }
            return
        }
        while true {
            let now = "\(dictation.state) 「\(dictation.pending)」 \(dictation.problem.map { "\($0.code) \($0.params)" } ?? "")"
            if now != last, !quiet || !dictation.state.isListening { say(now) }
            last = now
            if dictation.state == .listening, stopAt == nil { stopAt = .now + .seconds(seconds); say("开始听") }
            if let at = stopAt, ContinuousClock.now >= at, dictation.state == .listening { say("点了停"); dictation.stop() }
            if dictation.state == .off { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        recorder?.stop()
        say("连起来", whole)
    }

    /// 系统默认的麦克风有没有谁在用。
    static func inputIsRunning() -> Bool {
        func ask<Value>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: Value) -> Value {
            var value = value, size = UInt32(MemoryLayout<Value>.size), address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
            return value
        }
        return ask(ask(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0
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

extension Dictation.State { var isListening: Bool { self == .listening } }
