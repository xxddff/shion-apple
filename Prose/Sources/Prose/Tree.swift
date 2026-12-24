import Foundation
import Markdown

/// 把 swift-markdown 的树换成界面用的，顺手掀开遮住的。
enum Tree {
    static func blocks(_ parent: any Markup) -> [Prose.Block] {
        parent.children.flatMap { node -> [Prose.Block] in
            switch node {
            // 正文紧接着一行 `---`，多半是想画分割线。照规矩，已经画好的一段会突然变成大标题
            case let node as Heading where node.level == 2 && node.range.map { $0.lowerBound.line < $0.upperBound.line } == true: flow(node) + [.rule]
            case let node as Heading: [.heading(level: node.level, inlines(node))]
            case is Paragraph: flow(node)
            case let node as CodeBlock: [code(node)]
            case let node as BlockQuote: [.quote(blocks(node))]
            case let node as UnorderedList: [.list(start: nil, node.listItems.map(item))]
            case let node as OrderedList: [.list(start: Int(node.startIndex), node.listItems.map(item))]
            case let node as Table: [.table(table(node))]
            case is ThematicBreak: [.rule]
            // `<` 遮漏了才会有。format() 会把外面引用的 > 也带上
            case let node as HTMLBlock: [.paragraph([.text(Mask.lift(node.rawHTML))])]
            default: [.paragraph([.text(Mask.lift(node.format()))])]
            }
        }
    }

    private static func code(_ node: CodeBlock) -> Prose.Block {
        let language = Mask.lift(node.language ?? "").trimmingCharacters(in: .whitespaces), code = Mask.lift(node.code)
        return .code(language: language.isEmpty ? nil : language, code.hasSuffix("\n") ? String(code.dropLast()) : code,
                     closed: node.language?.unicodeScalars.contains(Mask.open) != true)
    }

    private static func item(_ node: ListItem) -> Prose.Item {
        Prose.Item(checked: node.checkbox.map { $0 == .checked }, blocks: blocks(node))
    }

    private static func table(_ node: Table) -> Prose.Table {
        Prose.Table(columns: node.columnAlignments.map { $0 == .center ? .center : $0 == .right ? .trailing : .leading },
                    header: node.head.cells.map { inlines($0) }, rows: node.body.rows.map { $0.cells.map { inlines($0) } })
    }

    private static func inlines(_ parent: any Markup, inLink: Bool = false) -> [Prose.Inline] {
        flow(parent, inLink: inLink).flatMap { block -> [Prose.Inline] in
            switch block { case .paragraph(let line): line; case .math(let tex, _): [.math(tex)]; default: [] }
        }
    }

    /// 一段行内的东西。块公式单独成块，前后的字各自成段。inLink：链接的字里写着网址，就不再是另一个链接。
    private static func flow(_ parent: any Markup, inLink: Bool = false) -> [Prose.Block] {
        var blocks: [Prose.Block] = [], line: [Prose.Inline] = [], text = ""
        func end() {
            // 一段的头尾不留空行。粗体里的留着，后面还有字
            if !(parent is any InlineMarkup) {
                while line.first == .lineBreak { line.removeFirst() }
                while line.last == .lineBreak { line.removeLast() }
            }
            if !line.isEmpty { blocks.append(.paragraph(line)); line = [] }
        }
        /// 遮住的公式、网址、小标或 `<br>`。
        func add(_ source: String, isOpen: Bool) {
            switch source.prefix(2) {
            case "$$", "\\[":
                end()
                blocks.append(.math(source.dropFirst(2).dropLast(isOpen ? 0 : 2).trimmingCharacters(in: .whitespacesAndNewlines), closed: !isOpen))
            case "<b", "<B": line.append(.lineBreak)
            case "[^": line.append(.cite(String(source.dropFirst(2).dropLast())))
            case "\\(": line.append(.math(source.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)))
            case let head where head.first == "$": line.append(.math(String(source.dropFirst().dropLast())))
            default:
                let url = source.hasPrefix("<") ? String(source.dropFirst().dropLast()) : source
                line.append(inLink ? .text(url) : .link([.text(url)], url: isOpen ? nil : url.hasPrefix("www.") ? "https://" + url : url, title: nil))
            }
        }
        func say() {
            for (i, part) in text.unicodeScalars.split(separator: Mask.start, omittingEmptySubsequences: false).enumerated() {
                let close = i > 0 ? part.firstIndex(of: Mask.end) : nil
                if let close { add(Mask.lift(String(part[..<close])), isOpen: part[..<close].contains(Mask.open)) }
                var rest = Mask.lift(String(part[(close ?? part.startIndex)...]))
                if line.isEmpty || line.last == .lineBreak { rest.trimPrefix(while: \.isWhitespace) }
                if !rest.isEmpty { line.append(.text(rest)) }
            }
            text = ""
        }
        for node in parent.children {
            // 库在符号那里会把一句话切成几截，攒齐了再说
            if let node = node as? Text { text += node.string; continue }
            say()
            switch node {
            // `<br>` 写在行尾的，已经换过了
            case is SoftBreak, is LineBreak: if line.last != .lineBreak { line.append(.lineBreak) }
            case let node as InlineCode: line.append(.code(Mask.lift(node.code)))
            case let node as Strong: line.append(.strong(inlines(node, inLink: inLink)))
            case let node as Emphasis: line.append(.emphasis(inlines(node, inLink: inLink)))
            case let node as Strikethrough: line.append(.strikethrough(inlines(node, inLink: inLink)))
            case let node as Link: line.append(.link(inlines(node, inLink: true), url: node.destination.map(Mask.lift), title: node.title.map(Mask.lift)))
            case let node as Image: line.append(.image(inlines(node, inLink: true), url: node.source.map(Mask.lift), title: node.title.map(Mask.lift)))
            case let node as InlineHTML: line.append(.text(Mask.lift(node.rawHTML)))
            default: line.append(.text(Mask.lift(node.format())))
            }
        }
        say()
        end()
        return blocks
    }
}
