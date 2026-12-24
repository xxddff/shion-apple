import Testing
@testable import Prose

/// 写完了的回答，一种写法一两条。
@Suite struct ProseTests {
    private func tree(_ markdown: String) -> [Prose.Block] { Prose.parse(markdown, finished: true) }
    /// 只有一段的，直接看这一段。
    private func line(_ markdown: String) -> [Prose.Inline] {
        guard case .paragraph(let line)? = tree(markdown).first, tree(markdown).count == 1 else { return [.text("不是一段：\(tree(markdown))")] }
        return line
    }

    // MARK: 行内

    /// 粗体的头尾挨着中文标点也认，哪怕后面紧跟着字。
    @Test(arguments: [
        ("", "注意：", "这一步不能省"), ("これは", "「重要」", "です。"), ("请看", "第二节（附录）", "里的说明"), ("这是", "“重点”", "的内容"),
        ("", "Note：", "ask 山田さん first"), ("", "注:", "半角冒号也一样"), ("只有", "100%", "的人"), ("", "确认してください。", "田中さんへ"),
    ]) func boldNextToPunctuation(before: String, bold: String, after: String) {
        #expect(line("\(before)**\(bold)**\(after)") == [.text(before), .strong([.text(bold)]), .text(after)].filter { $0 != .text("") })
        #expect(line("\(before)~~\(bold)~~\(after)") == [.text(before), .strikethrough([.text(bold)]), .text(after)].filter { $0 != .text("") })
    }

