import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

/// Thread-safe controllable clock for deterministic 12-hour `scratch` thread expiry tests.
private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        self.current = initial
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

final class ShionStoreReducerTests: XCTestCase {
    @MainActor
    func testWelcomePresenceAndErrorEnvelopes() throws {
        let keychain = ShionKeychainStore.inMemory()
        let store = ShionStore(keychainStore: keychain)

        let welcome = ServerWelcomePayload(
            presence: .working,
            pendingCardCount: 2,
            activeWatchCount: 1,
            recentUndoableCount: 1,
            models: [
                ModelSlotStatus(slotId: .auto, displayName: "Auto", provider: .openaiAcp, available: true),
                ModelSlotStatus(slotId: .claudeOpus, displayName: "Claude Opus", provider: .anthropicAcp, available: true)
            ]
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_10",
                timestamp: "2026-12-16T10:00:00Z",
                type: .serverWelcome,
                payload: try ShionJSONValue.encodeModel(welcome)
            )
        )

        XCTAssertEqual(store.presence, .working)
        XCTAssertEqual(store.models.count, 2)
        XCTAssertEqual(store.pendingCardCount, 2)
        XCTAssertEqual(store.lastEventCursor, "cur_10")
        XCTAssertEqual(try keychain.loadLastEventCursor(), "cur_10")

