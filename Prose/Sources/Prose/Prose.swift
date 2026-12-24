import Markdown

/// 把回答里的 Markdown 解析成一棵树，界面照着画。
///
/// 照 CommonMark 和 GitHub 的规矩，为聊天里的中文改了几处：粗体的头尾可以挨着全角标点；单个的 `~`、数字中间的 `*` 不算标记；
/// 正文下一行的 `---` 是分割线，不是标题；HTML 只认 `<br>`，别的和没有出处的脚注、引用链接都当普通的字。认不出来的都原样留着，不丢字。
public enum Prose {
    /// finished 是 false：还在一段段来。末尾看不出是什么的几个字先不给，没收尾的当它已经收尾。
    /// 停了、断了也算 finished，不然那几个字就一直不露面。
    /// cites 是服务端给了出处的那几个标记：正文里的 `[^a]` 变成小标。没给的脚注、代码和公式里的，照原样。
    public static func parse(_ markdown: String, finished: Bool, cites: Set<String> = []) -> [Block] {
        Tree.blocks(Document(parsing: Mask.cover(markdown, finished: finished, cites: cites), options: .disableSmartOpts))
    }

    /// 写完了的原文，小标按表换个写法，别的一个字不动。复制原文时用：表里写 `["a": "[1]"]`，`[^a]` 就成了 `[1]`。
    public static func relabel(_ markdown: String, _ labels: [String: String]) -> String { Mask.relabel(markdown, labels) }

    public indirect enum Block: Equatable, Sendable {
        case heading(level: Int, [Inline])
        case paragraph([Inline])
        /// language 是围栏后面写的一整行。closed 是 false：还没看到收尾的围栏。
        case code(language: String?, String, closed: Bool)
        case quote([Block])
        /// start 是编号从几开始，空着就是圆点。
        case list(start: Int?, [Item])
        case table(Table)
        /// TeX 原文。closed 是 false：还没写完，排不出来。
        case math(String, closed: Bool)
        case rule
    }

    public struct Item: Equatable, Sendable {
        /// 勾选框，空着就是没有。
        public var checked: Bool?
        public var blocks: [Block]
    }

    /// 每一行的格子和 columns 一样多。
    public struct Table: Equatable, Sendable {
        public enum Alignment: Equatable, Sendable { case leading, center, trailing }
        public typealias Cell = [Inline]
        public var columns: [Alignment], header: [Cell], rows: [[Cell]]
    }

    public indirect enum Inline: Equatable, Sendable {
        case text(String)
        case strong([Inline]), emphasis([Inline]), strikethrough([Inline])
        case code(String)
        /// url 空着：网址还没来齐，先画成链接的样子，点不了。
        case link([Inline], url: String?, title: String?)
        /// 前面是图片的说明。外面的图不自动加载。
        case image([Inline], url: String?, title: String?)
        /// TeX 原文。没写完的不会出现。
        case math(String)
        /// 出处的小标，给的是标记，`[^a]` 就是 a。
        case cite(String)
        case lineBreak
    }
}
