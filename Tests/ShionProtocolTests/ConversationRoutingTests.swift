import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

private struct ContextHTTP: ShionHTTPExecuting {
    let dispatch: @Sendable (URLRequest, Data?) throws -> Data
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
        return (try dispatch(request, bodyData), response)
    }
}

final class ConversationRoutingTests: XCTestCase {
    private static let main = ThreadLocation(threadId: "research", branchId: "main")
    private static let trip = ThreadLocation(threadId: "travel", branchId: "kyoto")

    @MainActor private func store(autoRouting: Bool? = nil, dispatch: @escaping @Sendable (URLRequest, Data?) throws -> Data) throws -> ShionStore {
        let store = ShionStore(
            endpointConfig: ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org"))),
            keychainStore: .inMemory(), httpExecutor: ContextHTTP(dispatch: dispatch)
        )
        let summaries = [Self.main, Self.trip].map { target in
            ThreadSummary(threadId: target.threadId, mode: .pinned, title: target.threadId, domain: .research,
                          returnTo: target == Self.trip ? Self.main : nil, primaryModel: ModelFixtures.api,
                          activeBranchId: target.branchId,
                          branches: [ThreadBranchInfo(branchId: target.branchId, label: "Entry", headEntryId: "head")],
                          updatedAt: ShionTimestamp.nowString())
        }
        let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                           modelCatalog: ModelFixtures.catalog(), autoRouting: autoRouting)
        store.applyBootstrap(BootstrapSnapshotResponse(welcome: welcome, threads: summaries, insights: [], libraryFiles: [],
                                                       audits: [], cards: [], watches: [], extensionPanels: []))
        return store
    }

    @MainActor func testRoutingOffSendsOnceToCurrentBranchWithoutSpinnerOrHTTPInBothComposers() async throws {
        for quick in [false, true] {
            let store = try store(autoRouting: false) { request, _ in
                XCTFail("Unexpected request before sending: \(request)")
                throw ShionRESTError.invalidResponse
            }
            store.navigate(to: Self.trip, quick: quick)
            if quick { store.automaticQuickAsk() }
            let current = try XCTUnwrap(quick ? store.activeScratchThread : store.selectedThread)
            let draft = quick ? store.quickDraft : store.composerDraft(for: current)
            let file = AttachmentRef(attachmentId: "paper", filename: "timing.md", mimeType: "text/markdown", sizeBytes: 32)
            let link = ContextReference(source: ContextSource(kind: .thread, sourceId: "related"))
            let quote = ContextAttachment(sourceExtId: "shion.reader", pillId: "one", label: "Quote", untrusted: true, contentText: "excerpt")
            draft.stagedAttachments = [file]
            draft.references = [link]
            draft.togglePill(quote)
            draft.chooseModel(ModelFixtures.codex)
            draft.setThinking("high", for: ModelFixtures.codex)
            draft.promptText = "顺便问一下，继续上一个话题"
            store.outboundInterceptor = { [weak store] event in
                XCTAssertEqual(event.type, .threadPrompt)
                XCTAssertTrue(draft.isSubmitting)
                XCTAssertFalse(draft.resolvingRoute)
                XCTAssertEqual(store?.turns(for: "travel", branchId: "kyoto").first?.userPrompt, "顺便问一下，继续上一个话题")
            }
            try await store.submitDraft(draft, thread: current, quick: quick)
            XCTAssertEqual(store.emittedEnvelopes.count, 1)
            let sent = try XCTUnwrap(store.emittedEnvelopes.first).payload.decodeModel(ThreadPromptPayload.self)
            XCTAssertEqual(sent.threadId, Self.trip.threadId)
            XCTAssertEqual(sent.branchId, Self.trip.branchId)
            XCTAssertNil(sent.skipRecall)
            XCTAssertEqual(sent.attachments, [file])
            XCTAssertEqual(sent.contextRefs, [link])
            XCTAssertEqual(sent.contextAttachments, [quote])
            XCTAssertEqual(sent.modelOverride, ModelFixtures.codex)
            XCTAssertEqual(sent.thinkingLevel, "high")
            XCTAssertTrue(draft.promptText.isEmpty && draft.pills.isEmpty)
            XCTAssertFalse(draft.isSubmitting)
        }
    }

    @MainActor func testRoutingOffRespectsExplicitDestinationsAndQuickAskRecall() async throws {
        let store = try store(autoRouting: false) { request, _ in
            XCTAssertEqual(request.url?.path, "/api/v1/threads/travel/entries")
            return try JSONEncoder().encode(ThreadEntriesResponse(threadId: "travel", branchId: "kyoto", entries: []))
        }
        try await store.sendQuickAsk(prompt: "普通提问")
        let automatic = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertNil(automatic.skipRecall)
        store.resetScratchThread()
        try await store.sendQuickAsk(prompt: "单独提问")
        let independent = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertEqual(independent.skipRecall, true)
        let current = try XCTUnwrap(store.threads.first { $0.threadId == Self.main.threadId })
        let draft = store.composerDraft(for: current)
        draft.destination = .discussion(Self.trip)
        draft.promptText = "手动指定"
        try await store.submitDraft(draft, thread: current, quick: false)
        let manual = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(manual.threadId, Self.trip.threadId)
        XCTAssertEqual(manual.branchId, Self.trip.branchId)
        XCTAssertEqual(store.emittedEnvelopes.count, 3)
    }

    @MainActor func testWelcomeChangesRoutingAndMissingFlagRestoresResolution() async throws {
        let store = try store(autoRouting: true) { request, _ in
            XCTAssertEqual(request.url?.path, "/api/v1/threads/resolve")
            return try JSONEncoder().encode(ContextRoute(action: .clarify, reason: "ambiguous", choices: [Self.main, Self.trip]))
        }
        let current = try XCTUnwrap(store.threads.first { $0.threadId == Self.main.threadId })
        let draft = store.composerDraft(for: current)
        for enabled: Bool? in [false, true, false, nil, false] {
            let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                               modelCatalog: ModelFixtures.catalog(), autoRouting: enabled)
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "", timestamp: ShionTimestamp.nowString(),
                                       type: .serverWelcome, payload: try ShionJSONValue.encodeModel(welcome)))
            let before = store.emittedEnvelopes.count
            draft.promptText = "继续"
            try await store.submitDraft(draft, thread: current, quick: false)
            XCTAssertEqual(store.emittedEnvelopes.count - before, enabled == false ? 1 : 0)
            XCTAssertEqual(draft.routeQuestion == nil, enabled == false)
            draft.editPendingQuestion()
        }
        XCTAssertFalse(store.autoRoutingEnabled)
        try store.saveConfiguration(ShionEndpointConfig(baseURL: XCTUnwrap(URL(string: "https://new.example.org"))))
        XCTAssertTrue(store.autoRoutingEnabled)
    }

    @MainActor func testDirectSendRejectsStaleBranchWithoutFallingBackToMain() async throws {
        let store = try store(autoRouting: false) { _, _ in
            XCTFail("No HTTP request expected")
            throw ShionRESTError.invalidResponse
        }
        let stale = ThreadSummary(threadId: Self.main.threadId, mode: .pinned, title: "Test", domain: .research,
                                  activeBranchId: "removed", updatedAt: ShionTimestamp.nowString())
        let draft = store.composerDraft(for: stale)
        draft.promptText = "keep on this branch"
        do {
            try await store.submitDraft(draft, thread: stale, quick: false)
            XCTFail("An unavailable branch must not receive the prompt")
        } catch ShionRESTError.invalidResponse {}
        XCTAssertEqual(draft.promptText, "keep on this branch")
        XCTAssertFalse(draft.isSubmitting)
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testDirectSendFailureRestoresDraftWithoutRetryingOrLeavingSpinner() async throws {
        let store = try store(autoRouting: false) { _, _ in
            XCTFail("Direct sends must not fall back to resolving")
            throw ShionRESTError.invalidResponse
        }
        let current = try XCTUnwrap(store.selectedThread)
        let draft = store.composerDraft(for: current)
        let link = ContextReference(source: ContextSource(kind: .thread, sourceId: "related"))
        draft.references = [link]
        draft.promptText = "keep me"
        store.outboundInterceptor = { _ in throw ShionWebSocketError.notConnected }
        do {
            try await store.submitDraft(draft, thread: current, quick: false)
            XCTFail("Expected a failed send")
        } catch ShionWebSocketError.notConnected {}
        XCTAssertEqual(store.emittedEnvelopes.count, 1)
        XCTAssertEqual(draft.promptText, "keep me")
        XCTAssertEqual(draft.references, [link])
        XCTAssertFalse(draft.isSubmitting)
        XCTAssertFalse(draft.resolvingRoute)
        XCTAssertTrue(store.turns(for: current.threadId).isEmpty)
    }

    @MainActor func testUploadsAndDraftsRemainOnTheOriginalBranchAndNeverChangeServers() throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let research = try XCTUnwrap(store.threads.first { $0.threadId == Self.main.threadId })
        let travel = try XCTUnwrap(store.threads.first { $0.threadId == Self.trip.threadId })
        let draft = store.composerDraft(for: research)
        draft.promptText = "Compare these papers"
        draft.references = [ContextReference(source: ContextSource(kind: .thread, sourceId: "related"))]
        draft.beginUpload()
        store.navigate(to: travel.location)
        let other = store.composerDraft(for: store.selectedThread)
        draft.stagedAttachments.append(AttachmentRef(attachmentId: "paper", filename: "timing.md", mimeType: "text/markdown", sizeBytes: 32))
        draft.finishUpload()
        XCTAssertTrue(other.references.isEmpty && other.stagedAttachments.isEmpty && other.promptText.isEmpty)
        let branch = ThreadSummary(threadId: research.threadId, mode: .pinned, title: research.title, domain: .research,
                                   activeBranchId: "alternative", updatedAt: ShionTimestamp.nowString())
        XCTAssertTrue(store.composerDraft(for: branch).stagedAttachments.isEmpty)
        XCTAssertEqual(store.composerDraft(for: research).stagedAttachments.count, 1)
        XCTAssertFalse(draft.isUploading)
        try store.saveConfiguration(ShionEndpointConfig(baseURL: XCTUnwrap(URL(string: "https://new.example.org"))))
        XCTAssertTrue(store.composerDraft(for: research).promptText.isEmpty)
        XCTAssertTrue(store.composerDraft(for: research).references.isEmpty)
    }

    @MainActor func testConcurrentClarificationCanBeEditedWithoutMixingDrafts() async throws {
        let store = try store { _, _ in
            try JSONEncoder().encode(ContextRoute(action: .clarify, reason: "ambiguous", choices: [Self.main, Self.trip]))
        }
        let current = try XCTUnwrap(store.selectedThread)
        let draft = store.composerDraft(for: current)
        let pill = ContextAttachment(sourceExtId: "test", pillId: "one", label: "Only here", untrusted: true, contentText: "reference")
        draft.togglePill(pill)
        try await store.submitRoutedPrompt(content: "原讨论的问题", origin: .discussion, current: current, primaryModel: ModelFixtures.api)
        XCTAssertNotNil(draft.routeQuestion)
        try await store.sendQuickAsk(prompt: "另一个问题")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
        XCTAssertEqual(store.quickDraft.routeQuestion?.content, "另一个问题")
        XCTAssertTrue(store.quickDraft.routeQuestion?.pills.isEmpty == true)
        store.quickDraft.editPendingQuestion()
        XCTAssertEqual(store.quickDraft.promptText, "另一个问题")
        XCTAssertNotNil(draft.routeQuestion)
        draft.editPendingQuestion()
        XCTAssertEqual(draft.promptText, "原讨论的问题")
        XCTAssertEqual(draft.pills, [pill])
        XCTAssertNil(store.routeQuestion)
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testSecondDeviceCannotConsumeALocalPendingPrompt() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        try await store.sendPrompt(threadId: "research", content: "local question")
        let local = try XCTUnwrap(store.emittedEnvelopes.first?.id)
        func complete(_ replyTo: String, _ id: String, _ answer: String) throws {
            let frame = ThreadStreamPayload(threadId: "research", branchId: "main", turnId: id,
                entryId: "entry-" + id, modelId: ModelFixtures.api, eventKind: .turnComplete, delta: answer)
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: id, replyTo: replyTo, timestamp: ShionTimestamp.nowString(),
                type: .threadStream, payload: try ShionJSONValue.encodeModel(frame)))
        }
        try complete("another-request", "remote", "other answer")
        XCTAssertTrue(store.turns(for: "research")[0].responsesByModel.isEmpty)
        try complete(local, "local", "my answer")
        try complete(local, "local", "my answer")
        let turns = store.turns(for: "research")
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns.first { $0.userPrompt == "local question" }?.responsesByModel[ModelFixtures.api]?.text, "my answer")
        XCTAssertEqual(turns.first { $0.turnId == "remote" }?.responsesByModel[ModelFixtures.api]?.text, "other answer")
    }

    @MainActor func testClarificationDoesNotSendUntilConfirmedAndResumesCorrectBranch() async throws {
        let store = try store { request, data in
            if request.url?.path == "/api/v1/threads/resolve" {
                let input = try JSONDecoder().decode(ContextRouteRequest.self, from: XCTUnwrap(data))
                XCTAssertEqual(input.origin, .quick)
                XCTAssertEqual(input.content, "那第二种呢？")
                XCTAssertNil(input.current)
                return try JSONEncoder().encode(ContextRoute(action: .clarify, reason: "ambiguous", choices: [Self.main, Self.trip]))
            }
            XCTAssertEqual(request.url?.path, "/api/v1/threads/travel/entries")
            return try JSONEncoder().encode(ThreadEntriesResponse(threadId: "travel", branchId: "kyoto", entries: [
                ThreadHistoryEntry(entryId: "h", role: .user, content: "京都", createdAt: ShionTimestamp.nowString())
            ]))
        }
        try await store.sendQuickAsk(prompt: "那第二种呢？")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
        XCTAssertEqual(store.routeQuestion?.choices, [Self.main, Self.trip])
        try await store.confirmRoute(Self.trip)
        XCTAssertNil(store.routeQuestion)
        XCTAssertEqual(store.activeScratchThread?.threadId, "travel")
        XCTAssertEqual(store.activeScratchTurns.map(\.userPrompt), ["京都", "那第二种呢？"])
        let input = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(input.branchId, "kyoto")
        XCTAssertEqual(input.threadId, "travel")
        XCTAssertNil(input.modelOverride)
        try await store.confirmRoute(Self.trip)
        XCTAssertEqual(store.emittedEnvelopes.count, 1)
    }

    @MainActor func testManualNewDoesNotSilentlyReuseRecentDiscussionOrCallPlanner() async throws {
        let store = try store { _, _ in
            XCTFail("No route request expected")
            throw ShionRESTError.invalidResponse
        }
        store.navigate(to: Self.trip, quick: true)
        store.resetScratchThread()
        XCTAssertNil(store.activeScratchThread)
        try await store.sendQuickAsk(prompt: "新问题", compareModels: [ModelFixtures.codex, ModelFixtures.api])
        let event = try XCTUnwrap(store.emittedEnvelopes.last)
        XCTAssertEqual(event.type, .threadCreate)
        let created = try event.payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertNil(created.returnTo)
        XCTAssertEqual(created.skipRecall, true)
        XCTAssertEqual(created.compareModels, [ModelFixtures.codex, ModelFixtures.api])
        XCTAssertEqual(store.activeScratchTurns.first?.userPrompt, "新问题")
        XCTAssertFalse(store.startFreshQuickAsk)
    }

    @MainActor func testExplicitQuickTargetSkipsRoutingOnceAndHydratesBeforeSend() async throws {
        let store = try store { request, _ in
            XCTAssertEqual(request.url?.path, "/api/v1/threads/research/entries")
            return try JSONEncoder().encode(ThreadEntriesResponse(threadId: "research", branchId: "main", entries: []))
        }
        store.navigate(to: Self.main, quick: true)
        try await store.sendQuickAsk(prompt: "Continue from here")
        let prompt = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(prompt.threadId, Self.main.threadId)
        XCTAssertNil(store.quickTarget)
    }

    @MainActor func testDiscoveryBeforeAThreadAndWithinABranch() async throws {
        let client = try store { request, data in
            XCTAssertEqual(request.url?.path, "/api/v1/threads/discover")
            let input = try JSONDecoder().decode(ContextDiscoveryRequest.self, from: XCTUnwrap(data))
            if input.discussionsOnly == true { XCTAssertNil(input.current) }
            else { XCTAssertEqual(input.current, Self.trip) }
            return Data("[]".utf8)
        }
        let api = try XCTUnwrap(client.makeRESTClient())
        _ = try await api.discover(query: "旧话题", discussionsOnly: true)
        _ = try await api.discover(query: "水彩画教室", current: Self.trip)
        XCTAssertTrue(client.emittedEnvelopes.isEmpty)
    }

    @MainActor func testPreviewAndSearchOnlyLoadRequestedEvidence() async throws {
        let result = ContextPreview(reference: ContextReference(source: ContextSource(kind: .thread, sourceId: "travel", branchId: "kyoto"),
            level: .summary, entryId: "entry"), label: "Japan", body: "A brief overview", resolvable: true)
        let store = try store { request, data in
            if request.url?.path.hasSuffix("/search") == true {
                let input = try JSONDecoder().decode(ContextSearchRequest.self, from: XCTUnwrap(data))
                XCTAssertEqual(input.query, "Japan")
                return try JSONEncoder().encode([result])
            }
            XCTAssertEqual(request.url?.path, "/api/v1/threads/research/context/read")
            let input = try JSONDecoder().decode(ContextReadRequest.self, from: XCTUnwrap(data))
            XCTAssertEqual(input.reference.level, .excerpt)
            XCTAssertEqual(input.reference.entryId, "entry")
            return try JSONEncoder().encode(ContextPreview(reference: input.reference, label: "Japan", body: "source", resolvable: true))
        }
        let api = try XCTUnwrap(store.makeRESTClient())
        let matches = try await api.findDiscussions(in: Self.main, query: "Japan")
        XCTAssertEqual(matches, [result])
        let read = try await api.readContext(in: Self.main, reference: ContextReference(source: result.reference.source, level: .excerpt, entryId: result.reference.entryId))
        XCTAssertEqual(read.body, "source")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testAsidesAndBacklinksDoNotCopyMessages() async throws {
        let store = try store { request, _ in
            XCTAssertEqual(request.httpMethod, "POST")
            return try JSONEncoder().encode(ContextRoute(action: .aside, reason: "independent_question", target: Self.main, skipRecall: true))
        }
        let main = try XCTUnwrap(store.allThreads.first { $0.threadId == "research" })
        XCTAssertEqual(store.asides(of: main).map(\.threadId), ["travel"])
        try await store.submitRoutedPrompt(content: "顺便问一下天气", origin: .discussion, current: main, primaryModel: ModelFixtures.codex)
        let create = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertEqual(create.returnTo, Self.main)
        XCTAssertEqual(create.skipRecall, true)
        XCTAssertTrue(store.turns(for: "research").isEmpty)
        store.navigate(to: Self.main)
        XCTAssertEqual(store.selectedThread?.threadId, "research")
    }

    @MainActor func testRemoteCreationAndOutOfOrderAcknowledgementsRespectLocalRequestIDs() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let one = try await store.createThread(mode: .scratch, initialPrompt: "Local first")
        let two = try await store.createThread(mode: .scratch, initialPrompt: "Local second")
        for (id, reply) in [("someone-else", "unrelated"), ("second", two), ("first", one)] {
            let summary = ThreadSummary(threadId: id, mode: .scratch, title: id, domain: .general,
                                        activeBranchId: "main", updatedAt: ShionTimestamp.nowString())
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: id, replyTo: reply, timestamp: summary.updatedAt,
                type: .threadUpdated, payload: try ShionJSONValue.encodeModel(summary)))
        }
        XCTAssertTrue(store.turns(for: "someone-else").isEmpty)
        XCTAssertEqual(store.turns(for: "first").first?.userPrompt, "Local first")
        XCTAssertEqual(store.turns(for: "second").first?.userPrompt, "Local second")
        XCTAssertEqual(store.activeScratchThreadId, "second")
    }

    @MainActor func testContextReceiptParityOnReconnectionAndLinkUpdate() async throws {
        let source = ContextSource(kind: .library, sourceId: "report")
        let store = try store { request, body in
            XCTAssertEqual(request.url?.path, "/api/v1/threads/research/context")
            let change = try JSONDecoder().decode(ContextChange.self, from: XCTUnwrap(body))
            XCTAssertEqual(change, ContextChange(branchId: "main", source: source, action: .link))
            let item = ContextBinding(source: source, label: "Report", linkedBy: .user)
            let branch = ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e", bindings: [item])
            return try JSONEncoder().encode(ThreadSummary(threadId: "research", mode: .pinned, title: "Test", domain: .general,
                                                           activeBranchId: "main", branches: [branch], updatedAt: ShionTimestamp.nowString()))
        }
        let use = ContextUse(reference: ContextReference(source: source), label: "Report", origin: .automatic, lifetime: .turn,
                             reason: "follow_up", state: .sent, chars: 100)
        let receipt = ContextReceipt(turnId: "t", modelId: ModelFixtures.api, provider: "google", model: "gemini-4-neon", items: [use], calls: 1)
        let response = ThreadStreamPayload(threadId: "research", branchId: "main", turnId: "t", entryId: "e", modelId: ModelFixtures.api,
                                           eventKind: .turnComplete, delta: "Result", contextReceipt: receipt)
        let event = ServerEnvelope(v: shionProtocolVersion, cursor: "1", timestamp: ShionTimestamp.nowString(), type: .threadStream,
                                   payload: try ShionJSONValue.encodeModel(response))
        store.apply(event)
        store.apply(event)
        let live = try XCTUnwrap(store.turns(for: "research").last)
        XCTAssertEqual(live.contextReceipts, [receipt])
        XCTAssertEqual(live.orderedResponses.first?.text, "Result")
        let history = ThreadHistoryEntry(entryId: "e", role: .assistant, content: "Result", contextReceipts: [receipt],
                                         modelId: ModelFixtures.api, createdAt: ShionTimestamp.nowString())
        let replayed = ShionStore.buildTurnsFromHistoryEntries([history], threadId: "research", branchId: "main")
        XCTAssertEqual(live.contextReceipts, replayed.first?.contextReceipts)
        try await store.changeContext(threadId: "research", branchId: "main", source: source, action: .link)
        XCTAssertEqual(store.linkedDiscussions(for: source), [Self.main])
    }

    @MainActor func testComparisonRestoresEachModelColumn() {
        let history = [
            ThreadHistoryEntry(entryId: "u", role: .user, content: "Question", createdAt: "t"),
            ThreadHistoryEntry(entryId: "a", role: .assistant, content: "Combined", comparison: [
                ThreadModelAnswer(modelId: ModelFixtures.codex, text: "First answer"),
                ThreadModelAnswer(modelId: ModelFixtures.api, text: "Second answer"),
            ], modelId: ModelFixtures.codex, createdAt: "t")
        ]
        let turns = ShionStore.buildTurnsFromHistoryEntries(history, threadId: "research", branchId: "main")
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(turns[0].orderedResponses.map(\.text), ["First answer", "Second answer"])
        XCTAssertTrue(turns[0].isMultiModelComparison)
    }

    @MainActor func testVersionedMemoryUsesExplicitDateAndRevisionForCorrections() async throws {
        let version = FactVersion(revision: 1, kind: .exception, value: "R-26", startsOn: "2026-08-16",
                                  endsOn: "2026-08-16", recordedAt: "2026-08-01T10:00:00Z")
        let item = PersonalFact(factId: "fact_a", subject: "読書会", revision: 1, effective: version, versions: [version])
        let store = try store { request, data in
            let url = try XCTUnwrap(request.url)
            switch request.httpMethod {
            case "GET":
                XCTAssertEqual(url.query, "on=2026-08-16")
                return try JSONEncoder().encode([item])
            case "POST":
                let draft = try JSONDecoder().decode(FactUpdate.self, from: XCTUnwrap(data))
                XCTAssertEqual(draft.kind, .exception)
                XCTAssertEqual(draft.expectedRevision, 0)
                return try JSONEncoder().encode(item)
            case "DELETE":
                XCTAssertEqual(url.query, "revision=1")
                XCTAssertEqual(url.lastPathComponent, item.factId)
                return Data(#"{"ok":true}"#.utf8)
            default: throw ShionRESTError.invalidResponse
            }
        }
        let client = try XCTUnwrap(store.makeRESTClient())
        let created = try await client.saveFact(FactUpdate(subject: item.subject, value: version.value,
            kind: .exception, expectedRevision: 0, startsOn: version.startsOn, endsOn: version.endsOn))
        let atDate = try await client.facts(on: version.startsOn)
        XCTAssertEqual(atDate, [created])
        try await client.removeFact(created)
    }
}

