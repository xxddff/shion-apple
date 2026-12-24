import Prose

/// 流式的规矩：每一步画出来的，都得是最后那棵树的开头。样子不许变，只许往后长。
extension [Prose.Block] {
    func isBeginning(of whole: Self) -> Bool {
        guard let last, count <= whole.count, dropLast().elementsEqual(whole.prefix(count - 1)) else { return isEmpty }
        return switch (last, whole[count - 1]) {
        case (.heading(let level, let a), .heading(let same, let b)): level == same && a.isBeginning(of: b)
        case (.paragraph(let a), .paragraph(let b)): a.isBeginning(of: b)
        case (.code(let language, let a, let closed), .code(let same, let b, _)): language == same && (closed ? a == b : b.hasPrefix(a))
        case (.math(let a, let closed), .math(let b, _)): closed ? a == b : b.hasPrefix(a)
        case (.quote(let a), .quote(let b)): a.isBeginning(of: b)
        case (.list(let start, let a), .list(let same, let b)): start == same && a.isBeginning(of: b)
        case (.table(let a), .table(let b)): a.columns == b.columns && a.header == b.header && a.rows.isBeginning(of: b.rows)
        case (let a, let b): a == b
        }
    }
}

extension [Prose.Item] {
    func isBeginning(of whole: Self) -> Bool {
        guard let last, count <= whole.count, dropLast().elementsEqual(whole.prefix(count - 1)) else { return isEmpty }
        // 勾选框和它后面的字一起出来，在那之前是空的一项
        return last.blocks.isEmpty || last.checked == whole[count - 1].checked && last.blocks.isBeginning(of: whole[count - 1].blocks)
    }
}

extension [[Prose.Table.Cell]] {
    func isBeginning(of whole: Self) -> Bool {
        guard let last, count <= whole.count, dropLast().elementsEqual(whole.prefix(count - 1)) else { return isEmpty }
        // 后面几格还没来的是空的
        guard let filled = last.lastIndex(where: { !$0.isEmpty }) else { return true }
        return last[..<filled] == whole[count - 1][..<filled] && last[filled].isBeginning(of: whole[count - 1][filled])
    }
}

extension [Prose.Inline] {
    func isBeginning(of whole: Self) -> Bool {
        guard let last, count <= whole.count, dropLast().elementsEqual(whole.prefix(count - 1)) else { return isEmpty }
        return switch (last, whole[count - 1]) {
        case (.text(let a), .text(let b)), (.code(let a), .code(let b)): b.hasPrefix(a)
        case (.strong(let a), .strong(let b)), (.emphasis(let a), .emphasis(let b)), (.strikethrough(let a), .strikethrough(let b)): a.isBeginning(of: b)
        case (.link(let a, let url, let title), .link(let b, let whole, let wholeTitle)), (.image(let a, let url, let title), .image(let b, let whole, let wholeTitle)):
            url == nil ? a.isBeginning(of: b) : a == b && url == whole && title == wholeTitle
        case (let a, let b): a == b
        }
    }
}
