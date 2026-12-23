#if os(macOS)
import AppKit
import Revision

/// 写信窗格的正文，用户和 Shion 改同一份。
/// 她的改动先排队；输入法还在拼字时一个字不动，拼完（或取消、或点到别处）再换进来。
open class MailBody: NSTextView {
    public struct Incoming: Equatable, Sendable {
        public var revision: Int, change: Change
        public init(_ revision: Int, _ change: Change) { self.revision = revision; self.change = change }
    }
    public enum Send: Equatable, Sendable { case go(revision: Int, text: String), stillTyping, lookFirst }

    /// 屏幕上这一版。只有真的换进这个视图之后才往前走。
    public private(set) var shown = 0
    public private(set) var waiting: [Incoming] = []
    public private(set) var refused: [Incoming] = []
    public var pieces: [Piece] { ledger.pieces }
    public var keepsPlace = true
    private var scheduled = false
    /// AppKit 报的范围和实际改动对不上的那几次。照着报的范围在旁边另改一份，和真的比出来的。
    public private(set) var surprises: [String] = []
    private var mirror = ""
    private var coming: [(NSRange, String)] = []
    private var ledger = Ledger()
    private var byShion = false

    public func begin(_ text: String, revision: Int) {
        string = text
        shown = revision
        mirror = text
    }

    // MARK: 她的改动

    public func receive(_ one: Incoming) {
        waiting.append(one)
        settle()
    }

    private func settle() {
        while !hasMarkedText(), !waiting.isEmpty { apply(waiting.removeFirst()) }
    }