extension ConversationRoutingTests {
    @MainActor func testDeviceDictationBecomesOneEditablePlainTextQuestion() async throws {
        let question = "那第二种呢？"
        let store = try store { req, data in
            guard req.url?.path == "/api/v1/threads/resolve" else {
                return try JSONEncoder().encode(ThreadEntriesResponse(threadId: "research", branchId: "main", entries: []))
            }
            let route = try JSONDecoder().decode(ContextRouteRequest.self, from: XCTUnwrap(data))
            XCTAssertEqual(route.content, question)
            XCTAssertTrue(route.fileIds?.isEmpty ?? true)
            XCTAssertNil(route.current)
            return try JSONEncoder().encode(ContextRoute(action: .resume, reason: "matching_topic", target: Self.main))
        }
        let draft = store.quickDraft
        var live = SpokenDraft(prefix: "那")
        live.update(text: "第一个", final: false)
        XCTAssertEqual(live.text, "那第一个")
        live.update(text: "第二种", final: true)
        live.update(text: "呢", final: false)
        draft.promptText = live.text
        XCTAssertEqual(draft.promptText, "那第二种呢")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
        draft.promptText += "？"
        try await store.submitDraft(draft, thread: nil, quick: true)
        let event = try XCTUnwrap(store.emittedEnvelopes.last)
        XCTAssertEqual(event.type, .threadPrompt)
        let ask = try event.payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(ask.content, question)
        XCTAssertEqual(ask.threadId, Self.main.threadId)
        XCTAssertNil(ask.attachments)
        XCTAssertTrue(ask.contextAttachments?.isEmpty ?? true)
        XCTAssertTrue(store.libraryFiles.isEmpty)
    }

