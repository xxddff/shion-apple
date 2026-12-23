import XCTest
@testable import Revision

final class RevisionTests: XCTestCase {
    let letter = "田中老师：\n\n附件是第二稿，图 2 还在改。\n麻烦您周五之前看完。\n\n另外，下周三我不在学校。\n\n山田"

    private func ok(_ u: Undone) -> Bool { if case .reverted = u { true } else { false } }

    func testOnlyExactlyOnePlaceIsChanged() {
        var d = Draft(letter)
        XCTAssertEqual(d.apply(Change("1", find: "麻烦您周六之前看完。", with: "x")), .failure(.notFound))
        XCTAssertEqual(d.apply(Change("2", find: "。", with: "！")), .failure(.manyPlaces(3)))
        XCTAssertEqual(d.apply(Change("3", find: "", with: "x")), .failure(.notFound))
        XCTAssertEqual(d.text, letter)                       // 对不上就一个字不动
        XCTAssertNoThrow(try d.apply(Change("4", find: "麻烦您周五之前看完。", with: "如果方便，麻烦您周四之前看完。")).get())
        XCTAssertTrue(d.text.contains("如果方便，麻烦您周四之前看完。"))
    }

    func testTrimKeepsTheCommonEnds() {
        let old = "麻烦您周五之前看完。", new = "麻烦您周四下午之前看完。"
        let t = trimmed(NSRange(location: 10, length: old.utf16.count), from: old, to: new)
        XCTAssertEqual(t.range, NSRange(location: 14, length: 1)); XCTAssertEqual(t.old, "五"); XCTAssertEqual(t.new, "四下午")
        // 表情、家庭、国旗都不会从中间切开
        let e = trimmed(NSRange(location: 0, length: "好👨‍👩‍👧‍👦".utf16.count), from: "好👨‍👩‍👧‍👦", to: "好👨‍👩‍👧")
        XCTAssertEqual(e.old, "👨‍👩‍👧‍👦"); XCTAssertEqual(e.new, "👨‍👩‍👧"); XCTAssertEqual(e.range.location, 1)
    }

    func testTakeBackOnlyHersAndKeepLaterTyping() {
        var d = Draft(letter)
        _ = d.apply(Change("early", find: "麻烦您周五之前看完。", with: "麻烦您周四之前看完。"))
        _ = d.apply(Change("name", find: "山田", with: "山田花子"))
        let end = NSMaxRange((d.text as NSString).range(of: "不在学校。"))
        d.userReplaced(NSRange(location: end, length: 0), with: "谢谢。")
        XCTAssertTrue(ok(d.takeBack("early")))
        XCTAssertEqual(d.text, letter.replacingOccurrences(of: "不在学校。", with: "不在学校。谢谢。").replacingOccurrences(of: "山田", with: "山田花子"))
        XCTAssertTrue(ok(d.takeBack("name")))
        XCTAssertEqual(d.text, letter.replacingOccurrences(of: "不在学校。", with: "不在学校。谢谢。"))
        XCTAssertEqual(d.takeBack("name"), .unknown)
    }

    func testBothKeptWhenTheUserTouchedTheSameSentence() {
        var d = Draft(letter)
        _ = d.apply(Change("a", find: "周五之前", with: "周四下午之前"))
        d.userReplaced(NSRange(location: NSMaxRange((d.text as NSString).range(of: "四下午")), length: 0), with: "三点")   // 挨着她写的补两个字
        XCTAssertEqual(d.takeBack("a"), .bothKept(now: "麻烦您周四下午三点之前看完。", before: "麻烦您周五之前看完。"))
        XCTAssertTrue(d.text.contains("麻烦您周四下午三点之前看完。"))          // 正文没动，等用户挑
        var e = Draft(letter)                                                 // 同一句里离得远一点也算
        _ = e.apply(Change("a", find: "周五之前", with: "周四之前"))
        e.userReplaced((e.text as NSString).range(of: "看完"), with: "过目")
        XCTAssertEqual(e.takeBack("a"), .bothKept(now: "麻烦您周四之前过目。", before: "麻烦您周五之前看完。"))
        var f = Draft(letter)                                                 // 紧接着写的下一句不算
        _ = f.apply(Change("a", find: "周五之前", with: "周四之前"))
        f.userReplaced(NSRange(location: NSMaxRange((f.text as NSString).range(of: "看完。")), length: 0), with: "辛苦了。")
        XCTAssertTrue(ok(f.takeBack("a"))); XCTAssertTrue(f.text.contains("麻烦您周五之前看完。辛苦了。"))
    }

