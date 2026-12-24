"""只在试的分支里改：defaults 里写了 try-dictation，听写就照着它一步步来，不开麦克风。每行：等几毫秒|哪一步|字"""
from pathlib import Path
p = Path("Sources/ShionMacSystem/Dictation.swift"); s = p.read_text()
old = "public convenience init() { self.init(tools: Tools()) { SystemRecognizer(languages: $0) } }"
assert s.count(old) == 1
s = s.replace(old, """public convenience init() {
        self.init(tools: Tools()) { languages in
            if let steps = UserDefaults.standard.string(forKey: "try-dictation"), !steps.isEmpty { return Scripted(steps) }
            return SystemRecognizer(languages: languages)
        }
    }""")
s += """
@MainActor final class Scripted: Recognizer {
    let steps: AsyncThrowingStream<Hearing, any Error>
    private let say: AsyncThrowingStream<Hearing, any Error>.Continuation
    private var last = "", work: Task<Void, Never>?
    init(_ script: String) {
        let pair = AsyncThrowingStream<Hearing, any Error>.makeStream(); steps = pair.stream; say = pair.continuation
        let lines = script.split(separator: "\\n").map { $0.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init) }
        work = Task { [weak self] in
            for line in lines where line.count == 3 {
                try? await Task.sleep(for: .milliseconds(Int(line[0]) ?? 0))
                guard let self, !Task.isCancelled else { return }
                switch line[1] {
                case "downloading": self.say.yield(.downloading)
                case "listening": self.say.yield(.listening)
                case "pending": self.last = line[2]; self.say.yield(.pending(line[2]))
                case "settled": self.last = ""; self.say.yield(.settled(line[2], language: 0))
                case "fail": self.say.finish(throwing: DictationProblem(rawValue: line[2]) ?? .failed)
                default: self.say.finish()
                }
            }
        }
    }
    func finish() {
        work?.cancel()
        Task { try? await Task.sleep(for: .milliseconds(300)); if !last.isEmpty { say.yield(.settled(last, language: 0)) }; say.finish() }
    }
}
"""
p.write_text(s)
