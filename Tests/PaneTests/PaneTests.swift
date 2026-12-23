#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Pane
import Revision
import Trap

let letter = "田中老师：\n附件是第二稿。\n麻烦您周五之前看完。\n另外，我不在学校。\n山田"

@MainActor final class PaneTests: XCTestCase {

    // MARK: A 正在拼字时她来改

    func testA1_herEditLandsWhileComposing() {
        for kit in Kit.allCases { for route in [Route.storage, .proper] {
            for (place, find, with) in [("前面", "周五", "周四下午"), ("后面", "山田", "山田花子")] {
                let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
                let was = d.look, thrown = TrapRun { d.edit(d.range(find), with, route) }, now = d.look, told = d.view.spy.discarded
                XCTAssertFalse(d.view.hasMarkedText()); XCTAssertTrue(d.view.string.contains("xiawu"))   // 改的是别处，拼字照样断了，拼音留在正文里
                d.compose("xiawul"); let more = d.look
                d.commit("下午")
                let want = letter.replacingOccurrences(of: find, with: with).replacingOccurrences(of: "另外，", with: "另外，下午")
                XCTAssertNotEqual(d.view.string, want); XCTAssertTrue(d.view.string.contains("xiawu"))
                obs("A1", kit, route, "她改\(place)", was, now, "系统叫输入法放弃 \(told) 次", more, thrown, d.view.string == want ? "结果对" : "结果错：" + d.view.string)
                d.close()
            }
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
            let whole = d.range("另外，xiawu我不在学校。")
            let was = d.look, thrown = TrapRun { d.edit(whole, "另外，下周三我不在学校。", route) }, now = d.look
            let then = TrapRun { d.compose("xiawul") }; let more = d.look
            let last = TrapRun { d.commit("下午") }
            obs("A1", kit, route, "她整句盖住正在拼的", was, now, more, thrown ?? then ?? last, d.view.string)
            d.close()
        } }
    }