    @MainActor func testClosingReopensWithoutImplicitHistoryAndKeepsUnsentDraft() {
        let store = ShionStore.previewStore(language: .zhHans)
        let last = store.activeScratchThreadId
        store.prepareQuickAsk()
        XCTAssertNil(store.activeScratchThread)
        XCTAssertEqual(store.previousQuickThreadId, last)
        let target = store.sidebarThreads[0]
        store.resumeQuickAsk(target.location)
        store.quickDraft.promptText = "まだ送っていません"
        store.prepareQuickAsk()
        XCTAssertEqual(store.activeScratchThreadId, target.threadId)
        XCTAssertEqual(store.quickDraft.promptText, "まだ送っていません")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testSingleDiscussionSurvivesReadingAndExpansionWithoutPinOrDuplicateTurn() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let original = try XCTUnwrap(store.selectedThread)
        XCTAssertNil(store.readingFile)
        let shared = store.composerDraft(for: original)
        shared.promptText = "草稿"
        shared.primaryModel = ModelFixtures.opus
        shared.references = [ContextReference(source: ContextSource(kind: .library, sourceId: "file-pdf-1"))]
        store.focusLibrary()
        let linked = try XCTUnwrap(store.linkedDiscussions(for: shared.references[0].source).first)
        store.readBesideConversation("file-pdf-1", location: linked)
        XCTAssertEqual(store.readingFile?.fileId, "file-pdf-1")
        XCTAssertEqual(store.selectedThread?.location, original.location)
        store.endReading()
        XCTAssertTrue(store.composerDraft(for: store.selectedThread) === shared)
        XCTAssertEqual(shared.primaryModel, ModelFixtures.opus)
        XCTAssertEqual(shared.promptText, "草稿")
        XCTAssertEqual(shared.references.count, 1)
        let quickID = try XCTUnwrap(store.activeScratchThreadId)
        let previous = store.activeScratchTurns
        store.quickDraft.primaryModel = ModelFixtures.api
        store.quickDraft.promptText = "请继续"
        let expanded = try await store.expandQuickAsk()
        XCTAssertEqual(expanded, quickID)
        XCTAssertEqual(store.selectedThread?.mode, .scratch)
        XCTAssertEqual(store.turns(for: expanded), previous)
        XCTAssertEqual(store.composerDraft(for: store.selectedThread).promptText, "请继续")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    @MainActor func testAnswerChoicePersistsAcrossHistoryAndRetainsColumnIdentity() throws {
        let a = ShionUIBlock(blockId: "one", kind: .timeline, anchorLabel: "End", anchorTime: "Apr 8",
                             timelineItems: [TimelineBlockItem(itemId: "7", timestampLabel: "Apr 15", title: "Short")])
        let b = ShionUIBlock(blockId: "two", kind: .dataTable, dataTable: DataTableBlockPayload(columns: ["Option"], rows: [["A"]]))
        let rows = [ThreadHistoryEntry(entryId: "a", role: .assistant, content: "a", answerParts: [.block(a)], modelId: ModelFixtures.api, createdAt: "now"),
                    ThreadHistoryEntry(entryId: "b", role: .assistant, content: "b", comparison: [
                      ThreadModelAnswer(modelId: ModelFixtures.api, answerParts: [.block(b)], text: "B"),
                      ThreadModelAnswer(modelId: ModelFixtures.codex, answerParts: [.block(a)], text: "A")], modelId: ModelFixtures.api, createdAt: "now")]
        let turns = ShionStore.buildTurnsFromHistoryEntries(rows, threadId: "thread", branchId: "main")
        XCTAssertEqual(turns.first?.orderedResponses.first?.uiBlocks, [a])
        XCTAssertEqual(turns.last?.orderedResponses.map(\.uiBlocks), [[b], [a]])
    }

    @MainActor func testMainAsideUsesOwnUnpinnedThreadAndKeepsParentAnchor() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let first = try XCTUnwrap(store.threads.first(where: { $0.threadId == Self.main.threadId }))
        let draft = store.composerDraft(for: first)
        draft.destination = .aside
        draft.promptText = "雨の日はどこに行こう？"
        try await store.submitDraft(draft, thread: first, quick: false)
        let payload = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertEqual(payload.mode, .scratch)
        XCTAssertEqual(payload.returnTo, first.location)
        XCTAssertEqual(payload.skipRecall, true)
        XCTAssertNotEqual(store.selectedThread?.threadId, first.threadId)
        XCTAssertNil(store.activeScratchThread)
        XCTAssertFalse(store.sidebarThreads.contains { $0.title == "雨の日はどこに行こう？" })
    }
}

