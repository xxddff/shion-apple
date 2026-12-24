import Foundation
import Testing
@testable import Prose

/// 复制回答时带格式的那一份。
@Suite struct HTMLTests {
    private func html(_ markdown: String) -> String { String(Prose.html(Prose.parse(markdown, finished: true)).trimmingPrefix("<meta charset=\"utf-8\">")) }

    @Test func blocks() {
        #expect(Prose.html([]) == "<meta charset=\"utf-8\">")
        #expect(html("## 步骤\n1. **山田**做*这个*\n   - [x] 好了\n   - [ ] ~~没~~\n2. 第一段<br>换行\n\n   第二段\n\n> $x<y$\n\n---\n$$\na & b\n$$\n\n```html\n<b>粗</b>\n```") == """
        <h2>步骤</h2><ol start="1"><li><strong>山田</strong>做<em>这个</em><ul><li>☑ 好了</li><li>☐ <s>没</s></li></ul></li>\
        <li><p>第一段<br>换行</p><p>第二段</p></li></ol><blockquote><p>$x&lt;y$</p></blockquote><hr><p>$$a &amp; b$$</p>\
        <pre><code>&lt;b&gt;粗&lt;/b&gt;</code></pre>
        """)
    }

    /// 列表里的代码拿到外面来，编号接着往下排。
    @Test func listsBreakAroundCode() {
        #expect(html("3. 安装：\n   ```sh\n   a\n   b\n   ```\n   装好了\n4. 運行\n   - 一\n     ```sh\n     c\n     ```\n   - 二\n5. 完") == """
        <ol start="3"><li><p>安装：</p></li></ol><pre><code>a\nb</code></pre><p>装好了</p>\
        <ol start="4"><li>運行<ul><li>一</li></ul></li></ol><pre><code>c</code></pre><ul><li>二</li></ul><ol start="5"><li>完</li></ol>
        """)
    }

    @Test func table() {
        #expect(html("| 模型 | 价格 | 备注 |\n|---|--:|:-:|\n| 甲 | $3 |") == """
        <table border="1" cellspacing="0" cellpadding="6"><tr><th align="left">模型</th><th align="right">价格</th><th align="center">备注</th></tr>\
        <tr><td align="left">甲</td><td align="right">$3</td><td align="center"></td></tr></table>
        """)
    }

    /// 图不跟着走，只留链接。打不开的、会惹事的网址只留字。
    @Test func links() {
        #expect(html("![图](https://example.com/a.png?q=\"1\"&b=2)![](https://example.com/b.png)[信](mailto:yamada@example.com)") == """
        <p><a href="https://example.com/a.png?q=%221%22&amp;b=2">图</a><a href="https://example.com/b.png">https://example.com/b.png</a><a href="mailto:yamada@example.com">信</a></p>
        """)
        #expect(html("[文件](file:///etc/hosts)[脚本](JavaScript:alert(1))[相对](README.md)![本机](/tmp/a.png)[没有主机](https:/a)[空的](https://)") == "<p>文件脚本相对本机没有主机空的</p>")
        // 链接里的图，点了去外面那个网址
        #expect(html("[**![图](https://example.com/a.png)**](https://example.com/b)[![](https://example.com/a.png)](https://example.com/c)[![图](https://example.com/d.png)](README.md)") == """
        <p><a href="https://example.com/b"><strong>图</strong></a><a href="https://example.com/c">https://example.com/c</a><a href="https://example.com/d.png">图</a></p>
        """)
        #expect(Prose.address("HTTPS://example.com/東京")?.absoluteString == "HTTPS://example.com/%E6%9D%B1%E4%BA%AC")
    }

    @Test func cites() {
        let blocks = Prose.parse("48 例[^a]。[^b]", finished: true, cites: ["a", "b"])
        #expect(Prose.html(blocks, labels: ["a": "[1]"]).hasSuffix("<p>48 例<sup>[1]</sup>。</p>"))
    }

    /// 随便什么写法，标签都成对，链接里不再套链接。
    @Test func alwaysPaired() {
        for seed in 0..<3000 {
            let source = SoupTests.soup(seed), html = html(source)
            var open: [Substring] = []
            for tag in html.matches(of: /<(\/?)([a-z0-9]+)[^<>]*>/) where !["br", "hr"].contains(tag.2) {
                if tag.2 == "a", tag.1.isEmpty, open.contains("a") { open.append("错"); break }
                if tag.1.isEmpty { open.append(tag.2) } else if open.popLast() != tag.2 { open.append("错"); break }
            }
            guard open.isEmpty, html.replacing(/<[^<>]*>/, with: "").contains(/[<>"]/) == false else {
                Issue.record("第 \(seed) 份：\n\(source.debugDescription)\n变成\n\(html)")
                return
            }
        }
    }
}
