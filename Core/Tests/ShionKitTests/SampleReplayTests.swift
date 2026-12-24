import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 两端共用的样例，照顺序喂给真的 Shion，每个 expect 都要对得上。
@MainActor @Suite struct SampleReplayTests {
    nonisolated static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../protocol/fixtures").standardizedFileURL
    nonisolated static let files = try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "jsonl" }.map(\.lastPathComponent).sorted()

    struct Step: Decodable { var step: String, state: Expected? }
    struct Expected: Decodable {
        var lines: [String]?, optimistic: [String]?, inert: [String]?, sessionIds: [String]?
        var texts: [String: String]?, phases: [String: String]?, inputs: [String: [String]]?, runs: [String: String]?, searches: [String: String]?, order: [String: [String]]?, files: [String: [InputFile]]?, cites: [String: [Cite]]?
        var unread: Bool?, folded: Bool?, pendingActionCount: Int?, hasOlder: Bool?, removed: Bool?, unpaired: Bool?, branchId: String?
    }

    @Test(arguments: files) func replay(_ file: String) throws {
        let jsonl = try String(contentsOf: Self.folder.appending(path: file), encoding: .utf8)
        var checked = 0
        for (row, line) in jsonl.split(separator: "\n").enumerated() {
            guard let want = try Wire.decode(Step.self, from: Data(line.utf8)).state else { continue }
            checked += 1
            let place: Comment = "\(file):\(row + 1)", shion = try Shion.replay(jsonl, steps: row), talk = shion.shown(in: .main)
            let lines = talk?.state.feed.lines ?? []
            var texts: [String: String] = [:], phases: [String: Phase] = [:], inputs: [String: [String]] = [:], runs: [String: String] = [:], inert: [String] = [], searches: [String: Search.State] = [:], order: [String: [String]] = [:], cites: [String: [Cite]] = [:]
            for case .answer(let answer) in lines { runs[answer.answerId] = answer.runId }
            for line in talk?.lines ?? [] {
                switch line.content {
                case .asked(let asked): phases[asked.id] = asked.phase
                case .answered(let answered):
                    phases[answered.id] = answered.phase; inputs[answered.id] = answered.questions; order[answered.id] = answered.blocks.map(\.id)
                    for block in answered.blocks { cites[block.id] = block.cites }
                    for block in answered.blocks { switch block.kind { case .text(let text): texts[block.id] = text; case .search(let search): searches[block.id] = search.state; case .unknown: inert.append(block.id) } }
                }
            }
            for (id, given) in want.files ?? [:] {
                let shown = talk?.lines.lazy.compactMap { if case .asked(let asked) = $0.content, asked.id == id { asked.files } else { nil } }.first
                #expect(shown?.map { InputFile(id: $0.hash, name: $0.name, mediaType: $0.mediaType, size: $0.size, durationMs: $0.durationMs, recording: $0.recording, transcript: $0.transcript, readUntilMs: $0.readUntilMs, unread: $0.unread) }
                        == given.map { var file = $0; file.unread = file.unread ?? false; return file }, place)      // 没说的就是还没定，先不算没读到
            }
            if let ids = want.lines { #expect(lines.map(\.id) == ids, place) }
            if let ids = want.optimistic {
                #expect((talk?.lines ?? []).map(\.id).filter { id in !lines.contains { $0.id == id } } == ids, place)
            }
            if let ids = want.inert { #expect(inert == ids, place) }
            for (id, text) in want.texts ?? [:] { #expect(texts[id].map { Array($0.utf16) } == Array(text.utf16), place) }
            for (id, list) in want.cites ?? [:] { #expect(cites[id] == list, place) }
            for (id, phase) in want.phases ?? [:] { #expect(phases[id].map { "\($0)" } == phase, place) }
            for (id, list) in want.inputs ?? [:] { #expect(inputs[id] == list, place) }
            for (id, state) in want.searches ?? [:] { #expect(searches[id].map { "\($0)" } == state, place) }
            for (id, ids) in want.order ?? [:] { #expect(order[id] == ids, place) }
            for (id, run) in want.runs ?? [:] { #expect(runs[id] == run, place) }
            if let older = want.hasOlder { #expect(talk?.hasOlder == older, place) }
            if let removed = want.removed { #expect((talk?.removed ?? true) == removed, place) }
            if let unread = want.unread { #expect(talk?.head?.unread == unread, place) }
            if let folded = want.folded { #expect(talk?.head?.folded == folded, place) }
            if let branch = want.branchId { #expect(talk?.state.branch == branch, place) }
            if let gone = want.unpaired { #expect((shion.link == .unpaired(problem: Problem(.revoked))) == gone, place) }
            if let count = want.pendingActionCount { #expect(shion.pendingActionCount == count, place) }
            if let ids = want.sessionIds { #expect(shion.talks.map(\.id) == ids, place) }
        }
        #expect(checked > 0)
    }

    /// 还在发、服务端没回音的时候，自己录的那张卡片也认得是录音，不会先当成普通音频画一下。
    @Test func aRecordingIsOneFromTheStart() throws {
        let jsonl = try String(contentsOf: Self.folder.appending(path: "12-recording.jsonl"), encoding: .utf8)
        let cards = try (0...jsonl.split(separator: "\n").count).compactMap { steps -> Attached? in
            guard case .asked(let asked)? = try Shion.replay(jsonl, steps: steps).shown(in: .main)?.lines.first?.content else { return nil }
            return asked.files.first
        }
        #expect(cards.count > 5 && cards.allSatisfy { $0.recording?.sources == [.computer, .microphone] })
    }

    /// 搜到的、打开读过的、没查成的分得开；读过的取得回当时那一版，没引用的也一样。
    @Test func pagesSheOpened() throws {
        let jsonl = try String(contentsOf: Self.folder.appending(path: "14-web-pages.jsonl"), encoding: .utf8), shion = try Shion.replay(jsonl)
        let answer = try #require(shion.shown(in: .main)?.lines.compactMap { if case .answered(let answer) = $0.content { answer } else { nil } }.first)
        let searches = answer.blocks.compactMap { if case .search(let search) = $0.kind { search } else { nil } }
        #expect(searches.map(\.url?.absoluteString) == [nil, "https://library.example.org/calendar", "https://library.example.org/events", nil])
        #expect(searches.map(\.opened?.name) == [nil, "示例图书馆开放时间", "活动通知", nil] && searches.map(\.problem?.code) == [nil, nil, nil, "search_rate_limited"])
        let cite = try #require(answer.blocks.last?.cites.first), page = try #require(searches[1].opened)
        #expect(cite.link == searches[1].url && cite.fileId == page.fileId)
        #expect(Attached(page) == Attached(hash: page.fileId, name: "示例图书馆开放时间.txt", mediaType: "text/plain", size: 0) && Attached(cite) == Attached(page))
    }

    /// 网页的标题里带着点，从打开记录进去、从出处进去，拿到的是同一份文字；用户带的文件还是原来的名字。
    @Test func aTitleThatLooksLikeAFile() {
        let title = "读书会 3.14.pdf", page = OpenedPage(fileId: "f", name: title, at: .now)
        #expect(Attached(page).name == title + ".txt" && Attached(Cite(mark: "a", fileId: "f", name: title, quote: "q", found: true, url: "https://a.example/")) == Attached(page))
        #expect(Attached(Cite(mark: "a", fileId: "f", name: title, quote: "q", found: true)).name == title)
    }

    /// 点得开的只有网页。
    @Test(arguments: ["file:///etc/hosts", "javascript:alert(1)", "shion://x", "https://", "不是地址", "https://user@a.example/", "https://user:pass@a.example/", "HTTPS://a.example/一?q=二"]) func onlyWebAddresses(_ text: String) {
        #expect((Cite(mark: "a", fileId: "f", name: "n", quote: "q", found: true, url: text).link != nil) == text.hasPrefix("HTTPS://a"))
    }

    /// 样例里的 resubscribe：缺了一帧就要求重订，之后旧的那一串不再往下拼。
    @Test func aMissingFrameAsksAgain() throws {
        var state = TalkState(session: "S1", branch: "B1", isNew: false)
        state.watching(as: "s")
        let answer = Answer(answerId: "A", runId: "R", inputIds: [], modelId: "m", blocks: [.text(TextBlock(id: "T", text: "报名"))], phase: .running, at: .now)
        let head = SessionSummary(sessionId: "S1", activeBranchId: "B1", origin: .user, modelId: "m", state: .running, unread: false, needsAction: false, updatedAt: .now)
        _ = state.take(.snapshot(Snapshot(sub: "s", n: 0, value: .session(SessionView(summary: head, lines: [.answer(answer)], hasOlder: false)))))
        #expect(state.take(.append(Append(sub: "s", n: 2, answerId: "A", blockId: "T", text: "后半句"))) == [.watch])
        #expect(state.rows == [.answered(Answered(answer))])
        #expect(state.take(.append(Append(sub: "s", n: 1, answerId: "没有这行", blockId: "T", text: "x"))) == [.watch])
        // 对不上之后，旧的一串不能再往下接，等新的整份
        #expect(state.take(.append(Append(sub: "s", n: 2, answerId: "A", blockId: "T", text: "后半句"))) == [])
        #expect(state.rows == [.answered(Answered(answer))])
        state.watching(as: "s2")
        _ = state.take(.snapshot(Snapshot(sub: "s2", n: 0, value: .session(SessionView(summary: head, lines: [.answer(answer)], hasOlder: false)))))
        #expect(state.take(.append(Append(sub: "s2", n: 1, answerId: "A", blockId: "T", text: "表"))) == [.send])
    }

    /// 点了停就断线，另一台接着重答：沿用同一行，但是新的一次，不能还画成停了。
    @Test func anotherMacsRetryIsNotFrozen() {
        var state = TalkState(session: "S1", branch: "B1", isNew: false)
        func view(_ sub: String, run: String) -> ServerFrame {
            let head = SessionSummary(sessionId: "S1", activeBranchId: "B1", origin: .user, modelId: "m", state: .running, unread: false, needsAction: false, updatedAt: .now)
            let answer = Answer(answerId: "A", runId: run, inputIds: ["Q"], modelId: "m", blocks: [.text(TextBlock(id: "T", text: run))], phase: .running, at: .now)
            return .snapshot(Snapshot(sub: sub, n: 0, value: .session(SessionView(summary: head, lines: [.input(Input(inputId: "Q", text: "问", phase: .running, at: .now)), .answer(answer)], hasOlder: false))))
        }
        func shown() -> String { if case .answered(let answer)? = state.rows.last { "\(answer.phase) \(answer.blocks.map(\.kind))" } else { "" } }
        state.watching(as: "s1"); _ = state.take(view("s1", run: "R1"))
        _ = state.stop("A")
        #expect(shown() == #"stopped [ShionKit.Block.Kind.text("R1")]"#)
        state.watching(as: "s2"); _ = state.take(view("s2", run: "R1"))
        #expect(shown() == #"stopped [ShionKit.Block.Kind.text("R1")]"#, "还是那一次，照旧冻着")
        state.watching(as: "s3"); _ = state.take(view("s3", run: "R2"))
        #expect(shown() == #"running [ShionKit.Block.Kind.text("R2")]"#)
        #expect(state.stopTarget == "A" && state.stop("A").first == .stop(StopTarget(type: .run, id: "R2")))
    }

    /// 正查着的时候点停：查过的照旧，没查完的画成没查完，不再转。
    @Test func stoppingInTheMiddleOfASearch() {
        var state = TalkState(session: "S1", branch: "B1", isNew: false)
        func search(_ id: String, _ now: SearchDataState) -> ShionProtocol.Block { .search(SearchBlock(id: id, fallbackText: id, data: SearchData(tool: "t", query: id, state: now))) }
        let answer = Answer(answerId: "A", runId: "R", inputIds: ["Q"], modelId: "m", blocks: [search("一", .done), search("二", .running)], phase: .running, at: .now)
        let head = SessionSummary(sessionId: "S1", activeBranchId: "B1", origin: .user, modelId: "m", state: .running, unread: false, needsAction: false, updatedAt: .now)
        state.watching(as: "s")
        _ = state.take(.snapshot(Snapshot(sub: "s", n: 0, value: .session(SessionView(summary: head, lines: [.input(input(.running)), .answer(answer)], hasOlder: false)))))
        _ = state.stop("A")
        guard case .answered(let shown)? = state.rows.last else { Issue.record("没有回答"); return }
        #expect(shown.blocks.map(\.kind) == [.search(Search(query: "一", tool: "t", state: .done)), .search(Search(query: "二", tool: "t", state: .stopped))])
    }

    /// 重答还没开始就点停：停得到它；停好了，马上能再点重答。
    @Test(arguments: [true, false]) func stoppingARetryBeforeItStarts(replied: Bool) {
        var state = retrying(replied: replied)
        _ = state.take(view("s2", [input(.queued)], of: &state))        // 排着的时候还重连过一次
        let target = replied ? StopTarget(type: .run, id: "R2") : StopTarget(type: .retry, id: "again")
        #expect(state.stopTarget == "Q" && state.stop("Q").first == .stop(target))
        _ = state.take(.put(Put(sub: "s2", n: 1, item: .input(input(.stopped)))))
        #expect(state.stops == [target], "停还没有回音，要记着")
        _ = state.stopAnswered(target, never: false)
        #expect(state.outbox.isEmpty && state.stops.isEmpty && state.retryTarget == "Q")
    }

    /// 重答都答完了，回音才到：马上放下，不再画停止按钮。
    @Test func aRetryThatFinishedBeforeTheReply() {
        var state = retrying(replied: false)
        let answer = Answer(answerId: "A", runId: "R2", inputIds: ["Q"], modelId: "m", blocks: [], phase: .done, at: .now)
        _ = state.take(.put(Put(sub: "s", n: 1, item: .input(input(.done))))); _ = state.take(.put(Put(sub: "s", n: 2, item: .answer(answer))))
        _ = state.replied("again", .accepted(run: "R2"))
        #expect(state.outbox.isEmpty && state.stopTarget == nil)
    }

    /// 停过的一句，刚点了重答。
    private func retrying(replied: Bool) -> TalkState {
        var state = TalkState(session: "S1", branch: "B1", isNew: false)
        _ = state.take(view("s", [input(.stopped)], of: &state))
        _ = state.ask(Outgoing(id: "again", text: "", body: Data(), at: .now, after: nil, again: state.again)); _ = state.sendNext()
        if replied { _ = state.replied("again", .accepted(run: "R2")) }
        return state
    }
    private func input(_ phase: InputPhase) -> Input { Input(inputId: "Q", text: "问", phase: phase, at: Date(timeIntervalSince1970: 0)) }
    private func view(_ sub: String, _ inputs: [Input], of state: inout TalkState) -> ServerFrame {
        let head = SessionSummary(sessionId: "S1", activeBranchId: "B1", origin: .user, modelId: "m", state: .idle, unread: false, needsAction: false, updatedAt: .now)
        state.watching(as: sub)
        return .snapshot(Snapshot(sub: sub, n: 0, value: .session(SessionView(summary: head, lines: inputs.map { .input($0) }, hasOlder: false))))
    }
}