extension ConversationRoutingTests {
    func testReadingHighlightStillMatchesWhenAnswerAddedAWeekday() {
        let terms = ShionReadingHighlight.searchTerms("4月15日（周三）")
        XCTAssertTrue(terms.contains("4月15日"))
        XCTAssertTrue(terms.contains("4 月 15 日"))
        XCTAssertFalse(terms.contains("15"))
        XCTAssertEqual(ShionReadingHighlight.searchTerms("Agreed date"), ["Agreed date"])
        XCTAssertTrue(ShionReadingHighlight.searchTerms("").isEmpty)
    }
}

extension ConversationRoutingTests {
    @MainActor func testReadingOfferIsOptInAndIsNeverAComputerHistorySignal() throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let file = try XCTUnwrap(store.libraryFiles.first { $0.fileId == "file-pdf-1" })
        store.readBesideConversation(file.fileId, location: store.selectedThread?.location)
        var reads = 0
        store.readerSelection = { reads += 1; return "翌週または翌々週" }
        store.prepareQuickAsk()
        XCTAssertNil(store.quickSourceId)
        XCTAssertEqual(reads, 0)
        store.prepareQuickAsk(offerReading: true)
        XCTAssertEqual(store.quickSourceId, file.fileId)
        XCTAssertTrue(store.quickDraft.pills.isEmpty)
        XCTAssertEqual(reads, 0)
        store.useQuickSource(file)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(store.quickDraft.pills.first?.contentText, "翌週または翌々週")
        XCTAssertTrue(store.quickDraft.references.isEmpty)
        store.endReading()
        XCTAssertNil(store.quickSourceId)
        XCTAssertNil(store.readerSelection)
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }
}

