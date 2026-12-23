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

/// 她改过的一处。一句话算一处：同一句她改了几次、几个地方，退回去就一起回到她动手之前。
public struct Piece: Equatable, Sendable {
    public var id: String
    public var scope: NSRange       // 那一句现在在哪
    public let before: String       // 她动手之前是什么样
    public let after: String        // 她改完是什么样
    /// 真正不一样的那几个字，用来标底色；退回也只换这几个字，光标少受打扰。
    public var core: (range: NSRange, old: String, new: String) { trimmed(scope, from: after, to: before) }
    /// 用户后来碰过没有：直接拿现在的字比，不靠记。拼了一半又取消的不算碰过。
    public func untouched(in text: String) -> Bool { NSMaxRange(scope) <= text.utf16.count && Array((text as NSString).substring(with: scope).utf16) == Array(after.utf16) }
}

public enum Undone: Equatable, Sendable {
    case reverted(Edit)
    case bothKept(now: String, before: String)   // 用户后来也改了这一句：两份都留着，让用户挑
    case unknown
}

/// 记住她改过的几处在哪。只管位置，不碰文字，界面和测试用同一份。
public struct Ledger: Equatable, Sendable {
    /// 按文中先后排。两句都被她整句删掉、又紧挨着时，全靠这个次序，退回才不会颠倒。
    public private(set) var pieces: [Piece] = []
    public init() {}

    /// 她要改一处。对得上就记下来，返回该怎么换；调用的人照着换。
    public mutating func hers(_ change: Change, in text: String) -> Result<Edit, Refusal> {
        locate(change.find, in: text).map { found in
            let core = trimmed(found, from: change.find, to: change.with), all = text as NSString
            let whole = sentence(around: found, in: text), delta = core.new.utf16.count - core.range.length
            // 整句删空的那处，如果现在落在这一句中间（用户把两句并成了一句），也算同一句
            let joined = pieces.filter { NSIntersectionRange($0.scope, whole).length > 0 || ($0.scope.length == 0 && whole.location < $0.scope.location && $0.scope.location < NSMaxRange(whole)) }
            let wide = joined.reduce(whole) { NSUnionRange($0, $1.scope) }
            // 同一句里她以前改的，用户没碰过就算回她动手之前；碰过的，用户改成的样子就是新的底稿
            let before = joined.reversed().filter { $0.untouched(in: text) }.reduce(all.substring(with: wide)) {
                ($0 as NSString).replacingCharacters(in: NSRange(location: $1.scope.location - wide.location, length: $1.scope.length), with: $1.before)
            }
            let after = (all.substring(with: wide) as NSString).replacingCharacters(in: NSRange(location: core.range.location - wide.location, length: core.range.length), with: core.new)
            pieces.removeAll { p in joined.contains { $0.id == p.id } }
            let place = (pieces.lastIndex { NSMaxRange($0.scope) <= wide.location } ?? -1) + 1
            slide(by: core.range, newLength: core.new.utf16.count, right: place)
            pieces.insert(Piece(id: change.id, scope: NSRange(location: wide.location, length: wide.length + delta), before: before, after: after), at: place)
            return Edit(range: core.range, new: core.new)
        }
    }

    /// 用户改了一处（打字、删除、粘贴、撤销都算）。范围要准：多报了，别的句子会被当成碰过。
    public mutating func users(_ range: NSRange, newLength: Int) { slide(by: range, newLength: newLength, right: nil) }

    /// 只退她这一处。用户后来碰过同一句，就把两份都交出去，不动正文。
    public mutating func takeBack(_ id: String, in text: String) -> Undone {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return .unknown }
        let piece = pieces[i]
        guard piece.untouched(in: text) else { return .bothKept(now: (text as NSString).substring(with: piece.scope), before: piece.before) }
        pieces.remove(at: i)
        let core = piece.core
        slide(by: core.range, newLength: core.new.utf16.count, right: i)
        return .reverted(Edit(range: core.range, new: core.new))
    }

    /// 用户按撤销把她那处退掉了，或者自己改回了原样：不用再标。
    public mutating func forgetUndone(in text: String) {
        let all = text as NSString
        pieces.removeAll { $0.after != $0.before && NSMaxRange($0.scope) <= all.length && all.substring(with: $0.scope) == $0.before }
    }

    /// right：从第几处起都算在右边，前面的都算在左边。用户改的时候不给，紧挨着的留在左边。
    private mutating func slide(by edit: NSRange, newLength: Int, right place: Int?) {
        let delta = newLength - edit.length, editEnd = NSMaxRange(edit)
        for i in pieces.indices {
            let r = pieces[i].scope, end = NSMaxRange(r), left = end <= edit.location, right = r.location >= editEnd
            if right, !left || place.map({ i >= $0 }) == true { pieces[i].scope.location += delta }
            else if !left {                                         // 有重叠：连新写的一起圈进来
                let from = min(r.location, edit.location)
                pieces[i].scope = NSRange(location: from, length: max(end, editEnd) + delta - from)
            }
        }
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
