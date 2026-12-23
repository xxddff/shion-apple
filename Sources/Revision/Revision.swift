// 用户和 Shion 改同一份文字。她的改动都写成“找到这一句，换成那一句”，对不上就停。
// 位置一律按 UTF-16 数，和 NSTextView、JS 一致。
import Foundation

public struct Change: Equatable, Sendable {
    public var id: String, find: String, with: String
    public init(_ id: String, find: String, with: String) { self.id = id; self.find = find; self.with = with }
}

public struct Edit: Equatable, Sendable { public var range: NSRange, new: String }

public enum Refusal: Error, Equatable, Sendable { case notFound, manyPlaces(Int) }

/// 在文字里找一句。要正好一处；找不到或者有好几处都不猜。
public func locate(_ find: String, in text: String) -> Result<NSRange, Refusal> {
    let all = text as NSString
    guard !find.isEmpty else { return .failure(.notFound) }
    var hits: [NSRange] = [], from = 0
    while from <= all.length {
        let r = all.range(of: find, options: .literal, range: NSRange(location: from, length: all.length - from))
        if r.location == NSNotFound { break }
        hits.append(r); from = r.location + 1
    }
    switch hits.count {
    case 0: return .failure(.notFound)
    case 1: return .success(hits[0])
    default: return .failure(.manyPlaces(hits.count))
    }
}

/// 只换真正不同的那一小段：掐掉两头一样的字，光标停在没变的字里就不会被挪走。
/// 按完整的字（字素）掐，不会把表情或带声调的字母切开。
public func trimmed(_ range: NSRange, from old: String, to new: String) -> (range: NSRange, old: String, new: String) {
    let a = Array(old), b = Array(new)
    var head = 0
    while head < min(a.count, b.count), Array(a[head].utf16) == Array(b[head].utf16) { head += 1 }
    var tail = 0
    while tail < min(a.count, b.count) - head, Array(a[a.count - 1 - tail].utf16) == Array(b[b.count - 1 - tail].utf16) { tail += 1 }
    let lead = String(a[..<head]).utf16.count
    let oldCore = String(a[head..<(a.count - tail)]), newCore = String(b[head..<(b.count - tail)])
    return (NSRange(location: range.location + lead, length: oldCore.utf16.count), oldCore, newCore)
}

/// 包住这一段的整句：到句号、问号、叹号或换行为止。
public func sentence(around r: NSRange, in text: String) -> NSRange {
    let all = Array(text.utf16), ends = Set("。！？!?\n".utf16)
    var from = r.location, to = NSMaxRange(r)
    while from > 0, !ends.contains(all[from - 1]) { from -= 1 }
    if !(to > from && ends.contains(all[to - 1])) { while to < all.count { to += 1; if ends.contains(all[to - 1]) { break } } }
    return NSRange(location: from, length: to - from)
}

/// 她改过的一处。
public struct Piece: Equatable, Sendable {
    public var id: String
    public var core: NSRange            // 真正换掉的那几个字现在在哪
    public let coreBefore: String       // 那几个字原来是什么
    public var scope: NSRange           // 那一整句现在在哪
    public let before: String           // 她动手之前，整句是什么样
    public var touched = false          // 用户后来碰过这一句
}

public enum Undone: Equatable, Sendable {
    case reverted(Edit)
    case bothKept(now: String, before: String)   // 用户后来也改了这一句：两份都留着，让用户挑
    case unknown
}

/// 记住她改过的几处在哪。只管位置，不碰文字，界面和测试用同一份。
public struct Ledger: Equatable, Sendable {
    /// 按文中先后排。两处都只剩一个位置（她只删没加）又紧挨着时，全靠这个次序，退回才不会颠倒。
    public private(set) var pieces: [Piece] = []
    public init() {}

    /// 她要改一处。对得上就记下来，返回该怎么换；调用的人照着换。
    public mutating func hers(_ change: Change, in text: String) -> Result<Edit, Refusal> {
        locate(change.find, in: text).map { found in
            let core = trimmed(found, from: change.find, to: change.with), all = text as NSString
            let whole = sentence(around: found, in: text)
            let edit = Edit(range: core.range, new: core.new)
            // 盖住了自己以前写的那几个字：并成一处，退回时回到她第一次动手之前。
            // 用户碰过的那处不并，用户改成的样子就是新的底稿。
            let covered = pieces.filter { overlaps($0.core, core.range) }
            let mine = covered.filter { !$0.touched }
            let union = mine.reduce(core.range) { NSUnionRange($0, $1.core) }
            func back(_ s: String, from origin: Int) -> String {
                mine.reversed().reduce(s) { ($0 as NSString).replacingCharacters(in: NSRange(location: $1.core.location - origin, length: $1.core.length), with: $1.coreBefore) }
            }
            let before = back(all.substring(with: union), from: union.location)
            let wide = mine.reduce(whole) { NSUnionRange($0, $1.scope) }, beforeAll = back(all.substring(with: wide), from: wide.location)
            pieces.removeAll { p in covered.contains { $0.id == p.id } }
            let place = (pieces.lastIndex { NSMaxRange($0.core) <= union.location } ?? -1) + 1, delta = core.new.utf16.count - core.range.length
            for i in pieces.indices { pieces[i] = slid(pieces[i], by: core.range, newLength: core.new.utf16.count, onTheRight: i >= place, byUser: false) }
            pieces.insert(Piece(id: change.id, core: NSRange(location: union.location, length: union.length + delta), coreBefore: before,
                                scope: NSRange(location: wide.location, length: wide.length + delta), before: beforeAll), at: place)
            return edit
        }
    }