    func testHerChangeStopsWhenTheUserAlreadyChangedThatSentence() {
        var d = Draft(letter)
        d.userReplaced((d.text as NSString).range(of: "周五"), with: "下周一")
        XCTAssertEqual(d.apply(Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四之前看完。")), .failure(.notFound))
        XCTAssertTrue(d.text.contains("麻烦您下周一之前看完。"))
    }

    func testHerSecondChangeToTheSameWordsGoesBackToTheStart() {
        var d = Draft(letter)
        _ = d.apply(Change("a", find: "周五之前", with: "周四之前"))
        _ = d.apply(Change("b", find: "周四之前", with: "周三上午之前"))
        XCTAssertEqual(d.pieces.map(\.id), ["b"])
        XCTAssertTrue(ok(d.takeBack("b"))); XCTAssertEqual(d.text, letter)
    }

    func testTwoNeighbouringDeletionsComeBackInOrder() {            // 随机测试抓出来的
        for order in [["a", "b"], ["b", "a"]] {
            var d = Draft("第3句第4句")
            _ = d.apply(Change("a", find: "第3句", with: "")); _ = d.apply(Change("b", find: "第4句", with: ""))
            XCTAssertEqual(d.text, "")
            for id in order { XCTAssertTrue(ok(d.takeBack(id))) }
            XCTAssertEqual(d.text, "第3句第4句")
        }
    }

    // 随便改几万次，和一个笨办法对答案。笨办法给每个字标上是谁写的、在她改的哪几句里；她只删不加的地方放一个没有宽度的记号。
    // 哪一句被用户碰过，也由笨办法自己算，不看模型怎么说。
    struct Slow {
        struct Cell { var unit: UInt16?, piece: Int?, inside: Set<Int> = [] }
        var cells: [Cell], touched = Set<Int>(), before: [Int: [UInt16]] = [:]
        init(_ s: String) { cells = s.utf16.map { Cell(unit: $0, piece: nil) } }
        var units: [UInt16] { cells.compactMap(\.unit) }
        /// 第 offset 个字的位置。past：同一处有记号时，站到记号后面。
        func index(_ offset: Int, past: Bool) -> Int {
            var i = 0, seen = 0
            while i < cells.count, seen < offset { if cells[i].unit != nil { seen += 1 }; i += 1 }
            if past { while i < cells.count, cells[i].unit == nil { i += 1 } }
            return i
        }
        mutating func users(_ r: NSRange, with new: [UInt16]) {
            let i = index(r.location, past: true), j = r.length == 0 ? i : index(NSMaxRange(r), past: false)
            for c in cells[i..<j] where c.unit != nil { touched.formUnion(c.inside) }
            // 插在同一句的两个字中间
            let lead = cells[..<i].last { $0.unit != nil }?.inside ?? [], trail = cells[j...].first { $0.unit != nil }?.inside ?? []
            let shared = lead.intersection(trail)
            if r.length == 0 { touched.formUnion(shared) }
            let tags = shared.union(cells[i..<j].reduce(into: Set<Int>()) { $0.formUnion($1.inside) })
            cells.replaceSubrange(i..<j, with: new.map { Cell(unit: $0, piece: nil, inside: tags) })
        }
        /// 她改：先把自己以前写在这儿、用户没碰过的几处并进来。
        mutating func hers(_ r: NSRange, with new: [UInt16], id: Int, sentence: NSRange) {
            let i = index(r.location, past: true), j = r.length == 0 ? i : index(NSMaxRange(r), past: false)
            var old = Set(cells[i..<j].compactMap(\.piece))
            if r.length == 0, i > 0, i < cells.count, let p = cells[i - 1].piece, p == cells[i].piece { old.insert(p) }
            var from = i, to = j
            for p in old where !touched.contains(p) {
                let a = cells.firstIndex { $0.piece == p }!, b = cells.lastIndex { $0.piece == p }!
                from = min(from, a); to = max(to, b + 1)
            }
            var original: [UInt16] = [], k = from
            while k < to {
                if let p = cells[k].piece, old.contains(p), !touched.contains(p) { original += before[p]!; while k < to, cells[k].piece == p { k += 1 } }
                else { if let u = cells[k].unit { original.append(u) }; k += 1 }
            }
            before[id] = original
            let fresh = cells[from..<i].filter { $0.unit != nil } + new.map { Cell(unit: $0, piece: nil) } + cells[j..<to].filter { $0.unit != nil }
            var put = fresh.map { Cell(unit: $0.unit, piece: id, inside: $0.inside) }
            if put.isEmpty { put = [Cell(unit: nil, piece: id)] }
            let tags = cells[from..<to].reduce(into: Set<Int>()) { $0.formUnion($1.inside) }
            for n in put.indices { put[n].inside.formUnion(tags) }
            let s = index(sentence.location, past: true), e = max(index(NSMaxRange(sentence), past: false), s)
            for n in cells.indices where (s..<e).contains(n) { cells[n].inside.insert(id) }
            for n in put.indices { put[n].inside.insert(id) }
            for n in cells.indices where cells[n].piece.map(old.contains) == true && !(from..<to).contains(n) { cells[n].piece = nil }
            cells.replaceSubrange(from..<to, with: put)
        }
        mutating func takeBack(_ id: Int) {
            let i = cells.firstIndex { $0.piece == id }!, n = cells[i...].prefix { $0.piece == id }.count, tags = cells[i].inside
            cells.replaceSubrange(i..<(i + n), with: before[id]!.map { Cell(unit: $0, piece: nil, inside: tags) })
        }
    }

    func testRandomEditsMatchASlowReference() {
        var seed: UInt64 = 20261223
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
        let bits = ["周", "四", "下午", "谢谢", "a", "é", "12", "。", "\n", "木村", "🇯🇵", "👩🏽‍🔬"]
        var reverted = 0, kept = 0, deletions = 0, cautious = 0
        for round in 0..<20000 {
            let first = (0..<(4 + roll(6))).map { "第\($0)句" + bits[roll(bits.count)] }.joined(separator: ["，", "", "。"][roll(3)])
            var draft = Draft(first), slow = Slow(first)
            for step in 0..<(3 + roll(9)) {
                let all = draft.text as NSString
                if roll(2) == 0 {                                          // 她改一句：加、删、换都有
                    let find = "第\(roll(10))句"
                    let with = ["", "第句", "句", bits[roll(bits.count)] + find, find + bits[roll(bits.count)], bits[roll(bits.count)] + find + bits[roll(bits.count)]][roll(6)]
                    let was = draft.text
                    guard case .success = draft.apply(Change("\(step)", find: find, with: with)) else { continue }
                    let found = all.range(of: find), core = trimmed(found, from: find, to: with)
                    slow.hers(core.range, with: Array(core.new.utf16), id: step, sentence: sentence(around: found, in: was))
                    if core.new.isEmpty { deletions += 1 }
                } else {                                                   // 用户改一处
                    let from = roll(all.length + 1), len = roll(min(4, all.length - from + 1))
                    let range = all.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: len)), new = roll(4) == 0 ? "" : bits[roll(bits.count)]
                    if range.length == 0, new.isEmpty { continue }
                    draft.userReplaced(range, with: new); slow.users(range, with: Array(new.utf16))
                }
                guard Array(draft.text.utf16) == slow.units else { return XCTFail("第 \(round) 轮改完就不一样了") }
            }
            let model = Set(draft.pieces.filter(\.touched).map { Int($0.id)! }), truth = slow.touched.intersection(draft.pieces.map { Int($0.id)! })
            // 用户碰过的一处都不能漏；多标几处只是多问一句，不会丢字
            if !model.isSuperset(of: truth) { return XCTFail("第 \(round) 轮漏标：模型 \(model)，笨办法 \(truth)") }
            if model != truth { cautious += 1 }
            for piece in draft.pieces.shuffledBy(roll) {
                let id = Int(piece.id)!, was = draft.text
                switch draft.takeBack(piece.id) {
                case .reverted:
                    reverted += 1; slow.takeBack(id)
                    guard Array(draft.text.utf16) == slow.units else { return XCTFail("第 \(round) 轮退回第 \(id) 处：\(draft.text) ≠ \(String(decoding: slow.units, as: UTF16.self))") }
                case .bothKept: kept += 1; XCTAssertEqual(draft.text, was)
                case .unknown: XCTFail()
                }
            }
        }
        XCTAssertLessThan(cautious, 200)                                    // 句号是后来才加进去的，句子的边界两边算法不同
        XCTAssertGreaterThan(reverted, 10000); XCTAssertGreaterThan(kept, 1000); XCTAssertGreaterThan(deletions, 1000)
        print("随机 20000 轮：退回 \(reverted) 处（她只删没加的写入 \(deletions) 处），和笨办法一字不差；用户碰过同一句的 \(kept) 处两份都留着，没有漏标；有 \(cautious) 轮模型标得更宽")
    }
}

extension Array {
    func shuffledBy(_ roll: (Int) -> Int) -> [Element] { var a = self; for i in a.indices.reversed() where i > 0 { a.swapAt(i, roll(i + 1)) }; return a }
}
