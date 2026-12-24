import Testing
@testable import Prose

/// 还在一段段来的时候。
@Suite struct StreamTests {
    /// 逐字变长地解析，每一步都是最后那棵树的开头：不露出没写完的符号，画出来的不再变样，也没有藏着一大截不给。
    @Test(arguments: Samples.all) func neverJumps(sample: String) {
        let whole = Prose.parse(sample, finished: true), characters = Array(sample)
        for count in 1...characters.count {
            let part = String(characters[..<count]), blocks = Prose.parse(part, finished: false)
            guard blocks.isBeginning(of: whole), part.letters.count - blocks.words.letters.count < 60 else {
                Issue.record("到第 \(count) 个字“\(part.suffix(12))”：\n\(blocks)\n最后是\n\(whole)")
                return
            }
        }
    }

    private static func text(_ text: String) -> [Prose.Block] { [.paragraph([.text(text)])] }
    private static let long = String(repeating: "很长", count: 60)

    /// 没收尾的，当它已经收尾。
    @Test(arguments: [
        ("这是**重", [.paragraph([.text("这是"), .strong([.text("重")])])]),
        ("**先跑 *git", [.paragraph([.strong([.text("先跑 "), .emphasis([.text("git")])])])]),
        ("**请看 [官方", [.paragraph([.strong([.text("请看")])])]),
        ("**请看\\\n", [.paragraph([.strong([.text("请看")])])]),
        ("跑 `npm i", [.paragraph([.text("跑 "), .code("npm i")])]),
        ("看[文档](https://exam", [.paragraph([.text("看"), .link([.text("文档")], url: nil, title: nil)])]),
        ("看 https://example.c", [.paragraph([.text("看 "), .link([.text("https://example.c")], url: nil, title: nil)])]),
        ("$$\nx = \\fr", [.math("x = \\fr", closed: false)]),
        ("```py\nx = 1\n``", [.code(language: "py", "x = 1", closed: false)]),
    ] as [(String, [Prose.Block])]) func patched(part: String, blocks: [Prose.Block]) {
        #expect(Prose.parse(part, finished: false) == blocks)
        shows(part)
    }

    /// 看不出是什么的，先不给。
    @Test(arguments: [
        "**", "**[文", "[文", " ![图", " htt", "<", "<b", "<BR", "<br /", " $E = m", " $5", " $P(晴天) = \\text{很", " \\(a",
        "\n$[0, 1", "\n-", "\n---", "\n===", "\n1.", "\n- [x", "\n```py", "\n| 模型 | 价格 |", "\n| 模型 | 价格 |\n|---|--",
    ]) func held(tail: String) {
        #expect(Prose.parse("正文" + tail, finished: false) == Self.text("正文"))
        shows("正文" + tail)
    }

    /// 小标写完整了马上画，写到一半的先不给。
    @Test func cites() {
        for part in ["48。[^", "48。[^a"] { #expect(Prose.parse(part, finished: false, cites: ["a"]) == Self.text("48。")) }
        #expect(Prose.parse("48。[^a]", finished: false, cites: ["a"]) == [.paragraph([.text("48。"), .cite("a")])])
    }

    /// 看清楚了不是，就放出来。太长的也不等了。
    @Test(arguments: [
        "正文 a<b的时候", "正文 $5 和", "正文 $0.50 per", "正文 $PATH is set", "正文[注]在", "正文 [0, 1) 上", "正文 y = a*x", "正文 user_name", "正文[" + long, "正文 $" + String(repeating: "x+", count: 100) + "x",
    ]) func released(part: String) {
        #expect(Prose.parse(part, finished: false) == Self.text(part))
    }

    /// 表格里的钱，不用等到这一行写完才露面。
    @Test func moneyInTable() {
        let part = "| 模型 | 价格 | 上下文 |\n|---|---|---|\n| Claude | $3 | 200K"
        #expect(Prose.parse(part, finished: false) == Prose.parse(part, finished: true))
    }

    /// 写完了，就全都露面。
    private func shows(_ text: String) {
        let words = Prose.parse(text, finished: true).words
        #expect(words.letters == text.letters && words.isDrawn(from: text))
    }

    /// 每来一点就重新解析一次，六千字也得在几毫秒以内。
    /// 看准数字要开优化：swift test -c release -Xswiftc -enable-testing --filter speed
    @Test func speed() {
        let text = String(repeatElement(Samples.all.joined(separator: "\n\n"), count: 9).joined(separator: "\n\n").prefix(6000))
        let times = (0..<30).map { _ in ContinuousClock().measure { _ = Prose.parse(text, finished: false) } }.sorted()
        print("六千字解析一次：最快 \(times[0])，中间 \(times[15])")
        #expect(times[0] < .milliseconds(200))
    }
}