    /// 用户改了一处（打字、删除、粘贴、撤销都算）。
    public mutating func users(_ range: NSRange, newLength: Int) {
        for i in pieces.indices { pieces[i] = slid(pieces[i], by: range, newLength: newLength, onTheRight: false, byUser: true) }
    }

    /// 只退她这一处。用户后来碰过同一句，就把两份都交出去，不动正文。
    public mutating func takeBack(_ id: String, in text: String) -> Undone {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return .unknown }
        let piece = pieces[i]
        if piece.touched { return .bothKept(now: (text as NSString).substring(with: piece.scope), before: piece.before) }
        pieces.remove(at: i)
        for k in pieces.indices { pieces[k] = slid(pieces[k], by: piece.core, newLength: piece.coreBefore.utf16.count, onTheRight: k >= i, byUser: false) }
        return .reverted(Edit(range: piece.core, new: piece.coreBefore))
    }

    /// 用户按撤销把她那处退掉了，或者自己改回了原样：不用再标。
    public mutating func forgetUndone(in text: String) {
        let all = text as NSString
        pieces.removeAll { $0.touched && NSMaxRange($0.scope) <= all.length && all.substring(with: $0.scope) == $0.before }
    }

    private func overlaps(_ a: NSRange, _ b: NSRange) -> Bool {
        if a.length == 0 { return b.location < a.location && a.location < NSMaxRange(b) }
        if b.length == 0 { return a.location < b.location && b.location < NSMaxRange(a) }
        return NSIntersectionRange(a, b).length > 0
    }

    private func slid(_ piece: Piece, by edit: NSRange, newLength: Int, onTheRight: Bool, byUser: Bool) -> Piece {
        var p = piece
        // 用户在这一句里面动过（不算紧挨着句子两头），这一句就算碰过
        if byUser, edit.length == 0 ? p.scope.location < edit.location && edit.location < NSMaxRange(p.scope) : NSIntersectionRange(edit, p.scope).length > 0 { p.touched = true }
        p.core = slid(p.core, by: edit, newLength: newLength, onTheRight: onTheRight)
        p.scope = slid(p.scope, by: edit, newLength: newLength, onTheRight: false)
        return p
    }
    /// 别处换了一段之后，这一段挪到哪里。重叠的，连新写的一起圈进来。
    private func slid(_ r: NSRange, by edit: NSRange, newLength: Int, onTheRight: Bool) -> NSRange {
        let delta = newLength - edit.length, start = r.location, end = NSMaxRange(r), editEnd = NSMaxRange(edit)
        let left = end <= edit.location, right = start >= editEnd
        if right && (onTheRight || !left) { return NSRange(location: start + delta, length: r.length) }
        if left { return r }
        let from = min(start, edit.location)
        return NSRange(location: from, length: max(end, editEnd) + delta - from)
    }
}

/// 文字加上那本账，纯 Swift，用来测规则。
public struct Draft: Equatable, Sendable {
    public private(set) var text: String
    public private(set) var ledger = Ledger()
    public var pieces: [Piece] { ledger.pieces }
    public init(_ text: String) { self.text = text }

    @discardableResult
    public mutating func apply(_ change: Change) -> Result<Edit, Refusal> {
        let r = ledger.hers(change, in: text)
        if case .success(let e) = r { put(e) }
        return r
    }
    public mutating func userReplaced(_ range: NSRange, with new: String) {
        ledger.users(range, newLength: new.utf16.count); put(Edit(range: range, new: new))
    }
    public mutating func takeBack(_ id: String) -> Undone {
        let r = ledger.takeBack(id, in: text)
        if case .reverted(let e) = r { put(e) }
        return r
    }
    private mutating func put(_ e: Edit) { text = (text as NSString).replacingCharacters(in: e.range, with: e.new) }
}
