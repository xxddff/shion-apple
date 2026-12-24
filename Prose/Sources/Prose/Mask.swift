/// 交给 swift-markdown 之前，先把它会弄坏、弄丢的地方遮住，解析完再掀开。
///
/// 遮住的字换成私用区末尾没人用的一段，库只当是普通的字。掀开时不管在哪里都照原样换回来，
/// 所以万一遮错了地方（比如缩进四格的代码里），内容也不会变。
///
/// 还在一段段来的时候，末尾也在这里收拾：看不出是什么的先不给，没收尾的替它收尾。
struct Mask {
    /// 垫在符号旁边的，掀开就没了。
    private static let pad: Unicode.Scalar = "\u{10FF80}"
    /// 一整个公式、网址、小标或 `<br>` 的两头。
    static let start: Unicode.Scalar = "\u{10FF81}", end: Unicode.Scalar = "\u{10FF82}"
    /// 没写完：代码、公式没收尾，或者网址没来齐。
    static let open: Unicode.Scalar = "\u{10FF83}"
    /// 跟在替它补上的收尾符号后面。库没用上那个符号的话，掀开时一起去掉。
    private static let patch: Unicode.Scalar = "\u{10FF84}"

    private static func hide(_ c: Unicode.Scalar) -> Unicode.Scalar { c.isASCII ? Unicode.Scalar(0x10FF00 + c.value)! : c }

