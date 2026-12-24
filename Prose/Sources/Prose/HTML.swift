import Foundation

extension Prose {
    /// 复制回答时带格式的那一份，贴进 Word、邮件、备忘录用。
    ///
    /// 外面的图换成链接：图贴进邮件，收信的人一打开就去对方服务器上取，等于告诉对方看过了。
    public static func html(_ blocks: [Block]) -> String {
        // 不写明编码，苹果自己的 App 会把中文读成乱码
        "<meta charset=\"utf-8\">" + HTML.blocks(blocks)
    }

    /// 能放心打开的网址，只有 http、https、mailto。本机文件、相对路径、别的 App 的协议都给空的。
    public static func address(_ url: String) -> URL? {
        guard let url = URL(string: url), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}

private enum HTML {
    static func blocks(_ blocks: some Sequence<Prose.Block>) -> String { blocks.map(block).joined() }

    private static func block(_ block: Prose.Block) -> String {
        switch block {
        case .heading(let level, let line): "<h\(level)>\(inlines(line))</h\(level)>"
        case .paragraph(let line): "<p>\(inlines(line))</p>"
        case .code(_, let code, _): "<pre><code>\(escape(code))</code></pre>"
        case .quote(let blocks): "<blockquote>\(self.blocks(blocks))</blockquote>"
        case .list(nil, let items): "<ul>\(items.map(item).joined())</ul>"
        case .list(let start?, let items): "<ol start=\"\(start)\">\(items.map(item).joined())</ol>"
        case .table(let table): self.table(table)
        case .math(let tex, _): "<p>$$\(escape(tex))$$</p>"
        case .rule: "<hr>"
        }
    }

    private static func item(_ item: Prose.Item) -> String {
        let mark = item.checked.map { $0 ? "☑ " : "☐ " } ?? ""
        // 第一段不套 <p>，不然圆点和字会分成两行
        guard case .paragraph(let line)? = item.blocks.first else { return "<li>\(mark)\(blocks(item.blocks))</li>" }
        return "<li>\(mark)\(inlines(line))\(blocks(item.blocks.dropFirst()))</li>"
    }

    private static func table(_ table: Prose.Table) -> String {
        func row(_ cells: [Prose.Table.Cell], _ tag: String) -> String {
            "<tr>" + zip(cells, table.columns).map { cell, side in
                "<\(tag) align=\"\(side == .center ? "center" : side == .trailing ? "right" : "left")\">\(inlines(cell))</\(tag)>"
            }.joined() + "</tr>"
        }
        // 不写边框，贴过去就没有线
        return "<table border=\"1\" cellspacing=\"0\" cellpadding=\"6\">" + row(table.header, "th") + table.rows.map { row($0, "td") }.joined() + "</table>"
    }

    private static func inlines(_ line: [Prose.Inline]) -> String {
        line.map { inline in
            switch inline {
            case .text(let text): escape(text)
            case .strong(let line): "<strong>\(inlines(line))</strong>"
            case .emphasis(let line): "<em>\(inlines(line))</em>"
            case .strikethrough(let line): "<s>\(inlines(line))</s>"
            case .code(let code): "<code>\(escape(code))</code>"
            case .link(let line, let url, _), .image(let line, let url, _): link(inlines(line), url)
            case .math(let tex): "$\(escape(tex))$"
            case .lineBreak: "<br>"
            }
        }.joined()
    }

    private static func link(_ text: String, _ url: String?) -> String {
        guard let url = url.flatMap(Prose.address) else { return text }
        return "<a href=\"\(escape(url.absoluteString))\">\(text.isEmpty ? escape(url.absoluteString) : text)</a>"
    }

    private static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}