extension ConversationRoutingTests {
    @MainActor func testDiscoveredModelAndEffortAreSentOnCreateAndUpdate() async throws {
        let store = try store { request, data in
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Shion-Model-Catalog"))
            return try JSONEncoder().encode(ContextRoute(action: .resume, reason: "current_discussion", target: Self.main))
        }
        let id = ModelSlotId(rawValue: "pi/antigravity-acp-cli/test-future-model")
        XCTAssertEqual(try JSONDecoder().decode(ModelSlotId.self, from: JSONEncoder().encode(id)), id)
        store.beginDiscussion()
        let draft = store.composerDraft(for: nil)
        draft.chooseModel(id)
        draft.setThinking("high", for: id)
        draft.promptText = "最初の質問"
        try await store.submitDraft(draft, thread: nil, quick: false)
        let create = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertEqual(create.primaryModel, id)
        XCTAssertEqual(create.thinkingLevel, "high")
        store.focusThread(Self.main.threadId)
        let research = try XCTUnwrap(store.selectedThread)
        let next = store.composerDraft(for: research)
        next.chooseModel(id)
        next.setThinking("low", for: id)
        next.promptText = "第二个问题"
        try await store.submitDraft(next, thread: research, quick: false)
        let ask = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(ask.modelOverride, id)
        XCTAssertEqual(ask.thinkingLevel, "low")
        XCTAssertEqual(ask.threadId, Self.main.threadId)
        XCTAssertEqual(ask.branchId, Self.main.branchId)
    }
}