    static func lift(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            if c < pad { out.append(c.value < 0x10FF00 ? c : Unicode.Scalar(c.value - 0x10FF00)!) }
            else if c == patch {
                if out.last == " " { out.removeLast() }
                if let mark = out.last, mark.isOne(of: "*_~`)") { while out.last == mark { out.removeLast() } }
            }
        }
        return String(out)
    }

    static func cover(_ markdown: String, finished: Bool, cites: Set<String> = []) -> String {
        var mask = Mask(markdown, finished: finished, cites: cites)
        return mask.cover()
    }

    /// 给每个小标编上号再解析一遍，画出来的才换。代码、网址里的 `[^a]` 本来就是普通的字。
    static func relabel(_ markdown: String, _ labels: [String: String]) -> String {
        let source = Array(markdown.unicodeScalars), at = source.indices.filter { source[$0] != "\r" }
        var mask = Mask(markdown, finished: true, cites: Set(labels.keys)), out = "", done = 0
        mask.isNumbered = true
        let shown = Set(Prose.marks(Prose.tree(mask.cover())))
        for (n, range) in mask.found.enumerated() where shown.contains("\(n)") {
            out.unicodeScalars += source[done..<at[range.lowerBound]]
            out += labels[mask.text(range)]!
            done = at[range.upperBound - 1] + 1
        }
        out.unicodeScalars += source[done...]
        return out
    }

    /// 原文，和看到了哪里。
    private var s: [Unicode.Scalar], i = 0
    private var out: [Unicode.Scalar] = []
    private let finished: Bool, cites: Set<String>
    /// 认出来的小标，在原文里的位置。isNumbered：遮住的不是原来的标记，是第几个。
    private var found: [Range<Int>] = [], isNumbered = false
    /// 这一行开头的引用、列表记号，在 out 里的位置。
    private var lead = 0..<0
    /// 还开着的列表，里面的字从第几格开始，在几层引用里。
    private var items: [(at: Int, quotes: Int)] = []
    /// 这一行的字在第几格，按最里面那层引用、列表该从第几格开始。
    private var column = 0, inner = 0
    /// 上一行是正文或者表格，在几层引用里。这一行可能接着它。
    private var isText = false, quotes = 0
    /// 这一段从 out 的哪里开始。强调不会跨出去。
    private var block = 0
    /// 正在一张几列的表里；这一行像是表头，分隔行还没到。
    private var columns = 0, isHead = false

    private init(_ markdown: String, finished: Bool, cites: Set<String>) {
        // 遮住用的那些字，原文里真有的先换掉，不然分不清
        s = markdown.unicodeScalars.filter { $0 != "\r" }.map { $0.value == 0 || $0.value >= 0x10FF00 ? "\u{FFFD}" : $0 }
        self.finished = finished; self.cites = cites
    }

    private mutating func cover() -> String {
        if !finished {
            // `&nbsp;` 写到一半，或者符号刚冒头，等后面的字来了再说
            if let and = s.lastIndex(of: "&"), s[(and + 1)...].allSatisfy({ $0.isWord || $0 == "#" }) { s.removeSubrange(and...) }
            while let c = s.last, c.isOne(of: "*_~`$\\[!<| \t") { s.removeLast() }
        }
        while i < s.count { line() }
        if !finished { mend() }
        // `[注]: 这一步不能省` 会被当成引用链接的定义，整行吃掉。隔开就不是了
        return String(String.UnicodeScalarView(out)).replacing("]:", with: "]\(Self.pad):")
    }

    // MARK: 一行

    private mutating func line() {
        let end = lineEnd(i), above = quotes
        // 最后一行只有记号，还看不出是列表、标题、分割线还是表格
        if !finished, end == s.count, s[i...].allSatisfy(\.isBare) { return hold() }
        markers()
        let start = out.count, isItem = out[lead].contains { $0 != ">" && !$0.isSpace }
        // 标题和分割线自成一行，下一行不会接着它
        let isAlone = isHeading(to: end) || isRule(to: end)
        // 另起了一块，前面的强调和表格都到头了
        if !isText || isItem || quotes != above { block = start; columns = 0 }
        (isText, isHead) = (false, false)
        if i == end || fence() { block = out.count }
        else {
            while i < s.count, s[i] != "\n" { inline() }
            row(from: start)
            isText = !isAlone
        }
        if i < s.count { copy() }
    }

    /// 行首的引用、列表记号原样过去。
    private mutating func markers() {
        let start = out.count
        /// 上一个记号，和它后面是第几格。
        var last: Unicode.Scalar = "\n", after = 0
        (column, inner, quotes) = (0, 0, 0)
        defer { lead = start..<out.count }
        for depth in 0... {
            while i < s.count, s[i] == " " || s[i] == "\t" { column = s[i].next(column); copy() }
            // 记号后面空了五格以上的，多出来的是代码的缩进
            if last == ">" { inner = min(column, after + 1) } else if last != "\n" { items.append((column - after > 4 ? after + 1 : column, quotes)) }
            let digits = s[i...].prefix(while: \.isDigit).count, next = i + digits + 1
            let mark = next <= s.count ? s[next - 1] : "\n", isFollowed = next >= s.count || s[next].isSpace
            guard digits > 0 ? mark.isOne(of: ".)") && isFollowed : mark == ">" || mark.isOne(of: "-+*") && isFollowed else { break }
            // 套得太深，库和界面都会把栈撑爆，整个闪退
            if depth == 10 || column >= 40 { return hide(digits + 1) }
            items.removeAll { $0.quotes == quotes && $0.at > column }
            copy(digits + 1)
            column += digits + 1
            (last, after) = (mark, column)
            if mark == ">" { quotes += 1 }
        }
        // 没缩进到里面的，列表就到这里
        let isBlank = i == s.count || s[i] == "\n"
        items.removeAll { $0.quotes > quotes || $0.quotes == quotes && $0.at > column && !isBlank }
        inner = max(inner, items.last?.at ?? 0)
    }

    private func isHeading(to end: Int) -> Bool {
        let count = s[i..<end].prefix { $0 == "#" }.count
        return 1...6 ~= count && (i + count == end || s[i + count].isSpace)
    }
    private func isRule(to end: Int) -> Bool {
        let marks = s[i..<end].filter { !$0.isSpace }
        return marks.count > 2 && marks[0].isOne(of: "-*_") && marks.allSatisfy { $0 == marks[0] }
    }

    /// 围栏里的代码原样过去。没收尾的，在语言后面做个记号。多缩进了四格的不是围栏，是普通的代码。
    private mutating func fence() -> Bool {
        let mark = s[i], count = run(at: i)
        guard column - inner < 4, mark == "`" || mark == "~", count >= 3, mark == "~" || !s[(i + count)..<lineEnd(i)].contains("`") else { return false }
        // 语言还没写完
        if !finished, lineEnd(i) == s.count { hold(); return true }
        copy(lineEnd(i) - i)
        let label = out.count
        while i < s.count {
            let from = i + 1, end = lineEnd(from), indent = s[from..<end].prefix { $0 == " " || $0 == "\t" }.count, body = s[(from + indent)..<end]
            // 这一行才来了个开头
            if !finished, end == s.count, body.allSatisfy({ $0 == ">" || $0 == " " }) { hold(); break }
            let rest = body.drop { $0.isOne(of: quotes > 0 ? " \t>" : " \t") }, tail = rest.drop { $0 == mark }
            let column = s[from..<rest.startIndex].reduce(0) { $1.next($0) }
            // 引用到头，代码也就到头了。引用里的列表也一样
            if quotes > 0, from < s.count, body.first != ">" || !rest.isEmpty && column < items.last?.at ?? 0 { return true }
            copy()
            // 缩进不够的补上，不然列表从这里断开，后面的代码和正文全反了
            if quotes == 0, !body.isEmpty { out += repeatElement(" ", count: max(0, lead.count - indent)) }
            copy(end - i)
            if column - inner < 4, rest.count - tail.count >= count, tail.allSatisfy(\.isSpace) { return true }
        }
        out.insert(Self.open, at: label)
        return true
    }

    /// 可能是表格的一行。比表头多出来的格子，库会直接扔掉：把多的竖线遮住，并进最后一格。
    private mutating func row(from start: Int) {
        let line = out[start...], isDelimiter = line.contains("-") && line.allSatisfy { $0.isOne(of: "-:| \t") }
        var bars = line.indices.filter { out[$0] == "|" && ($0 == start || out[$0 - 1] != "\\") }
        if let last = bars.last, line[(last + 1)...].allSatisfy(\.isSpace) { bars.removeLast() }
        if bars.first == start { bars.removeFirst() }
        if columns > 0 { for bar in bars.dropFirst(columns - 1) { out[bar] = Self.hide("|") } }
        else if isDelimiter, block < start { columns = bars.count + 1 }     // 上面有表头才算
        else { isHead = out[start...].first == "|" }
    }

    // MARK: 行内

    private mutating func inline() {
        switch s[i] {
        case "`": code()
        case "\\", "$": if !math() { copy(s[i] == "\\" && i + 1 < s.count && s[i + 1].isMark ? 2 : 1) }
        case "*", "~": star()
        case "[": if !cite() { bracket() }
        // 一格里只有 `^`，会被当成和上面那格合并
        case "^": copy(); out.append(Self.pad)
        // 库在整行里找 `[x]`，后面再有一个，没做的也会算做完
        case "x", "X": if out.last == "[", out.count > lead.upperBound + 1 { out.append(Self.pad) }; copy()
        // HTML 当普通的字，不然它里面和后面几行都不解析了。`[文档](<网址>)` 是链接
        case "<": if lineBreak() {} else if out.suffix(2) == ["]", "("] { copy() } else if !address() { hide() }
        case "h", "w": if !address() { copy() }
        default: copy()
        }
    }

    /// 表格里要换行，只能写 `<br>`。
    private mutating func lineBreak() -> Bool {
        let tags = ["<br>", "<br/>", "<br />"].map(\.unicodeScalars), rest = s[i...].prefix(6).flatMap(\.properties.lowercaseMapping.unicodeScalars)
        // 刚写了个开头
        if !finished, i + rest.count == s.count, tags.contains(where: { $0.count > rest.count && $0.starts(with: rest) }) { hold(); return true }
        guard let tag = tags.first(where: { rest.starts(with: $0) }) else { return false }
        atom(to: i + tag.count)
        return true
    }

    private mutating func code() {
        let count = run(at: i), end = lineEnd(i)
        var close = i + count
        while close < end, s[close] != "`" || run(at: close) != count { close += s[close] == "`" ? run(at: close) : 1 }
        if close < end {
            copy(count)
            // 竖线遮住，表格才不会把代码切成两格。`\|` 留给库去转义
            while i < close { s[i].isOne(of: " \\") || s[i] == "|" && s[i - 1] == "\\" ? copy() : hide() }
            copy(count)
        } else if finished || end < s.count { copy(count) }
        else if s[(i + count)...].allSatisfy(\.isSpace) { hold() }
        else { s += repeatElement("`", count: count) + [" ", Self.patch]; code() }
    }

    /// 星号挨着中文标点时，按规矩不算粗体的头尾（`**注意：**这一步`）。旁边垫一个看不见的字就算了。
    private mutating func star() {
        let count = run(at: i), before = out.last ?? "\n", after = i + count < s.count ? s[i + count] : "\n"
        // 单个的波浪线不是删除线：`3~5 天`；数字中间的星号是乘号：`5*3*2`
        if s[i] == "~" && count == 1 || before.isDigit && after.isDigit { return hide(count) }
        let isWide = before.isWide || after.isWide
        if isWide, !before.isSpace { out.append(Self.pad) }
        copy(count)
        if isWide, !after.isSpace { out.append(Self.pad) }
    }

    private mutating func cite() -> Bool {
        guard let range = mark(at: i) else { return false }
        found.append(range)
        if isNumbered { i = range.upperBound; out += [Self.start] + "[^\(found.count - 1)]".unicodeScalars.map(Self.hide) + [Self.end] }
        else { atom(to: range.upperBound) }
        return true
    }
    /// 这里的 `[^a]`，给了出处的才算。
    private func mark(at i: Int) -> Range<Int>? {
        guard !cites.isEmpty, s[i...].starts(with: ["[", "^"]), let close = s[i...].prefix(40).firstIndex(of: "]"), cites.contains(text(i..<(close + 1))) else { return nil }
        return i..<(close + 1)
    }
    private func text(_ mark: Range<Int>) -> String { String(String.UnicodeScalarView(s[mark].dropFirst(2).dropLast())) }

    /// 链接写到一半：字还没完，先不给；字完了、网址还在来，先画成链接的样子。
    private mutating func bracket() {
        if !finished, lineEnd(i) == s.count {
            if let close = match("[", "]", from: i), close + 1 < s.count {
                if s[close + 1] == "(", match("(", ")", from: close + 1) == nil { s.replaceSubrange((close + 2)..., with: [")", " ", Self.patch]) }
            // `[0, 1)` 是区间；太长的也不像链接
            } else if s.count - i < 100, s[i...].first(where: { $0.isOne(of: "()") }) != ")" {
                if out.last == "!" { out.removeLast() }
                return hold()
            }
        }
        copy()
    }

    /// 直接写出来的网址。碰到汉字、全角标点、多出来的右括号就停，末尾的句号不算。
    private mutating func address() -> Bool {
        guard out.last?.isWord != true else { return false }
        let from = s[i] == "<" ? i + 1 : i, heads = ["https://", "http://", "www."].map(\.unicodeScalars)
        // 网址刚开了个头
        if !finished, heads.contains(where: { $0.starts(with: s[from...]) }) { hold(); return true }
        guard let head = heads.first(where: { s[from...].starts(with: $0) }) else { return false }
        var end = from, depth = 0
        while end < s.count, s[end].isAddress {
            depth += s[end] == "(" ? 1 : s[end] == ")" ? -1 : 0
            if depth < 0 { break }
            end += 1
        }
        let isOpen = !finished && end == s.count
        if from > i {
            if isOpen { hold(); return true }
            guard end < s.count, s[end] == ">" else { return false }
            end += 1
        } else {
            while s[end - 1].isOne(of: ".,:;!?'_~&(") { end -= 1 }
        }
        guard end > from + head.count else { return false }
        if isOpen { s.removeSubrange(end...) }
        atom(to: end, isOpen: isOpen)
        return true
    }

    /// 公式整个遮住，内容一个字符都不动。
    private mutating func math() -> Bool {
        let next = i + 1 < s.count ? s[i + 1] : " ", isDollar = s[i] == "$" && next != "$", isDisplay = !isDollar && next != "("
        guard s[i] == "$" || next == "(" || next == "[" else { return false }
        if isDollar, next.isSpace || out.last?.isWord == true { return false }
        let closer: [Unicode.Scalar] = isDollar ? ["$"] : next == "$" ? ["$", "$"] : ["\\", next == "(" ? ")" : "]"]
        let body = i + closer.count
        var close = body
        while close < s.count, !s[close...].starts(with: closer) {
            // `$` 不跨行，别的不跨空行
            if s[close] == "`" || s[close] == "\n" && (isDollar || isBlank(after: close)) { return false }
            close += s[close] == "\\" ? 2 : 1
        }
        if close >= s.count {
            // 太长的也不像，不等了
            guard !finished, isDisplay && out.count == lead.upperBound || s.count - body < 200 && !hasWords(s[min(body, s.count)...], isOpen: true) && !(isDollar && hasMark(body..<s.count)) else { return false }
            if isDisplay, s.dropFirst(body).contains(where: { !$0.isSpace }) { atom(to: s.count, isOpen: true) } else { hold() }
            return true
        }
        let tex = s[body..<close], after = close + 1 < s.count ? s[close + 1] : " "
        // `$5 和 $10`、`$5 in US$`、`$5[^a]，US$` 是钱，`$HOME/$USER`、`$foo和$bar` 是变量名；`第 $n$th 个` 是公式
        if isDollar, tex.last!.isSpace || after.isDigit || "A"..."Z" ~= after || (tex.first!.isDigit || after.isWord) && hasWords(tex) || hasMark(body..<close) { return false }
        if tex.allSatisfy(\.isSpace) { return false }
        atom(to: close + closer.count)
        return true
    }

    private func hasMark(_ range: Range<Int>) -> Bool { range.contains { mark(at: $0) != nil } }
    /// 括号外面有汉字、假名，或者连着两个词：是钱或者变量名，不是公式。没收尾的，数字后面跟着词也算。
    private func hasWords(_ tex: ArraySlice<Unicode.Scalar>, isOpen: Bool = false) -> Bool {
        let bare = String(String.UnicodeScalarView(tex)).replacing(/^[^\x00-\x7F]+|\\[A-Za-z]+|[({][^(){}]*[)}]?/, with: "")
        return bare.contains(/[\u{3040}-\u{9FFF}\u{AC00}-\u{D7AF}]|[A-Za-z]{2} [A-Za-z]{2}|\s\|\s/) || isOpen && bare.contains(/^[\d.,]+ [A-Za-z]{2}/)
    }

    private mutating func atom(to end: Int, isOpen: Bool = false) {
        out.append(Self.start)
        while i < end {
            hide()
            // 公式跨行时，后面几行开头也带着引用的 > 和列表的缩进
            if s[i - 1] == "\n" { for c in out[lead] where i < end && s[i] == (c == ">" ? ">" : " ") { i += 1 } }
        }
        if isOpen { out.append(Self.open) }
        out.append(Self.end)
    }

    // MARK: 末尾

    private mutating func mend() {
        // 没收尾的粗体、斜体、删除线，替它们收尾。猜错了也不要紧，没用上的掀开时会去掉
        var opens: [(mark: Unicode.Scalar, count: Int, at: Int)] = [], j = block
        while j < out.count {
            let mark = out[j], at = j, before = at > block ? out[at - 1] : "\n"
            j += out[j...].prefix { $0 == mark }.count
            guard mark.isOne(of: "*_~") else { continue }
            let count = j - at, after = out[j...].first { $0 != Self.pad }
            if !before.isSpace, let open = opens.lastIndex(where: { $0.mark == mark && $0.count == count }) { opens.removeSubrange(open...) }
            // `a*x + b`、`*.py` 不像是要开始强调
            else if after?.isSpace != true, count > 1 || after != "." && !(before.isWord && after?.isWord == true) { opens.append((mark, count, at)) }
        }
        // 只管最近几个。成百上千个都补上，套得太深也会闪退
        for open in opens.suffix(5).reversed() {
            // 行尾的反斜杠会把补的符号转义掉
            while let c = out.last, c.isSpace || c == "\\" { out.removeLast() }
            // 后面还没有字
            if out[open.at...].allSatisfy({ $0 == open.mark || $0 == Self.pad }) { out.removeSubrange(open.at...) }
            else { out += repeatElement(open.mark, count: open.count) + [" ", Self.patch] }
        }
        // 最后一行像是表头，或者剩下的只有记号，也先不给
        let last = min(lead.lowerBound, out.count)
        if isHead || out[last...].allSatisfy({ $0.isBare || $0 == Self.pad }) { out.removeSubrange(last...) }
    }

    // MARK: 小工具

    private mutating func copy(_ count: Int = 1) { out += s[i..<(i + count)]; i += count }
    private mutating func hide(_ count: Int = 1) { out += s[i..<(i + count)].map(Self.hide); i += count }
    /// 后面的先不给。
    private mutating func hold() { s.removeSubrange(i...) }

    private func lineEnd(_ i: Int) -> Int { i < s.count ? s[i...].firstIndex(of: "\n") ?? s.count : s.count }
    private func run(at i: Int) -> Int { s[i...].prefix { $0 == s[i] }.count }
    /// 下一行是空行，引用里的只剩 `>`。还没来的不算。
    private func isBlank(after newline: Int) -> Bool {
        let end = lineEnd(newline + 1)
        return end < s.count && s[(newline + 1)..<end].allSatisfy { $0.isSpace || quotes > 0 && $0 == ">" }
    }
    /// 和这个括号配对的在哪里。
    private func match(_ open: Unicode.Scalar, _ close: Unicode.Scalar, from: Int) -> Int? {
        var depth = 0, j = from
        while j < s.count {
            if s[j] == open { depth += 1 } else if s[j] == close { depth -= 1; if depth == 0 { return j } }
            j += s[j] == "\\" ? 2 : 1
        }
        return nil
    }
}

private extension Unicode.Scalar {
    func isOne(of text: String) -> Bool { text.unicodeScalars.contains(self) }
    var isSpace: Bool { properties.isWhitespace }
    /// 从第几格写它，写完在第几格。制表符对齐到四的倍数。
    func next(_ column: Int) -> Int { self == "\t" ? column / 4 * 4 + 4 : column + 1 }
    var isDigit: Bool { "0"..."9" ~= self }
    var isWord: Bool { isDigit || "a"..."z" ~= self || "A"..."Z" ~= self }
    /// 前面加了反斜杠就只是它自己的。
    var isMark: Bool { value > 32 && value < 127 && !isWord }
    /// 列表、标题、引用、分割线、表格的记号。
    var isBare: Bool { isDigit || isOne(of: "-+*_#>=|:.) \t") }
    /// 汉字、假名、全角标点、弯引号这些。
    var isWide: Bool { value >= 0x2010 }
    var isAddress: Bool { value > 32 && value < 127 && !isOne(of: "<>\"`*\\|{}^[]") }
}