        let presenceUpdate = ServerPresencePayload(
            presence: .focusDnd,
            statusLine: "Deep writing session",
            focusUntil: "2026-12-16T12:00:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_11",
                timestamp: "2026-12-16T10:05:00Z",
                type: .serverPresence,
                payload: try ShionJSONValue.encodeModel(presenceUpdate)
            )
        )
        XCTAssertEqual(store.presence, .focusDnd)
        XCTAssertEqual(store.presenceStatusLine, "Deep writing session")
        XCTAssertEqual(store.focusUntil, "2026-12-16T12:00:00Z")

        let recoverableErr = ServerErrorPayload(
            code: "RATE_LIMIT",
            message: "Temporary upstream window limit",
            recoverable: true
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_12",
                timestamp: "2026-12-16T10:06:00Z",
                type: .serverError,
                payload: try ShionJSONValue.encodeModel(recoverableErr)
            )
        )
        XCTAssertEqual(store.lastError, recoverableErr)
        XCTAssertEqual(store.presence, .focusDnd)

        let fatalErr = ServerErrorPayload(
            code: "DB_UNAVAILABLE",
            message: "Storage offline",
            recoverable: false
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_13",
                timestamp: "2026-12-16T10:07:00Z",
                type: .serverError,
                payload: try ShionJSONValue.encodeModel(fatalErr)
            )
        )
        XCTAssertEqual(store.presence, .degraded)
        store.dismissError()
        XCTAssertNil(store.lastError)
    }

    @MainActor
    func testScratchVsPinned12HourVisibilityAndPinning() async throws {
        let baseDate = try XCTUnwrap(ShionTimestamp.date(from: "2026-12-16T12:00:00Z"))
        let testClock = MutableTestClock(baseDate)
        let store = ShionStore(
            keychainStore: .inMemory(),
            clock: { testClock.now() }
        )

        let freshScratch = ThreadSummary(
            threadId: "thr-scratch-fresh",
            mode: .scratch,
            title: "Quick Currency Check",
            domain: .points,
            activeBranchId: "main",
            updatedAt: "2026-12-16T10:30:00Z" // 1.5h old
        )
        let staleScratch = ThreadSummary(
            threadId: "thr-scratch-stale",
            mode: .scratch,
            title: "Yesterday Quick Ask",
            domain: .general,
            activeBranchId: "main",
            updatedAt: "2026-12-15T22:00:00Z" // 14h old (> 12h)
        )
        let pinnedOld = ThreadSummary(
            threadId: "thr-pinned-topic",
            mode: .pinned,
            title: "Dissertation Methodology",
            domain: .research,
            activeBranchId: "main",
            updatedAt: "2026-12-10T09:00:00Z" // 6 days old, must stay visible
        )

        for (idx, summary) in [freshScratch, staleScratch, pinnedOld].enumerated() {
            store.apply(
                ServerEnvelope(
                    v: "1.0",
                    cursor: "cur_t_\(idx)",
                    timestamp: summary.updatedAt,
                    type: .threadUpdated,
                    payload: try ShionJSONValue.encodeModel(summary)
                )
            )
        }

        XCTAssertEqual(store.allThreads.count, 3)
        let visibleIds = Set(store.threads.map(\.threadId))
        XCTAssertTrue(visibleIds.contains("thr-scratch-fresh"))
        XCTAssertTrue(visibleIds.contains("thr-pinned-topic"))
        XCTAssertFalse(visibleIds.contains("thr-scratch-stale"))

        // Main sidebar shows ONLY pinned or card-upgraded threads (zero scratch clutter).
        XCTAssertEqual(store.sidebarThreads.map(\.threadId), ["thr-pinned-topic"])
        XCTAssertEqual(store.recentScratchThreads.map(\.threadId), ["thr-scratch-fresh"])
        XCTAssertEqual(store.activeScratchThread?.threadId, "thr-scratch-fresh")

        // Advance clock by 11 hours -> freshScratch becomes 12.5h old and auto-hides unless pinned.
        testClock.advance(by: 11 * 3600)
        XCTAssertEqual(store.threads.map(\.threadId), ["thr-pinned-topic"])
        XCTAssertNil(store.activeScratchThread)

        // Pinning promotes a scratch thread into a permanent sidebar topic.
        try await store.pinThread(
            threadId: "thr-scratch-fresh",
            pinned: true,
            title: "Point Redemption Strategy",
            domain: .points
        )
        XCTAssertTrue(store.sidebarThreads.contains(where: { $0.threadId == "thr-scratch-fresh" }))
        XCTAssertEqual(store.selectedThreadId, "thr-scratch-fresh")
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .threadPin)
    }

    @MainActor
    func testCardPrioritySortingAndUpgradeToThreadTransition() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        let normalInvite = ShionCard(
            cardId: "card-invite",
            piUiRequestId: "pi-req-1",
            kind: .discussionInvite,
            domain: .research,
            priority: .normal,
            status: .pending,
            title: "Seminar Recording Follow-up",
            summary: "Open methodology question at 14:20.",
            createdAt: "2026-12-16T08:00:00Z"
        )
        let urgentProposal = ShionCard(
            cardId: "card-urgent",
            kind: .proposal,
            domain: .academicAdmin,
            priority: .timeSensitive,
            status: .pending,
            title: "Registration Deadline Missing",
            summary: "Deadline detected in handbook without matching task.",
            createdAt: "2026-12-16T08:01:00Z"
        )
        let highMicroAsk = ShionCard(
            cardId: "card-micro",
            kind: .microAsk,
            domain: .general,
            priority: .high,
            status: .pending,
            title: "Select Destination Project",
            summary: "Choose folder for new inbox task.",
            options: [CardOption(optionId: "opt-1", label: "Research")],
            createdAt: "2026-12-16T08:02:00Z"
        )

        for (i, card) in [normalInvite, urgentProposal, highMicroAsk].enumerated() {
            store.apply(
                ServerEnvelope(
                    v: "1.0",
                    cursor: "cur_c_\(i)",
                    timestamp: card.createdAt,
                    type: .cardUpserted,
                    payload: try ShionJSONValue.encodeModel(card)
                )
            )
        }

        XCTAssertEqual(store.pendingCards.map(\.cardId), ["card-urgent", "card-micro", "card-invite"])
        XCTAssertEqual(store.highPriorityMicroAsks.map(\.cardId), ["card-micro"])

        // Upgrade discussion card to Thread.
        try await store.upgradeCardToThread(normalInvite, note: "Compare longitudinal specifications")
        XCTAssertEqual(store.pendingCards.count, 2)
        XCTAssertFalse(store.pendingCards.contains(where: { $0.cardId == "card-invite" }))
        XCTAssertEqual(store.resolvedCards.first?.status, .upgradedToThread)

        let lastOutbound = try XCTUnwrap(store.emittedEnvelopes.last)
        XCTAssertEqual(lastOutbound.type, .cardResolve)
        let decodedResolve = try lastOutbound.payload.decodeModel(CardResolvePayload.self)
        XCTAssertEqual(decodedResolve.resolution, .upgradeToThread)
        XCTAssertEqual(decodedResolve.cardId, "card-invite")
        XCTAssertEqual(decodedResolve.piUiRequestId, "pi-req-1")

        // Server instantiates the Thread referencing originCardId.
        let spawnedThread = ThreadSummary(
            threadId: "thr-upgraded-99",
            mode: .pinned,
            title: "Seminar Recording Follow-up",
            domain: .research,
            originCardId: "card-invite",
            activeBranchId: "main",
            updatedAt: "2026-12-16T08:05:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_t_99",
                timestamp: "2026-12-16T08:05:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(spawnedThread)
            )
        )

        XCTAssertEqual(store.selectedThreadId, "thr-upgraded-99")
        XCTAssertTrue(store.sidebarThreads.contains(where: { $0.threadId == "thr-upgraded-99" }))
        let updatedCard = store.resolvedCards.first(where: { $0.cardId == "card-invite" })
        XCTAssertEqual(updatedCard?.spawnedThreadId, "thr-upgraded-99")
    }

    @MainActor
    func testStreamingDeltasMultiModelCompareAndCompaction() async throws {
        let store = ShionStore(keychainStore: .inMemory())
        let thread = ThreadSummary(
            threadId: "thr-seminar",
            mode: .pinned,
            title: "Model Comparison",
            domain: .research,
            activeBranchId: "main",
            updatedAt: "2026-12-16T09:00:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_1",
                timestamp: "2026-12-16T09:00:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(thread)
            )
        )

        try await store.sendPrompt(
            threadId: "thr-seminar",
            content: "Evaluate identification assumptions",
            branchId: "main",
            compareModels: [.claudeOpus, .gptCodex]
        )

        XCTAssertTrue(store.isThreadStreaming("thr-seminar"))

        let streamEvents: [ThreadStreamPayload] = [
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                modelId: .claudeOpus,
                eventKind: .memoryRecalled,
                recalledFactsCount: 6
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                modelId: .claudeOpus,
                eventKind: .thinkingDelta,
                delta: "Checking parallel trends..."
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                modelId: .claudeOpus,
                eventKind: .toolCallStart,
                toolName: "zotero_search",
                toolSummary: "Searching longitudinal papers"
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                modelId: .claudeOpus,
                eventKind: .toolCallEnd,
                toolName: "zotero_search",
                toolSummary: "Found 3 matching references"
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                entryId: "entry-opus-1",
                modelId: .claudeOpus,
                eventKind: .textDelta,
                delta: "Claude perspective: "
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                entryId: "entry-opus-1",
                modelId: .claudeOpus,
                eventKind: .textDelta,
                delta: "use clustered standard errors."
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                entryId: "entry-gpt-1",
                modelId: .gptCodex,
                eventKind: .textDelta,
                delta: "Codex perspective: verify pre-trend placebo."
            ),
            ThreadStreamPayload(
                threadId: "thr-seminar",
                branchId: "main",
                turnId: "turn-500",
                modelId: .claudeOpus,
                eventKind: .turnComplete
            )
        ]

        for (idx, event) in streamEvents.enumerated() {
            store.apply(
                ServerEnvelope(
                    v: "1.0",
                    cursor: "cur_s_\(idx)",
                    timestamp: "2026-12-16T09:01:00Z",
                    type: .threadStream,
                    payload: try ShionJSONValue.encodeModel(event)
                )
            )
        }

        // Still streaming because gptCodex has not emitted turnComplete yet.
        XCTAssertTrue(store.isThreadStreaming("thr-seminar"))

        let finishGpt = ThreadStreamPayload(
            threadId: "thr-seminar",
            branchId: "main",
            turnId: "turn-500",
            modelId: .gptCodex,
            eventKind: .turnComplete
        )
        let compaction = ThreadStreamPayload(
            threadId: "thr-seminar",
            branchId: "main",
            turnId: "turn-500",
            modelId: .auto,
            eventKind: .compactionUpdated,
            delta: "Consensus: Combine clustered SEs with pre-trend placebo diagnostics."
        )

        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_s_done",
                timestamp: "2026-12-16T09:01:05Z",
                type: .threadStream,
                payload: try ShionJSONValue.encodeModel(finishGpt)
            )
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_s_compact",
                timestamp: "2026-12-16T09:01:06Z",
                type: .threadStream,
                payload: try ShionJSONValue.encodeModel(compaction)
            )
        )

        let turns = store.turns(for: "thr-seminar", branchId: "main")
        XCTAssertEqual(turns.count, 1)
        let turn = try XCTUnwrap(turns.first)
        XCTAssertEqual(turn.userPrompt, "Evaluate identification assumptions")
        XCTAssertTrue(turn.isMultiModelComparison)
        XCTAssertTrue(turn.isComplete)
        XCTAssertFalse(store.isThreadStreaming("thr-seminar"))

        let opusResp = try XCTUnwrap(turn.responsesByModel[.claudeOpus])
        XCTAssertEqual(opusResp.text, "Claude perspective: use clustered standard errors.")
        XCTAssertEqual(opusResp.thinkingText, "Checking parallel trends...")
        XCTAssertEqual(opusResp.recalledFactsCount, 6)
        XCTAssertEqual(opusResp.toolActivities.count, 1)
        XCTAssertFalse(opusResp.toolActivities[0].isRunning)
        XCTAssertEqual(opusResp.toolActivities[0].summary, "Found 3 matching references")

        let gptResp = try XCTUnwrap(turn.responsesByModel[.gptCodex])
        XCTAssertEqual(gptResp.text, "Codex perspective: verify pre-trend placebo.")

        XCTAssertEqual(
            store.selectedThread?.pinnedConsensusSummary,
            "Consensus: Combine clustered SEs with pre-trend placebo diagnostics."
        )
    }

    @MainActor
    func testSilentAuditUndoWatchAndShelfReducers() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        let audit = SilentAuditEntry(
            auditId: "aud-100",
            targetSystem: .omnifocus,
            actionType: .inboxFiled,
            summary: "Filed 'Buy conference ticket' into Academic Admin",
            targetItemId: "task-77",
            beforeStateSummary: "Inbox",
            afterStateSummary: "Academic Admin",
            undoAvailable: true,
            createdAt: "2026-12-16T11:00:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_a1",
                timestamp: "2026-12-16T11:00:00Z",
                type: .auditRecorded,
                payload: try ShionJSONValue.encodeModel(audit)
            )
        )
        XCTAssertEqual(store.undoableAudits.count, 1)

        try await store.undoAudit(audit, reason: "Belongs in Travel Expenses instead")
        XCTAssertEqual(store.undoableAudits.count, 0)
        XCTAssertEqual(store.recentAudits.first?.undoAvailable, false)
        XCTAssertNotNil(store.recentAudits.first?.undoneAt)
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .auditUndo)

        // Confirm idempotent server audit.undone acknowledgement.
        let undoneEntry = SilentAuditEntry(
            auditId: "aud-100",
            targetSystem: .omnifocus,
            actionType: .inboxFiled,
            summary: audit.summary,
            undoAvailable: false,
            undoneAt: "2026-12-16T11:01:00Z",
            createdAt: audit.createdAt
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_a2",
                timestamp: "2026-12-16T11:01:00Z",
                type: .auditUndone,
                payload: try ShionJSONValue.encodeModel(undoneEntry)
            )
        )
        XCTAssertEqual(store.recentAudits.first?.undoneAt, "2026-12-16T11:01:00Z")

        let watch = LongHorizonWatch(
            watchId: "watch-journal-1",
            domain: .research,
            title: "Journal Submission Tracking",
            status: .watching,
            stages: [
                WatchStage(stageId: "submitted", label: "Submitted", status: .completed),
                WatchStage(stageId: "under_review", label: "Under Review", status: .active)
            ],
            wakeConditions: ["Society decision email"],
            updatedAt: "2026-12-16T11:02:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_w1",
                timestamp: "2026-12-16T11:02:00Z",
                type: .watchUpserted,
                payload: try ShionJSONValue.encodeModel(watch)
            )
        )
        XCTAssertEqual(store.activeWatches.count, 1)
        try await store.controlWatch(watchId: "watch-journal-1", operation: .pause)
        XCTAssertEqual(store.watches.first?.status, .paused)
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .watchControl)

        let shelfDoc = ReferenceDocument(
            docId: "doc-handbook-1",
            title: "Academic Timetable",
            category: .courseTimetable,
            validFrom: "2026-04-01",
            validUntil: "2027-03-31",
            extractedAnchorsCount: 12,
            indexedAt: "2026-12-16T11:03:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_d1",
                timestamp: "2026-12-16T11:03:00Z",
                type: .shelfIndexed,
                payload: try ShionJSONValue.encodeModel(shelfDoc)
            )
        )
        XCTAssertEqual(store.referenceShelf.count, 1)
        XCTAssertEqual(store.referenceShelf.first?.extractedAnchorsCount, 12)
    }
}
