import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

/// Recorded from an offline Pi session by the server's context-fixture.mjs.
final class ConversationWireTests: XCTestCase {
    private struct Exchange: Decodable {
        let bootstrap: BootstrapSnapshotResponse
        let events: [ServerEnvelope]
        let entries: ThreadEntriesResponse
        let route: ContextRoute
        let a: String
        let b: String
    }

    @MainActor func testServerConversationExchange() async throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "conversation", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: file)
        let exchange = try JSONDecoder().decode(Exchange.self, from: data)
        let store = ShionStore(keychainStore: .inMemory())
        store.applyBootstrap(exchange.bootstrap)
        XCTAssertNotNil(store.catalog)
        XCTAssertEqual(exchange.route.target?.threadId, exchange.a)
        for event in exchange.events { store.apply(event) }
        let main = try XCTUnwrap(store.threads.first(where: { $0.threadId == exchange.a }))
        XCTAssertEqual(store.asides(of: main).first?.threadId, exchange.b)
        let source = ContextSource(kind: .thread, sourceId: exchange.b, branchId: "main")
        XCTAssertEqual(store.linkedDiscussions(for: source).first?.threadId, exchange.a)
        let last = try XCTUnwrap(store.turns(for: exchange.a).last)
        XCTAssertEqual(last.contextReceipts.count, 2)
        XCTAssertTrue(last.isComplete)
        XCTAssertEqual(last.responsesByModel[ModelSlotId(rawValue: "pi/shion-mock/alpha")]?.text, "Result via pi/shion-mock/alpha")
        let history = ShionStore.buildTurnsFromHistoryEntries(exchange.entries.entries, threadId: exchange.a, branchId: "main")
        XCTAssertEqual(history.last?.contextReceipts, last.contextReceipts)
        XCTAssertEqual(history.last?.responsesByModel[ModelSlotId(rawValue: "pi/shion-mock/alpha")]?.text, "Result via pi/shion-mock/alpha")
        XCTAssertEqual(history.last?.responsesByModel[ModelSlotId(rawValue: "pi/shion-mock/beta")]?.text, "Result via pi/shion-mock/beta")
        XCTAssertEqual(history.last?.userPrompt, "Compare")
        XCTAssertEqual(history.first?.userPrompt, "Stable question")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("UI_FIXTURE_TEMP"))
    }
}
