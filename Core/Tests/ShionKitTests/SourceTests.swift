import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 回答里的出处怎么排号。
@Suite struct SourceTests {
    private func cite(_ mark: String, _ quote: String, name: String = "讲义.pdf", page: Int? = 3, found: Bool = true) -> ShionKit.Cite {
        Cite(mark: mark, fileId: "f", name: name, quote: quote, found: found, page: page)
    }
    private func answer(_ blocks: ShionKit.Block...) -> Answered {
        Answered(id: "A", questions: ["Q"], model: "m", blocks: blocks, phase: .done, at: .now)
    }

    /// 按读到的次序，不按给的次序；查过资料也接着往下排。
    @Test func numberedInReadingOrder() {
        let sources = answer(
            Block(id: "1", kind: .text("先说二[^b]，再说一[^a]。"), cites: [cite("a", "一"), cite("b", "二")]),
            Block(id: "2", kind: .search(Search(query: "截止", tool: "web", state: .done))),
            Block(id: "3", kind: .text("三[^c][^注]"), cites: [cite("c", "三", page: nil, found: false)])
        ).sources
        #expect(sources.map(\.cite.quote) == ["二", "一", "三"] && sources.map(\.marks) == [["b"], ["a"], ["c"]])
        #expect(answer(Block(id: "1", kind: .text("没有出处[^a]"))).sources.isEmpty)
    }

    /// 同一处再引一次还是同一个号。名字不同的、没对上的，各是各的。
    @Test func theSamePlaceKeepsItsNumber() {
        let sources = answer(
            Block(id: "1", kind: .text("一[^a]二[^b]"), cites: [cite("a", "一"), cite("b", "一", name: "抄件.pdf")]),
            Block(id: "2", kind: .text("又是一[^c]，页码不同[^d]，没对上[^e]"), cites: [cite("c", "一"), cite("d", "一", page: 4), cite("e", "一", found: false)])
        ).sources
        #expect(sources.map(\.marks) == [["a", "c"], ["b"], ["d"], ["e"]])
    }
}
