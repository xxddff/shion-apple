@preconcurrency import AVFoundation
import Foundation
@testable import ShionMacSystem
import Speech

/// 听出来的一小段。时刻都是录音里的第几秒。
struct Piece: Codable, Equatable, Sendable { var start: Double, end: Double, side: Recorder.Source, language: String, text: String, sure: Double }

/// 这一路现在用哪种语言听。头一段几种一起听，挑最有把握的；以后只听这一种，哪一段没把握了再几种一起听一次。
struct Tongue: Sendable {
    let locales: [Locale]
    private(set) var chosen: Int?
    /// 这一段要听哪几种。
    var wanted: [Int] { chosen.map { [$0] } ?? Array(locales.indices) }
    /// 听完了，够不够好。不够好就该几种都听一遍再来一次。
    mutating func settle(_ heard: [Int: [Word]]) -> Int? {
        guard let best = heard.max(by: { score($0.value) < score($1.value) }), !best.value.isEmpty else { return nil }
        if heard.count == 1, locales.count > 1, sure(best.value) < 0.5 { return -1 }
        chosen = best.key; return best.key
    }
    private func score(_ words: [Word]) -> Double { words.reduce(0) { $0 + (($1.sure ?? 0.5) - 0.2) * ($1.end - $1.start) } }
}

/// 边录边转：录音还在写，就从文件里把写好了的一段段读出来转成字。不碰正在录的那一套；跟不上也不要紧，声音都在磁盘上。
actor Follower {
    struct Line { var tongue: Tongue; var done = 0.0 }
    let url: URL, most: Double
    private var lines: [Recorder.Source: Line], busy = false
    private(set) var pieces: [Piece] = []
    var places: [Recorder.Source: Double] { lines.mapValues(\.done) }
    /// 每一段：听了几秒的声音、用了几秒。
    private(set) var log: [(at: Double, side: Recorder.Source, sound: Double, wall: Double, voices: Int)] = []

    init(_ url: URL, sides: [Recorder.Source], locales: [Locale], most: Double = 30) {
        self.url = url; self.most = most
        lines = Dictionary(uniqueKeysWithValues: sides.map { ($0, Line(tongue: Tongue(locales: locales))) })
    }

    /// 转到第 `end` 秒。`all`：剩下不满一段的也转；不然留着，等攒够一段。
    func reach(_ end: Double, all: Bool = false) async throws {
        while busy { try await Task.sleep(for: .milliseconds(50)) }
        busy = true; defer { busy = false }
        for side in Recorder.Source.allCases where lines[side] != nil {
            while end - lines[side]!.done > (all ? 0.5 : most + 1) { try await step(side, until: end) }
        }
    }

    private func step(_ side: Recorder.Source, until end: Double) async throws {
        let start = lines[side]!.done, clock = ContinuousClock.now
        let sound = try await read(url, side: side == .microphone ? 0 : 1, from: start, to: min(end, start + most))
        guard !sound.isEmpty else { return }
        let stop = end - start <= most ? sound.count : cut(sound, from: 0, most: Double(sound.count) / 16000 - 0.001)
        lines[side]!.done = start + Double(stop) / 16000
        var voices = 0
        if speaks(sound[..<stop]) {
            var tongue = lines[side]!.tongue, wanted = tongue.wanted, heard: [Int: [Word]] = [:]
            while true {
                voices += wanted.count
                for (i, words) in zip(wanted, try await listen(to: sound[..<stop], at: start, in: wanted.map { tongue.locales[$0] })) { heard[i] = words }
                guard let best = tongue.settle(heard) else { break }
                if best < 0 { wanted = tongue.locales.indices.filter { heard[$0] == nil }; continue }
                let words = heard[best]!
                pieces += sentences(words).map { Piece(start: $0[0].start, end: $0.last!.end, side: side, language: tongue.locales[best].identifier, text: $0.map(\.text).joined(), sure: sure($0)) }
                break
            }
            lines[side]!.tongue = tongue
        }
        log.append((start, side, Double(stop) / 16000, (ContinuousClock.now - clock) / .seconds(1), voices))
    }

    /// 按停顿分成一句句，太短的并到一起。
    private func sentences(_ words: [Word]) -> [[Word]] {
        var all: [[Word]] = []
        for word in words {
            if let last = all.last, word.start - last.last!.end < 0.6 || last.last!.end - last[0].start < 3 { all[all.count - 1].append(word) } else { all.append([word]) }
        }
        return all
    }
}

/// 有没有人在说话。没有的那一边、下课的那十分钟，识别一点也不用开。
/// 说话忽大忽小；空调、风扇一直差不多响。
func speaks(_ sound: ArraySlice<Float>) -> Bool {
    let parts = stride(from: sound.startIndex, to: sound.endIndex - 1599, by: 1600).map { at in (sound[at..<at + 1600].reduce(0) { $0 + $1 * $1 } / 1600).squareRoot() }.sorted()
    guard parts.count > 10 else { return parts.contains { $0 > 0.003 } }
    let quiet = parts[parts.count / 5], loud = parts[parts.count * 19 / 20]
    return loud > 0.002 && loud > quiet * 2.5
}
