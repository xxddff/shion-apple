import Foundation
import XCTest
import ShionProtocol
@testable import ShionKit

final class GraphMaintenanceTests: XCTestCase {
    struct Demo: Decodable {
        let snapshot: GraphRelationSnapshot
        let details: [GraphChangeDetail]
        let files: [LibraryFileItem]
        let threads: [ThreadSummary]
        let history: ThreadEntriesResponse
    }

    @MainActor func testPendingChangesDoNotCreateNodesAndTheReceiptOpensTheRightConversation() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "graph-maintenance", withExtension: "json", subdirectory: "Fixtures"))
        let sample = try JSONDecoder().decode(Demo.self, from: Data(contentsOf: url))
        let changes = try XCTUnwrap(sample.snapshot.maintenance?.changes)
        XCTAssertEqual(changes.count, 4)
        XCTAssertTrue(changes.allSatisfy { $0.state == .pending && $0.origin.threadId == sample.history.threadId })
        let turn = try XCTUnwrap(ShionStore.buildTurnsFromHistoryEntries(sample.history.entries,
            threadId: sample.history.threadId, branchId: sample.history.branchId).first)
        XCTAssertEqual(Set(turn.contextReceipts.first?.graphChangeIds ?? []), Set(changes.map(\.changeId)))
        XCTAssertEqual(changes.first?.answerId, turn.orderedResponses.first?.entryId)
        for detail in sample.details {
            XCTAssertEqual(detail.quote, turn.userPrompt?.components(separatedBy: "\n")[detail.change.line - 1])
            XCTAssertFalse(detail.reason.isEmpty)
        }
        let graph = ShionObjectGraph(threads: sample.threads, files: sample.files, insights: [], turns: [:],
                                     relations: sample.snapshot.records, maintenance: sample.snapshot.maintenance)
        let experiment = ShionObjectGraph.ID.entity("lab:exp2")
        XCTAssertTrue(graph.paths(from: experiment, matching: "追踪研究").isEmpty)
        XCTAssertFalse(graph.paths(from: experiment, matching: "一周").isEmpty)
        XCTAssertTrue(graph.paths(from: experiment, matching: "两周").isEmpty)
    }

    @MainActor func testChatMaintenanceLoopbackAcrossTwoDevices() async throws {
        guard ProcessInfo.processInfo.environment["SHION_GRAPH_CHAT_TEST"] == "1",
              let token = ProcessInfo.processInfo.environment["SHION_GRAPH_DEMO_TOKEN"] else {
            throw XCTSkip("Use an isolated chat-demo.mjs --serve gateway")
        }
        let port = Int(ProcessInfo.processInfo.environment["SHION_GRAPH_CHAT_PORT"] ?? "18088") ?? 18088
        let config = ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")),
                                         deviceBearerToken: token)
        func client() async throws -> ShionStore {
            let store = ShionStore(endpointConfig: config, keychainStore: .inMemory())
            try await store.refreshBootstrap()
            let thread = try XCTUnwrap(store.threads.first(where: { $0.title == "组会 · 实验二" }))
            store.graphRoot = .discussion(thread.threadId, "main")
            await store.reloadGraphRelations()
            return store
        }
        let first = try await client(), second = try await client()
        let initial = try XCTUnwrap(first.graphRelations?.maintenance)
        func change(_ action: GraphChangeAction, in store: ShionStore) throws -> GraphChange {
            try XCTUnwrap(store.graphRelations?.maintenance?.changes.first(where: { $0.action == action }))
        }
        let create = try change(.createObject, in: first)
        let waiting = try change(.link, in: first)
        XCTAssertEqual(waiting.requires, [create.changeId])
        do {
            try await first.decideGraphChange(waiting, action: .approve)
            XCTFail("Must resolve the object first")
        } catch ShionRESTError.invalidResponse {}
        let proof = try await first.inspectGraphChange(create.changeId)
        XCTAssertTrue(proof.quote.contains("追踪研究"))
        try await first.decideGraphChange(create, action: .approve)
        do {
            try await second.decideGraphChange(create, action: .dismiss)
            XCTFail("Stale decision must not replace approval")
        } catch ShionRESTError.httpStatus(409, _) {}
        let ready = try change(.link, in: second)
        XCTAssertTrue(ready.requires.isEmpty)
        try await second.decideGraphChange(ready, action: .approve)
        let merge = try change(.merge, in: second)
        let details = try await second.inspectGraphChange(merge.changeId)
        XCTAssertTrue(details.impact.contains(where: { $0.contains("小林") && $0.contains("林遥") }))
        try await second.decideGraphChange(merge, action: .approve)
        let fix = try change(.correct, in: second)
        try await second.decideGraphChange(fix, action: .dismiss)
        let experiment = ShionObjectGraph.ID.entity("lab:exp2")
        let rejected = await second.objectGraph()
        XCTAssertTrue(rejected.paths(from: experiment, matching: "两周").isEmpty)
        try await second.decideGraphChange(change(.correct, in: second), action: .restore)
        try await second.decideGraphChange(change(.correct, in: second), action: .approve)
        await first.reloadGraphRelations()
        let graph = await first.objectGraph()
        XCTAssertEqual(graph.paths(from: experiment, matching: "小林").first?.last, .entity("lab:lin"))
        XCTAssertNil(graph.nodes[.entity("lab:assistant1")])
        XCTAssertTrue(graph.paths(from: experiment, matching: "一周").isEmpty)
        XCTAssertFalse(graph.paths(from: experiment, matching: "两周").isEmpty)
        XCTAssertFalse(graph.paths(from: experiment, matching: "追踪研究").isEmpty)
        XCTAssertEqual(first.graphRelations?.maintenance?.arcs.count, initial.arcs.count + 1)
        let source = try XCTUnwrap(first.graphRelations?.records.first { $0.subject == "小林" })
        let projection = try XCTUnwrap(first.graphRelations?.maintenance?.redirectedClaim(source))
        XCTAssertEqual(projection.summary, "林遥  →  负责  →  实验二")
        XCTAssertEqual(projection.changes.map(\.changeId), [merge.changeId])
        let other = try XCTUnwrap(first.graphRelations?.records.first { $0.subject == "林遥" })
        XCTAssertNil(first.graphRelations?.maintenance?.redirectedClaim(other))
        try await first.decideGraphChange(change(.merge, in: first), action: .withdraw)
        let restored = await first.objectGraph()
        XCTAssertNil(first.graphRelations?.maintenance?.redirectedClaim(source))
        XCTAssertEqual(restored.nodes[.entity("lab:assistant1")]?.title, "小林")
        XCTAssertTrue(first.emittedEnvelopes.isEmpty && second.emittedEnvelopes.isEmpty)
    }
}
