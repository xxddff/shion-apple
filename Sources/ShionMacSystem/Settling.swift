/// 听出来的一个词：从第几秒到第几秒，有几分把握（0 到 1，偶尔没有）。
struct Word: Equatable, Sendable {
    var text: String, start: Double, end: Double, sure: Double? = nil
    /// 标点不占时间。
    var takesTime: Bool { end > start }
}

/// 一种语言对一段声音的说法。没定的后面还会改。
struct Reading: Equatable, Sendable { var words: [Word], start: Double, end: Double, isFinal = false }

extension Reading {
    /// 识别偶尔说不出几分把握，那时每个词的时刻也是错的：真机上见过从头挤到一半的。连着的并成一个，要用都用，不用都不用。
    var joiningUnsure: Reading {
        var joined = self; joined.words = []
        for word in words {
            if word.sure == nil, let last = joined.words.last, last.sure == nil { joined.words[joined.words.count - 1] = Word(text: last.text + word.text, start: last.start, end: word.end) }
            else { joined.words.append(word) }
        }
        if joined.words.count == 1, joined.words[0].sure == nil { joined.words = [Word(text: joined.words[0].text, start: start, end: end)] }
        return joined
    }
}

/// 识别的结果一次次来，后来的盖掉前面没定的；几种语言又各说各的。折成一句句“还会变的”和“定了的”。
struct Settling {
    /// 两句之间没有标点就补一个逗号，一种语言一个写法。
    private let commas: [String]
    private var open: [Reading?], done: [[Word]]
    /// 上一句主要是第几种语言。这一句还没定的时候，先给它听到的。
    private(set) var lead = 0
    /// 已经交出去的最后一个字。
    private var last: Character?
    /// 上一次定下来的，说到第几秒。下一句从这后面重新听。
    private(set) var end: Double?
    /// 上一次舍下、要重新听的那几个字，从第几秒说起。没有就是空的。
    private(set) var rest: (words: String, start: Double)?

    init(commas: [String]) { self.commas = commas; open = commas.map { _ in nil }; done = commas.map { _ in [] } }

    /// 第 `i` 种语言来了一次结果。
    mutating func take(_ reading: Reading, from i: Int) -> Hearing? {
        let reading = reading.joiningUnsure
        // 新来的只盖掉它说的那一段。没再变的，系统不一定重说一遍“定了”，只是接着往后说，所以在它前面的都留下；
        // 不占时间的标点不留，新来的自己会带着，留了就重
        done[i].removeAll { $0.end > reading.start && $0.start < reading.end }
        done[i] += open[i]?.words.filter { $0.takesTime && $0.end <= reading.start } ?? []
        open[i] = reading.isFinal ? nil : reading
        if reading.isFinal { done[i] += reading.words }
        done[i].sort { ($0.start, $0.end) < ($1.start, $1.end) }
        // 换了语言，还画上一句那种的，就是一串不相干的字。别的那种听出来的明显更多，就改画它
        let drawn = commas.indices.map { i in write((done[i] + (open[i]?.words ?? [])).map { Heard(language: i, word: $0) }) }
        if drawn[i].spoken > drawn[lead].spoken * 1.5 + 0.8 { lead = i }
        return i == lead ? .pending(drawn[i]) : nil
    }

    /// 这一句完了：第 `time` 秒以前的定下来，以后的不要，下一句会从那里重新听。
    ///
    /// 停过以后换了语言，或者没什么把握的，也留给下一句：识别还停在前一种语言里，常常听丢，或者听成一串不相干的英文。换个新的从头听就好了。
    mutating func settle(before time: Double = .infinity) -> Hearing? {
        for i in open.indices { done[i] += open[i]?.words ?? []; open[i] = nil; done[i].removeAll { $0.start >= time } }
        var parts: [[Heard]] = []       // 按停顿分开。句号的时刻有的落在很后面，还是算前一句的
        for one in pick() {
            let before = parts.last?.last { $0.word.takesTime }?.word.end ?? .infinity
            if parts.isEmpty || one.word.takesTime && one.word.start - before >= Self.pause { parts.append([one]) } else { parts[parts.count - 1].append(one) }
        }
        done = done.map { _ in [] }
        let turn = parts.indices.dropFirst().first { parts[$0][0].language != parts[$0 - 1].last!.language || Self.sure(parts[$0]) < 0.5 } ?? parts.count
        let kept = parts[..<turn].flatMap { $0 }, words = write(kept)
        end = kept.last(where: \.word.takesTime)?.word.end
        last = words.last ?? last
        rest = turn < parts.count ? (write(parts[turn...].flatMap { $0 }), parts[turn][0].word.start) : nil
        guard !words.isEmpty else { return nil }
        lead = commas.indices.max { Self.time(kept, in: $0) < Self.time(kept, in: $1) }!
        return .settled(words, language: lead)
    }

