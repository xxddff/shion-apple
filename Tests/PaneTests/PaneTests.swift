#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Pane
import Revision
import Trap

let letter = "田中老师：\n附件是第二稿。\n麻烦您周五之前看完。\n另外，我不在学校。\n山田"
/// 她把“周五”改成“周四下午”，用户在“另外，”后面拼出“下午”，两样都在才算对。
func both(_ find: String, _ with: String, _ typed: String = "下午") -> String {
    letter.replacingOccurrences(of: find, with: with).replacingOccurrences(of: "另外，", with: "另外，" + typed)
}

/// 断言写的就是在 macOS 27.0.1 上看到的样子，好的坏的都写。哪天系统改了，这里会红。
@MainActor final class PaneTests: XCTestCase {

    // MARK: A 正在拼字时她来改

    func testA1_anyEditElsewhereEndsTheComposition() {
        for kit in Kit.allCases { for route in [Route.storage, .proper] {
            for (place, find, with) in [("前面", "周五", "周四下午"), ("后面", "山田", "山田花子")] {
                let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
                let was = d.look, thrown = TrapRun { d.edit(d.range(find), with, route) }, now = d.look, told = d.view.spy.discarded
                XCTAssertNil(thrown)
                XCTAssertFalse(d.view.hasMarkedText())                          // 改的是别处，拼字照样断了
                XCTAssertEqual(told, 1)                                         // AppKit 自己叫输入法放弃这次转换
                d.compose("xiawul"); let more = d.look; d.commit("下午")
                XCTAssertNotEqual(d.view.string, both(find, with)); XCTAssertTrue(d.view.string.contains("xiawu"))   // 半截拼音留在正文里
                obs("A1", kit, route, "她改\(place)", was, now, "系统叫输入法放弃 \(told) 次", more, d.view.string)
                d.close()
            }
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
            XCTAssertNil(TrapRun { d.edit(d.range("另外，xiawu我不在学校。"), "另外，下周三我不在学校。", route) })
            d.compose("xiawul"); d.commit("下午")
            XCTAssertTrue(d.view.string.contains("另外，下周三我不在学校。下午"))      // 用户的词落到了句子外面
            obs("A1", kit, route, "她整句盖住正在拼的", d.view.string)
            d.close()
        } }
    }

