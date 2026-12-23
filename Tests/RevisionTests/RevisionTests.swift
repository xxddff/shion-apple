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

    func testCancelledCompositionDoesNotCount() {
        var d = Draft(letter)
        _ = d.apply(Change("a", find: "周五之前", with: "周四之前"))
        let at = NSMaxRange((d.text as NSString).range(of: "周四"))
        d.userReplaced(NSRange(location: at, length: 0), with: "xia"); d.userReplaced(NSRange(location: at, length: 3), with: "")   // 拼了一半又取消
        XCTAssertTrue(ok(d.takeBack("a"))); XCTAssertEqual(d.text, letter)
    }

    func testTwoPlacesInOneSentenceGoBackTogether() {
        var d = Draft(letter)
        _ = d.apply(Change("a", find: "周五", with: "周四")); _ = d.apply(Change("b", find: "看完", with: "过目"))
        XCTAssertEqual(d.pieces.count, 1); XCTAssertTrue(d.text.contains("麻烦您周四之前过目。"))
        XCTAssertTrue(ok(d.takeBack("b"))); XCTAssertEqual(d.text, letter)
    }

    func testTwoNeighbouringDeletionsComeBackInOrder() {            // 随机测试抓出来的
        for order in [["a", "b"], ["b", "a"]] {
            var d = Draft("好。第3句。第4句。")
            _ = d.apply(Change("a", find: "第3句。", with: "")); _ = d.apply(Change("b", find: "第4句。", with: ""))
            XCTAssertEqual(d.text, "好。")
            for id in order { XCTAssertTrue(ok(d.takeBack(id))) }
            XCTAssertEqual(d.text, "好。第3句。第4句。")
        }
    }

    // 随便改几万次，和一个笨办法对答案。笨办法给每个字标上它在她改过的哪一句里；整句被她删掉的，放一个没有宽度的记号。
    struct Slow {
        struct Cell { var unit: UInt16?, inside: Set<Int> = [] }
        var cells: [Cell], before: [Int: [UInt16]] = [:], after: [Int: [UInt16]] = [:]
        init(_ s: String) { cells = s.utf16.map { Cell(unit: $0) } }
        var units: [UInt16] { cells.compactMap(\.unit) }
        func now(_ id: Int) -> [UInt16] { cells.filter { $0.inside.contains(id) }.compactMap(\.unit) }
        func touched(_ id: Int) -> Bool { now(id) != after[id]! }
        /// 第 offset 个字的位置。past：同一处有记号时，站到记号后面。
        func index(_ offset: Int, past: Bool) -> Int {
            var i = 0, seen = 0
            while i < cells.count, seen < offset { if cells[i].unit != nil { seen += 1 }; i += 1 }
            if past { while i < cells.count, cells[i].unit == nil { i += 1 } }
            return i
        }
        mutating func users(_ r: NSRange, with new: [UInt16]) {
            let i = index(r.location, past: true), j = r.length == 0 ? i : index(NSMaxRange(r), past: false)
            var tags = cells[i..<j].reduce(into: Set<Int>()) { $0.formUnion($1.inside) }
            if r.length == 0, i > 0, i < cells.count { tags = cells[i - 1].inside.intersection(cells[i].inside) }   // 插在同一句的两个字中间
            var put = new.map { Cell(unit: $0, inside: tags) }
            if new.isEmpty {                                              // 整句没了也留个记号，不然找不回位置
                let rest = cells[..<i] + cells[j...]
                put = tags.filter { t in !rest.contains { $0.inside.contains(t) } }.sorted { a, b in cells.firstIndex { $0.inside.contains(a) }! < cells.firstIndex { $0.inside.contains(b) }! }.map { Cell(unit: nil, inside: [$0]) }
            }
            cells.replaceSubrange(i..<j, with: put)
        }
        mutating func hers(_ r: NSRange, with new: [UInt16], id: Int, sentence: NSRange) {
            var from = index(sentence.location, past: true), to = index(NSMaxRange(sentence), past: false)
            let joined = cells[from..<to].reduce(into: Set<Int>()) { $0.formUnion($1.inside) }
            for p in joined { from = min(from, cells.firstIndex { $0.inside.contains(p) }!); to = max(to, cells.lastIndex { $0.inside.contains(p) }! + 1) }
            let clean = joined.filter { !touched($0) }
            var original: [UInt16] = [], k = from
            while k < to {
                if let p = cells[k].inside.first(where: clean.contains) { original += before[p]!; while k < to, cells[k].inside.contains(p) { k += 1 } }
                else { if let u = cells[k].unit { original.append(u) }; k += 1 }
            }
            // 她在句尾加字时，紧跟在后面的记号属于下一句，不越过去
            let i = min(index(r.location, past: true), to), j = r.length == 0 ? i : index(NSMaxRange(r), past: false)
            var put = (cells[from..<i] + new.map { Cell(unit: $0) } + cells[j..<to]).filter { $0.unit != nil }.map { Cell(unit: $0.unit, inside: [id]) }
            if put.isEmpty { put = [Cell(unit: nil, inside: [id])] }
            cells.replaceSubrange(from..<to, with: put)
            before[id] = original; after[id] = put.compactMap(\.unit)
        }
        mutating func takeBack(_ id: Int) {
            let i = cells.firstIndex { $0.inside.contains(id) }!, n = cells[i...].prefix { $0.inside.contains(id) }.count
            cells.replaceSubrange(i..<(i + n), with: before[id]!.map { Cell(unit: $0) })
        }
    }

    func testRandomEditsMatchASlowReference() {
        var seed: UInt64 = 20261223
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
        let bits = ["周", "四", "下午", "谢谢", "a", "é", "12", "。", "\n", "木村", "🇯🇵", "👩🏽‍🔬"]
        var reverted = 0, kept = 0, deletions = 0, joined = 0, rounds = 0, skipped = 0
        for round in 0..<20000 {
            let first = (0..<(4 + roll(6))).map { "第\($0)句" + bits[roll(bits.count)] }.joined(separator: ["，", "。", "。", "\n"][roll(4)])
            var draft = Draft(first), slow = Slow(first), fine = true
            for step in 0..<(3 + roll(9)) {
                let all = draft.text as NSString
                if roll(2) == 0 {                                          // 她改一句：加、删、换都有
                    let word = "第\(roll(10))句", where_ = all.range(of: word)
                    guard where_.location != NSNotFound else { continue }
                    let find = roll(3) == 0 ? all.substring(with: sentence(around: where_, in: draft.text)) : word
                    let with = ["", "第句", "句", bits[roll(bits.count)] + find, find + bits[roll(bits.count)], bits[roll(bits.count)] + find + bits[roll(bits.count)]][roll(6)]
                    let was = draft.text, had = draft.pieces.count
                    guard case .success(let e) = draft.apply(Change("\(step)", find: find, with: with)) else { continue }
                    slow.hers(e.range, with: Array(e.new.utf16), id: step, sentence: sentence(around: all.range(of: find), in: was))
                    if draft.pieces.count <= had { joined += 1 }
                    if e.new.isEmpty { deletions += 1 }
                } else {                                                   // 用户改一处
                    let from = roll(all.length + 1), len = roll(min(6, all.length - from + 1))
                    let range = all.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: len)), new = roll(4) == 0 ? "" : bits[roll(bits.count)]
                    if range.length == 0, new.isEmpty { continue }
                    // 用户一下盖住她改过的两句：模型让两处都圈住新字，这里不比位置，只确认不会悄悄退
                    if draft.pieces.filter({ NSIntersectionRange($0.scope, range).length > 0 || ($0.scope.length == 0 && range.location < $0.scope.location && $0.scope.location < NSMaxRange(range)) }).count > 1 { fine = false }
                    draft.userReplaced(range, with: new); slow.users(range, with: Array(new.utf16))
                }
                guard Array(draft.text.utf16) == slow.units else { return XCTFail("第 \(round) 轮改完就不一样了") }
                if !fine { break }
            }
            guard fine else { skipped += 1; continue }
            rounds += 1
            for piece in draft.pieces.shuffledBy(roll) {
                let id = Int(piece.id)!, was = draft.text, touched = slow.touched(id)
                switch draft.takeBack(piece.id) {
                case .reverted:
                    reverted += 1
                    guard !touched else { return XCTFail("第 \(round) 轮：用户碰过第 \(id) 句，却悄悄退了") }
                    slow.takeBack(id)
                    guard Array(draft.text.utf16) == slow.units else { return XCTFail("第 \(round) 轮退回第 \(id) 处：\(draft.text) ≠ \(String(decoding: slow.units, as: UTF16.self))") }
                case .bothKept(let now, let before):
                    kept += 1
                    guard touched, draft.text == was, Array(before.utf16) == slow.before[id]! else { return XCTFail("第 \(round) 轮：第 \(id) 句没人碰过，却没退") }
                    guard Array(now.utf16) == slow.now(id) else { return XCTFail("第 \(round) 轮：第 \(id) 句现在是什么，两边说法不一：\(now) / \(String(decoding: slow.now(id), as: UTF16.self))") }
                case .unknown: XCTFail()
                }
            }
        }
        XCTAssertGreaterThan(rounds, 15000); XCTAssertGreaterThan(reverted, 10000); XCTAssertGreaterThan(kept, 1000); XCTAssertGreaterThan(deletions, 1000); XCTAssertGreaterThan(joined, 1000)
        print("随机 \(rounds) 轮：退回 \(reverted) 句（她整处删掉的写入 \(deletions) 次，同一句又改的 \(joined) 次），和笨办法一字不差；用户碰过的 \(kept) 句两份都留着，一句没漏；另有 \(skipped) 轮因为用户一下盖住她的两句，只比了正文")
    }
}

extension Array {
    func shuffledBy(_ roll: (Int) -> Int) -> [Element] { var a = self; for i in a.indices.reversed() where i > 0 { a.swapAt(i, roll(i + 1)) }; return a }
}