    func testA2_howCompositionEnds() {
        let ends: [(String, @MainActor (Desk<Editor>) -> Void)] = [
            ("选字提交", { $0.commit("下午") }),
            ("Esc：把拼的清空", { $0.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere) }),
            ("Esc：提交空串", { $0.commit("") }),
            ("就地收下（unmarkText）", { $0.view.unmarkText() }),
            ("discardMarkedText", { $0.view.inputContext?.discardMarkedText() }),
            ("点到别处", { $0.window.makeFirstResponder(nil) }),
            ("提交后马上拼下一个词", { $0.commit("下午"); $0.compose("wo") }),
        ]
        for kit in Kit.allCases { for (name, end) in ends {
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu"); d.view.log = []
            let heard = Heard()
            let token = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: d.view, queue: nil) { _ in
                MainActor.assumeIsolated { heard.items.append(d.view.hasMarkedText() ? "通知·还在拼" : "通知·没在拼") }
            }
            end(d); let at = d.view.log; d.tick()
            NotificationCenter.default.removeObserver(token)
            let line = (d.view.string as NSString).substring(with: (d.view.string as NSString).lineRange(for: d.range("另外")))
            obs("A2", kit, name, at.joined(separator: " → "), heard.items.joined(separator: "、"), d.look, line)
            d.close()
        } }
    }

    func testA3_heldUntilTheWordIsDone() {
        for kit in Kit.allCases {
            for (name, end) in [("提交", "下午"), ("取消", ""), ("Esc 清空", "")] {
                let d = mail(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
                d.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四下午之前看完。")))
                d.view.receive(.init(3, Change("b", find: "山田", with: "山田花子")))
                let held = (d.look, d.view.waiting.count, d.view.shown, d.view.string.contains("周五"))
                d.compose("xiawul"); d.tick(); let still = d.view.waiting.count
                if name == "Esc 清空" { d.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere) } else { d.commit(end) }
                d.tick()
                let want = letter.replacingOccurrences(of: "周五", with: "周四下午").replacingOccurrences(of: "山田", with: "山田花子").replacingOccurrences(of: "另外，", with: "另外，" + end)
                obs("A3", kit, name, "拼着时 \(held)", "接着拼还等着 \(still)", "之后 \(d.look)", "第 \(d.view.shown) 版", d.view.string == want ? "结果对" : "结果错：" + d.view.string)
                d.close()
            }
            let d = mail(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")           // 她要改的正是用户在打的那句
            d.view.receive(.init(2, Change("a", find: "另外，我不在学校。", with: "另外，下周三我不在学校。")))
            d.commit("下午"); d.tick()
            obs("A3", kit, "同一句", "没换进来 \(d.view.refused.map(\.change.with))", "第 \(d.view.shown) 版", d.view.string)
            d.close()
            let e = mail(kit, letter); e.caret(after: "另外，"); e.compose("xiawu")           // 同一轮里提交又接着拼
            e.view.receive(.init(2, Change("a", find: "周五", with: "周四")))
            e.commit("下午"); e.compose("wo"); e.tick(); let mid = (e.look, e.view.waiting.count)
            e.commit("我们"); e.tick()
            obs("A3", kit, "连着拼两个词", "第二个词还在拼 \(mid)", "之后等着 \(e.view.waiting.count)", e.view.string)
            e.close()
            let f = mail(kit, letter); f.caret(after: "另外，"); f.compose("xiawu")           // 点到别处
            f.view.receive(.init(2, Change("a", find: "周五", with: "周四")))
            f.window.makeFirstResponder(nil); f.tick()
            obs("A3", kit, "点到别处", f.look, "等着 \(f.view.waiting.count)", "第 \(f.view.shown) 版", f.view.string)
            f.close()
        }
    }

    /// 另一条路：她照样改别处，改完由我们把拼的那段重新标上。文字这层对不对？
    func testA4_editElsewhereThenMarkAgain() {
        for kit in Kit.allCases { for (place, find, with) in [("前面", "周五", "周四下午"), ("后面", "山田", "山田花子")] {
            let d = raw(kit, letter); d.caret(after: "另外，"); d.compose("xiawu")
            let old = d.view.markedRange(), edit = d.range(find)
            d.edit(edit, with, .proper)
            let new = moved(old, by: edit, newLength: with.utf16.count)
            d.view.setMarkedText("xiawu", selectedRange: NSRange(location: 5, length: 0), replacementRange: new)
            let again = d.look, told = d.view.spy.discarded
            d.compose("xiawul"); d.commit("下午"); d.tick()
            let want = letter.replacingOccurrences(of: find, with: with).replacingOccurrences(of: "另外，", with: "另外，下午")
            obs("A4", kit, "她改\(place)，改完补标", again, "系统叫输入法放弃 \(told) 次", d.view.string == want ? "文字对" : "文字错：" + d.view.string, d.undoAll().map { "撤「\($0.name)」→\($0.thrown ?? $0.text)" }.joined(separator: " ; "))
            d.close()
        } }
    }

    // MARK: B 撤销

    func testB1_undoAfterHerEdit() {
        let text = "麻烦您周五之前看完。山田"
        for kit in Kit.allCases { for route in Route.allCases {
            for (name, find, with) in [("她在前面加长", "周五", "周四下午"), ("她在前面删短", "麻烦您周五之前看完。", "好。"), ("她在前面删光", "麻烦您周五之前看完。山田", "")] {
                let d = raw(kit, text); d.caret(after: "山田"); d.type("谢谢")
                d.edit(d.range(find), with, route); d.tick()
                let now = d.view.string, steps = d.undoAll()
                obs("B1", kit, route, name, now, steps.map { "撤「\($0.name)」→\($0.thrown ?? $0.text)" }.joined(separator: " ; "))
                d.close()
            }
            let d = raw(kit, text); d.caret(after: "山田"); d.type("谢谢")                    // 她改的就是用户刚打的字
            d.edit(d.range("谢谢"), "非常感谢", route); d.tick()
            obs("B1", kit, route, "她改用户刚打的字", d.view.string, d.undoAll().map { "撤「\($0.name)」→\($0.thrown ?? $0.text)" }.joined(separator: " ; "))
            d.close()
        } }
    }

    func testB2_undoInThePane() {
        for kit in Kit.allCases {
            let d = mail(kit, "麻烦您周五之前看完。山田"); d.caret(after: "山田"); d.type("谢")
            d.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); d.tick()
            d.type("谢")
            let now = d.view.string, steps = d.undoAll()
            let redo = (0..<4).compactMap { _ -> String? in guard d.undo.canRedo else { return nil }; d.undo.redo(); d.tick(); return d.view.string }
            obs("B2", kit, "打字、她改、再打字", now, steps.map { "撤「\($0.name)」→\($0.thrown ?? $0.text)" }.joined(separator: " ; "), "重做 " + redo.joined(separator: " ; "))
            d.close()
            let e = mail(kit, "麻烦您周五之前看完。山田"); e.caret(after: "山田"); e.compose("xiexie")
            e.view.receive(.init(2, Change("a", find: "周五", with: "周四下午"))); e.commit("谢谢"); e.tick()
            let after = e.view.string, first = e.undoAll(1).first?.text ?? "没得撤"; e.view.forgetUndone(); let left = e.view.pieces.count
            obs("B2", kit, "拼字时她改，提交后换进来", after, "撤一次 " + first, "还标着 \(left) 处", "再撤 " + (e.undoAll(1).first?.text ?? "没得撤"))
            e.close()
            let g = mail(kit, "麻烦您周五之前看完。山田"); g.view.receive(.init(2, Change("a", find: "周五", with: "周四"))); g.tick()
            let back = g.view.takeBack("a"); g.tick()
            let undone = g.undoAll(1).first
            obs("B2", kit, "点了退回去再按撤销", "\(back.map { "\($0)" } ?? "没退")", "撤「\(undone?.name ?? "")」→" + (undone?.text ?? "没得撤"))
            g.close()
        }
    }

    // MARK: C 光标、选区、滚动

    func testC1_caretAndSelection() {
        // 把“四五”换成“肆伍陆”。位置：一0 二1 三2 四3 五4 六5 …
        for kit in Kit.allCases { for route in [Route.storage, .proper] {
            let spots: [(String, NSRange)] = [("前", NSRange(location: 1, length: 0)), ("起点", NSRange(location: 3, length: 0)), ("里面", NSRange(location: 4, length: 0)),
                                              ("终点", NSRange(location: 5, length: 0)), ("后", NSRange(location: 8, length: 0)), ("选着前面", NSRange(location: 0, length: 2)),
                                              ("选着后面", NSRange(location: 6, length: 2)), ("选区包住", NSRange(location: 2, length: 5)), ("选区压一半", NSRange(location: 4, length: 3))]
            let out = spots.map { name, r -> String in
                let d = raw(kit, "一二三四五六七八九十"); d.view.setSelectedRange(r)
                d.edit(NSRange(location: 3, length: 2), "肆伍陆", route); d.tick()
                defer { d.close() }
                return "\(name)\(NSStringFromRange(r))→\(NSStringFromRange(d.view.selectedRange()))"
            }
            obs("C1", kit, route, out.joined(separator: " "))
        } }
        for kit in Kit.allCases {                                     // 同一句里：整句换，和只换不同的那几个字
            let a = raw(kit, "麻烦您周五之前看完。"); a.caret(after: "看完"); a.edit(NSRange(location: 0, length: 10), "麻烦您周四之前看完。", .proper); a.tick()
            let b = mail(kit, "麻烦您周五之前看完。"); b.caret(after: "看完"); b.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四之前看完。"))); b.tick()
            obs("C1", kit, "光标在“看完”后面 {9, 0}", "整句换→\(NSStringFromRange(a.view.selectedRange()))", "只换不同的→\(NSStringFromRange(b.view.selectedRange()))")
            a.close(); b.close()
        }
    }

    func testC2_scroll() {
        let lines = (1...200).map { "第 \($0) 行，这里写一点字。" }.joined(separator: "\n")
        let more = Change("a", find: "第 5 行，", with: "第 5 行，\n多一行\n再多一行\n又多一行\n")
        for kit in Kit.allCases { for keep in [false, true] { for sees in [true, false] {
            let d = mail(kit, lines); d.view.keepsPlace = keep
            let mark = d.range("第 100 行")
            d.view.setSelectedRange(NSRange(location: sees ? mark.location : 0, length: 0))
            d.view.scrollRangeToVisible(d.range("第 104 行")); d.tick(0.05)
            func onScreen() -> CGFloat? { d.view.top(of: d.range("第 100 行").location).map { $0 - d.scroll.contentView.bounds.origin.y } }
            let before = onScreen(), origin = d.scroll.contentView.bounds.origin.y
            d.view.receive(.init(2, more)); d.tick(0.05)
            let after = onScreen(), now = d.scroll.contentView.bounds.origin.y
            obs("C2", kit, keep ? "补回位置" : "不管位置", sees ? "光标看得见" : "光标在看不见的开头",
                "第 100 行离窗口顶 \(Int(before ?? -1)) → \(Int(after ?? -1))", "滚动 \(Int(origin)) → \(Int(now))")
            d.close()
        } } }
    }

    // MARK: D 标出来、退回去

    private func painted(_ d: Desk<MailBody>) -> [String] {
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

    func testD_marksAndTakeBack() {
        for kit in Kit.allCases {
            let d = mail(kit, letter)
            d.view.receive(.init(2, Change("a", find: "麻烦您周五之前看完。", with: "麻烦您周四下午之前看完。")))
            d.view.receive(.init(3, Change("b", find: "山田", with: "山田花子")))
            d.view.receive(.init(4, Change("c", find: "另外，我不在学校。", with: "另外，下周三我不在学校。"))); d.tick()
            let first = painted(d)
            d.caret(after: "四下午"); d.type("三点"); let beside = painted(d)                  // 紧挨着她写的打字
            d.view.setSelectedRange(NSRange(location: 0, length: 0)); d.type("致"); let shifted = painted(d)
            let back = d.view.takeBack("a"), other = d.view.takeBack("c"); d.tick()
            obs("D", kit, "退回 c：\(other.map { "\($0)" } ?? "没退")", "标着 \(first)", "挨着打字后 \(beside)", "前面打字后 \(shifted)", "退回 a：\(back.map { "\($0)" } ?? "没退")", painted(d), d.view.string)
            let r = d.range("花子"); d.view.setSelectedRange(NSRange(location: r.location, length: 1)); d.commit("华"); d.tick()
            obs("D", kit, "用户也改了 b", "退回 b：\(d.view.takeBack("b").map { "\($0)" } ?? "没退")", d.view.string)
            d.close()
        }
    }

    // MARK: F SwiftUI 的 TextEditor

    func testF_swiftUITextEditor() {
        for rich in [false, true] { for whole in [false, true] {
            let plain = PlainModel(letter), fancy = RichModel(AttributedString(letter))
            let host: NSView = rich ? NSHostingView(rootView: RichPane(m: fancy)) : NSHostingView(rootView: PlainPane(m: plain))
            func bound() -> String { rich ? String(fancy.text.characters) : plain.text }
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.orderFrontRegardless()
            func tick(_ t: TimeInterval = 0.2) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)); host.layoutSubtreeIfNeeded() }
            tick(0.5)
            let kind = rich ? "AttributedString" : "String", how = whole ? "换成服务端那份（没有正在拼的字）" : "在绑定的值上改一处"
            guard let editor = first(NSTextView.self, in: host) else { obs("F", kind, "找不到 NSTextView", tree(host)); window.close(); continue }
            window.makeFirstResponder(editor)
            let all = editor.string as NSString
            editor.setSelectedRange(NSRange(location: NSMaxRange(all.range(of: "另外，")), length: 0)); tick()
            editor.setMarkedText("xiawu", selectedRange: NSRange(location: 5, length: 0), replacementRange: nowhere); tick()
            let carries = bound().contains("xiawu")
            let source = whole ? letter : bound()
            let next = source.replacingOccurrences(of: "周五", with: "周四下午")
            if rich { fancy.text = AttributedString(next) } else { plain.text = next }
            tick()
            let state = editor.hasMarkedText() ? "还在拼 \(NSStringFromRange(editor.markedRange()))" : "拼字被打断"
            let mid = editor.string
            editor.insertText("下午", replacementRange: nowhere); tick()
            let want = letter.replacingOccurrences(of: "周五", with: "周四下午").replacingOccurrences(of: "另外，", with: "另外，下午")
            obs("F", kind, how, "\(type(of: editor))", editor.textLayoutManager == nil ? "TextKit 1" : "TextKit 2", "绑定里有没提交的拼音：\(carries)", state, "中间：" + mid,
                editor.string == want ? "结果对" : "结果错：" + editor.string, bound() == editor.string ? "绑定和屏幕一致" : "绑定却是：" + bound())
            window.orderOut(nil); window.close()
        } }
    }

    func testF2_swiftUIWithoutComposing() {
        for rich in [false, true] {
            let plain = PlainModel(letter), fancy = RichModel(AttributedString(letter))
            let host: NSView = rich ? NSHostingView(rootView: RichPane(m: fancy)) : NSHostingView(rootView: PlainPane(m: plain))
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.orderFrontRegardless()
            func tick(_ t: TimeInterval = 0.2) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)); host.layoutSubtreeIfNeeded() }
            tick(0.5)
            guard let editor = first(NSTextView.self, in: host) else { continue }
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: NSMaxRange((editor.string as NSString).range(of: "另外，")), length: 0)); tick()
            editor.insertText("明天", replacementRange: nowhere); tick()
            let caret = editor.selectedRange()
            if rich { let r = fancy.text.range(of: "周五")!; fancy.text.characters.replaceSubrange(r, with: "周四下午") } else { plain.text = plain.text.replacingOccurrences(of: "周五", with: "周四下午") }
            tick()
            let now = editor.selectedRange(), right = caret.location + 2
            editor.insertText("上午", replacementRange: nowhere); tick()
            let typed = editor.string
            var steps: [String] = []
            for _ in 0..<3 where editor.undoManager?.canUndo == true { let e = TrapRun { editor.undoManager?.undo() }; tick(); steps.append(e ?? editor.string); if e != nil { break } }
            obs("F2", rich ? "AttributedString" : "String", "没在拼字，外面改了前面一处", "光标 \(caret.location) → \(now.location)，应该是 \(right)", "接着打字 → " + typed, "撤销 " + steps.joined(separator: " ; "))
            window.orderOut(nil); window.close()
        }
    }

    // MARK: G 发的是屏幕上那一版

    func testG_sendUsesWhatIsOnScreen() throws {
        for kit in Kit.allCases {
            let d = mail(kit, letter); d.caret(after: "另外，"); d.tick(0.1)
            let y = try XCTUnwrap(d.view.top(of: d.range("麻烦您").location))
            let strip = NSRect(x: 0, y: y, width: 480, height: 18)
            func picture() throws -> Data {
                d.view.layoutSubtreeIfNeeded()
                let map = try XCTUnwrap(d.view.bitmapImageRepForCachingDisplay(in: strip)); d.view.cacheDisplay(in: strip, to: map)
                return try XCTUnwrap(map.tiffRepresentation)
            }
            d.compose("xiawu"); d.tick()
            let before = try picture()
            d.view.receive(.init(2, Change("a", find: "周五", with: "周四"))); d.tick()
            let held = try picture(), typing = d.view.pressSend(), at = d.view.shown
            d.commit("下午"); let early = d.view.pressSend(); d.tick()                     // 刚提交，她那处还没换进来就点发送
            let after = try picture(), then = d.view.pressSend()
            obs("G", kit, "等着时画面没变：\(before == held)", "这时屏幕上是第 \(at) 版，点发送：\(typing)", "刚打完就点：\(early)", "换进来后画面变了：\(after != held)", "再点：\(then)")
            d.close()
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
