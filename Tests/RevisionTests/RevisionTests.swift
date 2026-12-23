import XCTest
@testable import Revision

final class RevisionTests: XCTestCase {
    let letter = "田中老师：\n\n附件是第二稿，图 2 还在改。\n麻烦您周五之前看完。\n\n另外，下周三我不在学校。\n\n山田"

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
        let end = (d.text as NSString).range(of: "不在学校。")
        d.userReplaced(NSRange(location: end.location + end.length, length: 0), with: "谢谢。")
        XCTAssertEqual(d.takeBack("early"), .reverted)
        XCTAssertEqual(d.text, letter.replacingOccurrences(of: "不在学校。", with: "不在学校。谢谢。").replacingOccurrences(of: "山田", with: "山田花子"))
        XCTAssertEqual(d.takeBack("name"), .reverted)
        XCTAssertEqual(d.text, letter.replacingOccurrences(of: "不在学校。", with: "不在学校。谢谢。"))
        XCTAssertEqual(d.takeBack("name"), .unknown)
    }

    func testBothKeptWhenTheUserTouchedTheSamePlace() {
        var d = Draft(letter)
        _ = d.apply(Change("a", find: "周五之前", with: "周四下午之前"))      // 真正换掉的是“五”→“四下午”
        let r = (d.text as NSString).range(of: "下午")
        d.userReplaced(r, with: "中午")
        XCTAssertEqual(d.takeBack("a"), .bothKept(now: "四中午", before: "五"))
        XCTAssertTrue(d.text.contains("周四中午之前"))                       // 用户的字没动
        d.settle("a", with: "五")
        XCTAssertEqual(d.text, letter); XCTAssertTrue(d.pieces.isEmpty)
    }

    func testHerChangeStopsWhenTheUserAlreadyChangedThatSentence() {
        var d = Draft(letter)
        d.userReplaced((d.text as NSString).range(of: "周五"), with: "下周一")
        XCTAssertEqual(d.apply(Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四之前看完。")), .failure(.notFound))
        XCTAssertTrue(d.text.contains("麻烦您下周一之前看完。"))
    }

    func testTwoNeighbouringDeletionsComeBackInOrder() {            // 随机测试抓出来的
        for order in [["a", "b"], ["b", "a"]] {
            var d = Draft("第3句第4句")
            _ = d.apply(Change("a", find: "第3句", with: "")); _ = d.apply(Change("b", find: "第4句", with: ""))
            XCTAssertEqual(d.text, "")
            for id in order { XCTAssertEqual(d.takeBack(id), .reverted) }
            XCTAssertEqual(d.text, "第3句第4句")
        }
    }

    // 随便改几万次，和一个笨办法对答案。笨办法给每个字标上是谁写的；她只删不加的地方放一个没有宽度的记号。
    // 哪些处被碰过，也由笨办法自己算，不看模型怎么说。
    struct Slow {
        struct Cell { var unit: UInt16?, piece: Int? }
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
        mutating func replace(_ r: NSRange, with new: [UInt16], piece: Int?) {
            let i = index(r.location, past: true), j = r.length == 0 ? i : index(r.location + r.length, past: false)
            for c in cells[i..<j] { if let p = c.piece { touched.insert(p) } }
            if i > 0, j < cells.count, let p = cells[i - 1].piece, p == cells[j].piece { touched.insert(p) }
            cells.replaceSubrange(i..<j, with: new.isEmpty && piece != nil ? [Cell(unit: nil, piece: piece)] : new.map { Cell(unit: $0, piece: piece) })
        }
        mutating func takeBack(_ id: Int) {
            let i = cells.firstIndex { $0.piece == id }!, n = cells[i...].prefix { $0.piece == id }.count
            cells.replaceSubrange(i..<(i + n), with: before[id]!.map { Cell(unit: $0, piece: nil) })
        }
    }

    func testRandomEditsMatchASlowReference() {
        var seed: UInt64 = 20261223
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
        let bits = ["周", "四", "下午", "谢谢", "a", "é", "12", "。", "\n", "木村", "🇯🇵", "👩🏽‍🔬"]
        var reverted = 0, kept = 0, deletions = 0
        for round in 0..<20000 {
            let first = (0..<(4 + roll(6))).map { "第\($0)句" + bits[roll(bits.count)] }.joined(separator: roll(2) == 0 ? "，" : "")
            var draft = Draft(first), slow = Slow(first)
            for step in 0..<(3 + roll(9)) {
                let all = draft.text as NSString
                if roll(2) == 0 {                                          // 她改一句：加、删、换都有
                    let n = roll(10), find = "第\(n)句"
                    let with = ["", "第句", "句", bits[roll(bits.count)] + find, find + bits[roll(bits.count)], bits[roll(bits.count)] + find + bits[roll(bits.count)]][roll(6)]
                    guard case .success = draft.apply(Change("\(step)", find: find, with: with)) else { continue }
                    let found = all.range(of: find), core = trimmed(found, from: find, to: with)
                    slow.before[step] = Array(core.old.utf16)
                    slow.replace(core.range, with: Array(core.new.utf16), piece: step)
                    if core.new.isEmpty { deletions += 1 }
                } else {                                                   // 用户改一处
                    let from = roll(all.length + 1), len = roll(min(4, all.length - from + 1))
                    let range = all.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: len)), new = roll(4) == 0 ? "" : bits[roll(bits.count)]
                    if range.length == 0, new.isEmpty { continue }
                    draft.userReplaced(range, with: new); slow.replace(range, with: Array(new.utf16), piece: nil)
                }
                guard Array(draft.text.utf16) == slow.units else { return XCTFail("第 \(round) 轮改完就不一样了") }
            }
            guard Set(draft.pieces.filter(\.touched).map { Int($0.id)! }) == slow.touched.intersection(draft.pieces.map { Int($0.id)! }) else { return XCTFail("第 \(round) 轮：碰没碰过，说法不一") }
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
        XCTAssertGreaterThan(reverted, 10000); XCTAssertGreaterThan(kept, 1000); XCTAssertGreaterThan(deletions, 1000)
        print("OBS|D|随机|20000 轮，退回 \(reverted) 处（其中她只删没加的写入 \(deletions) 处），和笨办法一字不差；用户碰过的 \(kept) 处两份都留着")
    }
}

extension Array {
    func shuffledBy(_ roll: (Int) -> Int) -> [Element] { var a = self; for i in a.indices.reversed() where i > 0 { a.swapAt(i, roll(i + 1)) }; return a }
}
