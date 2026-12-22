import Foundation
import XCTest
import ShionProtocol
@testable import ShionKit

final class GraphReviewTests: XCTestCase {
    struct Sample: Decodable {
        let files: [LibraryFileItem]
        let snapshot: GraphRelationSnapshot
        let details: [GraphRelationDetail]

        static func load() throws -> Self {
            let url = try XCTUnwrap(Bundle.module.url(forResource: "graph-review", withExtension: "json", subdirectory: "Fixtures"))
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
    }

    private actor Client: ShionHTTPExecuting {
        let snapshot: Data
        private(set) var paths: [String] = []
        init(_ value: GraphRelationSnapshot) throws { snapshot = try JSONEncoder().encode(value) }

        func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer demo-key")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(bodyData)
            paths.append(url.absoluteString)
            return (snapshot, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    func testRealGatewayResponseAdmitsOnlyEffectiveClaimsWithCurrentSources() throws {
        let sample = try Sample.load()
        let rows = sample.snapshot.records
        XCTAssertEqual(rows.filter { $0.state == .pending }.count, 3)
        let graph = ShionObjectGraph(threads: [], files: sample.files, insights: [], turns: [:], relations: rows)
        let source = ShionObjectGraph.ID.file("lib_graph_november")
        XCTAssertEqual(graph.paths(from: source, matching: "记忆保持研究"),
                       [[source, .entity("lab:exp2"), .entity("lab:study")]])
        for label in ["小林", "三周", "两周"] { XCTAssertTrue(graph.paths(from: source, matching: label).isEmpty) }
        XCTAssertEqual(graph.paths(from: source, matching: "一周"), [[source, .entity("lab:exp2"), .entity("lab:oneweek")]])
        let deleted = ShionObjectGraph(threads: [], files: sample.files.filter { $0.fileId == "lib_graph_november" },
                                       insights: [], turns: [:], relations: rows)
        XCTAssertNil(deleted.nodes[.entity("lab:oneweek")])
        XCTAssertTrue(sample.details.contains { $0.record.line == 4 && $0.quote.contains("减少短期熟悉感") })
    }

    func testDraftDoesNotGuessIdentityOrOverwriteOldDecision() throws {
        let snapshot = try Sample.load().snapshot
        let new = try XCTUnwrap(snapshot.records.first { $0.object == "两周" })
        let old = try XCTUnwrap(snapshot.records.first { $0.object == "一周" })
        let proposal = try XCTUnwrap(snapshot.records.first { $0.kind == .proposal })
        XCTAssertNil(ShionRelationDraft(record: proposal, snapshot: snapshot).update)
        var proposedEdit = ShionRelationDraft(record: proposal, snapshot: snapshot)
        proposedEdit.editing = true
        proposedEdit.object = "21 天"
        proposedEdit.note = "统一单位"
        let amended = try XCTUnwrap(proposedEdit.update)
        XCTAssertEqual(amended.action, .amend)
        XCTAssertNil(amended.effectiveOn)
        var draft = ShionRelationDraft(record: new, snapshot: snapshot)
        XCTAssertNil(draft.update)
        draft.subjectKey = ""
        XCTAssertNil(try XCTUnwrap(draft.update).subjectKey)
        draft.subjectKey = old.subjectKey
        XCTAssertEqual(draft.predecessor, old)
        XCTAssertNil(draft.update)
        draft.replacing = true
        draft.date = "2026-10-12"
        XCTAssertNil(draft.update)
        draft.date = "2026-11-09"
        let update = try XCTUnwrap(draft.update)
        XCTAssertEqual(update.replacesId, old.relationId)
        XCTAssertEqual(update.replacesRevision, old.revision)
        XCTAssertEqual(update.expectedRevision, new.revision)
        XCTAssertEqual(update.action, .confirm)
        var fix = ShionRelationDraft(record: old, snapshot: snapshot)
        fix.editing = true
        fix.object = "七天"
        fix.objectKey = nil
        XCTAssertNil(fix.update)
        fix.note = "统一单位"
        XCTAssertEqual(fix.update?.action, .correct)
    }

    @MainActor func testBranchExclusionsCapabilityAndEndpointReset() async throws {
        let sample = try Sample.load()
        let http = try Client(sample.snapshot)
        let config = ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")), deviceBearerToken: "demo-key")
        let store = ShionStore(endpointConfig: config, keychainStore: .inMemory(), httpExecutor: http)
        let hidden = ContextSource(kind: .library, sourceId: "lib_graph_november")
        let b = ThreadBranchInfo(branchId: "fork", label: "fork", headEntryId: "root",
                                 bindings: [ContextBinding(source: hidden, label: "No", blocked: true)])
        let thread = ThreadSummary(threadId: "current", mode: .pinned, title: "Test", domain: .research,
                                   activeBranchId: "fork", branches: [b], updatedAt: "")
        let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                           modelCatalog: ModelFixtures.catalog())
        func bootstrap(_ enabled: Bool?) -> BootstrapSnapshotResponse {
            BootstrapSnapshotResponse(relationReview: enabled, welcome: welcome, threads: [thread],
                insights: [], libraryFiles: sample.files, audits: [], cards: [], watches: [], extensionPanels: [])
        }
        store.applyBootstrap(bootstrap(nil))
        store.graphRoot = .discussion("current", "fork")
        await store.reloadGraphRelations()
        let none = await http.paths
        XCTAssertTrue(none.isEmpty)
        store.applyBootstrap(bootstrap(true))
        await store.reloadGraphRelations()
        let requests = await http.paths
        XCTAssertEqual(requests, ["https://shion.example.org/api/v1/graph/relations?thread_id=current&branch_id=fork"])
        XCTAssertEqual(store.graphRelations?.records.map(\.fileId), ["lib_graph_october"])
        let graph = await store.objectGraph()
        XCTAssertNil(graph.nodes[.entity("lab:study")])
        try store.saveConfiguration(ShionEndpointConfig(baseURL: XCTUnwrap(URL(string: "https://elsewhere.example.org"))))
        XCTAssertNil(store.graphRelations)
        XCTAssertFalse(store.relationReviewEnabled)
    }

    // Only the fresh synthetic loopback gateway from scripts/graph-lab/review-server.mjs.
    @MainActor func testLoopbackReviewAcrossTwoClients() async throws {
        guard ProcessInfo.processInfo.environment["SHION_GRAPH_HTTP_TEST"] == "1",
              let token = ProcessInfo.processInfo.environment["SHION_GRAPH_DEMO_TOKEN"] else {
            throw XCTSkip("Set up the isolated review demo to run the cross-client test")
        }
        let port = Int(ProcessInfo.processInfo.environment["SHION_GRAPH_DEMO_PORT"] ?? "18087") ?? 18087
        let endpoint = ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")),
                                           deviceBearerToken: token)
        func client() async throws -> ShionStore {
            let store = ShionStore(endpointConfig: endpoint, keychainStore: .inMemory())
            try await store.refreshBootstrap()
            XCTAssertTrue(store.relationReviewEnabled)
            store.graphRoot = .file("lib_graph_november")
            await store.reloadGraphRelations()
            return store
        }
        let mac = try await client()
        let phone = try await client()
        let initial = try XCTUnwrap(mac.graphRelations)
        let row = try XCTUnwrap(initial.records.first { $0.object == "两周" })
        let proof = try await mac.inspectRelation(row.relationId)
        XCTAssertTrue(proof.quote.contains("为减少短期熟悉感"))
        var draft = ShionRelationDraft(record: row, snapshot: initial)
        draft.subjectKey = "lab:exp2"
        draft.date = "2026-11-09"
        draft.replacing = true
        let update = try XCTUnwrap(draft.update)
        let result = try await mac.submitRelation(row, update: update)
        XCTAssertEqual(result.record.state, .accepted)
        do {
            try await phone.submitRelation(row, update: update)
            XCTFail("Stale device must not overwrite review")
        } catch ShionRESTError.httpStatus(409, _) {}
        let after = try XCTUnwrap(phone.graphRelations)
        XCTAssertEqual(after.records.first { $0.object == "一周" }?.state, .past)
        let confirmed = try XCTUnwrap(after.records.first { $0.object == "两周" })
        var edit = ShionRelationDraft(record: confirmed, snapshot: after)
        edit.editing = true
        edit.object = "14 天"
        edit.objectKey = nil
        edit.note = "统一用天记录后测间隔"
        let corrected = try await phone.submitRelation(confirmed, update: XCTUnwrap(edit.update))
        XCTAssertEqual(corrected.record.object, "14 天")
        XCTAssertEqual(corrected.quote, proof.quote)
        XCTAssertEqual(corrected.changes.last?.object, "两周")
        await mac.reloadGraphRelations()
        let graph = await mac.objectGraph()
        let source = ShionObjectGraph.ID.file("lib_graph_november")
        XCTAssertFalse(graph.paths(from: source, matching: "14 天").isEmpty)
        for label in ["一周", "两周", "三周"] { XCTAssertTrue(graph.paths(from: source, matching: label).isEmpty) }
        let proposal = try XCTUnwrap(initial.records.first { $0.kind == .proposal })
        let kept = try await mac.submitRelation(proposal, update: .init(action: .note, expectedRevision: proposal.revision))
        XCTAssertEqual(kept.record.state, .noted)
        let reopened = try await mac.submitRelation(kept.record, update: .init(action: .restore, expectedRevision: kept.record.revision))
        var proposalEdit = ShionRelationDraft(record: reopened.record, snapshot: try XCTUnwrap(mac.graphRelations))
        proposalEdit.editing = true
        proposalEdit.object = "21 天"
        proposalEdit.note = "建议也用天记录"
        let amended = try await mac.submitRelation(reopened.record, update: XCTUnwrap(proposalEdit.update))
        XCTAssertEqual(amended.record.state, .noted)
        XCTAssertEqual(amended.record.kind, .proposal)
        let ownerCandidate = try XCTUnwrap(initial.records.first { $0.subject == "小林" })
        var owner = ShionRelationDraft(record: ownerCandidate, snapshot: try XCTUnwrap(mac.graphRelations))
        owner.editing = true
        owner.subject = "东京组的小林"
        owner.note = "按组别区分同名参与者"
        owner.objectKey = "lab:exp2"
        owner.date = "2026-11-09"
        let assigned = try await mac.submitRelation(ownerCandidate, update: XCTUnwrap(owner.update))
        XCTAssertTrue(assigned.quote.hasPrefix("小林负责"))
        await phone.reloadGraphRelations()
        let linked = await phone.objectGraph()
        XCTAssertFalse(linked.paths(from: source, matching: "东京组的小林").isEmpty)
        XCTAssertTrue(linked.paths(from: source, matching: "21 天").isEmpty)
        let withdrawn = try await mac.submitRelation(corrected.record, update: .init(action: .withdraw, expectedRevision: corrected.record.revision))
        XCTAssertEqual(withdrawn.record.state, .withdrawn)
        await phone.reloadGraphRelations()
        let final = await phone.objectGraph()
        XCTAssertTrue(final.paths(from: source, matching: "14 天").isEmpty)
        XCTAssertTrue(final.paths(from: source, matching: "一周").isEmpty)
        XCTAssertTrue(phone.emittedEnvelopes.isEmpty && mac.emittedEnvelopes.isEmpty)
    }
}
