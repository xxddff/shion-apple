import Prose

extension [Prose.Block] {
    /// 树里所有的字，按次序连起来。网址、语言、勾也算。
    var words: String {
        map { block in
            switch block {
            case .heading(_, let line), .paragraph(let line): line.words + "\n"
            case .code(let language, let code, _): (language ?? "") + "\n" + code + "\n"
            case .quote(let blocks): blocks.words
            case .list(_, let items): items.map { ($0.checked == true ? "x" : "") + $0.blocks.words }.joined()
            case .table(let table): ([table.header] + table.rows).joined().map { $0.words + "\n" }.joined()
            case .math(let tex, _): tex + "\n"
            case .rule: ""
            }
        }.joined()
    }
}

extension [Prose.Inline] {
    var words: String {
        map { inline in
            switch inline {
            case .text(let text), .code(let text), .math(let text): text
            case .strong(let line), .emphasis(let line), .strikethrough(let line): line.words
            // 直接写出来的网址，字和网址是同一个，只算一次
            case .link(let line, let url, let title):
                line.words + (line.count == 1 && line[0] == .text(line.words) && url?.hasSuffix(line.words) == true ? "" : url ?? "") + (title ?? "")
            case .image(let line, let url, let title): line.words + (url ?? "") + (title ?? "")
            case .lineBreak: "\n"
            case .cite(let mark): "[^\(mark)]"
            }
        }.joined()
    }
}

extension String {
    /// 去掉可能是标记的：半角符号、数字、空白、`<br>`。剩下的一个都不能少。
    var letters: String { String(String.UnicodeScalarView(replacing(/<br ?\/?>/, with: "").unicodeScalars.filter { !$0.isASCII || $0.properties.isAlphabetic })) }

    /// 按次序都能在 other 里找到，没有多出来的。空白不算。
    func isDrawn(from other: String) -> Bool {
        var rest = other.unicodeScalars[...]
        return unicodeScalars.allSatisfy { c in
            if c.properties.isWhitespace { return true }
            guard let i = rest.firstIndex(of: c) else { return false }
            rest = rest[rest.index(after: i)...]
            return true
        }
    }
}
