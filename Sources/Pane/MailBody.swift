#if os(macOS)
import AppKit
import Revision

/// 写信窗格的正文，用户和 Shion 改同一份。
/// 她的改动先排队；输入法还在拼字时一个字不动，拼完（或取消、或点到别处）再换进来。
public final class MailBody: NSTextView {
    public struct Incoming: Equatable, Sendable {
        public var revision: Int, change: Change
        public init(_ revision: Int, _ change: Change) { self.revision = revision; self.change = change }
    }
    public enum Send: Equatable, Sendable { case go(revision: Int, text: String), stillTyping, lookFirst }

    /// 屏幕上这一版。只有真的换进这个视图之后才往前走。
    public private(set) var shown = 0
    public private(set) var waiting: [Incoming] = []
    public private(set) var refused: [Incoming] = []
    public private(set) var pieces: [Piece] = []
    public var keepsPlace = true
    private var scheduled = false
    private var slot: Int?

    public func begin(_ text: String, revision: Int) {
        string = text
        shown = revision
        NotificationCenter.default.addObserver(self, selector: #selector(stored(_:)), name: NSTextStorage.didProcessEditingNotification, object: textStorage)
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
        let ok = super.resignFirstResponder(); settleSoon(); return ok
    }

    private func apply(_ one: Incoming) {
        guard case .success(let found) = locate(one.change.find, in: string) else { refused.append(one); return }
        let core = trimmed(found, from: one.change.find, to: one.change.with)
        let place = (pieces.lastIndex { NSMaxRange($0.range) <= core.range.location } ?? -1) + 1
        swap(core.range, with: core.new, name: "Shion 的修改")
        pieces.insert(Piece(id: one.change.id, range: NSRange(location: core.range.location, length: core.new.utf16.count), before: core.old, after: core.new), at: place)
        paint()
        displayIfNeeded()
        shown = one.revision
    }

    /// 只退她这一处。用户后来碰过，就两份都交出去，正文不动。
    public func takeBack(_ id: String) -> Undone {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return .unknown }
        let piece = pieces[i]
        if piece.touched { return .bothKept(now: (string as NSString).substring(with: piece.range), before: piece.before) }
        pieces.remove(at: i)
        slot = i; defer { slot = nil }
        swap(piece.range, with: piece.before, name: "退回 Shion 的修改")
        paint()
        return .reverted
    }

    /// 程序改字的唯一入口：登记撤销，不和用户打的字并成一步，光标和看到的位置都不动。
    private func swap(_ range: NSRange, with new: String, name: String) {
        let selections = selectedRanges.map(\.rangeValue), anchor = keepsPlace ? anchorOnScreen() : nil
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: new) else { return }
        textStorage?.replaceCharacters(in: range, with: new)
        didChangeText()
        undoManager?.setActionName(name)
        breakUndoCoalescing()
        selectedRanges = selections.map { NSValue(range: moved($0, by: range, newLength: new.utf16.count)) }
        if let anchor { putBack(anchor, after: range, newLength: new.utf16.count) }
    }

    // MARK: 发送

    public func pressSend() -> Send {
        if hasMarkedText() { return .stillTyping }
        if !waiting.isEmpty || !refused.isEmpty { settle(); return .lookFirst }
        return .go(revision: shown, text: string)
    }

    // MARK: 记住她改过的几处

    @objc private func stored(_ note: Notification) {
        guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else { return }
        let new = storage.editedRange, old = NSRange(location: new.location, length: new.length - storage.changeInLength)
        for i in pieces.indices { pieces[i] = shifted(pieces[i], by: old, newLength: new.length, onTheRight: slot.map { i >= $0 } ?? false) }
    }

    /// 用户按撤销把她那处退掉了：文字已经和原来一样，不用再标。
    public func forgetUndone() {
        let all = string as NSString
        pieces.removeAll { $0.touched && NSMaxRange($0.range) <= all.length && all.substring(with: $0.range) == $0.before }
        paint()
    }

    public static let mark = NSColor(srgbRed: 0.86, green: 0.93, blue: 0.89, alpha: 1)
    /// 底色画在排版层，不写进文字里：用户接着打的字不会跟着变色，也不占撤销。
    private func paint() {
        if let modern = textLayoutManager, let content = modern.textContentManager {
            modern.removeRenderingAttribute(.backgroundColor, for: content.documentRange)
            for p in pieces {
                guard let from = content.location(content.documentRange.location, offsetBy: p.range.location),
                      let to = content.location(from, offsetBy: p.range.length), let r = NSTextRange(location: from, end: to) else { continue }
                modern.addRenderingAttribute(.backgroundColor, value: Self.mark, for: r)
            }
        } else if let manager = layoutManager {
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (string as NSString).length))
            for p in pieces { manager.addTemporaryAttribute(.backgroundColor, value: Self.mark, forCharacterRange: p.range) }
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
