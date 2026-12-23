#if os(macOS)
import AppKit
import XCTest
@testable import Pane
import Revision
import Trap

enum Kit: String, CaseIterable, CustomStringConvertible { case one = "TextKit 1", two = "TextKit 2"; var description: String { rawValue } }
enum Route: String, CaseIterable, CustomStringConvertible {
    case storage = "直接改 textStorage", proper = "走 shouldChangeText", silent = "走 shouldChangeText 但不登记撤销"
    var description: String { rawValue }
}
let nowhere = NSRange(location: NSNotFound, length: 0)

/// 观察到什么就记什么，写进文件，免得和测试框架自己的输出搅在一起。
func obs(_ parts: Any?...) {
    let line = parts.map { $0.map { "\($0)" } ?? "没有异常" }.joined(separator: " | ").replacingOccurrences(of: "\n", with: "⏎") + "\n"
    guard let path = ProcessInfo.processInfo.environment["OBS_FILE"] else { print(line, terminator: ""); return }
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    guard let file = FileHandle(forWritingAtPath: path) else { return }
    file.seekToEndOfFile(); file.write(Data(line.utf8)); file.closeFile()
}

/// 看 AppKit 会不会自己去叫输入法“别拼了”。
final class Spy: NSTextInputContext {
    var discarded = 0
    override func discardMarkedText() { discarded += 1; super.discardMarkedText() }
}

/// 照原样记下输入法几个入口被调用的先后，和那一刻还在不在拼字。
final class Editor: NSTextView {
    var log: [String] = []
    private(set) lazy var spy = Spy(client: self)
    override var inputContext: NSTextInputContext? { spy }
    private func note(_ what: String) { log.append(what + (hasMarkedText() ? "·还在拼" : "·没在拼")) }
    override func insertText(_ string: Any, replacementRange: NSRange) { super.insertText(string, replacementRange: replacementRange); note("insertText") }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange); note("setMarkedText")
    }
    override func unmarkText() { super.unmarkText(); note("unmarkText") }
    override func didChangeText() { super.didChangeText(); note("didChangeText") }
    var asked = 0
    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool { asked += 1; return super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings) }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); note("resignFirstResponder"); return ok }
}

/// 窗格本身，另外数一数系统有没有叫输入法放弃。
final class WatchedBody: MailBody {
    private(set) lazy var spy = Spy(client: self)
    override var inputContext: NSTextInputContext? { spy }
}

@MainActor final class Keeper: NSObject, NSTextViewDelegate {
    let undo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { undo }
}

@MainActor final class Desk<V: NSTextView> {
    let kit: Kit, view: V, window: NSWindow, scroll: NSScrollView, keeper = Keeper()
    private let storage: NSTextStorage?
    var undo: UndoManager { keeper.undo }

    init(_ kit: Kit, height: CGFloat = 320, one: (NSRect, NSTextContainer) -> V, two: () -> V) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 480, height: height)
        let made: V, kept: NSTextStorage?
        switch kit {
        case .one:
            let storage = NSTextStorage(), manager = NSLayoutManager()
            let box = NSTextContainer(size: NSSize(width: 480, height: CGFloat.greatestFiniteMagnitude))
            storage.addLayoutManager(manager)
            manager.addTextContainer(box)
            made = one(frame, box); kept = storage
        case .two: made = two(); made.frame = frame; kept = nil
        }
        made.isRichText = false
        made.allowsUndo = true
        made.font = .systemFont(ofSize: 15)
        made.isVerticallyResizable = true
        made.isHorizontallyResizable = false
        made.minSize = NSSize(width: 0, height: height)
        made.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        made.autoresizingMask = [.width]
        made.textContainer?.widthTracksTextView = true
        made.isAutomaticQuoteSubstitutionEnabled = false
        made.isAutomaticDashSubstitutionEnabled = false
        made.isAutomaticTextReplacementEnabled = false
        made.isAutomaticSpellingCorrectionEnabled = false
        made.isContinuousSpellCheckingEnabled = false
        made.inlinePredictionType = .no
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.documentView = made
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        self.kit = kit; view = made; storage = kept; self.scroll = scroll; self.window = window
        view.delegate = keeper
        window.orderFrontRegardless()
        window.makeFirstResponder(view)
    }

    func close() {
        XCTAssertEqual(view.textLayoutManager != nil, kit == .two, "中途换了 TextKit")
        window.orderOut(nil); window.close()
    }

    func tick(_ t: TimeInterval = 0.02) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }
    func range(_ s: String) -> NSRange { (view.string as NSString).range(of: s) }
    func caret(after s: String) { view.setSelectedRange(NSRange(location: NSMaxRange(range(s)), length: 0)) }
    func type(_ s: String) { for c in s { view.insertText(String(c), replacementRange: nowhere); tick() } }
    /// 和真的输入法一样，拼音带下划线，光标在末尾。
    func compose(_ s: String) {
        let marked = NSAttributedString(string: s, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue, .markedClauseSegment: 0])
        view.setMarkedText(marked, selectedRange: NSRange(location: s.utf16.count, length: 0), replacementRange: nowhere)
    }
    func commit(_ s: String) { view.insertText(s, replacementRange: nowhere) }

    func edit(_ range: NSRange, _ new: String, _ route: Route) {
        guard let storage = view.textStorage else { return XCTFail("没有 textStorage") }
        switch route {
        case .storage:
            storage.beginEditing(); storage.replaceCharacters(in: range, with: new); storage.endEditing()
        case .proper, .silent:
            if route == .silent { undo.disableUndoRegistration() }
            if view.shouldChangeText(in: range, replacementString: new) {
                storage.replaceCharacters(in: range, with: new)
                view.didChangeText()
            }
            if route == .silent { undo.enableUndoRegistration() }
        }
    }

    var look: String {
        let at = NSStringFromRange(view.selectedRange())
        guard view.hasMarkedText() else { return "没在拼，光标\(at)" }
        let r = view.markedRange(), all = view.string as NSString
        return "拼着「\(NSMaxRange(r) <= all.length ? all.substring(with: r) : "越界")」\(NSStringFromRange(r))，光标\(at)"
    }

    /// 一直按撤销，每一步记下名字、有没有抛异常、文字变成什么。
    func undoAll(_ most: Int = 6) -> [(name: String, thrown: String?, text: String)] {
        var steps: [(String, String?, String)] = []
        while undo.canUndo, steps.count < most {
            let name = undo.undoActionName
            let thrown = TrapRun { undo.undo() }
            tick()
            steps.append((name, thrown, view.string))
            if thrown != nil { break }
        }
        return steps
    }
}

@MainActor func raw(_ kit: Kit, _ text: String, height: CGFloat = 320) -> Desk<Editor> {
    let d = Desk<Editor>(kit, height: height, one: { Editor(frame: $0, textContainer: $1) }, two: { Editor(usingTextLayoutManager: true) })
    d.view.string = text; d.undo.removeAllActions(); d.tick()
    return d
}
@MainActor func mail(_ kit: Kit, _ text: String, revision: Int = 1, height: CGFloat = 320) -> Desk<WatchedBody> {
    let d = Desk<WatchedBody>(kit, height: height, one: { WatchedBody(frame: $0, textContainer: $1) }, two: { WatchedBody(usingTextLayoutManager: true) })
    d.view.begin(text, revision: revision); d.undo.removeAllActions(); d.tick()
    return d
}
#endif
