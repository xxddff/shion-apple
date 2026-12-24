import Foundation
import Observation
import ShionKit

/// 听写：说话，字一段段出来。只在这台 Mac 上识别，声音不上传，也不存。
///
/// 一个输入框一个。输入框没了，或者换到别的讨论，就叫一次 `stop()`。
@MainActor @Observable public final class Dictation {
    public enum State: Equatable, Sendable {
        case off, preparing
        /// 这台 Mac 第一次听这些语言，系统在下识别资源，一种半个多 GB，报不出进度。
        case downloading
        case listening
        /// 不听了，等最后几个字定下来。
        case finishing
    }
    public private(set) var state: State = .off
    /// 还没定的字，随时会变，画淡一点。定了就从这里拿走，交给 `hear`。
    public private(set) var pending = ""
    /// 没开成、断了，或者一直没听到声音。再开一次就清掉。
    public private(set) var problem: Problem?
    /// 最近一段主要是哪种语言。
    public private(set) var language: Locale?

    @ObservationIgnored private let tools: Tools
    @ObservationIgnored private let recognize: ([Locale]) -> any Recognizer
    @ObservationIgnored private var recognizer: (any Recognizer)?
    @ObservationIgnored private var hear: (String) -> Void = { _ in }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?

    public convenience init() { self.init(tools: Tools()) { SystemRecognizer(languages: $0) } }
    package init(tools: Tools, recognize: @escaping ([Locale]) -> any Recognizer) { self.tools = tools; self.recognize = recognize }

    /// 开始听。给几种语言就几种一起听，用户不用选，说到一半换也行。
    /// `hear` 每次收到一段定了的字：只给一次，以后不改，按次序接上就行。
    public func start(in languages: [Locale], hear: @escaping (String) -> Void) {
        guard state == .off else { return }
        // 上次说的那种排最前面：第一段还没定的时候，先画它听到的
        let languages = languages.filter { $0 == language } + languages.filter { $0 != language }
        let recognizer = recognize(languages)
        self.recognizer = recognizer; self.hear = hear
        state = .preparing; problem = nil
        work = Task {
            var problem: Problem?
            do {
                for try await step in recognizer.steps where !Task.isCancelled { take(step, languages) }
            } catch { problem = Problem(error) }
            if !Task.isCancelled { end(problem) }       // 取消了就是早已收过场，别碰后来开的那一次
        }
    }

    /// 不听了，等最后几个字定下来。还没开始听，或者收尾时又叫一次，就不等了。
    public func stop() {
        switch state {
        case .off: break
        case .listening:
            state = .finishing; recognizer?.finish(); silence?.cancel()
            // 平常不到半秒。系统要是卡住了，不能让等着发送的一直等
            silence = Task { await tools.sleep(.seconds(3)); if !Task.isCancelled { stop() } }
        case .preparing, .downloading, .finishing: work?.cancel(); end()
        }
    }

    private func take(_ step: Hearing, _ languages: [Locale]) {
        switch step {
        case .downloading: state = .downloading
        case .listening: state = .listening; waitForWords(heardAny: false)
        case .pending(let words): if words != pending { pending = words; waitForWords() }        // 有点声响、没有字，不算有人在说
        case .settled(let words, let i): pending = ""; language = languages[i]; hear(words); waitForWords()
        }
    }

    /// 半分钟没有新的字，就当是忘了关。系统自己的听写也是半分钟。
    private func waitForWords(heardAny: Bool = true) {
        guard state == .listening else { return }
        silence?.cancel()
        silence = Task {
            await tools.sleep(.seconds(30))
            guard !Task.isCancelled else { return }
            if heardAny { stop() } else { work?.cancel(); end(Problem(DictationProblem.nothingHeard)) }
        }
    }

    private func end(_ problem: Problem? = nil) {
        silence?.cancel(); work = nil; recognizer = nil
        if !pending.isEmpty { hear(pending); pending = "" }     // 没来得及定的也是说过的话
        hear = { _ in }; self.problem = problem; state = .off
    }
}

/// 听写没开成、或者断了的原因，`rawValue` 就是 `Problem.code`。
public enum DictationProblem: String, CaseIterable, Error {
    case microphoneDenied = "microphone_denied"                     // 用户没让用麦克风
    case microphoneMissing = "microphone_missing"                   // 这台 Mac 没有麦克风
    case languageUnsupported = "dictation_language_unsupported"     // 系统听不懂这种语言
    case downloadFailed = "dictation_download_failed"               // 识别资源没下下来，多半是没联网
    case nothingHeard = "dictation_nothing_heard"                   // 开着麦克风，一个字也没听到
    case failed = "dictation_failed"                                // 系统的识别出错了，`reason` 是它的错误号
}
private extension Problem {
    init(_ error: any Error) {
        if let known = error as? DictationProblem { self.init(code: known.rawValue, params: [:]); return }
        let error = error as NSError
        self.init(code: DictationProblem.failed.rawValue, params: ["reason": "\(error.domain) \(error.code)"])
    }
}

/// 把声音变成字，一次听写一个。App 里是系统的识别，测试里是假的。
@MainActor package protocol Recognizer {
    /// 听完了就结束，听不成就抛错。不要了就停止读它。
    var steps: AsyncThrowingStream<Hearing, any Error> { get }
    /// 不听了，剩下的定完，`steps` 就结束。
    func finish()
}

/// 听到哪一步了。
package enum Hearing: Equatable, Sendable {
    case downloading, listening
    /// 还会变的。
    case pending(String)
    /// 定了的，和它主要是第几种语言。
    case settled(String, language: Int = 0)
}
