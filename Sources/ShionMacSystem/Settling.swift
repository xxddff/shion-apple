/// 听出来的一个词：从第几秒到第几秒，有几分把握（0 到 1，偶尔没有）。
struct Word: Equatable, Sendable { var text: String, start: Double, end: Double, sure: Double? }

/// 一种语言对一段声音的说法。没定的后面还会改。
struct Reading: Equatable, Sendable { var words: [Word], start: Double, end: Double, isFinal = false }

/// 识别的结果一次次来，后来的盖掉前面没定的；几种语言又各说各的。折成一串“定了的”和“还会变的”。
struct Settling {
    /// 停过的地方没有标点就补一个逗号，一种语言一个写法。
    private let commas: [String]
    private var open: [Reading?], done: [[Word]]
    /// 上一段主要是第几种语言。这一段还没定的时候，先给它听到的。
    private var lead = 0
    /// 在这里停过。等每种语言都定到这里，再挑。
    private var cut: Double?
    private var last: Character?, paused = false

    init(commas: [String]) { self.commas = commas; open = commas.map { _ in nil }; done = commas.map { _ in [] } }

    /// 第 `i` 种语言来了一次结果。只听一种，它说定了就是定了；听几种，要到停顿处才挑。
    mutating func take(_ reading: Reading, from i: Int = 0) -> [Heard] {
        // 没再变的，系统不一定重说一遍“定了”，只是接着往后说
        if let before = open[i], reading.start >= before.end { done[i] += before.words }
        open[i] = reading.isFinal ? nil : reading
        if reading.isFinal { done[i] += reading.words }
        let settled = (commas.count == 1 ? settle() : []) + settleAtCut()
        guard i == lead || !settled.isEmpty else { return [] }
        let words = write([(lead, done[lead] + (open[lead]?.words ?? []))])
        return settled + (words.isEmpty && reading.isFinal ? [] : [.pending(words)])
    }

    /// 停了一下，已经请系统把这之前的都定下来。
    mutating func pause(at time: Double) -> [Heard] { cut = time; return settleAtCut() }

    /// 不听了，剩下的全算数。
    mutating func finish() -> [Heard] {
        for i in open.indices { done[i] += open[i]?.words ?? []; open[i] = nil }
        return settle()
    }

    private mutating func settleAtCut() -> [Heard] {
        guard let cut, open.allSatisfy({ ($0?.start ?? cut) >= cut }) else { return [] }
        self.cut = nil
        defer { paused = true }
        return settle()
    }

    private mutating func settle() -> [Heard] {
        let stretches = pick(), words = write(stretches)
        done = done.map { _ in [] }
        guard !words.isEmpty else { return [] }
        lead = stretches.max { $0.words.last!.end - $0.words[0].start < $1.words.last!.end - $1.words[0].start }!.language
        last = words.last; paused = false
        return [.settled(words, language: lead)]
    }

    private typealias Stretch = (language: Int, words: [Word])

    /// 按时间走一遍，哪一截哪种语言更有把握就用哪种：把握乘上时长，加起来最多的走法赢。
    /// 换一次语言扣半分，听错的词才不会零零碎碎混进来；谁也没听到字的空当里换，几乎不扣。
    /// 扣多少是拿真机上听的 100 段声音试出来的，上下动一点结果一样。
    private func pick() -> [Stretch] {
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
        for (i, word) in words where languages[edges.lastIndex { $0 <= (word.start + word.end) / 2 }!] == i {
            if stretches.last?.language == i { stretches[stretches.count - 1].words.append(word) } else { stretches.append((i, [word])) }
        }
        return stretches
    }

    /// 空这么多秒，就算停过。
    private static let rest = 0.4

    private func write(_ stretches: [Stretch]) -> String {
        var text = "", end = 0.0
        for (i, words) in stretches {
            var piece = words.map(\.text).joined()
            if piece.last?.isWhitespace == true { piece.removeLast() }
            let rested = text.isEmpty ? paused : words[0].start - end >= Self.rest
            text += rested && !piece.isEmpty && (text.last ?? last)?.isPunctuation == false ? commas[i] + piece.drop(while: \.isWhitespace) : piece
            end = words.last?.end ?? end
        }
        return text
    }
}