    /// 输入法的每个入口后面都来看一眼。放到这一轮事件之后再动手：
    /// 有的输入法会在同一轮里提交上一个词，马上又开始拼下一个。
    private func settleSoon() {
        guard !waiting.isEmpty, !scheduled else { return }
        scheduled = true
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduled = false
                self?.settle()
            }
        }
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange); settleSoon()
    }
    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange); settleSoon()
    }
    public override func unmarkText() { super.unmarkText(); settleSoon() }
    public override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.finishIfLeft() } } }
        return ok
    }
    /// 点到别处时，真的输入法应该会自己收尾。等一轮还没收，就由我们就地收下，免得她的改动一直等着。
    private func finishIfLeft() {
        if hasMarkedText(), window?.firstResponder !== self { inputContext?.discardMarkedText(); unmarkText() }
        settle()
    }

    private func apply(_ one: Incoming) {
        var next = ledger
        guard case .success(let edit) = next.hers(one.change, in: string) else { refused.append(one); return }
        guard put(edit, name: "Shion 的修改") else { return }
        ledger = next
        paint()
        displayIfNeeded()
        shown = one.revision
    }

    /// 只退她这一处。用户后来碰过同一句，就两份都交出去，正文不动。正在拼字时返回 nil，按钮这时不能点。
    public func takeBack(_ id: String) -> Undone? {
        guard !hasMarkedText() else { return nil }
        var next = ledger
        let result = next.takeBack(id, in: string)
        if case .reverted(let edit) = result {
            guard put(edit, name: "退回 Shion 的修改") else { return nil }
            ledger = next
            paint()
        }
        return result
    }

    /// 程序改字的唯一入口：拼字时绝不动；登记撤销，不和用户打的字并成一步；光标和看到的位置都不动。
    private func put(_ edit: Edit, name: String) -> Bool {
        guard !hasMarkedText() else { return false }
        let selections = selectedRanges.map(\.rangeValue), anchor = keepsPlace ? anchorOnScreen() : nil, length = edit.new.utf16.count
        byShion = true; defer { byShion = false }
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.range, replacementString: edit.new) else { return false }
        textStorage?.replaceCharacters(in: edit.range, with: edit.new)
        didChangeText()
        undoManager?.setActionName(name)
        breakUndoCoalescing()
        selectedRanges = selections.map { NSValue(range: moved($0, by: edit.range, newLength: length)) }
        if let anchor { putBack(anchor, after: edit.range, newLength: length) }
        return true
    }

    // MARK: 发送

    public func pressSend() -> Send {
        if hasMarkedText() { return .stillTyping }
        if !waiting.isEmpty || !refused.isEmpty { settle(); return .lookFirst }
        return .go(revision: shown, text: string)
    }

    // MARK: 记住她改过的几处

    /// 用户每改一处，AppKit 都先来问，带着准确的范围。记账用这个；文字存储事后报的常常是整段，会把旁边的句子也算进去。
    public override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ok = super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
        if ok, let new = replacementStrings, new.count == ranges.count {
            coming = zip(ranges.map(\.rangeValue), new).sorted { $0.0.location > $1.0.location }
        }
        return ok
    }
    public override func didChangeText() {
        let was = mirror
        for (range, new) in coming where NSMaxRange(range) <= (mirror as NSString).length {
            mirror = (mirror as NSString).replacingCharacters(in: range, with: new)
        }
        if mirror == string {
            if !byShion { for (range, new) in coming { ledger.users(range, newLength: new.utf16.count) } }
        } else {
            // 报的范围和真的对不上（有的撤销会这样）：拿前后两份文字比出到底改了哪里
            let real = trimmed(NSRange(location: 0, length: was.utf16.count), from: was, to: string)
            surprises.append("报的 \(coming.map { "\(NSStringFromRange($0.0))→「\($0.1)」" })，实际 \(NSStringFromRange(real.range))→「\(real.new)」")
            if !byShion { ledger.users(real.range, newLength: real.new.utf16.count) }
            mirror = string
        }
        coming = []
        super.didChangeText()
    }

    /// 用户按撤销把她那处退掉了：整句已经和原来一样，不用再标。
    public func forgetUndone() { ledger.forgetUndone(in: string); paint() }

    public static let mark = NSColor(srgbRed: 0.86, green: 0.93, blue: 0.89, alpha: 1)
    /// 底色画在排版层，不写进文字里：用户接着打的字不会跟着变色，也不占撤销。
    private func paint() {
        if let modern = textLayoutManager, let content = modern.textContentManager {
            modern.removeRenderingAttribute(.backgroundColor, for: content.documentRange)
            for p in pieces where p.untouched(in: string) {
                guard let from = content.location(content.documentRange.location, offsetBy: p.core.range.location),
                      let to = content.location(from, offsetBy: p.core.range.length), let r = NSTextRange(location: from, end: to) else { continue }
                modern.addRenderingAttribute(.backgroundColor, value: Self.mark, for: r)
            }
        } else if let manager = layoutManager {
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (string as NSString).length))
            for p in pieces where p.untouched(in: string) { manager.addTemporaryAttribute(.backgroundColor, value: Self.mark, forCharacterRange: p.core.range) }
        }
    }

    // MARK: 看到的位置

    /// 光标看得见就按光标那行，看不见就按屏幕上第一行。
    private func anchorOnScreen() -> (at: Int, y: CGFloat)? {
        guard enclosingScrollView != nil, window != nil else { return nil }
        let caret = selectedRange().location
        if let y = top(of: caret), visibleRect.minY <= y, y <= visibleRect.maxY { return (caret, y) }
        let first = characterIndexForInsertion(at: NSPoint(x: visibleRect.minX + 6, y: visibleRect.minY + 4))
        return top(of: first).map { (first, $0) }
    }
    private func putBack(_ anchor: (at: Int, y: CGFloat), after edit: NSRange, newLength: Int) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let at = moved(NSRange(location: anchor.at, length: 0), by: edit, newLength: newLength).location
        guard let y = top(of: at), abs(y - anchor.y) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + y - anchor.y))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }
    public func top(of index: Int) -> CGFloat? {
        guard let window else { return nil }
        let screen = firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
        guard screen.height > 0 else { return nil }
        return convert(window.convertFromScreen(screen), from: nil).minY
    }
}

/// 别处改了一段之后，光标或选区该在哪里。光标正好在插入点上时留在原地，新字排在它后面。
public func moved(_ r: NSRange, by edit: NSRange, newLength: Int) -> NSRange {
    func map(_ p: Int) -> Int {
        if p <= edit.location { return p }
        if p >= NSMaxRange(edit) { return p + newLength - edit.length }
        return edit.location + newLength
    }
    let from = map(r.location), to = map(NSMaxRange(r))
    return NSRange(location: from, length: max(0, to - from))
}
#endif
