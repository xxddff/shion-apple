import XCTest
import ShionProtocol
@testable import ShionKit

final class ShionObjectGraphTests: XCTestCase {
    typealias Graph = ShionObjectGraph
    let main = ShionBranchKey(threadId: "A", branchId: "main")
    let fork = ShionBranchKey(threadId: "A", branchId: "fork")
    let source = ContextSource(kind: .library, sourceId: "paper")
    let model = ModelSlotId(rawValue: "pi/shion-mock/alpha")
    let second = ModelSlotId(rawValue: "pi/shion-mock/beta")

    func file(_ id: String = "paper") -> LibraryFileItem {
        LibraryFileItem(fileId: id, filename: "Methods.pdf", relativePath: id, mimeType: "application/pdf",
                        sizeBytes: 123, mediaKind: .pdf, indexStatus: .indexed, createdAt: "", updatedAt: "")
    }

    func thread(_ id: String = "A", _ links: [ContextBinding] = [], fork: [ContextBinding]? = nil,
                parent: ThreadLocation? = nil, archived: Bool = false) -> ThreadSummary {
        var branches = [ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e", bindings: links)]
        if let fork {
            branches.append(ThreadBranchInfo(branchId: "fork", label: "alternative", headEntryId: "f",
                                             bindings: fork, decision: "Two weeks"))
        }
        return ThreadSummary(threadId: id, mode: .pinned, title: "Study", domain: .research, returnTo: parent,
                             activeBranchId: fork == nil ? "main" : "fork", branches: branches,
                             updatedAt: "", archived: archived)
    }

    func use(_ state: ContextUseState = .sent, _ source: ContextSource? = nil, chars: Int = 6) -> ContextUse {
        ContextUse(reference: ContextReference(source: source ?? self.source), label: "Old filename", origin: .agent,
                   lifetime: .pinned, reason: "agent_read", state: state, chars: chars)
    }

    func turn(_ entry: String?, _ items: [ContextUse], calls: Int = 1, complete: Bool = true,
              comparison: Bool = false, on key: ShionBranchKey? = nil) -> ShionConversationTurn {
        let models = comparison ? [model, second] : [model]
        let location = key ?? main
        var turn = ShionConversationTurn(turnId: "t", threadId: location.threadId, branchId: location.branchId,
            userPrompt: "Question", modelOrder: models, isComplete: complete, createdAt: "")
        for id in models {
            turn.responsesByModel[id] = ShionModelStreamResponse(turnId: "t", entryId: entry, modelId: id,
                                                                 text: "Private answer", isStreaming: false)
            turn.contextReceipts.append(ContextReceipt(turnId: "t", modelId: id, provider: "mock", model: id.rawValue,
                                                       items: items, calls: calls))
        }
        return turn
    }

    func testPaperFindsBranchesWithIndependentPoliciesAndDecisions() {
        let link = ContextBinding(source: source, label: "old", linkedBy: .user)
        let pin = ContextBinding(source: source, label: "old", pinnedBy: .agent, linkedBy: .user)
        let block = ContextBinding(source: source, label: "old", pinnedBy: .user, linkedBy: .user, blocked: true)
        let graph = Graph(threads: [thread("A", [link], fork: [pin]), thread("B", [block])],
                          files: [file(), file("another")], insights: [], turns: [:])
        XCTAssertEqual(graph.connections(of: .file("paper")).count, 3)
        XCTAssertEqual(graph.connections(of: .branch(main)).first?.nextTurn, .linkedOnly)
        XCTAssertEqual(graph.connections(of: .branch(fork)).first?.nextTurn, .pinned)
        XCTAssertEqual(graph.connections(of: .discussion("B", "main")).first?.nextTurn, .blocked)
        XCTAssertNil(graph.nodes[.branch(main)]?.decision)
        XCTAssertEqual(graph.nodes[.branch(fork)]?.decision, "Two weeks")
        XCTAssertEqual(graph.nodes[.file("paper")]?.title, "Methods.pdf")
        XCTAssertEqual(graph.nodes[.file("paper")]?.filePath, "paper")
        XCTAssertEqual(graph.nodes[.file("another")]?.filePath, "another")
        XCTAssertTrue(graph.connections(of: .file("another")).isEmpty)
        XCTAssertTrue(graph.connections(of: .file("paper")).allSatisfy(\.answers.isEmpty))
    }

    func testPastDeliveryDoesNotPinAndComparisonCountsOneEntry() throws {
        let first = turn("first", [use(), use(), use(.truncated)], comparison: true)
        let last = turn("last", [use()])
        let graph = Graph(threads: [thread("A", [], fork: [])], files: [file()], insights: [],
                          turns: [main: [first, first, last], fork: [first]])
        let edge = try XCTUnwrap(graph.connections(of: .file("paper")).first)
        XCTAssertEqual(edge.id.from, .branch(main))
        XCTAssertEqual(edge.nextTurn, .notPinned)
        XCTAssertEqual(edge.answers.map(\.id), ["last", "first"])
        XCTAssertEqual(edge.answers.last?.models, [model, second])
        XCTAssertEqual(edge.answers.last?.truncated, true)
        XCTAssertTrue(graph.connections(of: .branch(fork)).isEmpty)
    }

    func testOnlyDeliveredMaterialOnCompletedIdentifiableAnswersCounts() {
        var stream = turn("stream", [use()])
        stream.responsesByModel[model]?.isStreaming = true
        let turns = [stream, turn(nil, [use()]), turn("", [use()]), turn("aborted", [use()], complete: false),
                     turn("not-called", [use()], calls: 0), turn("empty", [use(chars: 0)]),
                     turn("failed", [use(.blocked), use(.overBudget), use(.unavailable)]),
                     turn("self", [use(.sent, ContextSource(kind: .thread, sourceId: "A", branchId: "main"))]),
                     turn("temporary", [use(.sent, ContextSource(kind: .snapshot, sourceId: "paper"))])]
        let graph = Graph(threads: [thread()], files: [file()], insights: [], turns: [main: turns])
        XCTAssertTrue(graph.connections(of: .branch(main)).isEmpty)
    }

    func testOneAnswerSharedByTwoLoadedBranchesKeepsBothPaths() throws {
        let other = ShionBranchKey(threadId: "B", branchId: "main")
        let paper = Graph.ID.file("paper")
        let history = [main: [turn("e", [use(), use()], comparison: true)],
                       fork: [turn("e", [use()], on: fork)],
                       other: [turn("e", [use()], on: other)]]
        let graph = Graph(threads: [thread("A", [], fork: []), thread("B")], files: [file()], insights: [], turns: history)
        XCTAssertEqual(graph.uniqueAnswerCount(for: paper), 2)
        XCTAssertEqual(graph.connections(of: paper).count, 3)
        for edge in graph.connections(of: paper) {
            let answer = try XCTUnwrap(edge.answers.first)
            XCTAssertEqual(graph.isShared(answer, on: edge), edge.id.from != .branch(other))
        }
        let block = ContextBinding(source: source, label: "paper", blocked: true)
        let hidden = Graph(threads: [thread("A", [block], fork: [])], files: [file()], insights: [], turns: history)
        XCTAssertEqual(hidden.uniqueAnswerCount(for: paper), 1)
        let route = try XCTUnwrap(hidden.connections(of: .branch(fork)).first)
        XCTAssertFalse(hidden.isShared(try XCTUnwrap(route.answers.first), on: route))
    }

    func testSearchUsesOnlyVisibleQuestionsAndTrialNames() throws {
        let paper = Graph.ID.file("paper")
        let block = ContextBinding(source: source, label: "paper", blocked: true)
        let hidden = Graph(threads: [thread("A", [block])], files: [file()], insights: [], turns: [main: [turn("e", [use()])]])
        XCTAssertEqual(hidden.uniqueAnswerCount(for: paper), 0)
        XCTAssertTrue(hidden.paths(from: paper, matching: "Question").isEmpty)
        let base = Graph(threads: [thread()], files: [file()], insights: [], turns: [main: [turn("e", [use()])]])
        XCTAssertTrue(base.paths(from: paper, matching: "Private answer").isEmpty)
        let trial = try XCTUnwrap(base.trial(from: paper, label: "所属项目", to: .named("记忆保持研究")))
        let match = try XCTUnwrap(base.adding([trial]).matches(from: paper, matching: "所属项目").first)
        guard case .trial("所属项目") = match.reason else { return XCTFail("Expected temporary link match") }
        XCTAssertTrue(base.paths(from: paper, matching: "所属项目").isEmpty)
    }

    func testInsightLinksFilesDirectlyAndFindsAnIndirectDecision() {
        let evidence = [EvidenceCite(sourceType: .vpsLibrary, label: "p.12", fileId: "paper"),
                        EvidenceCite(sourceType: .vpsLibrary, label: "p.13", fileId: "paper"),
                        EvidenceCite(sourceType: .audioRecording, label: "14:22", fileId: "audio")]
        let insight = InsightItem(insightId: "paper", kind: .problemGap, domain: .research, status: .active,
                                  title: "Attrition", summary: "", sourceFileId: "paper",
                                  evidence: evidence, createdAt: "", updatedAt: "")
        let link = ContextBinding(source: source, label: "", linkedBy: .user)
        let graph = Graph(threads: [thread("A", [], fork: [link])], files: [file(), file("audio")],
                          insights: [insight], turns: [:])
        XCTAssertEqual(graph.connections(of: .insight("paper")).count, 2)
        XCTAssertTrue(graph.connections(of: .insight("paper")).allSatisfy { $0.isEvidence && $0.nextTurn == nil })
        XCTAssertEqual(graph.paths(from: .file("audio"), matching: " weeks "),
                       [[.file("audio"), .insight("paper"), .file("paper"), .branch(fork)]])
    }

    func testReciprocalLinksAndNestedAsidesKeepOriginalDirectionAndTerminate() {
        let aToB = ContextBinding(source: ContextSource(kind: .thread, sourceId: "B", branchId: "main"),
                                  label: "B", linkedBy: .user)
        let bToA = ContextBinding(source: ContextSource(kind: .thread, sourceId: "A", branchId: "main"),
                                  label: "A", pinnedBy: .user)
        let a = thread("A", [aToB], fork: [])
        let b = thread("B", [bToA], fork: [], parent: ThreadLocation(threadId: "A", branchId: "fork"))
        let c = thread("C", parent: ThreadLocation(threadId: "B", branchId: "main"))
        let graph = Graph(threads: [a, b, c], files: [], insights: [], turns: [:])
        let edges = graph.connections(of: .discussion("B", "main"))
        XCTAssertEqual(edges.count, 4)
        XCTAssertEqual(edges.first { $0.id.from == .branch(main) }?.nextTurn, .linkedOnly)
        XCTAssertEqual(edges.first { $0.id.to == .branch(main) }?.nextTurn, .pinned)
        XCTAssertTrue(graph.connections(of: .discussion("B", "fork")).isEmpty)
        XCTAssertEqual(graph.paths(from: .discussion("C", "main"), matching: "alternative"),
                       [[.discussion("C", "main"), .discussion("B", "main"), .branch(fork)]])
        XCTAssertTrue(graph.paths(from: .branch(main), matching: "missing").isEmpty)
        XCTAssertEqual(graph.paths(from: .branch(main), matching: "study", limit: 1).count, 1)
    }

    func testMissingDeletedArchivedAndPendingObjectsCannotBeRevivedFromHistory() {
        let sources = [source, ContextSource(kind: .insight, sourceId: "archived"),
                       ContextSource(kind: .thread, sourceId: "B", branchId: "main"),
                       ContextSource(kind: .thread, sourceId: "C"),
                       ContextSource(kind: .thread, sourceId: "C", branchId: "gone")]
        let a = thread("A", sources.map { ContextBinding(source: $0, label: "stale", linkedBy: .user) })
        let archived = InsightItem(insightId: "archived", kind: .researchIdea, domain: .research, status: .archived,
                                   title: "Old", summary: "", createdAt: "", updatedAt: "")
        let graph = Graph(threads: [a, thread("B", archived: true), thread("C"), thread("pending-1")],
                          files: [], insights: [archived], turns: [main: [turn("e", sources.map { use(.sent, $0) })]])
        XCTAssertEqual(Set(graph.nodes.keys), [.branch(main), .discussion("C", "main")])
        XCTAssertTrue(graph.connections(of: .branch(main)).isEmpty)
    }

    func testPaperToProjectExperimentPersonAndTaskStaysInTrial() throws {
        let graph = Graph(threads: [], files: [file()], insights: [], turns: [:])
        var trials: [Graph.Trial] = []
        var path: [Graph.ID] = [.file("paper")]
        for (relation, title) in [("Project", "Retention study"), ("Contains", "Follow-up"),
                                  ("Led by", "Lin"), ("Next task", "Prepare test forms")] {
            let trial = try XCTUnwrap(graph.adding(trials).trial(from: try XCTUnwrap(path.last),
                                                               label: relation, to: .named(title)))
            path.append(trial.to)
            trials.append(trial)
        }
        let result = graph.adding(trials)
        XCTAssertEqual(result.paths(from: .file("paper"), matching: "forms"), [path])
        XCTAssertEqual(result.paths(from: path[4], matching: "methods"), [path.reversed()])
        for node in path {
            for edge in result.connections(of: node) {
                XCTAssertNil(edge.nextTurn)
                XCTAssertTrue(edge.answers.isEmpty)
                XCTAssertNotNil(edge.trialLabel)
            }
        }
        trials.removeLast()
        XCTAssertNil(graph.adding(trials).nodes[path[4]])
        XCTAssertEqual(graph.nodes.count, 1)
        XCTAssertTrue(graph.connections(of: .file("paper")).isEmpty)
    }

    func testTrialCanConnectTwoRealFilesAndCannotReviveMissingSources() throws {
        let base = Graph(threads: [], files: [file(), file("notes")], insights: [], turns: [:])
        let paper = Graph.ID.file("paper"), notes = Graph.ID.file("notes")
        let edge = try XCTUnwrap(base.trial(from: paper, label: "  Appendix  ", to: .existing(notes)))
        let joined = base.adding([edge])
        XCTAssertEqual(joined.connections(of: notes).first?.trialLabel, "Appendix")
        XCTAssertNil(joined.trial(from: notes, label: "dup", to: .existing(paper)))
        XCTAssertNil(joined.trial(from: paper, label: "self", to: .existing(paper)))
        XCTAssertNil(joined.trial(from: paper, label: " ", to: .named("project")))
        XCTAssertNil(joined.trial(from: paper, label: "for", to: .named("\n")))
        XCTAssertNil(joined.trial(from: paper, label: "for", to: .named(String(repeating: "a", count: 121))))
        let deleted = Graph(threads: [], files: [file("notes")], insights: [], turns: [:])
        XCTAssertTrue(deleted.adding([edge]).connections(of: notes).isEmpty)
    }

    func testBlockOverridesNewTrialAndHistoricalReceiptForPathSearch() throws {
        let base = Graph(threads: [thread()], files: [file()], insights: [], turns: [:])
        let trial = try XCTUnwrap(base.trial(from: .file("paper"), label: "for", to: .existing(.branch(main))))
        let blocked = thread("A", [ContextBinding(source: source, label: "paper", pinnedBy: .user, blocked: true)])
        let graph = Graph(threads: [blocked], files: [file()], insights: [], turns: [main: [turn("e", [use()])]])
            .adding([trial])
        let edge = try XCTUnwrap(graph.connections(of: .branch(main)).first)
        XCTAssertEqual(edge.nextTurn, .blocked)
        XCTAssertEqual(edge.answers.count, 1)
        XCTAssertNil(edge.trialLabel)
        XCTAssertTrue(graph.paths(from: .file("paper"), matching: "Study").isEmpty)
        XCTAssertFalse(graph.canConnect(.file("paper"), to: .branch(main)))
    }
}