    /// 选中的一个词，和它是第几种语言的。
    private struct Heard { var language: Int, word: Word }
    private static func time(_ heard: [Heard], in language: Int) -> Double { heard.reduce(0) { $0 + ($1.language == language ? $1.word.end - $1.word.start : 0) } }
    /// 这几个词平均有几分把握，按时长算。
    private static func sure(_ heard: [Heard]) -> Double {
        let time = heard.reduce(0) { $0 + $1.word.end - $1.word.start }
        return time > 0 ? heard.reduce(0) { $0 + ($1.word.sure ?? 0.5) * ($1.word.end - $1.word.start) } / time : 1
    }

    /// 按时间走一遍，哪一截哪种语言更有把握就用哪种：把握乘上时长，加起来最多的走法赢。
    /// 换一次语言扣半分，听错的词才不会零零碎碎混进来；谁也没听到字的空当里换，几乎不扣。
    /// 扣多少是拿真机上听的 100 段声音试出来的，上下动一点结果一样。
    /// 没听到字的那几种不比：都没什么把握的时候它们会赢，画出来过的字就悄悄没了。
    private func pick() -> [Heard] {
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

        let words = done.enumerated().flatMap { i, words in words.map { (i, $0) } }.sorted { ($0.1.start, $0.1.end) < ($1.1.start, $1.1.end) }
        // 标点有的不占时间，算前一个字那边的
        return words.filter { i, word in languages[edges.lastIndex { $0 < (word.start + word.end) / 2 } ?? 0] == i }.map { Heard(language: voices[$0].offset, word: $1) }
    }

    /// 空这么多秒，两句之间就补逗号。
    private static let rest = 0.4
    /// 空这么多秒，就算说完了一句。
    private static let pause = 0.6

    private func write(_ heard: [Heard]) -> String {
        var text = "", before: Heard?
        for one in heard {
            var piece = one.word.text[...]
            if one.language != before?.language {
                while text.last?.isWhitespace == true { text.removeLast() }
                let rested = one.word.start - (before?.word.end ?? -.infinity) >= Self.rest
                if rested, (text.last ?? last)?.isPunctuation == false, piece.first?.isPunctuation == false { piece = commas[one.language] + piece.drop(while: \.isWhitespace) }
            }
            text += piece; before = one
        }
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }
}

extension String {
    /// 念一遍大概几秒：拉丁字母 0.07，假名 0.15，汉字和数字 0.2。没定的结果没有把握，只好比哪种语言听出来的多。
    var spoken: Double {
        reduce(0) { $0 + ($1.isASCII && $1.isLetter ? 0.07 : ("\u{3040}"..."\u{30ff}").contains($1) ? 0.15 : $1.isLetter || $1.isNumber ? 0.2 : 0) }
    }
}

/// 光听响不响，这一句说完了没有：说过话以后，连着一秒都比说话轻得多。只看声音，识别跟不上的时候也断得准。
/// 用 45 段真人录音试的：断在一句话中间的有 2 段；底噪比说话轻 20 分贝，十次能认出九次，认不出的靠识别迟迟没有新字来断。
struct Ending {
    private var last: [Int] = [], loudest = 0, spoke = 0, quiet = 0

    /// 又过了十分之一秒，有这么响。说完了就是真。
    mutating func reached(with loudness: Int) -> Bool {
        last = last.suffix(2) + [loudness]
        loudest = max(loudest, last.reduce(0, +) / last.count)       // 三份平均，敲一下桌子不算
        if loudness * 6 < loudest { quiet += 1 } else { quiet = 0; spoke += 1 }
        return quiet >= 10 && spoke >= 3
    }
}

/// 录到的十分之一秒：从第几秒起，有多响。
struct Moment { var start: Double, loudness: Int }

extension [Moment] {
    /// 下一句从哪里听起：第 `time` 秒以后一秒里最安静的一刻，切不到字，后面没听到的也不漏。
    /// 第 `words` 秒起有字要重新听，就在它前面挑，关了也要听；不然已经关了、声音都给过（到第 `given` 秒）、后面又不剩一秒的，不用再听，是空的。
    func next(after time: Double, before words: Double?, given: Double, closed: Bool) -> Double? {
        let later = filter { $0.start >= time && $0.start < words ?? .infinity }
        guard words != nil || !closed || later.count > 10 || later.last.map({ $0.start >= given }) == true else { return nil }
        return later.prefix(11).map(\.loudness).quietest.map { later[$0].start } ?? time
    }
}

extension [Int] {
    /// 一份份声音的响度里，最安静的是第几份。前后各一份也算进去比，不然会挑中一个字中间的小缺口。
    var quietest: Int? {
        indices.dropFirst().dropLast().min { self[$0 - 1...$0 + 1].reduce(0, +) < self[$1 - 1...$1 + 1].reduce(0, +) }
    }
}