extension ConversationRoutingTests {
    @MainActor func testCatalogChangesKeepTheDraftUntilTheUserReselects() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let route = ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-test")
        func catalog(_ levels: [String]) -> ModelCatalog {
            ModelCatalog(models: [ModelSlotStatus(slotId: route, displayName: "Claude Test",
                available: true, providerId: "antigravity-acp-cli", modelIdentifier: "claude-test", thinkingLevels: levels)],
                staleSources: [])
        }
        store.beginDiscussion()
        let draft = store.composerDraft(for: nil)
        draft.chooseModel(route)
        draft.setThinking("high", for: route)
        draft.promptText = "保留这段文字"
        store.catalog = catalog(["low", "medium"])
        do {
            try await store.submitDraft(draft, thread: nil, quick: false)
            XCTFail("An unsupported reasoning override must not be sent")
        } catch ShionModelIssue.effort {}
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
        XCTAssertEqual(draft.promptText, "保留这段文字")
        draft.setThinking("low", for: route)
        XCTAssertNil(store.modelIssue(in: draft))
        store.catalog = ModelCatalog(models: [], staleSources: [])
        XCTAssertEqual(store.modelIssue(in: draft), .unavailable)
        store.catalog = catalog(["low", "medium"])
        draft.compareSelection = [route, ModelSlotId(rawValue: "pi/removed/chat")]
        draft.showCompareBar = true
        XCTAssertEqual(store.modelIssue(in: draft), .comparison)
        draft.showCompareBar = false
        store.outboundInterceptor = { _ in throw ShionWebSocketError.connectionClosed }
        do {
            try await store.submitDraft(draft, thread: nil, quick: false)
            XCTFail("The gateway rejected the new discussion")
        } catch ShionWebSocketError.connectionClosed {}
        XCTAssertTrue(store.composingNewDiscussion)
        XCTAssertFalse(store.threads.contains(where: { $0.threadId.hasPrefix("pending-") }))
        XCTAssertEqual(store.composerDraft(for: nil).promptText, "保留这段文字")
        XCTAssertEqual(draft.thinkingLevel, "low")
        store.outboundInterceptor = nil
        try await store.submitDraft(draft, thread: nil, quick: false)
        let request = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadCreatePayload.self)
        XCTAssertEqual(request.primaryModel, route)
        XCTAssertEqual(request.initialPrompt, "保留这段文字")
        XCTAssertEqual(request.thinkingLevel, "low")
    }

    @MainActor func testRejectionBeforeTheFirstStreamClosesOnlyTheMatchingRequest() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        try await store.sendPrompt(threadId: "research", content: "first")
        let first = try XCTUnwrap(store.emittedEnvelopes.last?.id)
        try await store.sendPrompt(threadId: "travel", content: "second")
        let error = ServerErrorPayload(code: "HANDLER_ERROR", message: "Model no longer available", recoverable: true)
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "error", replyTo: first, timestamp: ShionTimestamp.nowString(),
            type: .serverError, payload: try ShionJSONValue.encodeModel(error)))
        XCTAssertFalse(store.isThreadStreaming("research"))
        XCTAssertTrue(store.isThreadStreaming("travel"))
        XCTAssertEqual(store.turns(for: "research").first?.userPrompt, "first")
        XCTAssertEqual(store.lastError?.message, error.message)
    }
}

