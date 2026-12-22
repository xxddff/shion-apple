import Foundation
import XCTest
import ShionProtocol
@testable import ShionKit

final class ShionGraphNavigationTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Step: Decodable {
            let thread: ThreadSummary
            let entryCount: Int
        }
        let file: LibraryFileItem
        let history: ThreadEntriesResponse
        let steps: [Step]

        static func load() throws -> Self {
            let url = try XCTUnwrap(Bundle.module.url(forResource: "object-graph", withExtension: "json", subdirectory: "Fixtures"))
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
    }

    private actor HistoryClient: ShionHTTPExecuting {
        let history: Data
        private(set) var paths: [String] = []

        init(_ response: ThreadEntriesResponse) throws {
            history = try JSONEncoder().encode(response)
        }

        func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
            let url = try XCTUnwrap(request.url)
            paths.append(url.absoluteString)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(bodyData)
            return (history, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    @MainActor func testColdGraphWaitsForExplicitHistoryLoadAndClearsOnEndpointChange() async throws {
        let fixture = try Fixture.load()
        let http = try HistoryClient(fixture.history)
        let config = ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")))
        let store = ShionStore(endpointConfig: config, keychainStore: .inMemory(), httpExecutor: http)
        let thread = try XCTUnwrap(fixture.steps.last?.thread)
        let key = ShionBranchKey(threadId: thread.threadId, branchId: "main")
        let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                          modelCatalog: ModelFixtures.catalog())
        store.applyBootstrap(BootstrapSnapshotResponse(welcome: welcome, threads: [thread], insights: [],
            libraryFiles: [fixture.file], audits: [], cards: [], watches: [], extensionPanels: []))
        let paper = ShionObjectGraph.ID.file(fixture.file.fileId)
        store.graphRoot = paper
        let before = await store.objectGraph()
        XCTAssertEqual(before.unloadedBranches, [key])
        XCTAssertTrue(before.connections(of: paper).isEmpty)
        XCTAssertNotNil(before.trial(from: paper, label: "study", to: .named("Project")))
        let initialRequests = await http.paths
        XCTAssertEqual(initialRequests, [])

        await store.loadThreadHistoryIfNeeded(threadId: key.threadId, branchId: key.branchId)
        let ready = await store.objectGraph()
        XCTAssertTrue(ready.unloadedBranches.isEmpty)
        let edge = try XCTUnwrap(ready.connections(of: paper).first)
        XCTAssertEqual(edge.answers.count, 2)
        XCTAssertEqual(edge.nextTurn, .notPinned)
        let requests = await http.paths
        XCTAssertEqual(requests, [config.threadEntriesURL(threadId: key.threadId, branchId: key.branchId).absoluteString])
        XCTAssertTrue(store.openGraphObject(.branch(key), entryId: edge.answers.first?.id))
        store.graphRoot = paper
        try store.saveConfiguration(ShionEndpointConfig(baseURL: XCTUnwrap(URL(string: "https://different.example.org"))))
        XCTAssertNil(store.graphRoot)
        XCTAssertNil(store.graphAnswerTarget)
        let empty = await store.objectGraph()
        XCTAssertTrue(empty.nodes.isEmpty)
    }

    @MainActor func testDeltasAndTentativeSourcesDoNotInvalidateCompletedHistory() async throws {
        let store = ShionStore.previewStore()
        let key = ShionBranchKey(threadId: "thr-study", branchId: "main")
        let receipt = try XCTUnwrap(store.turnsByBranch[key]?.first?.contextReceipts.first)
        let revision = store.receiptRevision
        let file = ShionObjectGraph.ID.file("file-pdf-1")
        func send(_ event: ThreadStreamPayloadEventKind, _ entry: String? = nil) throws {
            let message = ThreadStreamPayload(threadId: key.threadId, branchId: key.branchId, turnId: "live",
                                              entryId: entry, modelId: receipt.modelId, eventKind: event, delta: "text",
                                              contextReceipt: event == .textDelta ? nil : receipt)
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "live-\(event.rawValue)", timestamp: "",
                                       type: .threadStream, payload: try ShionJSONValue.encodeModel(message)))
        }
        try send(.textDelta)
        try send(.contextUpdated)
        let pending = await store.objectGraph()
        XCTAssertEqual(store.receiptRevision, revision)
        XCTAssertEqual(pending.connections(of: .branch(key)).first { $0.id.to == file }?.answers.map(\.id), ["a1"])
        try send(.turnComplete, "a2")
        let ready = await store.objectGraph()
        XCTAssertEqual(store.receiptRevision, revision + 1)
        XCTAssertEqual(ready.connections(of: .branch(key)).first { $0.id.to == file }?.answers.map(\.id), ["a2", "a1"])
    }

    /// Generated with the offline server at 9cdcbcb and a temporary SQLite
    /// database. Each step records the live summary and the history length.
    @MainActor func testRealServerHistoryAndBindingTransitionsAcrossRestart() async throws {
        let fixture = try Fixture.load()
        let history = fixture.history
        let key = ShionBranchKey(threadId: history.threadId, branchId: history.branchId)
        var states: [ShionObjectGraph.NextTurn?] = []
        var totals: [Int] = []
        for step in fixture.steps {
            let turns = ShionStore.buildTurnsFromHistoryEntries(Array(history.entries.prefix(step.entryCount)),
                                                               threadId: key.threadId, branchId: key.branchId)
            let graph = ShionObjectGraph(threads: [step.thread], files: [fixture.file], insights: [], turns: [key: turns])
            let links = graph.connections(of: .file(fixture.file.fileId))
            XCTAssertEqual(links.count, 1)
            let edge = try XCTUnwrap(links.first)
            states.append(edge.nextTurn)
            totals.append(edge.answers.count)
            if step.entryCount >= 6 {
                XCTAssertEqual(edge.answers.first?.models.count, 2)
                XCTAssertEqual(edge.answers.first?.id, history.entries[5].entryId)
            }
            if step.entryCount == 10 {
                XCTAssertEqual(graph.nodes[.branch(key)]?.decision, "Two weeks")
            }
        }
        XCTAssertEqual(states, [.linkedOnly, .linkedOnly, .pinned, .blocked, .linkedOnly, .notPinned])
        XCTAssertEqual(totals, [0, 1, 2, 2, 2, 2])
    }

    @MainActor func testPaperSearchExplainsQuestionDecisionAndEvidenceMatches() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let graph = await store.objectGraph()
        let paper = ShionObjectGraph.ID.file("file-pdf-1")
        let branch = ShionObjectGraph.ID.discussion("thr-study", "main")
        let risk = ShionObjectGraph.ID.insight("ins-gap-1")
        let audio = ShionObjectGraph.ID.file("file-audio-1")
        let match = try XCTUnwrap(graph.matches(from: paper, matching: "为什么定为两周？").first)
        XCTAssertEqual(match.path, [paper, branch])
        guard case .decision = match.reason else { return XCTFail("A matching decision does not establish a cause") }
        let prompt = try XCTUnwrap(graph.matches(from: paper, matching: "4月8日结课").first)
        XCTAssertEqual(prompt.path, [paper, branch])
        guard case .question = prompt.reason else { return XCTFail("Expected original question") }
        XCTAssertEqual(graph.paths(from: paper, matching: "14:22"), [[paper, risk, audio]])
        let offMain = await graph.search(from: paper, matching: "Weekly")
        XCTAssertEqual(offMain.map(\.path), [[paper, risk, audio]])
        XCTAssertEqual(graph.paths(from: paper, matching: "第 12 页"), [[paper, risk]])
        XCTAssertEqual(graph.paths(from: audio, matching: "p.12"), [[audio, risk, paper]])
        XCTAssertTrue(graph.paths(from: paper, matching: "14:21").isEmpty)
        XCTAssertEqual(graph.uniqueAnswerCount(for: paper), 2)
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testLoadedPaperToExactAnswerPreservesDraftAndPreview() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let id = ShionObjectGraph.ID.file("file-pdf-1")
        let main = ShionObjectGraph.ID.discussion("thr-study", "main")
        let draft = store.composerDraft(for: store.selectedThread)
        draft.promptText = "Unsent"
        store.focusLibrary("file-pdf-1")
        store.graphRoot = id
        let graph = await store.objectGraph()
        let edges = graph.connections(of: id)
        let mainEdge = try XCTUnwrap(edges.first { $0.id.from == main })
        let entry = try XCTUnwrap(mainEdge.answers.first?.id)
        XCTAssertEqual(entry, "a1")
        XCTAssertEqual(mainEdge.nextTurn, .linkedOnly)
        XCTAssertEqual(edges.first { $0.id.from == .discussion("thr-study", "week") }?.nextTurn, .pinned)
        XCTAssertTrue(graph.nodes[main]?.decision?.contains("22") == true)
        XCTAssertEqual(graph.paths(from: id, matching: "Weekly_Lab").first?.last, .file("file-audio-1"))
        XCTAssertEqual(store.activeWorkspaceSectionId, ShionStore.librarySectionId)
        XCTAssertFalse(store.openGraphObject(.discussion("thr-study", "week"), entryId: entry))
        XCTAssertEqual(store.graphRoot, id)
        XCTAssertTrue(store.openGraphObject(main, entryId: entry, beside: "file-pdf-1"))
        XCTAssertNil(store.graphRoot)
        XCTAssertEqual(store.readingFileId, "file-pdf-1")
        XCTAssertEqual(store.graphAnswerTarget, ThreadLocation(threadId: "thr-study", branchId: "main", entryId: entry))
        XCTAssertTrue(store.composerDraft(for: store.selectedThread) === draft)
        XCTAssertEqual(draft.promptText, "Unsent")
        XCTAssertTrue(draft.references.isEmpty && store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testOpenOtherBranchAndRejectStaleObjects() async throws {
        let store = ShionStore.previewStore()
        store.graphRoot = .file("file-pdf-1")
        XCTAssertFalse(store.openGraphObject(.file("removed")))
        XCTAssertFalse(store.openGraphObject(.insight("removed")))
        XCTAssertFalse(store.openGraphObject(.discussion("thr-study", "gone")))
        XCTAssertNotNil(store.graphRoot)
        XCTAssertTrue(store.openGraphObject(.discussion("thr-study", "week")))
        XCTAssertEqual(store.selectedThread?.activeBranchId, "week")
        XCTAssertNil(store.graphAnswerTarget)
        XCTAssertTrue(store.openGraphObject(.insight("ins-gap-1")))
        XCTAssertEqual(store.activeWorkspaceSectionId, ShionStore.insightsSectionId)
        XCTAssertTrue(store.openGraphObject(.file("file-audio-1")))
        XCTAssertEqual(store.selectedLibraryFileId, "file-audio-1")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testOnlyRecordedAndStillVisibleEvidenceCanJumpToPageOrTime() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let root = ShionObjectGraph.ID.insight("ins-gap-1")
        store.graphRoot = root
        let edges = await store.objectGraph().connections(of: root)
        let pdf = try XCTUnwrap(edges.first { $0.id.to == .file("file-pdf-1") })
        let audio = try XCTUnwrap(edges.first { $0.id.to == .file("file-audio-1") })
        XCTAssertEqual(pdf.locators, [.page(12)])
        XCTAssertEqual(audio.locators, [.second(862)])
        XCTAssertFalse(store.openGraphEvidence(pdf.id, at: .page(18)), "p.18 belongs to a different insight")
        XCTAssertFalse(store.openGraphEvidence(pdf.id, at: .second(862)))
        XCTAssertNil(store.activeCitationTarget)
        XCTAssertTrue(store.openGraphEvidence(pdf.id, at: .page(12)))
        XCTAssertEqual(store.activeCitationTarget?.pageNumber, 12)
        XCTAssertEqual(store.selectedLibraryFileId, "file-pdf-1")
        XCTAssertTrue(store.openGraphEvidence(audio.id, at: .second(862)))
        XCTAssertEqual(store.activeCitationTarget?.seekSeconds, 862)
        XCTAssertEqual(store.selectedLibraryFileId, "file-audio-1")
        let deletion = try ShionJSONValue.encodeModel(LibraryDeletedPayload(fileId: "file-pdf-1"))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c1", timestamp: "", type: .libraryDeleted, payload: deletion))
        XCTAssertFalse(store.openGraphEvidence(pdf.id, at: .page(12)))
        let after = await store.objectGraph()
        XCTAssertNil(after.nodes[.file("file-pdf-1")])
    }
}