    @Test func nestedStyles() {
        #expect(line("*强调*一下，**先跑 `git push`，再找*山田*。**") == [
            .emphasis([.text("强调")]), .text("一下，"), .strong([.text("先跑 "), .code("git push"), .text("，再找"), .emphasis([.text("山田")]), .text("。")]),
        ])
    }

    /// 这些不是强调，也不是删除线，一个符号都不能少。
    @Test(arguments: [
        "预计 3~5 天，费用 10~20 元", "周一~周五都在，上午~下午不休息", "営業時間は 10:00~12:00、14:00~18:00 です", "文件在 ~/work 和 ~/Downloads 里",
        "一共 1024*768*3 字节，2**10 和 3**5 差很多", "2 * 3 * 4", "user_name と file_name", "匹配 *.sh 和 *.py", "int *a, *b;",
    ]) func notStyles(text: String) {
        #expect(line(text) == [.text(text)])
    }

    /// 代码里写什么就是什么。
    @Test func inlineCode() {
        #expect(line("插图片写 `![说明](地址)`，加粗写 `**字**`，反引号写 `` ` ``，変数は `$HOME` と `$PATH`") == [
            .text("插图片写 "), .code("![说明](地址)"), .text("，加粗写 "), .code("**字**"), .text("，反引号写 "), .code("`"),
            .text("，変数は "), .code("$HOME"), .text(" と "), .code("$PATH"),
        ])
    }

    @Test func linksAndImages() {
        #expect(line("看[官方**文档**](https://docs.example.com/a_(b)?c=1&d=*2* \"给 Mac 用的\")和[本地文件](README.md)") == [
            .text("看"), .link([.text("官方"), .strong([.text("文档")])], url: "https://docs.example.com/a_(b)?c=1&d=*2*", title: "给 Mac 用的"),
            .text("和"), .link([.text("本地文件")], url: "README.md", title: nil),
        ])
        // 后面紧跟着别的字，收尾的括号不能算进网址
        #expect(line("([文档](https://example.com/a)/[API](https://example.com/b)s)") == [
            .text("("), .link([.text("文档")], url: "https://example.com/a", title: nil), .text("/"), .link([.text("API")], url: "https://example.com/b", title: nil), .text("s)"),
        ])
        // 网址里有空格或者括号，会写在尖括号里
        #expect(line("[文档](<https://example.com/a b(1).pdf>)") == [.link([.text("文档")], url: "https://example.com/a b(1).pdf", title: nil)])
        #expect(line("結果：![架构图](https://example.com/a.png)") == [.text("結果："), .image([.text("架构图")], url: "https://example.com/a.png", title: nil)])
    }

    /// 直接写出来的网址能点，碰到汉字、全角标点就停，末尾的句号、括号不算。
    @Test(arguments: [
        ("详见", "https://example.ac.jp/guide", "，里面写了怎么配"), ("（", "https://example.com/x", "）。"), ("See ", "https://example.com/a?b=1&c=2#d", "."),
        ("(", "https://en.example.org/wiki/Foo_(bar)", ")"), ("官网 ", "https://example.com", "(需登录)"), ("山田さんのページ", "http://example.jp/~yamada/", "です"), ("**", "https://example.com/__init__.py", "**"),
    ]) func plainAddress(before: String, url: String, after: String) {
        let link = Prose.Inline.link([.text(url)], url: url, title: nil)
        #expect(line(before + url + after) == (before == "**" ? [.strong([link])] : [.text(before), link, .text(after)]))
    }

    @Test func otherAddresses() {
        #expect(line("参考 www.example.com。<https://example.com/a> [https://example.com](https://example.com)") == [
            .text("参考 "), .link([.text("www.example.com")], url: "https://www.example.com", title: nil), .text("。"),
            .link([.text("https://example.com/a")], url: "https://example.com/a", title: nil), .text(" "),
            .link([.text("https://example.com")], url: "https://example.com", title: nil),
        ])
    }

    /// 公式里的一个字符都不动。
    @Test(arguments: [
        #"E = mc^2"#, #"a*b*c"#, #"L = \{x_i * y_i\}"#, #"\int f(x)\,dx"#, #"a \\ b"#, #"|x| < [y](z)"#, #"\$5 + x"#, "2^n",
        #"\text{准确率} = 0.5"#, #"准确率 = \frac{TP}{N}"#, "a，b", "10 kg", #"3 \text{ 个，all of them}"#,
    ]) func inlineMath(tex: String) {
        #expect(line("能量$\(tex)$，また\\( \(tex) \\)です") == [.text("能量"), .math(tex), .text("，また"), .math(tex), .text("です")])
    }

    /// 钱和变量名不是公式。
    @Test(arguments: [
        "价格从 $5 涨到 $10", "单价$5，运费$3，一共$8", "the $5/$10 plans", "US$/HK$ のレート", "运费$5，另收$保价费", "It costs $100 in US$ or EUR", "先看 $HOME 再看 $PATH", "先看$HOME再看$PATH", "先看$foo再看$bar", "cp $HOME/$USER/a", "只有一个 $x 没有收尾",
    ]) func money(text: String) {
        #expect(line(text) == [.text(text)])
    }

    /// 公式不会跨过代码，也不会跨过空行。单个的 `$` 连行也不跨。
    @Test func mathStopsThere() {
        #expect(line("the $n$th") == [.text("the "), .math("n"), .text("th")])
        #expect(tree("> $$ 是进程号\n>\n> **不是** $$ 公式") == [.quote([.paragraph([.text("$$ 是进程号")]), .paragraph([.strong([.text("不是")]), .text(" $$ 公式")])])])
        #expect(line("先看 $A\n再看 B$ 这边") == [.text("先看 $A"), .lineBreak, .text("再看 B$ 这边")])
        #expect(line("路径 $A 和 `b$` 不同") == [.text("路径 $A 和 "), .code("b$"), .text(" 不同")])
        #expect(tree("$$ 是进程号\n\n**不是** $$ 公式") == [.paragraph([.text("$$ 是进程号")]), .paragraph([.strong([.text("不是")]), .text(" $$ 公式")])])
    }

    /// 前面加了反斜杠的，就是那个符号本身。
    @Test func escapes() {
        #expect(line(#"\*星号\*，\`x\`，\$a\$，1\. 点，\[注]，\\**粗**"#) == [.text(#"*星号*，`x`，$a$，1. 点，[注]，\"#), .strong([.text("粗")])])
    }

    /// 换行就是换行；直引号、连字符不改成弯的、长的。
    @Test func plainText() {
        #expect(line("第一行\n第二行  \n加上 --force，输入 \"yes\"...") == [
            .text("第一行"), .lineBreak, .text("第二行"), .lineBreak, .text("加上 --force，输入 \"yes\"..."),
        ])
    }

    /// 给了出处的才是小标。没给的脚注、代码和公式里的，照原样；后面跟着括号也不会变成链接。
    @Test func cites() {
        func line(_ markdown: String) -> [Prose.Block] { Prose.parse(markdown, finished: true, cites: ["a", "b2"]) }
        #expect(line("样本量定为 **48 例[^a]**。[^b2][^a](注)其余照旧[^c]") == [.paragraph([
            .text("样本量定为 "), .strong([.text("48 例"), .cite("a")]), .text("。"), .cite("b2"), .cite("a"), .text("(注)其余照旧[^c]"),
        ])])
        #expect(line(#"写成 `[^a]`，\(x[^a]\)"#) == [.paragraph([.text("写成 "), .code("[^a]"), .text("，"), .math("x[^a]")])])
        #expect(line("```\n[^a]\n```") == [.code(language: nil, "[^a]", closed: true)])
        #expect(line("| 甲[^a] |\n|---|") == [.table(Prose.Table(columns: [.leading], header: [[.text("甲"), .cite("a")]], rows: []))])
        #expect(tree("例[^a]") == [.paragraph([.text("例[^a]")])])
        // 夹在两笔钱、两个变量中间的，不是公式
        #expect(line("报价 $5[^a]，换成 US$。") == [.paragraph([.text("报价 $5"), .cite("a"), .text("，换成 US$。")])])
        #expect(line("变量$foo[^a]和$bar[^b2]") == [.paragraph([.text("变量$foo"), .cite("a"), .text("和$bar"), .cite("b2")])])
    }

    /// 小标按读到的次序，在哪里面都算。
    @Test func marks() {
        let text = "# 题[^2]\n**粗[^1]** [字[^3]](https://example.com \"[^9]\") `[^9]`\n\n> - 引[^4]\n\n| 甲[^5] |\n|---|\n| ~~乙~~[^1] |\n\n    [^9]\n"
        #expect(Prose.marks(Prose.parse(text, finished: true, cites: ["1", "2", "3", "4", "5", "9"])) == ["2", "1", "3", "4", "5", "1"])
    }

    /// 复制原文时小标换个写法，别的一个字不动。
    @Test func relabel() {
        let labels = ["a": "[1]", "b2": "[2]"]
        let text = "定为 48。[^a] `[^a]` \\(x[^a]\\) \\* [^c]\r\n```\r\n[^a]\r\n```\r\n- 二[^b2]\u{10FF80}"
        #expect(Prose.relabel(text, labels) == "定为 48。[1] `[^a]` \\(x[^a]\\) \\* [^c]\r\n```\r\n[^a]\r\n```\r\n- 二[2]\u{10FF80}")
        // 没画成小标的都不动：缩进的代码、跨行的代码、网址和标题
        #expect(Prose.relabel("正文[^a]\n\n    let x = dict[^b2]\n", labels) == "正文[1]\n\n    let x = dict[^b2]\n")
        #expect(Prose.relabel("写成 `foo\n[^a] bar` 之后[^b2]", labels) == "写成 `foo\n[^a] bar` 之后[2]")
        #expect(Prose.relabel("[文档[^a]](page_[^a].html \"说明[^b2]\")", labels) == "[文档[1]](page_[^a].html \"说明[^b2]\")")
    }

    /// `<br>` 是换行。行尾写了又换行的，只算一次；段尾的不留空行；代码里的原样留着。
    @Test func breakTags() {
        #expect(line("地址：東京<br>\n电话：03 <br /> 上午<br><br>\n**注意<BR/>**田中さん<br>") == [
            .text("地址：東京"), .lineBreak, .text("电话：03 "), .lineBreak, .text("上午"), .lineBreak, .lineBreak,
            .strong([.text("注意"), .lineBreak]), .text("田中さん"),
        ])
        #expect(line("写成 `a<br>b`") == [.text("写成 "), .code("a<br>b")])
        #expect(tree("上\n\n<br>\n\n下\n\n    a<br/>b") == [.paragraph([.text("上")]), .paragraph([.text("下")]), .code(language: nil, "a<br/>b", closed: true)])
    }

    // MARK: 块

    @Test func headingsAndRules() {
        #expect(tree("# 第一步\n正文\n\n***\n### 步骤 3：*清洗*データ\n標題\n===") == [
            .heading(level: 1, [.text("第一步")]), .paragraph([.text("正文")]), .rule,
            .heading(level: 3, [.text("步骤 3："), .emphasis([.text("清洗")]), .text("データ")]), .heading(level: 1, [.text("標題")]),
        ])
    }

    /// 正文下面紧接着一行 `---`，是分割线，不是把上面这段变成标题。
    @Test func ruleRightAfterText() {
        #expect(tree("第一行\n**第二行**\n---\n> 山田さん\n> ---\n\n## 二级標題") == [
            .paragraph([.text("第一行"), .lineBreak, .strong([.text("第二行")])]), .rule,
            .quote([.paragraph([.text("山田さん")]), .rule]), .heading(level: 2, [.text("二级標題")]),
        ])
    }

    /// 列表里的代码不带列表的缩进，复制出来就能跑；里面写的记号都不解析。
    @Test func codeInList() {
        #expect(tree("1. 写脚本：\n   ```python\n   def load(path):\n       # **读** $x$ <br>\n       return open(path)\n   ```\n2. 運行") == [
            .list(start: 1, [
                Prose.Item(checked: nil, blocks: [
                    .paragraph([.text("写脚本：")]), .code(language: "python", "def load(path):\n    # **读** $x$ <br>\n    return open(path)", closed: true),
                ]),
                Prose.Item(checked: nil, blocks: [.paragraph([.text("運行")])]),
            ]),
        ])
    }

    /// 代码忘了跟着列表缩进，也不会把后面的正文翻成代码。
    @Test func sloppyCodeInList() {
        let steps = tree("1. 安装：\n   ```bash\nnpm install\n   ```\n2. 田中さんに連絡")
        #expect(steps == tree("1. 安装：\n   ```bash\n   npm install\n   ```\n2. 田中さんに連絡"))
        #expect(steps.count == 1)
    }

    /// 代码里缩进了的围栏是代码的一部分，不是收尾。
    @Test(arguments: ["    ", "\t"]) func fenceInCode(indent: String) {
        let code = "text = \"\"\"\n\(indent)```json\n\(indent){}\n\(indent)```\n\"\"\""
        #expect(tree("```python\n\(code)\n```\n**注意：**看这里") == [.code(language: "python", code, closed: true), .paragraph([.strong([.text("注意：")]), .text("看这里")])])
        #expect(Prose.parse("```python\n\(code)\nd = [1, 2", finished: false) == [.code(language: "python", code + "\nd = [1, 2", closed: false)])
    }

    /// 哪一行算收尾，看它在外面那层里缩进了几格。认错了，后面的字全成了代码。
    @Test func indentedFences() {
        let after = "**注意：**看这里", note: [Prose.Block] = [.paragraph([.strong([.text("注意：")]), .text("看这里")])]
        #expect(tree("  ```md\n    ```\n  **字**\n  ```\n" + after) == [.code(language: "md", "  ```\n**字**", closed: true)] + note)
        #expect(tree("```md\n> ```\n**字**\n```\n" + after) == [.code(language: "md", "> ```\n**字**", closed: true)] + note)
        #expect(tree("    ```\n\n" + after) == [.code(language: nil, "```", closed: true)] + note)
        #expect(tree("> 1. 甲\n>    - 乙\n>      ```sh\n>      ls\n>      ```\n>\n> " + after) == [.quote([
            .list(start: 1, [.init(checked: nil, blocks: [.paragraph([.text("甲")]), .list(start: nil, [.init(checked: nil, blocks: [.paragraph([.text("乙")]), .code(language: "sh", "ls", closed: true)])])])]),
        ] + note)])
    }

    /// 没收尾的围栏照样是代码。
    @Test func openCode() {
        #expect(tree("```swift title=\"a.swift\" \nlet a = 1\n\n") == [.code(language: "swift title=\"a.swift\"", "let a = 1\n", closed: false)])
        #expect(tree("````md\n```py\nprint(1)\n```\n````\n~~~\n```\n~~~") == [
            .code(language: "md", "```py\nprint(1)\n```", closed: true), .code(language: nil, "```", closed: true),
        ])
    }

    @Test func quotes() {
        #expect(tree("> **注意：**田中さんへ\n> > 再套一层\n>\n> ```sh\n> ls\n> ```\n\n正文") == [
            .quote([.paragraph([.strong([.text("注意：")]), .text("田中さんへ")]), .quote([.paragraph([.text("再套一层")])]), .code(language: "sh", "ls", closed: true)]),
            .paragraph([.text("正文")]),
        ])
        #expect(tree("> ```\n> ls\n") == [.quote([.code(language: nil, "ls", closed: false)])])
        // 引用到头，代码也就到头了
        #expect(tree("> ```\n> ls\n\n**正文**") == [.quote([.code(language: nil, "ls", closed: true)]), .paragraph([.strong([.text("正文")])])])
    }

    @Test func lists() {
        func item(_ text: String, _ more: Prose.Block...) -> Prose.Item { Prose.Item(checked: nil, blocks: [.paragraph([.text(text)])] + more) }
        #expect(tree("- 果物\n  - りんご\n    1. red\n    2. green\n\n  第二段\n- 野菜\n\n3. 从三开始\n4. 四番目") == [
            .list(start: nil, [
                item("果物", .list(start: nil, [item("りんご", .list(start: 1, [item("red"), item("green")]))]), .paragraph([.text("第二段")])),
                item("野菜"),
            ]),
            .list(start: 3, [item("从三开始"), item("四番目")]),
        ])
    }

    /// 后面的字里再有 `[x]`，也不能把没做的算成做完。
    @Test func checkboxes() {
        #expect(tree("- [x] 山田做完了\n- [ ] 把 `[x]` 和 [x] 改掉\n- 普通的") == [
            .list(start: nil, [
                Prose.Item(checked: true, blocks: [.paragraph([.text("山田做完了")])]),
                Prose.Item(checked: false, blocks: [.paragraph([.text("把 "), .code("[x]"), .text(" 和 [x] 改掉")])]),
                Prose.Item(checked: nil, blocks: [.paragraph([.text("普通的")])]),
            ]),
        ])
    }

    /// 代码和公式里的竖线不切格子；多出来的格子并进最后一格，不能丢。
    @Test func tables() {
        #expect(tree("对比：\n| 写法 | 意味 | price |\n|:--|:-:|--:|\n| `a||b`<br>どちらか | $|x|$ | **$3** |\n| `a\\|b` | ^ | 二 | 三 |\n| 少一格 |") == [
            .paragraph([.text("对比：")]),
            .table(Prose.Table(columns: [.leading, .center, .trailing], header: [[.text("写法")], [.text("意味")], [.text("price")]], rows: [
                [[.code("a||b"), .lineBreak, .text("どちらか")], [.math("|x|")], [.strong([.text("$3")])]], [[.code("a|b")], [.text("^")], [.text("二 | 三")]], [[.text("少一格")], [], []],
            ])),
        ])
    }

    /// 两张表挨得很近，后一张有几列只看它自己。
    @Test func tablesInARow() {
        let narrow = "| a | b |\n|---|---|\n| 1 | 2 | 多的 |", wide = "| a | b | c |\n|---|---|---|\n| 1 | 2 | 3 |"
        for between in ["### 第二张", "---"] {
            #expect(tree([narrow, between, wide].joined(separator: "\n")) == tree(narrow) + tree(between) + tree(wide))
            #expect(tree([wide, between, narrow].joined(separator: "\n")) == tree(wide) + tree(between) + tree(narrow))
        }
        #expect(tree(wide + "\n> " + narrow.replacing("\n", with: "\n> ")) == tree(wide) + [.quote(tree(narrow))])
        #expect(tree(wide + "\n- " + narrow.replacing("\n", with: "\n  ")) == tree(wide) + [.list(start: nil, [Prose.Item(checked: nil, blocks: tree(narrow))])])
    }

    /// 块公式单独成块。跨行的不带引用和列表的开头。
    @Test func displayMath() {
        #expect(tree("损失是\n$$\nL = x_1 * y_1 \\\\\n- b\n$$\nここで \\[ a \\] 完") == [
            .paragraph([.text("损失是")]), .math("L = x_1 * y_1 \\\\\n- b", closed: true),
            .paragraph([.text("ここで ")]), .math("a", closed: true), .paragraph([.text("完")]),
        ])
        #expect(tree("> $$\n> a\n>   = b\n> $$\n\n1. 式：\n   \\[\n   c\n   \\]") == [
            .quote([.math("a\n  = b", closed: true)]), .list(start: 1, [Prose.Item(checked: nil, blocks: [.paragraph([.text("式：")]), .math("c", closed: true)])]),
        ])
    }

    /// 不认识的写法原样留着。`[注]: …` 在 Markdown 里是引用链接的定义，照规矩整句都会消失。
    @Test(arguments: [
        "<details><summary>展开</summary>里面</details>", "<bravo> a<b", "<!-- 备忘", "用 List<String> 表示", "脚注[^1]在这里", "[^1]: 说明写在这里",
        "[注]: 这一步不能省", "[参考][1]", "==高亮== H~2~O x^2^",
    ]) func unknown(text: String) {
        #expect(line("原样：" + text) == [.text("原样：" + text)])
        #expect(line(text) == [.text(text)])
    }

    /// 一百万份随机的里翻出来的几种，写得很怪，也不能丢字、多字。
    @Test(arguments: [
        "[看[文档](https://example.com/a)和[注]几处](https://example.com/b)", "价格\n-:\n| 1 | 多的 |", "| a | b |\r\n|---|---|\r\n| 1 | 2 | 多的 |\r\n", "> <details>\\]\n   山田さん\n    ````\n<details>",
        "> 引用\n> 2. ```\n> <details>田中さん", "正文\n2. ~~~\n\n[注]: 山田さん", "|---|---|\n| 组 |\n|---|\n| 甲 | 多的 |",
    ]) func oddOnes(text: String) {
        #expect(tree(text).words.letters == text.letters)
        #expect(tree(text).words.isDrawn(from: text))
    }

    /// HTML 不会让后面的写法失效。
    @Test func markdownInsideHTML() {
        #expect(line("<details>\n**重点**") == [.text("<details>"), .lineBreak, .strong([.text("重点")])])
    }

    /// 遮住用的那些字，原文里真有也不会当成遮住的。
    @Test func reserved() {
        #expect(line("\u{10FF81}javascript:alert(1)\u{10FF82}，`a\0`，hello*** \u{10FF84}") == [
            .text("\u{FFFD}javascript:alert(1)\u{FFFD}，"), .code("a\u{FFFD}"), .text("，hello*** \u{FFFD}"),
        ])
    }

    private func depth(_ blocks: [Prose.Block]) -> Int {
        blocks.map { block in
            switch block {
            case .quote(let blocks): 1 + depth(blocks)
            case .list(_, let items): 1 + (items.map { depth($0.blocks) }.max() ?? 0)
            default: 0
            }
        }.max() ?? 0
    }

    /// 一行几千个 `>` 或者 `- `，或者一行比一行缩进得深，库会把栈撑爆，App 直接闪退。
    @Test(arguments: [">", "- ", "1. ", "**a "]) func deepNesting(mark: String) {
        for indent in ["  ", "\t"] {
            let steps = tree((0..<200).map { String(repeating: indent, count: $0) + mark + "山田" }.joined(separator: "\n"))
            #expect(depth(steps) <= 20 && steps.words.matches(of: /山田/).count == 200)
        }
        let text = String(repeating: mark, count: 5000) + "山田"
        #expect(tree(text).words.hasSuffix("山田\n"))
        #expect(Prose.parse(text, finished: false).words.contains("山田"))
    }
}
