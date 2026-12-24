// 试验用：看这台机器上系统的语音识别有什么、下多大、认得准不准。不进 App。
@preconcurrency import AVFoundation
import Foundation
import Speech

struct Heard: Sendable { let text: String, final: Bool, from: Double, to: Double, at: Double }

enum Kind: String, CaseIterable {
    case dictation, speech
    var supported: [Locale] { get async { self == .dictation ? await DictationTranscriber.supportedLocales : await SpeechTranscriber.supportedLocales } }
    var installed: [Locale] { get async { self == .dictation ? await DictationTranscriber.installedLocales : await SpeechTranscriber.installedLocales } }
    func same(as locale: Locale) async -> Locale? {
        self == .dictation ? await DictationTranscriber.supportedLocale(equivalentTo: locale) : await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }
    /// 一个模块，和收它的字的任务。
    func make(_ locale: Locale, progressive: Bool, since start: ContinuousClock.Instant = .now) -> (any SpeechModule, Task<[Heard], any Error>) {
        switch self {
        case .dictation:
            let module = DictationTranscriber(locale: locale, preset: progressive ? .progressiveLongDictation : .longDictation)
            return (module, Task { var all: [Heard] = []; for try await r in module.results { all.append(heard(r.text, r.isFinal, r.range, start)) }; return all })
        case .speech:
            let module = SpeechTranscriber(locale: locale, preset: progressive ? .progressiveTranscription : .transcription)
            return (module, Task { var all: [Heard] = []; for try await r in module.results { all.append(heard(r.text, r.isFinal, r.range, start)) }; return all })
        }
    }
}
func heard(_ text: AttributedString, _ final: Bool, _ range: CMTimeRange, _ start: ContinuousClock.Instant) -> Heard {
    Heard(text: String(text.characters), final: final, from: range.start.seconds, to: range.end.seconds, at: seconds(since: start))
}
func seconds(since start: ContinuousClock.Instant) -> Double { (ContinuousClock.now - start) / .seconds(1) }
func show(_ value: Double) -> String { String(format: "%.2f", value) }
func say(_ items: Any...) { print(items.map { "\($0)" }.joined(separator: "\t")); fflush(stdout) }

@main struct Probe {
    static func main() async {
        var arguments = Array(CommandLine.arguments.dropFirst())
        let command = arguments.isEmpty ? "env" : arguments.removeFirst()
        do {
            switch command {
            case "env": await environment()
            case "assets": try await assets(Kind(rawValue: arguments[0])!, Locale(identifier: arguments[1]))
            case "files": try await files(folder: URL(filePath: arguments[0]), table: arguments[1])
            default: say("不认识", command)
            }
        } catch { say("出错", type(of: error), (error as NSError).domain, (error as NSError).code, error.localizedDescription, (error as NSError).userInfo) }
    }

    static func environment() async {
        say("SpeechTranscriber.isAvailable", SpeechTranscriber.isAvailable)
        for kind in Kind.allCases {
            say(kind, "supported", await kind.supported.map(\.identifier).sorted().joined(separator: " "))
            say(kind, "installed", await kind.installed.map(\.identifier).sorted().joined(separator: " "))
            for id in ["zh_CN", "zh-Hans", "zh_TW", "ja_JP", "ja", "en_US", "en", "en_JP", "zh_JP", "ja_CN"] {
                say(kind, id, "→", await kind.same(as: Locale(identifier: id))?.identifier ?? "没有")
            }
        }
        say("maximumReservedLocales", AssetInventory.maximumReservedLocales, "reserved", await AssetInventory.reservedLocales.map(\.identifier))
        say("SFSpeechRecognizer.authorizationStatus", SFSpeechRecognizer.authorizationStatus().rawValue)
        for voice in AVSpeechSynthesisVoice.speechVoices() where ["zh", "ja", "en"].contains(voice.language.prefix(2)) {
            say("voice", voice.language, voice.name, voice.quality.rawValue, voice.identifier)
        }
        say("input", AVCaptureDevice.default(for: .audio)?.localizedName ?? "没有麦克风", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
    }

    static func assets(_ kind: Kind, _ locale: Locale) async throws {
        guard let locale = await kind.same(as: locale) else { say(kind, locale.identifier, "不支持"); return }
        let (module, results) = kind.make(locale, progressive: true)
        defer { results.cancel() }
        say(kind, locale.identifier, "status 前", await AssetInventory.status(forModules: [module]))
        let start = ContinuousClock.now
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let progress = request.progress
            say(kind, locale.identifier, "要下载", progress.totalUnitCount, progress.kind?.rawValue ?? "-", progress.userInfo)
            let watch = Task {
                var last = ""
                while !Task.isCancelled {
                    let now = "\(progress.completedUnitCount)/\(progress.totalUnitCount) \(show(progress.fractionCompleted)) \(await AssetInventory.status(forModules: [module]))"
                    if now != last { say("  进度", show(seconds(since: start)), now, progress.localizedAdditionalDescription ?? ""); last = now }
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { watch.cancel() }
            try await request.downloadAndInstall()
            say(kind, locale.identifier, "下载用了", show(seconds(since: start)))
        } else { say(kind, locale.identifier, "不用下载") }
        say(kind, locale.identifier, "status 后", await AssetInventory.status(forModules: [module]))
        say(kind, locale.identifier, "格式", await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) as Any, "都行的", await module.availableCompatibleAudioFormats)
        say("reserved", await AssetInventory.reservedLocales.map(\.identifier))
    }

    /// 表里每一句，四种写法各认一遍。
    static func files(folder: URL, table: String) async throws {
        for line in try String(contentsOfFile: table, encoding: .utf8).split(separator: "\n") {
            let cells = line.split(separator: "\t").map(String.init)
            say("\n原句", cells[0], cells[3])
            for kind in Kind.allCases {
                guard let locale = await kind.same(as: Locale(identifier: cells[1])) else { say(kind, "不支持", cells[1]); continue }
                for progressive in [true, false] {
                    let start = ContinuousClock.now
                    do {
                        let file = try AVAudioFile(forReading: folder.appending(path: cells[0] + ".wav"))
                        let length = Double(file.length) / file.processingFormat.sampleRate
                        let (module, results) = kind.make(locale, progressive: progressive, since: start)
                        let analyzer = SpeechAnalyzer(modules: [module])
                        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                        let all = try await results.value
                        say("\(kind)\(progressive ? "·边说边出" : "·说完再出")", all.filter(\.final).map(\.text).joined(separator: "¦"), "没定的 \(all.filter { !$0.final }.count) 次", "\(show(length)) 秒的声音用了 \(show(seconds(since: start)))")
                    } catch { say(kind, "出错", (error as NSError).domain, (error as NSError).code, error.localizedDescription) }
                }
            }
        }
    }
}
