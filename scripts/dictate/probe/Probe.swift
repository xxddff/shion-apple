// 试验用：看这台机器上系统的语音识别有什么、下多大、认得准不准、什么时候出字。不进 App。
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import Speech

struct Heard: Sendable { let text: String, final: Bool, from: Double, to: Double, at: Double, sure: Double, parts: String }
typealias Listener = Task<[Heard], any Error>

enum Kind: String, CaseIterable {
    case dictation, speech
    var supported: [Locale] { get async { self == .dictation ? await DictationTranscriber.supportedLocales : await SpeechTranscriber.supportedLocales } }
    var installed: [Locale] { get async { self == .dictation ? await DictationTranscriber.installedLocales : await SpeechTranscriber.installedLocales } }
    func same(as locale: Locale) async -> Locale? {
        self == .dictation ? await DictationTranscriber.supportedLocale(equivalentTo: locale) : await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }
    /// 一个模块，和收它的字的任务。`each` 每来一次叫一次。
    /// `style`：long 是平常的，often 多定几次，short 是一分钟以内的短句。
    func make(_ locale: Locale, live: Bool, style: String = "long", since start: ContinuousClock.Instant = .now, each: @escaping @Sendable (Heard) -> Void = { _ in }) -> (any SpeechModule, Listener) {
        switch self {
        case .dictation:
            let module = DictationTranscriber(locale: locale, contentHints: style == "short" ? [.shortForm] : [], transcriptionOptions: [.punctuation],
                                              reportingOptions: !live ? [] : style == "long" || style == "vad" ? [.volatileResults] : [.volatileResults, .frequentFinalization], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
            return (module, Listener { var all: [Heard] = []; for try await r in module.results { all.append(heard(r.text, r.isFinal, r.range, start)); each(all.last!) }; return all })
        case .speech:
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: live ? [.volatileResults, .fastResults] : [], attributeOptions: [.transcriptionConfidence, .audioTimeRange])
            return (module, Listener { var all: [Heard] = []; for try await r in module.results { all.append(heard(r.text, r.isFinal, r.range, start)); each(all.last!) }; return all })
        }
    }
}
func heard(_ text: AttributedString, _ final: Bool, _ range: CMTimeRange, _ start: ContinuousClock.Instant) -> Heard {
    var sum = 0.0, count = 0, parts: [String] = []
    for run in text.runs {
        parts.append("\(String(text[run.range].characters))|\(run.transcriptionConfidence.map(show) ?? "-")|\(run.audioTimeRange.map { show($0.start.seconds) + "–" + show($0.end.seconds) } ?? "-")")
        guard let sure = run.transcriptionConfidence else { continue }
        let length = text[run.range].characters.count
        sum += sure * Double(length); count += length
    }
    return Heard(text: String(text.characters), final: final, from: range.start.seconds, to: range.end.seconds, at: seconds(since: start), sure: count == 0 ? -1 : sum / Double(count), parts: parts.joined(separator: "  "))
}
func seconds(since start: ContinuousClock.Instant) -> Double { (ContinuousClock.now - start) / .seconds(1) }
func show(_ value: Double) -> String { String(format: "%.2f", value) }
func say(_ items: Any...) { print(items.map { "\($0)" }.joined(separator: "\t")); fflush(stdout) }
func describe(_ error: any Error) -> String { let e = error as NSError; return "出错 \(type(of: error)) \(e.domain) \(e.code) \(e.localizedDescription) \(e.userInfo)" }
func table(_ path: String) throws -> [[String]] {
    try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
}