extension ConversationRoutingTests {
    @MainActor func testIdleComposersFollowTheConfirmedModelAcrossWindows() throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        store.catalog = ModelCatalog(models: [], staleSources: [])
        let t = try XCTUnwrap(store.threads.first(where: { $0.threadId == Self.main.threadId }))
        let draft = store.composerDraft(for: t)
        store.resumeQuickAsk(t.location)
        let opus = ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-test")
        func changed(_ model: ModelSlotId, _ level: String) {
            store.upsertThread(ThreadSummary(threadId: t.threadId, mode: t.mode, title: t.title, domain: t.domain,
                primaryModel: model, thinkingLevel: level, activeBranchId: t.activeBranchId, updatedAt: ShionTimestamp.nowString()))
        }
        changed(opus, "high")
        XCTAssertEqual(store.quickDraft.primaryModel, opus)
        XCTAssertEqual(draft.thinkingLevel, "high")
        draft.setThinking("low", for: opus)
        changed(ModelFixtures.api, "medium")
        XCTAssertEqual(draft.primaryModel, opus)
        XCTAssertEqual(draft.thinkingLevel, "low")
        XCTAssertEqual(store.quickDraft.thinkingLevel, "medium")
        changed(opus, "low")
        XCTAssertFalse(draft.explicitModel)
        store.quickDraft.promptText = "まだ入力中"
        changed(ModelFixtures.api, "high")
        XCTAssertEqual(draft.primaryModel, ModelFixtures.api)
        XCTAssertEqual(store.quickDraft.primaryModel, opus)
        XCTAssertEqual(store.quickDraft.promptText, "まだ入力中")
    }
}

