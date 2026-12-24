import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 回答里的出处怎么排号。
@Suite struct SourceTests {
    private func cite(_ mark: String, _ quote: String, name: String = "讲义.pdf", page: Int? = 3, found: Bool = true) -> ShionKit.Cite {
        Cite(mark: mark, fileId: "f", name: name, quote: quote, found: found, page: page)
    }
    /// 反引号里的不画。真的由 `Prose.marks` 来说，这里替它。
    private func sources(_ blocks: ShionKit.Block...) -> [Source] {
        Answered(id: "A", questions: ["Q"], model: "m", blocks: blocks, phase: .done, at: .now).sources { block in
            guard case .text(let text) = block.kind else { return [] }
            return text.replacing(/`[^`]*`/, with: "").matches(of: /\[\^(\w+)\]/).map { String($0.1) }
        }
    }

    /// 按读到的次序，不按给的次序；查过资料也接着往下排。
    @Test func numberedInReadingOrder() {
        let sources = sources(
            Block(id: "1", kind: .text("先说二[^b]，再说一[^a]。"), cites: [cite("a", "一"), cite("b", "二")]),
            Block(id: "2", kind: .search(Search(query: "截止", tool: "web", state: .done))),
            Block(id: "3", kind: .text("三[^c][^注]"), cites: [cite("c", "三", page: nil, found: false)])
        )
        #expect(sources.map(\.cite.quote) == ["二", "一", "三"] && sources.map(\.marks) == [["b"], ["a"], ["c"]])
        #expect(self.sources(Block(id: "1", kind: .text("没有出处[^a]"))).isEmpty)
    }

    /// 同一处再引一次还是同一个号。名字不同的、没对上的，各是各的。
    @Test func theSamePlaceKeepsItsNumber() {
        let sources = sources(
            Block(id: "1", kind: .text("一[^a]二[^b]，还是一[^a]"), cites: [cite("a", "一"), cite("b", "一", name: "抄件.pdf")]),
            Block(id: "2", kind: .text("又是一[^c]，页码不同[^d]，没对上[^e]"), cites: [cite("c", "一"), cite("d", "一", page: 4), cite("e", "一", found: false)])
        )
        #expect(sources.map(\.marks) == [["a", "c"], ["b"], ["d"], ["e"]])
    }

    /// 拿一条出处就能去取原件，不用先找到带着它的那句提问。
    @Test func openingTheOriginal() {
        let file = Attached(cite("a", "一", name: "讲义 第3回.pdf"))
        #expect(file.hash == "f" && file.name == "讲义 第3回.pdf" && !file.unread)
    }

    /// 只写在代码里的不占前面的号，不然正文第一个小标不是 1。
    @Test func onesInCodeComeLast() {
        let sources = sources(
            Block(id: "1", kind: .text("写作 `[^b]` 和 `[^x]`。先引甲[^a]，再引乙[^b]。"), cites: [cite("a", "甲"), cite("b", "乙"), cite("x", "丙")]),
            Block(id: "2", kind: .text("最后是丁[^d]"), cites: [cite("d", "丁")])
        )
        #expect(sources.map(\.cite.quote) == ["甲", "乙", "丁", "丙"])
    }
}