@main struct Probe {
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        var a = Array(CommandLine.arguments.dropFirst())
        let command = a.isEmpty ? "env" : a.removeFirst()
        let limit = Double(ProcessInfo.processInfo.environment["LIMIT"] ?? "240")!
        Task.detached { try await Task.sleep(for: .seconds(limit)); say("超时，不等了", limit); exit(3) }
        do {
            switch command {
            case "env": await environment()
            case "assets": try await assets(Kind(rawValue: a[0])!, Locale(identifier: a[1]))
            case "files": try await files(folder: URL(filePath: a[0]), a[1], kinds: a[2])
            case "mix": try await mix(folder: URL(filePath: a[0]), a[1], kind: Kind(rawValue: a[2])!, locales: a[3], live: a.count > 4)
            case "live": try await live(URL(filePath: a[0]), kind: Kind(rawValue: a[1])!, locales: a[2], words: a.count > 3 ? a[3].split(separator: ",").map(String.init) : [], style: a.count > 4 ? a[4] : "long", pause: a.count > 5 ? Double(a[5]) : nil, edge: a.count > 6)
            case "storm": try await Storm.storm(URL(filePath: a[0]), from: UInt64(a[1])!, seconds: Double(a[2])!, pace: Double(a[3])!)
            case "again": try await Storm.again(URL(filePath: a[0]), UInt64(a[1])!, a[2], pace: Double(a[3])!)
            case "readings": try await Storm.readings(URL(filePath: a[0]), pace: Double(a[1])!)
            case "input": use(a[0], as: kAudioHardwarePropertyDefaultInputDevice)
            case "output": use(a[0], as: kAudioHardwarePropertyDefaultOutputDevice)
            default: say("不认识", command)
            }
        } catch { say(describe(error)) }
    }

    static func environment() async {
        say("SpeechTranscriber.isAvailable", SpeechTranscriber.isAvailable)
        for kind in Kind.allCases {
            say(kind, "supported", await kind.supported.map(\.identifier).sorted().joined(separator: " "))
            say(kind, "installed", await kind.installed.map(\.identifier).sorted().joined(separator: " "))
        }
        say("maximumReservedLocales", AssetInventory.maximumReservedLocales, "reserved", await AssetInventory.reservedLocales.map(\.identifier))
        for id in ["zh-Hans", "zh_Hans_JP", "ja", "en", "en_JP", "en_CN", "zh-Hant"] {
            let full = Locale.Language(identifier: id).maximalIdentifier
            say("dictation", id, "→", await Kind.dictation.same(as: Locale(identifier: id))?.identifier ?? "没有", "补全成", full, "→", await Kind.dictation.same(as: Locale(identifier: full))?.identifier ?? "没有")
        }
        say("input", AVCaptureDevice.default(for: .audio)?.localizedName ?? "没有麦克风", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
    }

    static func assets(_ kind: Kind, _ wanted: Locale) async throws {
        guard let locale = await kind.same(as: wanted) else { say(kind, wanted.identifier, "不支持"); return }
        let (module, results) = kind.make(locale, live: true)
        defer { results.cancel() }
        say(kind, locale.identifier, "status 前", await AssetInventory.status(forModules: [module]))
        let start = ContinuousClock.now
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            say(kind, locale.identifier, "问完要不要下", show(seconds(since: start)))
            let progress = request.progress
            let watch = Task {
                var last = ""
                while !Task.isCancelled {
                    let now = "\(progress.completedUnitCount)/\(progress.totalUnitCount) \(show(progress.fractionCompleted)) \(await AssetInventory.status(forModules: [module]))"
                    if now != last { say("  进度", show(seconds(since: start)), now, progress.localizedAdditionalDescription ?? ""); last = now }
                    try await Task.sleep(for: .milliseconds(500))
                }
            }
            defer { watch.cancel() }
            do { try await request.downloadAndInstall(); say(kind, locale.identifier, "下载用了", show(seconds(since: start))) }
            catch { say(kind, locale.identifier, "下载没成，等了", show(seconds(since: start)), describe(error)) }
        } else { say(kind, locale.identifier, "不用下载") }
        say(kind, locale.identifier, "status 后", await AssetInventory.status(forModules: [module]))
        say(kind, locale.identifier, "格式", await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]).map { "\($0) \($0.settings)" } ?? "没有")
    }

    /// 表里每一句，每种模块各认一遍。
    static func files(folder: URL, _ path: String, kinds: String) async throws {
        for cells in try table(path) {
            say("\n原句", cells[0], cells[3])
            for kind in kinds.split(separator: ",").compactMap({ Kind(rawValue: String($0)) }) {
                guard let locale = await kind.same(as: Locale(identifier: cells[1])) else { say(kind, "不支持", cells[1]); continue }
                for live in [true, false] {
                    let start = ContinuousClock.now
                    do {
                        let file = try AVAudioFile(forReading: folder.appending(path: cells[0] + ".wav"))
                        let length = Double(file.length) / file.processingFormat.sampleRate
                        let (module, results) = kind.make(locale, live: live, since: start)
                        let analyzer = SpeechAnalyzer(modules: [module])
                        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                        let all = try await results.value, final = all.filter(\.final)
                        say("\(kind)\(live ? "·边说边出" : "·说完再出")", final.map(\.text).joined(separator: "¦"), "把握 \(show(final.map(\.sure).reduce(0, +) / Double(max(1, final.count))))", "\(show(length)) 秒的声音用了 \(show(seconds(since: start)))")
                    } catch { say(kind, describe(error)) }
                }
            }
        }
    }

    /// 几种语言各一个模块，听同一段声音，看哪种最有把握。
    static func mix(folder: URL, _ path: String, kind: Kind, locales: String, live: Bool) async throws {
        for cells in try table(path) {
            say("\n原句", cells[0], cells[3])
            let start = ContinuousClock.now
            var modules: [any SpeechModule] = [], listeners: [(String, Listener)] = []
            for id in locales.split(separator: ",").map(String.init) {
                let (module, listener) = kind.make(Locale(identifier: id), live: live, since: start)
                modules.append(module); listeners.append((id, listener))
            }
            do {
                let analyzer = SpeechAnalyzer(modules: modules)
                try await analyzer.start(inputAudioFile: try AVAudioFile(forReading: folder.appending(path: cells[0] + ".wav")), finishAfterFile: true)
                for (id, listener) in listeners {
                    let all = try await listener.value, final = all.filter(\.final)
                    let letters = final.map(\.text).joined().count
                    let sure = final.map { $0.sure * Double($0.text.count) }.reduce(0, +) / Double(max(1, letters))
                    say(id == cells[1] ? "→ \(id)" : "  \(id)", show(sure), final.map(\.text).joined(separator: "¦"))
                    say("    拆开", id, final.map(\.parts).joined(separator: "  "))
                }
                say("  用了", show(seconds(since: start)))
            } catch { say("  ", describe(error)) }
        }
    }

    /// 按真的快慢一点点喂，看每一次结果什么时候来。`pause`：这么多秒没有变化，就叫它把前面的定下来；
    /// `edge`：只定到认出来的最后一个字，不是定到已经收下的声音为止。
    static func live(_ path: URL, kind: Kind, locales: String, words: [String], style: String, pause: Double?, edge: Bool) async throws {
        let start = ContinuousClock.now
        let (changes, changed) = AsyncStream.makeStream(of: Heard.self)
        var modules: [any SpeechModule] = [], listeners: [Listener] = []
        for id in locales.split(separator: ",").map(String.init) {
            let (module, listener) = kind.make(Locale(identifier: id), live: true, style: style, since: start) { h in
                changed.yield(h)
                say(show(h.at), id, h.final ? "定了" : "没定", "[\(show(h.from))–\(show(h.to))]", show(h.sure), "「\(h.text)」")
                if h.final { say("    拆开", id, h.parts) }
            }
            modules.append(module); listeners.append(listener)
        }
        if style == "vad" {
            let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true)
            modules.append(detector)
            listeners.append(Listener { for try await r in detector.results { say(show(seconds(since: start)), "有人说话", r.speechDetected, "[\(show(r.range.start.seconds))–\(show(r.range.end.seconds))]") }; return [] })
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { say("没有格式"); return }
        let analyzer = SpeechAnalyzer(modules: modules)
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        say(show(seconds(since: start)), "准备好了", format)
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let feeder = Task {
            let file = try AVAudioFile(forReading: path, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            let chunk = Double(ProcessInfo.processInfo.environment["CHUNK"] ?? "0.1")!      // 一次喂几秒
            let step = AVAudioFrameCount(file.processingFormat.sampleRate * chunk)
            var due = ContinuousClock.now
            while file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: step) else { break }
                try file.read(into: buffer, frameCount: step)
                feed.yield(AnalyzerInput(buffer: buffer))
                due += .seconds(chunk)
                try await Task.sleep(until: due)
            }
            say(show(seconds(since: start)), "声音完了")
            feed.finish()
        }
        let settler = Task {
            guard let pause else { return }
            var timer: Task<Void, Never>?
            for await h in changes {
                timer?.cancel()
                guard !h.final else { continue }
                timer = Task {
                    try? await Task.sleep(for: .seconds(pause))
                    guard !Task.isCancelled else { return }
                    say(show(seconds(since: start)), "停了一下，叫它定下来", show(h.to))
                    do { try await analyzer.finalize(through: edge ? CMTime(seconds: h.to, preferredTimescale: 16000) : nil) } catch { say(describe(error)) }
                }
            }
        }
        defer { settler.cancel() }
        let last = try await analyzer.analyzeSequence(inputs)
        say(show(seconds(since: start)), "读完了", last?.seconds ?? -1)
        if let last { try await analyzer.finalizeAndFinish(through: last) }
        try await feeder.value
        for listener in listeners { say("连起来", try await listener.value.filter(\.final).map(\.text).joined(separator: "¦")) }
        say(show(seconds(since: start)), "收尾完了")
    }

    /// 把系统默认的麦克风或者喇叭换成名字里带这几个字的那个。
    static func use(_ name: String, as role: AudioObjectPropertySelector) {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size)
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices)
        for var device in devices {
            var title: Unmanaged<CFString>?, length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            address.mSelector = kAudioObjectPropertyName
            AudioObjectGetPropertyData(device, &address, 0, nil, &length, &title)
            let text = title?.takeRetainedValue() as String? ?? ""
            guard text.contains(name) else { continue }
            address.mSelector = role
            say("默认的换成", text, AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &device))
        }
    }
}
