/// 一种语言对一段声音的听法：第几秒到第几秒，是哪些字，有几分把握，定了没有。
struct Reading: Equatable, Sendable {
    var words: String, start: Double, end: Double
    /// 0 到 1。没定的说不上，算 0。
    var sure = 0.0
    var isFinal = false
}

/// 识别的结果一次次来，后来的盖掉前面没定的；几种语言又各说各的。折成一串“定了的”和“还会变的”。
struct Settling {
    /// 停顿处没有标点时补的逗号，一种语言一个。
    private let commas: [String]
    private var open: [Reading?], done: [[Reading]]
    /// 上一段最有把握的是第几种语言。这一段还没定的时候，先给它听到的。
    private var lead = 0
    /// 在这里停过。等每种语言都定到这里，再挑。
    private var cut: Double?
    private var last: Character?, paused = false

    init(commas: [String]) { self.commas = commas; open = commas.map { _ in nil }; done = commas.map { _ in [] } }

    /// 第 `i` 种语言来了一次结果。只听一种，它说定了就是定了；听几种，要到停顿处才挑。
    mutating func take(_ reading: Reading, from i: Int = 0) -> [Heard] {
        // 没再变的，系统不一定重说一遍“定了”，只是接着往后说
        if let before = open[i], reading.start >= before.end { done[i].append(before) }
        open[i] = reading.isFinal ? nil : reading
        if reading.isFinal { done[i].append(reading) }
        let settled = (commas.count == 1 ? settle() : []) + settleAtCut()
        let words = (done[lead] + [open[lead]].compactMap(\.self)).map(\.words).joined()
        return settled + (words.isEmpty || i != lead && settled.isEmpty ? [] : [.pending(comma + words)])
    }

    /// 停了一下，已经请系统把这之前的都定下来。
    mutating func pause(at time: Double) -> [Heard] { cut = time; return settleAtCut() }

    /// 不听了，剩下的全算数。
    mutating func finish() -> [Heard] {
        for i in open.indices { if let left = open[i] { done[i].append(left); open[i] = nil } }
        return settle()
    }

    private mutating func settleAtCut() -> [Heard] {
        guard let cut, open.allSatisfy({ ($0?.start ?? cut) >= cut }) else { return [] }
        self.cut = nil
        let settled = settle()
        paused = true
        return settled
    }

    private mutating func settle() -> [Heard] {
        guard let best = done.indices.max(by: { sure(done[$0]) < sure(done[$1]) }), !done[best].isEmpty else { return [] }
        lead = best
        let words = comma + done[best].map(\.words).joined()
        done = done.map { _ in [] }; last = words.last; paused = false
        return [.settled(words, language: best)]
    }

    private var comma: String { paused && last?.isPunctuation == false ? commas[lead] : "" }

    private func sure(_ readings: [Reading]) -> Double {
        let count = readings.map(\.words.count).reduce(0, +)
        return count == 0 ? -1 : readings.map { $0.sure * Double($0.words.count) }.reduce(0, +) / Double(count)
    }
}
