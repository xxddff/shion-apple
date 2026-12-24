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
        var texts: [String: String]?, phases: [String: String]?, inputs: [String: [String]]?, runs: [String: String]?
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
            var texts: [String: String] = [:], phases: [String: Phase] = [:], inputs: [String: [String]] = [:], runs: [String: String] = [:], inert: [String] = []
            for case .answer(let answer) in lines { runs[answer.answerId] = answer.runId }
            for line in talk?.lines ?? [] {
                switch line.content {
                case .asked(let asked): phases[asked.id] = asked.phase
                case .answered(let answered):
                    phases[answered.id] = answered.phase; inputs[answered.id] = answered.questions
                    for block in answered.blocks { switch block.kind { case .text(let text): texts[block.id] = text; case .unknown: inert.append(block.id) } }
                }
            }
            if let ids = want.lines { #expect(lines.map(\.id) == ids, place) }
            if let ids = want.optimistic {
                #expect((talk?.lines ?? []).map(\.id).filter { id in !lines.contains { $0.id == id } } == ids, place)
            }
            if let ids = want.inert { #expect(inert == ids, place) }
            for (id, text) in want.texts ?? [:] { #expect(texts[id].map { Array($0.utf16) } == Array(text.utf16), place) }
            for (id, phase) in want.phases ?? [:] { #expect(phases[id].map { "\($0)" } == phase, place) }
            for (id, list) in want.inputs ?? [:] { #expect(inputs[id] == list, place) }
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
}
