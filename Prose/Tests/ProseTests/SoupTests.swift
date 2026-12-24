import Testing
@testable import Prose

/// 用随机拼出来的 Markdown 试。什么乱七八糟的写法都有，字一个都不能少，次序也不能乱。
@Suite struct SoupTests {
    static let pieces = [
        "山田さん", "重点", "先看缺失值", "データを確認", "Swift", "the model", "，", "。", "：", "（", "）", "“", "”", "、", "！", "⚠️", "1", "20", " ", " ", " ",
        "**", "**", "*", "*", "_", "__", "~~", "~", "`", "`", "``", "$", "$", "$$", "\\(", "\\)", "\\[", "\\]", "\\", "\\\\", "\\frac{a}{b}", "x_i",
        "[", "]", "](", "![", ")", "(", "](https://example.ac.jp/a_b)", "](README.md \"标题\")", "[注]: ", "[^1]", "[^1]: ", "[x] ", "[ ] ",
        "https://example.ac.jp/guide", "<https://example.com/a>", "www.example.com",
        "<br>", "<br/>", "<br />", "<details>", "<!-- ", "-->", "<", ">", "&", "^", "|", "|", " | ", "!", ":", "\"", "'", "=", "+", "-", "#", ".",
        "\n", "\n", "\n", "\n", "\n\n", "\n\n", "\n> ", "\n- ", "\n  - ", "\n1. ", "\n2. ", "\n   ", "\n    ", "\n# ", "\n## ", "\n---\n", "\n===\n", "\n***\n",
        "\n```python\n", "\n```\n", "\n~~~\n", "\n   ```\n", "\n| 模型 | 价格 |\n|---|---:|\n", "\n| ", " |\n", "\n|---|---|\n", "\n$$\n", "\n\\[\n",
    ]

    static func soup(_ seed: Int) -> String {
        var dice = Dice(state: UInt64(seed))
        return (0..<Int.random(in: 3...40, using: &dice)).map { _ in pieces.randomElement(using: &dice)! }.joined()
    }

    /// 表格每一行的格子都和列数一样多，界面按列去取才不会越界。
    private static func isEven(_ blocks: [Prose.Block]) -> Bool {
        blocks.allSatisfy { block in
            switch block {
            case .table(let table): ([table.header] + table.rows).allSatisfy { $0.count == table.columns.count }
            case .quote(let blocks): isEven(blocks)
            case .list(_, let items): items.allSatisfy { isEven($0.blocks) }
            default: true
            }
        }
    }

    /// 画出几个小标，原文就换几处，别的不动。
    private static func relabels(_ source: String, _ blocks: [Prose.Block]) -> Bool {
        let copy = Prose.relabel(source, ["1": "§"])
        return copy.count { $0 == "§" } == Prose.marks(blocks).count && copy.replacing("§", with: "[^1]") == source
    }

    @Test func nothingIsLost() {
        for seed in 0..<5000 {
            let source = Self.soup(seed), blocks = Prose.parse(source, finished: true, cites: ["1"]), words = blocks.words
            guard words.letters == source.letters, words.isDrawn(from: source), Self.isEven(blocks), Self.relabels(source, blocks) else {
                Issue.record("第 \(seed) 份：\n\(source.debugDescription)\n变成\n\(blocks)")
                return
            }
        }
    }

    /// 断在哪里都一样：露出来的是原文的开头，只有末尾一点还没给，也没有多出原文里没有的符号。
    @Test func anyCut() {
        for seed in 0..<5000 {
            let source = Self.soup(seed).unicodeScalars
            var dice = Dice(state: UInt64(seed))
            let part = String(source.prefix(Int.random(in: 1...source.count, using: &dice)))
            let blocks = Prose.parse(part, finished: false, cites: ["1"]), words = blocks.words
            guard part.letters.hasPrefix(words.letters), part.letters.count - words.letters.count < 200, words.isDrawn(from: part), Self.isEven(blocks) else {
                Issue.record("第 \(seed) 份：\n\(part.debugDescription)\n变成\n\(blocks)")
                return
            }
        }
    }
}

/// 每次都掷出同样的点数，失败了好重来。
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
