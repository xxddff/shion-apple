/// 听出来的一个词：从第几秒到第几秒，有几分把握（0 到 1，偶尔没有）。
struct Word: Equatable, Sendable { var text: String, start: Double, end: Double, sure: Double? }

/// 一种语言对一段声音的说法。没定的后面还会改。
struct Reading: Equatable, Sendable { var words: [Word], start: Double, end: Double, isFinal = false }

/// 识别的结果一次次来，后来的盖掉前面没定的；几种语言又各说各的。折成一句句“还会变的”和“定了的”。
struct Settling {
    /// 两句之间没有标点就补一个逗号，一种语言一个写法。
    private let commas: [String]
    private var open: [Reading?], done: [[Word]]
    /// 上一句主要是第几种语言。这一句还没定的时候，先给它听到的。
    private var lead = 0
    /// 已经交出去的最后一个字。
    private var last: Character?

    init(commas: [String]) { self.commas = commas; open = commas.map { _ in nil }; done = commas.map { _ in [] } }

    /// 第 `i` 种语言来了一次结果。
    mutating func take(_ reading: Reading, from i: Int) -> Hearing? {
        // 新来的只盖掉它说的那一段。没再变的，系统不一定重说一遍“定了”，只是接着往后说，所以在它前面的都留下
        done[i].removeAll { $0.end > reading.start && $0.start < reading.end }
        done[i] += open[i]?.words.filter { $0.end <= reading.start } ?? []
        open[i] = reading.isFinal ? nil : reading
        if reading.isFinal { done[i] += reading.words }
        done[i].sort { ($0.start, $0.end) < ($1.start, $1.end) }
        return i == lead ? .pending(write([(i, done[i] + (open[i]?.words ?? []))])) : nil
    }

    /// 这一句完了：第 `time` 秒以前的定下来，以后的不要，下一句会从那里重新听。
    mutating func settle(before time: Double = .infinity) -> Hearing? {
        for i in open.indices { done[i] += open[i]?.words ?? []; open[i] = nil; done[i].removeAll { $0.start >= time } }
        let stretches = pick(), words = write(stretches)
        done = done.map { _ in [] }
        guard !words.isEmpty else { return nil }
        lead = stretches.max { $0.words.last!.end - $0.words[0].start < $1.words.last!.end - $1.words[0].start }!.language
        last = words.last
        return .settled(words, language: lead)
    }

    private typealias Stretch = (language: Int, words: [Word])

    /// 按时间走一遍，哪一截哪种语言更有把握就用哪种：把握乘上时长，加起来最多的走法赢。
    /// 换一次语言扣半分，听错的词才不会零零碎碎混进来；谁也没听到字的空当里换，几乎不扣。
    /// 扣多少是拿真机上听的 100 段声音试出来的，上下动一点结果一样。
    /// 没听到字的那几种不比：都没什么把握的时候它们会赢，画出来过的字就悄悄没了。
    private func pick() -> [Stretch] {
        let voices = done.enumerated().filter { !$0.element.isEmpty }, done = voices.map(\.element)
        guard !done.isEmpty else { return [] }
        let edges = Set(done.joined().flatMap { [$0.start, $0.end] }).sorted()
        var scores = done.map { _ in 0.0 }, came: [[Int]] = [], price = 0.5
        func best() -> Int { scores.indices.max { scores[$0] < scores[$1] }! }
        for (start, end) in zip(edges, edges.dropFirst()) {
            let spoken = done.map { words in words.first { $0.start <= start && end <= $0.end } }, top = best(), moved = scores[top] - price
            came.append(scores.indices.map { scores[$0] >= moved ? $0 : top })
            scores = zip(scores, spoken).map { max($0, moved) + ($1.map { (($0.sure ?? 0.5) - 0.2) * (end - start) } ?? 0) }
            price = end - start >= Self.rest && spoken.allSatisfy { $0 == nil } ? 0.1 : 0.5
        }
        // 倒着走回去，就知道每个时刻往后的那一小格用的是哪种
        var language = best(), languages = [language]
        for step in came.reversed() { languages.insert(language, at: 0); language = step[language] }

        var stretches: [Stretch] = []
        let words = done.enumerated().flatMap { i, words in words.map { (i, $0) } }.sorted { ($0.1.start, $0.1.end) < ($1.1.start, $1.1.end) }
        // 标点有的不占时间，算前一个字那边的
        for (i, word) in words where languages[edges.lastIndex { $0 < (word.start + word.end) / 2 } ?? 0] == i {
            let i = voices[i].offset
            if stretches.last?.language == i { stretches[stretches.count - 1].words.append(word) } else { stretches.append((i, [word])) }
        }
        return stretches
    }

    /// 空这么多秒，就算停过。
    private static let rest = 0.4

    private func write(_ stretches: [Stretch]) -> String {
        var text = "", end = -Double.infinity
        for (i, words) in stretches {
            var piece = words.map(\.text).joined()
            if piece.last?.isWhitespace == true { piece.removeLast() }
            let needsComma = (text.last ?? last)?.isPunctuation == false && piece.first?.isPunctuation == false && (words.first?.start ?? 0) - end >= Self.rest
            text += needsComma ? commas[i] + piece.drop(while: \.isWhitespace) : piece
            end = words.last?.end ?? end
        }
        return text
    }
}

extension [Int] {
    /// 一份份声音的响度里，最安静的是第几份。前后各一份也算进去比，不然会挑中一个字中间的小缺口。
    var quietest: Int? {
        indices.dropFirst().dropLast().min { self[$0 - 1...$0 + 1].reduce(0, +) < self[$1 - 1...$1 + 1].reduce(0, +) }
    }
}
