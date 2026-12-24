import Foundation

extension Prose {
    /// 复制回答时带格式的那一份，贴进备忘录、邮件、Word 用。
    ///
    /// 外面的图换成链接：图贴进邮件，收信的人一打开就去对方服务器上取，等于告诉对方看过了。
    /// labels 是小标的写法，比如 `["a": "[1]"]`。出处本身由调用者附在后面。
    public static func html(_ blocks: [Block], labels: [String: String] = [:]) -> String {
        // 不写明编码，苹果自己的 App 会把中文读成乱码
        "<meta charset=\"utf-8\">" + HTML(labels: labels).all(blocks)
    }

    /// 能放心打开的网址，只有 http、https、mailto。本机文件、相对路径、别的 App 的协议都给空的。
    public static func address(_ url: String) -> URL? {
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased() else { return nil }
        // `https:/设置` 这种没有主机的，贴进网页里会变成那个网站自己的地址
        return scheme == "mailto" || ["http", "https"].contains(scheme) && url.host()?.isEmpty == false ? url : nil
    }
}

private struct HTML {
    let labels: [String: String]
    private var out = ""
    /// 开着的几层列表怎么收尾，外面的在前。
    private var open: [String] = []
    /// 列表在半路上收掉过几次。
    private var breaks = 0

    init(labels: [String: String]) { self.labels = labels }

    func all(_ blocks: [Prose.Block]) -> String {
        var html = HTML(labels: labels)
        for block in blocks { html.block(block) }
        return html.out
    }

    private mutating func block(_ block: Prose.Block) {
        if case .list(let start, let items) = block { return list(start, items) }
        // 代码、表格放在列表里，苹果的 App 会给它们逐行编号。先把列表收掉，后面的接着往下编
        if !open.isEmpty {
            for tag in open.reversed() { out += "</li>" + tag }
            open = []
            breaks += 1
        }
        switch block {
        case .heading(let level, let line): out += "<h\(level)>\(inlines(line))</h\(level)>"
        case .paragraph(let line): out += "<p>\(inlines(line))</p>"
        case .code(_, let code, _): out += "<pre><code>\(escape(code))</code></pre>"
        case .quote(let blocks): out += "<blockquote>\(all(blocks))</blockquote>"
        case .table(let table): out += self.table(table)
        case .math(let tex, _): out += "<p>$$\(escape(tex))$$</p>"
        case .rule: out += "<hr>"
        case .list: break
        }
    }

    private mutating func list(_ start: Int?, _ items: [Prose.Item]) {
        /// 这层列表是第几次收掉以后开的。对不上，就是半路上被收掉了。
        var opened = -1
        for (i, item) in items.enumerated() {
            if opened != breaks {
                out += start.map { "<ol start=\"\($0 + i)\">" } ?? "<ul>"
                open.append(start == nil ? "</ul>" : "</ol>")
                opened = breaks
            }
            out += "<li>" + (item.checked.map { $0 ? "☑ " : "☐ " } ?? "")
            let paragraphs = item.blocks.count { if case .paragraph = $0 { true } else { false } }
            for block in item.blocks {
                if opened == breaks, paragraphs == 1, case .paragraph(let line) = block { out += inlines(line) }
                else if opened == breaks, case .paragraph(let line) = block { out += "<p>\(inlines(line))</p>" }
                else { self.block(block) }
            }
            if opened == breaks { out += "</li>" }
        }
        if opened == breaks { out += open.removeLast() }
    }

    private func table(_ table: Prose.Table) -> String {
        func row(_ cells: [Prose.Table.Cell], _ tag: String) -> String {
            "<tr>" + zip(cells, table.columns).map { cell, side in
                "<\(tag) align=\"\(side == .center ? "center" : side == .trailing ? "right" : "left")\">\(inlines(cell))</\(tag)>"
            }.joined() + "</tr>"
        }
        // 不写边框，贴过去就没有线
        return "<table border=\"1\" cellspacing=\"0\" cellpadding=\"6\">" + row(table.header, "th") + table.rows.map { row($0, "td") }.joined() + "</table>"
    }

    /// inLink：已经在链接里了，里面的图和网址只留字。
    private func inlines(_ line: [Prose.Inline], inLink: Bool = false) -> String {
        line.map { inline in
            switch inline {
            case .text(let text): escape(text)
            case .strong(let line): "<strong>\(inlines(line, inLink: inLink))</strong>"
            case .emphasis(let line): "<em>\(inlines(line, inLink: inLink))</em>"
            case .strikethrough(let line): "<s>\(inlines(line, inLink: inLink))</s>"
            case .code(let code): "<code>\(escape(code))</code>"
            case .link(let line, let url, _), .image(let line, let url, _): link(line, inLink ? nil : url) ?? inlines(line, inLink: inLink)
            case .math(let tex): "$\(escape(tex))$"
            case .cite(let mark): labels[mark].map { "<sup>\(escape($0))</sup>" } ?? ""
            case .lineBreak: "<br>"
            }
        }.joined()
    }

    private func link(_ line: [Prose.Inline], _ url: String?) -> String? {
        guard let url = url.flatMap(Prose.address) else { return nil }
        let address = escape(url.absoluteString), text = inlines(line, inLink: true)
        return "<a href=\"\(address)\">\(text.isEmpty ? address : text)</a>"
    }

    private func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}