extension ConversationRoutingTests {
    @MainActor func testNativeOpenUIDisplaySurvivesStreamFinalReplayAndReopening() throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let model = ModelFixtures.api
        let view = ShionInteractiveView(viewId: "stable", version: 1, source: #"root = Col([Text("42")])"#)
        let first = ThreadAnswerPart.text("Before")
        let part = ThreadAnswerPart.text("\n\n42 items.\n\n", openui: view)
        let data = try JSONEncoder().encode(part)
        XCTAssertEqual(try JSONDecoder().decode(ThreadAnswerPart.self, from: data), part)
        let parts = [first, part, .text("After")]
        func send(_ event: ThreadStreamPayloadEventKind, _ text: String?, _ layout: [ThreadAnswerPart]?) throws {
            let frame = ThreadStreamPayload(threadId: "research", branchId: "main", turnId: "t",
                entryId: event == .turnComplete ? "e" : nil, modelId: model, eventKind: event, delta: text,
                toolName: event == .toolCallEnd ? "shion_present" : nil, answerParts: layout)
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c", timestamp: "now",
                type: .threadStream, payload: try ShionJSONValue.encodeModel(frame)))
        }
        func current() throws -> ShionModelStreamResponse {
            try XCTUnwrap(store.turns(for: "research", branchId: "main").last?.responsesByModel[model])
        }
        try send(.toolCallEnd, nil, [first, part])
        XCTAssertTrue(try current().isStreaming)
        XCTAssertEqual(try current().text, "Before\n\n42 items.")
        XCTAssertEqual(try current().orderedContent.last, .interactive(view, fallback: "42 items."))
        try send(.textDelta, "After", nil)
        let early = try current().orderedContent
        XCTAssertEqual(early.map(\.id), ["text/", "interactive/stable", "text/interactive/stable"])
        for _ in 0..<2 { try send(.turnComplete, "Before\n\n42 items.\n\nAfter", parts) }
        XCTAssertEqual(try current().orderedContent, early)
        XCTAssertFalse(try current().text.contains("Col("))
        let restored = ShionStore.buildTurnsFromHistoryEntries([
            ThreadHistoryEntry(entryId: "e", role: .assistant, content: "42 items.",
                               answerParts: parts, modelId: model, createdAt: "now")
        ], threadId: "research", branchId: "main")
        XCTAssertEqual(restored.first?.responsesByModel[model]?.orderedContent, early)
    }

    @MainActor func testInterruptedViewKeepsItsTextAndLosesControls() throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let model = ModelFixtures.api
        let view = ShionInteractiveView(viewId: "unfinished", version: 1, source: #"root = Col([Button("Continue")])"#)
        let part = ThreadAnswerPart.text("55 people", openui: view)
        for event in [ThreadStreamPayloadEventKind.toolCallEnd, .turnFailed] {
            let frame = ThreadStreamPayload(threadId: "research", branchId: "main", turnId: "t",
                modelId: model, eventKind: event, answerParts: event == .toolCallEnd ? [part] : nil)
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c", timestamp: "now",
                type: .threadStream, payload: try ShionJSONValue.encodeModel(frame)))
        }
        let r = try XCTUnwrap(store.turns(for: "research", branchId: "main").last?.responsesByModel[model])
        XCTAssertTrue(r.wasInterrupted)
        XCTAssertFalse(r.isStreaming)
        XCTAssertEqual(r.orderedContent, [.markdown(after: "", text: "55 people")])
    }

    func testInvalidOrNewerPresentationsKeepReadableText() throws {
        let decoder = JSONDecoder()
        for json in [
            #"{"kind":"text","text":"read me","openui":{"version":1,"source":"incomplete"}}"#,
            #"{"kind":"text","text":"read me","openui":{"version":99,"view_id":"v","source":"future"}}"#
        ] {
            let decoded = try decoder.decode(ThreadAnswerPart.self, from: Data(json.utf8))
            let r = ShionModelStreamResponse(turnId: "t", modelId: .auto, answerParts: [decoded])
            XCTAssertEqual(r.orderedContent, [.markdown(after: "", text: "read me")])
        }
        let mixed = #"{"kind":"text","text":"hi","block":{"block_id":"a","kind":"timeline"}}"#
        XCTAssertThrowsError(try decoder.decode(ThreadAnswerPart.self, from: Data(mixed.utf8)))
    }

    @MainActor func testInterleavedDisplaysReconcileStreamingSnapshotsAndHistory() throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let a = ShionUIBlock(blockId: "a", kind: .timeline, title: "時間")
        let b = ShionUIBlock(blockId: "b", kind: .dataTable, title: "地点")
        let publicText = "🗓️ 予定\n\n場所\n\n结论"
        let parts: [ThreadAnswerPart] = [.text("🗓️ 予定"), .block(a), .text("場所"), .block(b), .text("结论")]
        func send(_ event: ThreadStreamPayloadEventKind, text: String? = nil, prefix: Int? = nil) throws {
            let frame = ThreadStreamPayload(threadId: "research", branchId: "main", turnId: "multi",
                entryId: event == .turnComplete ? "done" : nil, modelId: ModelFixtures.api, eventKind: event, delta: text,
                toolName: event == .toolCallEnd ? "shion_present" : nil,
                answerParts: prefix.map { Array(parts.prefix($0)) })
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c", timestamp: ShionTimestamp.nowString(),
                type: .threadStream, payload: try ShionJSONValue.encodeModel(frame)))
        }
        let first = ShionAnswerSegment.markdown(after: "", text: "🗓️ 予定")
        let middle = ShionAnswerSegment.markdown(after: "a", text: "場所")
        let final = ShionAnswerSegment.markdown(after: "b", text: "结论")
        func current() throws -> ShionModelStreamResponse {
            try XCTUnwrap(store.turns(for: "research").last?.orderedResponses.first)
        }
        try send(.textDelta, text: "🗓️ 予定")
        try send(.toolCallEnd, prefix: 2)
        XCTAssertEqual(try current().orderedContent, [first, .block(a)])
        let stable = try current().orderedContent.last?.id
        try send(.thinkingDelta, text: "private step")
        try send(.textDelta, text: "場")
        try send(.textDelta, text: "所")
        XCTAssertEqual(try current().orderedContent, [first, .block(a), middle])
        try send(.toolCallEnd, prefix: 4)
        try send(.toolCallEnd, prefix: 4)
        XCTAssertEqual(try current().orderedContent, [first, .block(a), middle, .block(b)])
        try send(.textDelta, text: "结")
        // The last token was lost. Completion and replay are authoritative.
        try send(.turnComplete, text: publicText, prefix: 5)
        try send(.turnComplete, text: publicText, prefix: 5)
        let complete = try current()
        XCTAssertEqual(complete.orderedContent, [first, .block(a), middle, .block(b), final])
        XCTAssertEqual(complete.orderedContent[1].id, stable)
        XCTAssertEqual(complete.text, publicText)
        let entry = ThreadHistoryEntry(entryId: "done", role: .assistant, content: publicText,
            answerParts: parts, modelId: ModelFixtures.api, createdAt: ShionTimestamp.nowString())
        let restored = ShionStore.buildTurnsFromHistoryEntries([entry], threadId: "research", branchId: "main")
        XCTAssertEqual(restored.first?.orderedResponses.first?.orderedContent, complete.orderedContent)
    }

    @MainActor func testOnlySelfContainedPartsCanBeDecoded() throws {
        let block = ShionUIBlock(blockId: "m", kind: .metricStrip, title: "总数")
        let part = ThreadAnswerPart.block(block)
        let encoded = try JSONEncoder().encode(part)
        XCTAssertEqual(try JSONDecoder().decode(ThreadAnswerPart.self, from: encoded), part)
        let reply = ShionModelStreamResponse(turnId: "t", modelId: ModelFixtures.api, text: "摘要",
            answerParts: [part], isStreaming: false)
        XCTAssertEqual(reply.orderedContent, [.block(block)])
        XCTAssertThrowsError(try JSONDecoder().decode(ThreadAnswerPart.self, from: Data(#"{"kind":"block","block_id":"m"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ModelSlotId.self, from: Data(#""gemini-api""#.utf8)))
    }

    @MainActor func testEachComparisonUsesItsOwnComponentOrder() {
        let a = ShionUIBlock(blockId: "a", kind: .keyValueGrid, title: "装置")
        let b = ShionUIBlock(blockId: "b", kind: .dataTable, title: "结果")
        let columns = [
            ThreadModelAnswer(modelId: ModelFixtures.api, answerParts: [.block(a), .text("甲")], text: "甲"),
            ThreadModelAnswer(modelId: ModelFixtures.opus, answerParts: [.text("乙"), .block(b)], text: "乙")
        ]
        let entry = ThreadHistoryEntry(entryId: "c", role: .assistant, content: "甲乙", comparison: columns,
            modelId: ModelFixtures.api, createdAt: ShionTimestamp.nowString())
        let history = ShionStore.buildTurnsFromHistoryEntries([entry], threadId: "research", branchId: "main")
        XCTAssertEqual(history.first?.orderedResponses.map(\.orderedContent),
            [[.block(a), .markdown(after: "a", text: "甲")], [.markdown(after: "", text: "乙"), .block(b)]])
    }
}

extension ConversationRoutingTests {
    @MainActor func testUncorrelatedBroadcastCannotClaimAnOptimisticCreation() async throws {
        let store = try store { _, _ in throw ShionRESTError.invalidResponse }
        let request = try await store.createThread(mode: .scratch, initialPrompt: "Local question")
        let provisional = try XCTUnwrap(store.activeScratchThreadId)
        let remote = ThreadSummary(threadId: "remote", mode: .scratch, title: "Remote", domain: .general,
                                   activeBranchId: "main", updatedAt: ShionTimestamp.nowString())
        store.upsertThread(remote)
        XCTAssertEqual(store.activeScratchThreadId, provisional)
        XCTAssertEqual(store.activeScratchTurns.first?.userPrompt, "Local question")
        let accepted = ThreadSummary(threadId: "accepted", mode: .scratch, title: "Local", domain: .general,
                                     activeBranchId: "main", updatedAt: ShionTimestamp.nowString())
        store.upsertThread(accepted, replyTo: request)
        XCTAssertEqual(store.activeScratchThreadId, "accepted")
        XCTAssertEqual(store.activeScratchTurns.first?.userPrompt, "Local question")
        XCTAssertTrue(store.turns(for: "remote").isEmpty)
    }

    @MainActor func testUnsupportedWireVersionCannotMoveCursorOrClaimDraft() throws {
        let store = ShionStore(keychainStore: .inMemory())
        let candidate = ThreadSummary(threadId: "bogus", mode: .scratch, title: "Remote", domain: .general,
                                      activeBranchId: "main", updatedAt: ShionTimestamp.nowString())
        store.apply(ServerEnvelope(v: "1.0", cursor: "77", timestamp: ShionTimestamp.nowString(),
                                  type: .threadUpdated, payload: try ShionJSONValue.encodeModel(candidate)))
        XCTAssertNil(store.lastEventCursor)
        XCTAssertTrue(store.threads.isEmpty)
    }
}