    func testA2_whatTellsUsTheWordIsDone() {
        let ends: [(String, @MainActor (Desk<Editor>) -> Void)] = [
            ("选字提交", { $0.commit("下午") }),
            ("Esc 清空", { $0.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere) }),
            ("提交空串", { $0.commit("") }),
            ("就地收下", { $0.view.unmarkText() }),
            ("只叫输入法放弃", { $0.view.inputContext?.discardMarkedText() }),
            ("点到别处", { $0.window.makeFirstResponder(nil) }),
            ("提交后马上拼下一个词", { $0.commit("下午"); $0.compose("wo") }),
        ]
        for kit in Kit.allCases { for (name, end) in ends {
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu"); d.view.log = []
            let heard = Heard()
            let token = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: d.view, queue: nil) { _ in
                MainActor.assumeIsolated { heard.items.append(d.view.hasMarkedText() ? "还在拼" : "没在拼") }
            }
            end(d); let at = d.view.log; d.tick()
            NotificationCenter.default.removeObserver(token)
            switch name {
            case "选字提交", "提交空串": XCTAssertEqual(heard.items, ["没在拼"]); XCTAssertFalse(d.view.hasMarkedText())
            case "Esc 清空":                                                    // 只听“文字变了”会漏掉这种
                XCTAssertEqual(heard.items, []); XCTAssertEqual(at, ["didChangeText·还在拼", "setMarkedText·没在拼"])
            case "就地收下": XCTAssertFalse(d.view.hasMarkedText()); XCTAssertTrue(d.view.string.contains("另外，xiawu我"))
            case "只叫输入法放弃", "点到别处": XCTAssertTrue(d.view.hasMarkedText())       // 光靠这两样，视图里还留着拼的那段
            default: XCTAssertTrue(d.view.hasMarkedText()); XCTAssertEqual(heard.items, ["没在拼"])  // 通知来时没在拼，同一轮又拼上了
            }
            obs("A2", kit, name, at.joined(separator: " → "), "通知 \(heard.items)", d.look)
            d.close()
        } }
    }

    func testA3_heldUntilTheWordIsDone() {
        for kit in Kit.allCases {
            for (name, typed) in [("提交", "下午"), ("提交空串", ""), ("Esc 清空", "")] {
                let d = mail(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
                d.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四下午之前看完。")))
                d.view.receive(.init(3, Change("b", find: "山田", with: "山田花子")))
                XCTAssertTrue(d.view.hasMarkedText()); XCTAssertEqual(d.view.string, letter.replacingOccurrences(of: "另外，", with: "另外，xiawu"))
                d.compose("xiawul"); d.tick()
                XCTAssertEqual(d.view.waiting.count, 2); XCTAssertEqual(d.view.shown, 1); XCTAssertEqual(d.view.spy.discarded, 0)   // 输入法那边一点没被惊动
                if name == "Esc 清空" { d.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere) } else { d.commit(typed) }
                d.tick()
                XCTAssertEqual(d.view.string, both("周五", "周四下午", typed).replacingOccurrences(of: "山田", with: "山田花子"))
                XCTAssertEqual(d.view.shown, 3); XCTAssertEqual(d.view.selectedRange().location, NSMaxRange(d.range("另外，" + typed)))
                obs("A3", kit, name, "等的时候输入法没被惊动", "换进来后 \(d.look)", d.view.string)
                d.close()
            }
            let d = mail(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")           // 她要改的正是用户在打的那句
            d.view.receive(.init(2, Change("a", find: "另外，我不在学校。", with: "另外，下周三我不在学校。")))
            d.commit("下午"); d.tick()
            XCTAssertEqual(d.view.refused.count, 1); XCTAssertEqual(d.view.shown, 1); XCTAssertEqual(d.view.string, both("无", "无")); XCTAssertEqual(d.view.pressSend(), .lookFirst)
            obs("A3", kit, "她要改的正是用户在打的那句", "没换进来，两份都在", d.view.string, d.view.refused.map(\.change.with)); d.close()

            let e = mail(kit, letter); e.caret(after: "另外，"); e.compose("xiawu")           // 同一轮里提交又接着拼
            e.view.receive(.init(2, Change("a", find: "周五", with: "周四")))
            e.commit("下午"); e.compose("wo"); e.tick()
            XCTAssertTrue(e.view.hasMarkedText()); XCTAssertEqual(e.view.waiting.count, 1)
            e.commit("我们"); e.tick()
            XCTAssertEqual(e.view.string, both("周五", "周四", "下午我们"))
            obs("A3", kit, "一个接一个地拼", "第二个词拼完才换进来", e.view.string); e.close()

            let f = mail(kit, letter); f.caret(after: "另外，"); f.compose("xiawu")           // 点到别处
            f.view.receive(.init(2, Change("a", find: "周五", with: "周四")))
            f.window.makeFirstResponder(nil); f.tick()
            XCTAssertFalse(f.view.hasMarkedText()); XCTAssertEqual(f.view.string, both("周五", "周四", "xiawu")); XCTAssertEqual(f.view.shown, 2)
            obs("A3", kit, "点到别处", "等一轮还没收尾就由窗格收下", f.view.string); f.close()
        }
    }

    /// 另一条路：她照样改别处，改完由我们把拼的那段重新标上。文字对，但输入法已经被叫停。
    func testA4_markingAgainIsNotTransparent() {
        for kit in Kit.allCases { for (place, find, with) in [("前面", "周五", "周四下午"), ("后面", "山田", "山田花子")] {
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
            let old = d.view.markedRange(), edit = d.range(find)
            d.edit(edit, with, .proper)
            d.view.setMarkedText("xiawu", selectedRange: NSRange(location: 5, length: 0), replacementRange: moved(old, by: edit, newLength: with.utf16.count))
            let told = d.view.spy.discarded
            d.compose("xiawul"); d.commit("下午"); d.tick()
            XCTAssertEqual(d.view.string, both(find, with)); XCTAssertEqual(told, 1)
            let steps = d.undoAll()
            XCTAssertEqual(steps.map(\.text), [letter])                          // 她的和用户的并成了一步，按一次撤销全没了
            obs("A4", kit, "她改\(place)，改完补标", "文字对，但系统已叫输入法放弃 \(told) 次", "撤一次就回到最初，她的和用户的一起没了"); d.close()
        } }
    }

    // MARK: B 撤销

    func testB1_undoAfterHerEdit() {
        let text = "麻烦您周五之前看完。山田"
        for kit in Kit.allCases { for route in Route.allCases {
            for (name, find, with, wrong) in [("她在前面加长", "周五", "周四下午", "麻烦您周四下午之前看完。谢谢"), ("她在前面删短", "麻烦您周五之前看完。", "好。", nil),
                                              ("她把前面删光", "麻烦您周五之前看完。山田", "", nil), ("她改用户刚打的字", "谢谢", "非常感谢", "麻烦您周五之前看完。山田感谢")] as [(String, String, String, String?)] {
                let d = raw(kit, text); d.caret(after: "山田"); d.type("谢谢")
                d.edit(d.range(find), with, route); d.tick()
                let now = d.view.string, steps = d.undoAll()
                if route == .proper { XCTAssertEqual(steps.map(\.text), [text + "谢谢", text]); XCTAssertTrue(steps.allSatisfy { $0.thrown == nil }) }
                else if let wrong { XCTAssertEqual(steps.first?.text, wrong) }                         // 删错了字
                else { XCTAssertTrue(steps.first?.thrown?.contains("NSRangeException") == true) }      // 直接抛异常
                obs("B1", kit, route, name, now, steps.map { "撤「\($0.name)」→\($0.thrown ?? $0.text)" }.joined(separator: " ; "))
                d.close()
            }
        } }
    }

    func testB2_undoInThePane() {
        let text = "麻烦您周五之前看完。山田", hers = "麻烦您周四下午之前看完。山田"
        for kit in Kit.allCases {
            let d = mail(kit, text); d.caret(after: "山田"); d.type("谢")
            d.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); d.tick()
            d.type("谢")
            let steps = d.undoAll()
            XCTAssertEqual(steps.map(\.name), ["Typing", "Shion 的修改", "Typing"]); XCTAssertEqual(steps.map(\.text), [hers + "谢", text + "谢", text])
            let redo = (0..<4).compactMap { _ -> String? in guard d.undo.canRedo else { return nil }; d.undo.redo(); d.tick(); return d.view.string }
            XCTAssertEqual(redo, [text + "谢", hers + "谢", hers + "谢谢"])
            obs("B2", kit, "打字、她改、再打字", "一步步倒着退：" + steps.map { "「\($0.name)」→\($0.text)" }.joined(separator: " ; ")); d.close()

            let e = mail(kit, text); e.caret(after: "山田"); e.compose("xiexie")
            e.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); e.commit("谢谢"); e.tick()
            XCTAssertEqual(e.view.string, hers + "谢谢")
            XCTAssertEqual(e.undoAll(1).first?.text, text + "谢谢"); e.view.forgetUndone(); XCTAssertEqual(e.view.pieces.count, 0)
            XCTAssertEqual(e.undoAll(1).first?.text, text)
            obs("B2", kit, "拼字时她改，提交后换进来", "撤一次退她的，再撤退用户的"); e.close()

            let g = mail(kit, text); g.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); g.tick()
            _ = g.view.takeBack("a"); g.tick(); XCTAssertEqual(g.view.string, text)
            let undone = g.undoAll(1).first
            XCTAssertEqual(undone?.name, "退回 Shion 的修改"); XCTAssertEqual(undone?.text, hers)
            obs("B2", kit, "点了退回去再按撤销", "她那处又回来"); g.close()
        }
    }

    /// 按撤销时，谁会来通知？两套 TextKit 不一样。
    func testB4_whoTellsUsAboutAnUndo() {
        let changes: [(String, @MainActor (Desk<Editor>) -> Void)] = [
            ("撤销打的字", { $0.type("谢谢") }),
            ("撤销拼出来的词", { $0.compose("xiexie"); $0.commit("谢谢") }),
            ("撤销程序改的", { $0.edit($0.range("周五"), "周四", .proper) }),
        ]
        for kit in Kit.allCases {
            for (name, change) in changes {
                let d = raw(kit, letter); d.caret(after: "看完。"); change(d); d.tick(); XCTAssertNotEqual(d.view.string, letter)
                let heard = Heard(), stored = Heard()
                let one = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: d.view, queue: nil) { _ in MainActor.assumeIsolated { heard.items.append("来了") } }
                let two = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: d.view.textStorage, queue: nil) { _ in MainActor.assumeIsolated { stored.items.append("来了") } }
                d.view.log = []; d.view.asked = 0; d.undo.undo(); d.tick()
                NotificationCenter.default.removeObserver(one); NotificationCenter.default.removeObserver(two)
                XCTAssertEqual(d.view.string, letter); XCTAssertFalse(stored.items.isEmpty)                         // 存储的通知两边都来
                XCTAssertEqual(heard.items.isEmpty, kit == .two, "\(kit) \(name)")                                   // “文字变了”只有 TextKit 1 来
                obs("B4", kit, name, "shouldChangeText \(d.view.asked) 次", "didChangeText \(d.view.log.filter { $0.hasPrefix("didChangeText") }.count) 次", "“文字变了”通知 \(heard.items.count) 次", "存储的通知 \(stored.items.count) 次")
                d.close()
            }
        }
    }

    /// 撤销之后账还得是准的，她别处那句才退得准。
    func testB3_theLedgerSurvivesUndoingAComposedWord() {
        let text = "麻烦您周五之前看完。山田"
        for kit in Kit.allCases {
            let d = mail(kit, text)
            d.view.receive(.init(2, Change("b", find: "山田", with: "山田花子"))); d.tick()
            d.caret(after: "看完。"); d.compose("xiexie"); d.commit("谢谢。"); d.tick()
            XCTAssertEqual(d.view.string, "麻烦您周五之前看完。谢谢。山田花子")
            XCTAssertEqual(d.undoAll(1).first?.text, "麻烦您周五之前看完。山田花子")
            if case .reverted = d.view.takeBack("b") {} else { XCTFail("\(kit)") }
            XCTAssertEqual(d.view.string, text)
            obs("B3", kit, "撤销一个拼出来的词，再退她后面那句", "退得准"); d.close()
        }
    }

    // MARK: C 光标、选区、滚动

    func testC1_caretAndSelection() {
        // 把“四五”换成“肆伍陆”。位置：一0 二1 三2 四3 五4 六5 …
        let spots: [(name: String, at: NSRange, appKit: NSRange, pane: NSRange)] = [
            ("在前面", NSRange(location: 1, length: 0), NSRange(location: 1, length: 0), NSRange(location: 1, length: 0)),
            ("正在起点", NSRange(location: 3, length: 0), NSRange(location: 6, length: 0), NSRange(location: 3, length: 0)),
            ("在里面", NSRange(location: 4, length: 0), NSRange(location: 6, length: 0), NSRange(location: 6, length: 0)),
            ("在后面", NSRange(location: 8, length: 0), NSRange(location: 9, length: 0), NSRange(location: 9, length: 0)),
            ("选着后面", NSRange(location: 6, length: 2), NSRange(location: 7, length: 2), NSRange(location: 7, length: 2)),
            ("选区包住", NSRange(location: 2, length: 5), NSRange(location: 6, length: 0), NSRange(location: 2, length: 6)),
            ("选区压一半", NSRange(location: 4, length: 3), NSRange(location: 6, length: 0), NSRange(location: 6, length: 2)),
        ]
        for kit in Kit.allCases {
            var lines: [String] = []
            for s in spots {
                for route in [Route.storage, .proper] {
                    let d = raw(kit, "一二三四五六七八九十"); d.view.setSelectedRange(s.at)
                    d.edit(NSRange(location: 3, length: 2), "肆伍陆", route); d.tick()
                    XCTAssertEqual(d.view.selectedRange(), s.appKit, "\(kit) \(route) \(s.name)"); d.close()
                }
                let m = mail(kit, "一二三四五六七八九十"); m.view.setSelectedRange(s.at)
                m.view.receive(.init(2, Change("a", find: "四五", with: "肆伍陆"))); m.tick()
                XCTAssertEqual(m.view.selectedRange(), s.pane, "\(kit) 窗格 \(s.name)"); m.close()
                lines.append("\(s.name)\(NSStringFromRange(s.at)) 系统→\(NSStringFromRange(s.appKit)) 窗格→\(NSStringFromRange(s.pane))")
            }
            obs("C1", kit, lines.joined(separator: " ; "))
            let a = raw(kit, "麻烦您周五之前看完。"); a.caret(after: "看"); a.edit(NSRange(location: 0, length: 10), "麻烦您周四之前看完。", .proper); a.tick()
            let b = mail(kit, "麻烦您周五之前看完。"); b.caret(after: "看"); b.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四之前看完。"))); b.tick()
            XCTAssertEqual(a.view.selectedRange().location, 10); XCTAssertEqual(b.view.selectedRange().location, 8)
            obs("C1", kit, "光标在“看”后面 8", "整句换掉→10", "只换不同的字→8"); a.close(); b.close()
        }
    }

    func testC2_whatTheUserIsLookingAtStaysPut() throws {
        let lines = (1...200).map { "第 \($0) 行，这里写一点字。" }.joined(separator: "\n")
        let more = Change("a", find: "第 5 行，", with: "第 5 行，\n多一行\n再多一行\n又多一行\n")
        for kit in Kit.allCases { for keep in [false, true] { for sees in [true, false] {
            let d = mail(kit, lines); d.view.keepsPlace = keep
            d.view.setSelectedRange(NSRange(location: sees ? d.range("第 100 行").location : 0, length: 0))
            d.view.scrollRangeToVisible(d.range("第 104 行")); d.tick(0.05)
            func onScreen() throws -> CGFloat { try XCTUnwrap(d.view.top(of: d.range("第 100 行").location)) - d.scroll.contentView.bounds.origin.y }
            let before = try onScreen(); d.view.receive(.init(2, more)); d.tick(0.05); let after = try onScreen()
            if keep { XCTAssertEqual(before, after, accuracy: 1) } else { XCTAssertGreaterThan(after - before, 40) }
            obs("C2", kit, keep ? "补回位置" : "不管位置", sees ? "光标看得见" : "光标在看不见的开头", "第 100 行离窗口顶 \(Int(before)) → \(Int(after))"); d.close()
        } } }
    }

    // MARK: D 标出来、退回去

    private func painted(_ d: Desk<WatchedBody>) -> [String] {
        var out: [String] = []
        let all = d.view.string as NSString
        if let modern = d.view.textLayoutManager, let content = modern.textContentManager {
            modern.enumerateRenderingAttributes(from: content.documentRange.location, reverse: false) { _, attributes, range in
                if attributes[.backgroundColor] != nil {
                    let from = content.offset(from: content.documentRange.location, to: range.location), n = content.offset(from: range.location, to: range.endLocation)
                    out.append(all.substring(with: NSRange(location: from, length: n)))
                }
                return true
            }
        } else if let manager = d.view.layoutManager {
            var i = 0
            while i < all.length {
                var r = NSRange()
                let value = manager.temporaryAttribute(.backgroundColor, atCharacterIndex: i, longestEffectiveRange: &r, in: NSRange(location: 0, length: all.length))
                if value != nil { out.append(all.substring(with: r)) }
                i = max(i + 1, NSMaxRange(r))
            }
        }
        return out
    }

    func testD1_marksDoNotSpreadAndTakeBackIsPerSentence() {
        for kit in Kit.allCases {
            let d = mail(kit, letter)
            d.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四下午之前看完。")))
            d.view.receive(.init(3, Change("b", find: "山田", with: "山田花子")))
            d.view.receive(.init(4, Change("c", find: "另外，我不在学校。", with: "另外，下周三我不在学校。"))); d.tick()
            XCTAssertEqual(painted(d), ["四下午", "下周三", "花子"])
            d.caret(after: "四下午"); d.type("三点"); XCTAssertEqual(painted(d), ["四下午", "下周三", "花子"])     // 挨着打的字不变色
            d.view.setSelectedRange(NSRange(location: 0, length: 0)); d.type("致"); XCTAssertEqual(painted(d), ["四下午", "下周三", "花子"])
            XCTAssertEqual(d.view.takeBack("a"), .bothKept(now: "麻烦您周四下午三点之前看完。", before: "麻烦您周五之前看完。"))
            if case .reverted = d.view.takeBack("c") {} else { XCTFail() }
            XCTAssertEqual(d.view.string, "致田中老师：\n附件是第二稿。\n麻烦您周四下午三点之前看完。\n另外，我不在学校。\n山田花子")
            obs("D1", kit, "底色只在她写的字上", "同一句用户补过“三点”：两份都留", "没碰过的那句：退回", d.view.string); d.close()
        }
    }

    /// 真正改的只有一个字，存储报的是从那里一直到段尾。
    func testD3_theStorageReportsUpToTheParagraphEnd() throws {
        for kit in Kit.allCases {
            let d = mail(kit, "附件是第二稿。麻烦您周五之前看完。另外我不在学校。\n山田"); d.caret(after: "另外"); d.commit("明"); d.tick()
            let r = try XCTUnwrap(d.view.reported)
            XCTAssertEqual(r.real, NSRange(location: 19, length: 1)); XCTAssertEqual(r.told, NSRange(location: 19, length: 8))
            obs("D3", kit, "打一个字", "存储报 \(NSStringFromRange(r.told))，真的是 \(NSStringFromRange(r.real))"); d.close()
        }
    }

    func testD2_oneParagraphManySentences() {
        let text = "附件是第二稿。麻烦您周五之前看完。另外我不在学校。山田"
        for kit in Kit.allCases {
            let d = mail(kit, text)
            d.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); d.tick()
            d.caret(after: "另外"); d.type("明天"); d.compose("shangwu"); d.commit("上午"); d.tick()             // 同一段，别的句子
            d.caret(after: "第二稿"); d.view.deleteBackward(nil); d.commit("版"); d.tick()
            d.caret(after: "周四"); d.compose("xia"); d.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere); d.tick()   // 在她那句里拼了一半又取消
            if case .reverted = d.view.takeBack("a") {} else { XCTFail("\(kit)") }
            XCTAssertEqual(d.view.string, "附件是第二版。麻烦您周五之前看完。另外明天上午我不在学校。山田")
            obs("D2", kit, "同一段里别的句子改了三处、她那句拼了一半又取消", "照样只退她那处", d.view.string); d.close()
        }
    }

    // MARK: F SwiftUI 的 TextEditor

    enum Outside: String, CaseIterable { case string = "String，整个换新值", edit = "AttributedString，改一处", keep = "AttributedString，用 transform(updating:) 保光标" }

    private func swiftUI(_ way: Outside, composing: Bool) -> (state: String, text: String, caret: Int, undone: [String])? {
        let plain = PlainModel(letter), fancy = RichModel(AttributedString(letter)), rich = way != .string
        let host: NSView = rich ? NSHostingView(rootView: RichPane(m: fancy)) : NSHostingView(rootView: PlainPane(m: plain))
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        func tick(_ t: TimeInterval = 0.2) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)); host.layoutSubtreeIfNeeded() }
        tick(0.5)
        guard let editor = first(NSTextView.self, in: host) else { XCTFail("找不到 NSTextView：\(tree(host))"); return nil }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: NSMaxRange((editor.string as NSString).range(of: "另外，")), length: 0)); tick()
        if composing { editor.setMarkedText("xiawu", selectedRange: NSRange(location: 5, length: 0), replacementRange: nowhere) } else { editor.insertText("明天", replacementRange: nowhere) }
        tick()
        if composing { XCTAssertEqual((rich ? String(fancy.text.characters) : plain.text).contains("xiawu"), rich) }   // AttributedString 的绑定里已经有没提交的拼音
        switch way {
        case .string: plain.text = plain.text.replacingOccurrences(of: "周五", with: "周四下午")
        case .edit: let r = fancy.text.range(of: "周五")!; fancy.text.characters.replaceSubrange(r, with: "周四下午")
        case .keep:
            var text = fancy.text, selection = fancy.selection
            text.transform(updating: &selection) { t in let r = t.range(of: "周五")!; t.characters.replaceSubrange(r, with: "周四下午") }
            fancy.text = text; fancy.selection = selection
        }
        tick()
        let state = editor.hasMarkedText() ? "还在拼" : "没在拼", caret = editor.selectedRange().location
        editor.insertText("下午", replacementRange: nowhere); tick()
        let text = editor.string
        var undone: [String] = []
        if !composing { for _ in 0..<4 where editor.undoManager?.canUndo == true { let e = TrapRun { editor.undoManager?.undo() }; tick(); undone.append(e ?? editor.string); if e != nil { break } } }
        return (state, text, caret, undone)
    }

    func testF_swiftUITextEditor() throws {
        for way in Outside.allCases {
            let c = try XCTUnwrap(swiftUI(way, composing: true))
            XCTAssertEqual(c.state, "没在拼"); XCTAssertNotEqual(c.text, both("周五", "周四下午"))     // 三种写法都打断拼字
            obs("F", way.rawValue, "正在拼字时外面改值", c.state, c.text)
            let i = try XCTUnwrap(swiftUI(way, composing: false))
            let right = both("周五", "周四下午", "明天下午")
            if way == .keep { XCTAssertEqual(i.text, right) } else { XCTAssertNotEqual(i.text, right) }
            obs("F", way.rawValue, "没在拼字时外面改值", "光标 \(i.caret)，应该是 32", i.text == right ? "接着打字：对" : "接着打字：错 " + i.text, "撤销 " + i.undone.joined(separator: " ; "))
        }
    }

    // MARK: G 发的是屏幕上那一版

    func testG_sendUsesWhatIsOnScreen() throws {
        for kit in Kit.allCases {
            let d = mail(kit, letter); d.caret(after: "另外，"); d.tick(0.1)
            let y = try XCTUnwrap(d.view.top(of: d.range("麻烦您").location)), strip = NSRect(x: 0, y: y, width: 480, height: 18)
            func picture() throws -> Data {
                d.view.layoutSubtreeIfNeeded()
                let map = try XCTUnwrap(d.view.bitmapImageRepForCachingDisplay(in: strip)); d.view.cacheDisplay(in: strip, to: map)
                return try XCTUnwrap(map.tiffRepresentation)
            }
            d.compose("xiawu"); d.tick()
            let before = try picture()
            d.view.receive(.init(2, Change("a", find: "周五", with: "周四"))); d.tick()
            XCTAssertEqual(before, try picture()); XCTAssertEqual(d.view.shown, 1); XCTAssertEqual(d.view.pressSend(), .stillTyping)
            d.commit("下午"); XCTAssertEqual(d.view.shown, 1); XCTAssertEqual(d.view.pressSend(), .lookFirst); d.tick()     // 刚打完、她那处还没换进来就点
            XCTAssertNotEqual(before, try picture()); XCTAssertEqual(d.view.shown, 2)
            XCTAssertEqual(d.view.pressSend(), .go(revision: 2, text: both("周五", "周四")))
            obs("G", kit, "等着时画面和版本号都没变，点发送：先打完", "刚打完就点：先看一眼", "再点：发第 2 版"); d.close()
        }
    }
}

@MainActor final class Heard { var items: [String] = [] }
@MainActor func first<T: NSView>(_ kind: T.Type, in view: NSView) -> T? {
    if let v = view as? T { return v }
    for child in view.subviews { if let v = first(kind, in: child) { return v } }
    return nil
}
@MainActor func tree(_ view: NSView, _ depth: Int = 0) -> String {
    "\(type(of: view))" + (view is any NSTextInputClient ? "(收输入法)" : "") + (view.subviews.isEmpty || depth > 8 ? "" : "[" + view.subviews.map { tree($0, depth + 1) }.joined(separator: ",") + "]")
}

@MainActor @Observable final class PlainModel { var text: String; init(_ t: String) { text = t } }
@MainActor @Observable final class RichModel { var text: AttributedString; var selection = AttributedTextSelection(); init(_ t: AttributedString) { text = t } }
struct PlainPane: View { @Bindable var m: PlainModel; var body: some View { TextEditor(text: $m.text).font(.system(size: 15)) } }
struct RichPane: View { @Bindable var m: RichModel; var body: some View { TextEditor(text: $m.text, selection: $m.selection).font(.system(size: 15)) } }
#endif
