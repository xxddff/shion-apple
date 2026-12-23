// 用户和 Shion 改同一份文字。她的改动都写成“找到这一句，换成那一句”，对不上就停。
// 位置一律按 UTF-16 数，和 NSTextView、JS 一致。
import Foundation

public struct Change: Equatable, Sendable {
    public var id: String, find: String, with: String
    public init(_ id: String, find: String, with: String) { self.id = id; self.find = find; self.with = with }
}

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

/// 她改过的一处：现在在哪、原来是什么、她写成了什么、用户后来碰过没有。
public struct Piece: Equatable, Sendable {
    public var id: String
    public var range: NSRange
    public let before: String, after: String
    public var touched = false
    public init(id: String, range: NSRange, before: String, after: String) { self.id = id; self.range = range; self.before = before; self.after = after }
}

public enum Undone: Equatable, Sendable {
    case reverted
    case bothKept(now: String, before: String)   // 用户后来也改了这一处：两份都留着，让用户挑
    case unknown
}

public struct Draft: Equatable, Sendable {
    public private(set) var text: String
    /// 按文中先后排。两处都只剩一个位置（她只删没加）又紧挨着时，全靠这个次序，退回才不会颠倒。
    public private(set) var pieces: [Piece] = []
    public init(_ text: String) { self.text = text }

    /// 她改一处。
    @discardableResult
    public mutating func apply(_ change: Change) -> Result<NSRange, Refusal> {
        locate(change.find, in: text).map { found in
            let core = trimmed(found, from: change.find, to: change.with)
            let slot = (pieces.lastIndex { NSMaxRange($0.range) <= core.range.location } ?? -1) + 1
            replace(core.range, with: core.new)
            let range = NSRange(location: core.range.location, length: core.new.utf16.count)
            pieces.insert(Piece(id: change.id, range: range, before: core.old, after: core.new), at: slot)
            return range
        }
    }

    /// 用户改了一处（打字、删除、粘贴都算）。
    public mutating func userReplaced(_ range: NSRange, with new: String) { replace(range, with: new) }

    /// 只退她这一处。
    public mutating func takeBack(_ id: String) -> Undone {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return .unknown }
        let piece = pieces[i]
        if piece.touched { return .bothKept(now: (text as NSString).substring(with: piece.range), before: piece.before) }
        pieces.remove(at: i)
        replace(piece.range, with: piece.before, slot: i)
        return .reverted
    }

    /// 用户看过两份，挑好了。
    public mutating func settle(_ id: String, with chosen: String) {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return }
        let range = pieces.remove(at: i).range
        replace(range, with: chosen, slot: i)
    }

    /// slot：这次换的是原来排在第几的那一处。它前面的都在左边，后面的都在右边，同一个位置也不混。
    private mutating func replace(_ range: NSRange, with new: String, slot: Int? = nil) {
        text = (text as NSString).replacingCharacters(in: range, with: new)
        for i in pieces.indices {
            pieces[i] = shifted(pieces[i], by: range, newLength: new.utf16.count, onTheRight: slot.map { i >= $0 } ?? false)
        }
    }
}

/// 别处改了一段之后，她那一处挪到哪里；碰到了就标上。紧挨着边上打字不算碰到。
public func shifted(_ piece: Piece, by edit: NSRange, newLength: Int, onTheRight: Bool = false) -> Piece {
    var p = piece
    let delta = newLength - edit.length, start = p.range.location, end = NSMaxRange(p.range), editEnd = NSMaxRange(edit)
    let left = end <= edit.location, right = start >= editEnd
    if right && (onTheRight || !left) {
        p.range.location += delta
    } else if !left {
        p.touched = true                                            // 有重叠：连新写的一起圈进来
        let from = min(start, edit.location), to = max(end, editEnd) + delta
        p.range = NSRange(location: from, length: to - from)
    }
    return p
}
