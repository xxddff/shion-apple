import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ initial: Date) { self.current = initial }
    func now() -> Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

final class ShionStoreReducerTests: XCTestCase {
    @MainActor
    func testBootstrapWelcomePresenceAndCapabilitiesReducers() throws {
        let keychain = ShionKeychainStore.inMemory()
        let store = ShionStore(keychainStore: keychain)

        let ext = LoadedExtensionCapability(
            extId: "skysight",
            displayName: "Skysight",
            version: "1.2.0",
            status: .active,
            statusBadge: "10m Active",
            iconSymbol: "eye",
            hasPanel: true
        )
        let welcome = ServerWelcomePayload(
            presence: .working,
            pendingCardCount: 0,
            activeWatchCount: 1,
            recentUndoableCount: 1,
            insightCount: 2,
            libraryFileCount: 3,
            modelCatalog: ModelFixtures.catalog([.auto, ModelFixtures.opus]),
            extensions: [ext]
        )
        store.apply(
            ServerEnvelope(
                v: shionProtocolVersion,
                cursor: "cur_10",
                timestamp: "2026-12-19T10:00:00Z",
                type: .serverWelcome,
                payload: try ShionJSONValue.encodeModel(welcome)
            )
        )

        XCTAssertEqual(store.presence, .working)
        XCTAssertEqual(store.availableModels.count, 2)
        XCTAssertEqual(store.extensions, [ext])
        XCTAssertEqual(store.panelExtensions.map(\.extId), ["skysight"])
        XCTAssertEqual(store.lastEventCursor, "cur_10")
        XCTAssertEqual(try keychain.loadLastEventCursor(), "cur_10")

        let presenceUpdate = ServerPresencePayload(presence: .focusDnd, statusLine: "Deep writing session", focusUntil: "2026-12-19T12:00:00Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_11", timestamp: "2026-12-19T10:05:00Z", type: .serverPresence, payload: try ShionJSONValue.encodeModel(presenceUpdate)))
        XCTAssertEqual(store.presence, .focusDnd)
        XCTAssertEqual(store.presenceStatusLine, "Deep writing session")

        let fatalErr = ServerErrorPayload(code: "DB_UNAVAILABLE", message: "Storage offline", recoverable: false)
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_12", timestamp: "2026-12-19T10:07:00Z", type: .serverError, payload: try ShionJSONValue.encodeModel(fatalErr)))
        XCTAssertEqual(store.presence, .degraded)
        store.dismissError()
        XCTAssertNil(store.lastError)
    }

    @MainActor
    func testScratch12HourExpiryPinningAndSlot2ContextPillPrivacy() async throws {
        let baseDate = try XCTUnwrap(ShionTimestamp.date(from: "2026-12-19T12:00:00Z"))
        let testClock = MutableTestClock(baseDate)
        let store = ShionStore(keychainStore: .inMemory(), clock: { testClock.now() })

        let freshScratch = ThreadSummary(threadId: "thr-scratch-fresh", mode: .scratch, title: "Quick Currency Check", domain: .points, activeBranchId: "main", updatedAt: "2026-12-19T10:30:00Z")
        let staleScratch = ThreadSummary(threadId: "thr-scratch-stale", mode: .scratch, title: "Yesterday Quick Ask", domain: .general, activeBranchId: "main", updatedAt: "2026-12-18T22:00:00Z")
        let pinnedTopic = ThreadSummary(threadId: "thr-pinned-topic", mode: .pinned, title: "Dissertation Methodology", domain: .research, activeBranchId: "main", updatedAt: "2026-12-10T09:00:00Z")

        for (idx, summary) in [freshScratch, staleScratch, pinnedTopic].enumerated() {
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_t_\(idx)", timestamp: summary.updatedAt, type: .threadUpdated, payload: try ShionJSONValue.encodeModel(summary)))
        }

        XCTAssertEqual(Set(store.threads.map(\.threadId)), Set(["thr-scratch-fresh", "thr-pinned-topic"]))
        XCTAssertEqual(store.sidebarThreads.map(\.threadId), ["thr-pinned-topic"])
        XCTAssertNil(store.activeScratchThread)
        store.resumeQuickAsk(freshScratch.location)
        XCTAssertEqual(store.activeScratchThread?.threadId, "thr-scratch-fresh")

        testClock.advance(by: 11 * 3600)
        XCTAssertEqual(store.threads.map(\.threadId), ["thr-pinned-topic"])
        XCTAssertNil(store.activeScratchThread)

        try await store.pinThread(threadId: "thr-scratch-fresh", pinned: true, title: "Point Redemption Strategy", domain: .points)
        XCTAssertTrue(store.sidebarThreads.contains { $0.threadId == "thr-scratch-fresh" })
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .threadPin)

        // Slot 2: Context Pills read from AppGroup/ext/*/context-pill.json default OFF for privacy.
        let extDir = FileManager.default.temporaryDirectory.appendingPathComponent("shion-ext-\(UUID().uuidString)", isDirectory: true)
        let skyDir = extDir.appendingPathComponent("skysight", isDirectory: true)
        try FileManager.default.createDirectory(at: skyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: extDir) }

        let pill = ContextAttachment(
            sourceExtId: "skysight",
            pillId: "pill-active-win",
            label: "Zotero · Methods.pdf",
            iconSymbol: "macwindow",
            snapshotId: "snap-1",
            untrusted: true,
            contentText: "Kenward-Roger p.12"
        )
        try JSONEncoder().encode(pill).write(to: skyDir.appendingPathComponent("context-pill.json"))
        store.reloadContextPills(from: extDir)
        XCTAssertEqual(store.availableContextPills, [pill])
        XCTAssertTrue(store.activeContextPillIds.isEmpty, "Context pills MUST default OFF")

        try await store.sendPrompt(threadId: "thr-pinned-topic", content: "Without context")
        let offPrompt = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertNil(offPrompt.contextAttachments)

        store.toggleContextPill("pill-active-win")
        try await store.sendPrompt(threadId: "thr-pinned-topic", content: "With context")
        let onPrompt = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertEqual(onPrompt.contextAttachments, [pill])
        XCTAssertTrue(store.activeContextPillIds.isEmpty)
        XCTAssertNil(store.turns(for: "thr-pinned-topic").last?.contextAttachments.first?.contentText)
        try await store.sendPrompt(threadId: "thr-pinned-topic", content: "Next turn")
        let nextPrompt = try XCTUnwrap(store.emittedEnvelopes.last).payload.decodeModel(ThreadPromptPayload.self)
        XCTAssertNil(nextPrompt.contextAttachments)
    }

    @MainActor
    func testInsightsReducersCitationDeepLinkAndWorkflowExtensionPromotion() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        let pdfFile = LibraryFileItem(
            fileId: "file-pdf-1",
            filename: "Methods.pdf",
            relativePath: "research/Methods.pdf",
            mimeType: "application/pdf",
            sizeBytes: 240_000,
            mediaKind: .pdf,
            indexStatus: .indexed,
            pageCount: 28,
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:00:00Z"
        )
        let audioFile = LibraryFileItem(
            fileId: "file-audio-1",
            filename: "Seminar.m4a",
            relativePath: "recordings/Seminar.m4a",
            mimeType: "audio/mp4",
            sizeBytes: 32_000_000,
            mediaKind: .audio,
            indexStatus: .indexed,
            durationSeconds: 1800,
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:00:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c1", timestamp: "2026-12-19T09:00:00Z", type: .libraryUpserted, payload: try ShionJSONValue.encodeModel(pdfFile)))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c2", timestamp: "2026-12-19T09:00:00Z", type: .libraryUpserted, payload: try ShionJSONValue.encodeModel(audioFile)))
        XCTAssertEqual(store.libraryFiles.count, 2)

        let gapInsight = InsightItem(
            insightId: "ins-gap-1",
            kind: .problemGap,
            domain: .research,
            status: .active,
            title: "Collider Bias at Week 8",
            summary: "Check workload shock.",
            evidence: [
                EvidenceCite(sourceType: .vpsLibrary, label: "Methods.pdf p.12", fileId: "file-pdf-1", pageNumber: 12),
                EvidenceCite(sourceType: .audioRecording, label: "Seminar 14:22", fileId: "file-audio-1", timestampRange: "14:22-15:00")
            ],
            createdAt: "2026-12-19T09:05:00Z",
            updatedAt: "2026-12-19T09:05:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c3", timestamp: "2026-12-19T09:05:00Z", type: .insightUpserted, payload: try ShionJSONValue.encodeModel(gapInsight)))
        XCTAssertEqual(store.insights.count, 1)

        // Citation deep-linking: PDF page jump & audio timestamp seek.
        let cites = try XCTUnwrap(store.insights.first?.evidence)
        store.openCitation(cites[0])
        XCTAssertEqual(store.activeWorkspaceSectionId, ShionStore.librarySectionId)
        XCTAssertEqual(store.selectedLibraryFileId, "file-pdf-1")
        XCTAssertEqual(store.activeCitationTarget?.pageNumber, 12)

        store.openCitation(cites[1])
        XCTAssertEqual(store.selectedLibraryFileId, "file-audio-1")
        XCTAssertEqual(store.activeCitationTarget?.seekSeconds, 862)

        // Promote insight to Thread -> creates optimistic thread and reconciles when server echoes originInsightId.
        try await store.updateInsight(InsightUpdatePayload(insightId: "ins-gap-1", operation: .promoteToThread))
        XCTAssertEqual(store.activeWorkspaceSectionId, ShionStore.conversationSectionId)
        XCTAssertEqual(store.selectedThreadId, "pending-insight-thread-ins-gap-1")

        let serverSpawned = ThreadSummary(
            threadId: "thr-from-ins-1",
            mode: .pinned,
            title: "Collider Bias at Week 8",
            domain: .research,
            originInsightId: "ins-gap-1",
            activeBranchId: "main",
            updatedAt: "2026-12-19T09:10:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c4", timestamp: "2026-12-19T09:10:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(serverSpawned)))
        XCTAssertEqual(store.selectedThreadId, "thr-from-ins-1")
        XCTAssertFalse(store.allThreads.contains { $0.threadId == "pending-insight-thread-ins-gap-1" })

        // Promote workflow suggestion to self-extension.
        try await store.updateInsight(InsightUpdatePayload(insightId: "ins-gap-1", operation: .promoteToExtension))
        XCTAssertEqual(store.insights.first?.status, .promotedToExtension)

        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "c5", timestamp: "2026-12-19T09:12:00Z", type: .libraryDeleted, payload: try ShionJSONValue.encodeModel(LibraryDeletedPayload(fileId: "file-pdf-1"))))
        XCTAssertEqual(store.libraryFiles.map(\.fileId), ["file-audio-1"])
    }

    @MainActor
    func testMultiModelStreamingUIBlocksAndCompaction() async throws {
        let store = ShionStore(keychainStore: .inMemory())
        let thread = ThreadSummary(threadId: "thr-seminar", mode: .pinned, title: "Model Comparison", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T09:00:00Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_1", timestamp: "2026-12-19T09:00:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(thread)))

        try await store.sendPrompt(threadId: "thr-seminar", content: "Evaluate identification assumptions", branchId: "main", compareModels: [ModelFixtures.opus, ModelFixtures.codex])
        XCTAssertTrue(store.isThreadStreaming("thr-seminar"))

        let metricBlock = ShionUIBlock(blockId: "blk-m1", kind: .metricStrip, metrics: [MetricBlockItem(label: "Power", value: "0.89", trend: .up)])
        let events: [ThreadStreamPayload] = [
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: ModelFixtures.opus, eventKind: .memoryRecalled, recalledFactsCount: 6),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: ModelFixtures.opus, eventKind: .toolCallStart, toolName: "zotero_search", toolSummary: "Searching papers"),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: ModelFixtures.opus, eventKind: .toolCallEnd, toolName: "zotero_search", toolSummary: "Found 3 papers"),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", entryId: "e-opus", modelId: ModelFixtures.opus, eventKind: .textDelta, delta: "Use clustered SEs.", answerParts: [.block(metricBlock)]),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", entryId: "e-gpt", modelId: ModelFixtures.codex, eventKind: .textDelta, delta: "Verify pre-trend placebo."),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: ModelFixtures.opus, eventKind: .turnComplete),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: ModelFixtures.codex, eventKind: .turnComplete),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .auto, eventKind: .compactionUpdated, delta: "Consensus: Clustered SEs + placebo.")
        ]

        let request = try XCTUnwrap(store.emittedEnvelopes.last?.id)
        for (i, ev) in events.enumerated() {
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_s_\(i)", replyTo: request, timestamp: "2026-12-19T09:01:00Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(ev)))
        }

        let turn = try XCTUnwrap(store.turns(for: "thr-seminar", branchId: "main").first)
        XCTAssertTrue(turn.isMultiModelComparison)
        XCTAssertTrue(turn.isComplete)
        XCTAssertFalse(store.isThreadStreaming("thr-seminar"))
        XCTAssertEqual(turn.responsesByModel[ModelFixtures.opus]?.uiBlocks, [metricBlock])
        XCTAssertEqual(turn.responsesByModel[ModelFixtures.opus]?.recalledFactsCount, 6)
        XCTAssertEqual(store.selectedThread?.pinnedConsensusSummary, "Consensus: Clustered SEs + placebo.")
    }

    @MainActor
    func testLocalConsentExtensionPanelAuditUndoAndWatches() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        let panel = ExtensionPanelStatePayload(extId: "skysight", title: "Skysight", updatedAt: "2026-12-19T11:00:00Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_p1", timestamp: "2026-12-19T11:00:00Z", type: .extPanelUpdated, payload: try ShionJSONValue.encodeModel(panel)))
        XCTAssertEqual(store.extensionPanels["skysight"]?.title, "Skysight")

        let consentReq = LocalConsentRequestPayload(
            requestId: "req-c1",
            extId: "skysight",
            title: "Allow Window Read",
            summary: "10m digest",
            requireUnlockedScreen: true,
            timeoutSeconds: 20,
            selectableFilters: [LocalConsentFilterItem(filterId: "safari", label: "Safari", defaultSelected: true)]
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_c1", timestamp: "2026-12-19T11:01:00Z", type: .extConsentRequest, payload: try ShionJSONValue.encodeModel(consentReq)))
        XCTAssertEqual(store.activeConsentRequest, consentReq)

        try await store.respondToLocalConsent(LocalConsentResponsePayload(requestId: "req-c1", extId: "skysight", approved: true, allowedFilterIds: ["safari"]))
        XCTAssertNil(store.activeConsentRequest)
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .extConsentResponse)

        let audit = SilentAuditEntry(auditId: "aud-100", targetSystem: .omnifocus, actionType: .inboxFiled, summary: "Routed task to OmniFocus #Shion", undoAvailable: true, createdAt: "2026-12-19T11:02:00Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_a1", timestamp: "2026-12-19T11:02:00Z", type: .auditRecorded, payload: try ShionJSONValue.encodeModel(audit)))
        XCTAssertEqual(store.undoableAudits.count, 1)

        try await store.undoAudit(audit)
        XCTAssertEqual(store.undoableAudits.count, 0)
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .auditUndo)

        let watch = LongHorizonWatch(
            watchId: "watch-1",
            domain: .research,
            title: "Journal Submission",
            status: .watching,
            stages: [WatchStage(stageId: "s1", label: "Submitted", status: .completed)],
            wakeConditions: ["Decision email"],
            updatedAt: "2026-12-19T11:03:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_w1", timestamp: "2026-12-19T11:03:00Z", type: .watchUpserted, payload: try ShionJSONValue.encodeModel(watch)))
        try await store.controlWatch(watchId: "watch-1", operation: .pause)
        XCTAssertEqual(store.watches.first?.status, .paused)
    }

    @MainActor
    func testCursorNotPersistedOnStreamDeltasAndPersistedOnTurnComplete() throws {
        let storage = InMemoryKeychainStorage()
        let keychain = ShionKeychainStore.inMemory(storage: storage)
        let store = ShionStore(keychainStore: keychain)

        let textDelta = ThreadStreamPayload(
            threadId: "thr-cur",
            branchId: "main",
            turnId: "turn-1",
            entryId: "e-1",
            modelId: ModelFixtures.opus,
            eventKind: .textDelta,
            delta: "Hello "
        )
        let thinkingDelta = ThreadStreamPayload(
            threadId: "thr-cur",
            branchId: "main",
            turnId: "turn-1",
            entryId: "e-1",
            modelId: ModelFixtures.opus,
            eventKind: .thinkingDelta,
            delta: "Reasoning..."
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_delta_1", timestamp: "2026-12-19T12:00:00Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(textDelta)))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_delta_2", timestamp: "2026-12-19T12:00:01Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(thinkingDelta)))

        // In-memory cursor updates on deltas, but persistent saveLastEventCursor count MUST remain 0!
        XCTAssertEqual(store.lastEventCursor, "cur_delta_2")
        XCTAssertEqual(storage.writeCount(forKeyContaining: ShionKeychainStore.AccountKey.lastEventCursor), 0)
        XCTAssertNil(try keychain.loadLastEventCursor())

        let turnDone = ThreadStreamPayload(
            threadId: "thr-cur",
            branchId: "main",
            turnId: "turn-1",
            entryId: "e-1",
            modelId: ModelFixtures.opus,
            eventKind: .turnComplete
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_done_3", timestamp: "2026-12-19T12:00:02Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(turnDone)))

        XCTAssertEqual(store.lastEventCursor, "cur_done_3")
        XCTAssertEqual(storage.writeCount(forKeyContaining: ShionKeychainStore.AccountKey.lastEventCursor), 1)
        XCTAssertEqual(try keychain.loadLastEventCursor(), "cur_done_3")
    }

    @MainActor
    func testArchivedThreadRemovalConsentQueueAndLiveApnsHello() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        // 1. M6: `archived: true` removes thread from `allThreads`, `threads`, and `sidebarThreads`, advancing `selectedThreadId`.
        let topicA = ThreadSummary(threadId: "thr-a", mode: .pinned, title: "Topic A", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T12:02:00Z")
        let topicB = ThreadSummary(threadId: "thr-b", mode: .pinned, title: "Topic B", domain: .general, activeBranchId: "main", updatedAt: "2026-12-19T12:01:00Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_a", timestamp: "2026-12-19T12:02:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(topicA)))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_b", timestamp: "2026-12-19T12:02:01Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(topicB)))
        store.focusThread("thr-a")
        XCTAssertEqual(store.selectedThreadId, "thr-a")
        XCTAssertEqual(store.sidebarThreads.map(\.threadId), ["thr-a", "thr-b"])

        let archivedA = ThreadSummary(threadId: "thr-a", mode: .pinned, title: "Topic A", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T12:03:00Z", archived: true)
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_arch", timestamp: "2026-12-19T12:03:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(archivedA)))
        XCTAssertFalse(store.allThreads.contains { $0.threadId == "thr-a" })
        XCTAssertEqual(store.threads.map(\.threadId), ["thr-b"])
        XCTAssertEqual(store.sidebarThreads.map(\.threadId), ["thr-b"])
        XCTAssertEqual(store.selectedThreadId, "thr-b")

        // 2. A10: `LocalConsentRequestPayload` queueing (`consent1` active -> `consent2` queued -> resolving `consent1` promotes `consent2`).
        let consent1 = LocalConsentRequestPayload(
            requestId: "consent-1",
            extId: "skysight",
            title: "Consent 1",
            summary: "First window snapshot",
            requireUnlockedScreen: true,
            timeoutSeconds: 30
        )
        let consent2 = LocalConsentRequestPayload(
            requestId: "consent-2",
            extId: "skysight",
            title: "Consent 2",
            summary: "Second window snapshot",
            requireUnlockedScreen: false,
            timeoutSeconds: 25
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_q1", timestamp: "2026-12-19T12:04:00Z", type: .extConsentRequest, payload: try ShionJSONValue.encodeModel(consent1)))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_q2", timestamp: "2026-12-19T12:04:01Z", type: .extConsentRequest, payload: try ShionJSONValue.encodeModel(consent2)))
        // Duplicate delivery of consent-2 must be deduplicated in queue.
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_q2_dup", timestamp: "2026-12-19T12:04:02Z", type: .extConsentRequest, payload: try ShionJSONValue.encodeModel(consent2)))

        XCTAssertEqual(store.activeConsentRequest, consent1)
        XCTAssertEqual(store.pendingConsentQueue, [consent2])

        try await store.respondToLocalConsent(LocalConsentResponsePayload(requestId: "consent-1", extId: "skysight", approved: true))
        XCTAssertEqual(store.activeConsentRequest, consent2)
        XCTAssertTrue(store.pendingConsentQueue.isEmpty)

        try await store.respondToLocalConsent(LocalConsentResponsePayload(requestId: "consent-2", extId: "skysight", approved: false, rejectedReason: .userDenied))
        XCTAssertNil(store.activeConsentRequest)

        // 3. A8: APNs token registration while `.connected` immediately emits `client.hello`.
        store.connectionState = .connected
        await store.registerApnsDeviceToken("deadbeefcafebabe", environment: .development)
        let lastEmitted = try XCTUnwrap(store.emittedEnvelopes.last)
        XCTAssertEqual(lastEmitted.type, .clientHello)
        let helloPayload = try lastEmitted.payload.decodeModel(ClientHelloPayload.self)
        XCTAssertEqual(helloPayload.apnsDeviceToken, "deadbeefcafebabe")
        XCTAssertEqual(helloPayload.apnsEnvironment, .development)
    }

    @MainActor
    func testThreadHistoryHydrationScratchOptimisticTurnAndCursorExpiredHealing() async throws {
        let entriesFixture = ThreadEntriesResponse(
            threadId: "thr-hist-1",
            branchId: "main",
            entries: [
                ThreadHistoryEntry(entryId: "e-u1", role: .user, content: "Explain Kenward-Roger DF", createdAt: "2026-12-19T10:00:00Z"),
                ThreadHistoryEntry(entryId: "e-a1", parentEntryId: "e-u1", role: .assistant, content: "Adjusts small-sample covariance.", thinking: "Checking REML", modelId: ModelFixtures.opus, createdAt: "2026-12-19T10:00:04Z")
            ]
        )
        let healedBootstrap = BootstrapSnapshotResponse(
            welcome: ServerWelcomePayload(
                presence: .idle,
                pendingCardCount: 0,
                activeWatchCount: 0,
                modelCatalog: ModelFixtures.catalog([.auto])
            ),
            threads: [
                ThreadSummary(threadId: "thr-healed", mode: .pinned, title: "Healed Topic", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T12:10:00Z")
            ],
            insights: [],
            libraryFiles: [],
            audits: [],
            cards: [],
            watches: [],
            extensionPanels: []
        )

        let executor = ReducerStubHTTPExecutor { request, _ in
            let url = try XCTUnwrap(request.url)
            let http = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
            if url.path.hasSuffix("/bootstrap") {
                return (try JSONEncoder().encode(healedBootstrap), http)
            }
            return (try JSONEncoder().encode(entriesFixture), http)
        }

        let store = ShionStore(
            endpointConfig: ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org"))),
            keychainStore: .inMemory(),
            httpExecutor: executor
        )

        // 1. Persisted transcript hydration pairs user + assistant entries into completed turns.
        await store.loadThreadHistoryIfNeeded(threadId: "thr-hist-1", branchId: "main")
        let hydratedTurns = store.turns(for: "thr-hist-1", branchId: "main")
        XCTAssertEqual(hydratedTurns.count, 1)
        XCTAssertEqual(hydratedTurns[0].userPrompt, "Explain Kenward-Roger DF")
        XCTAssertEqual(hydratedTurns[0].responsesByModel[ModelFixtures.opus]?.text, "Adjusts small-sample covariance.")
        XCTAssertEqual(hydratedTurns[0].responsesByModel[ModelFixtures.opus]?.thinkingText, "Checking REML")
        XCTAssertTrue(hydratedTurns[0].isComplete)

        // 2. QuickAsk creates an optimistic scratch user turn immediately and reconciles on `thread.updated`.
        store.resetScratchThread()
        try await store.sendQuickAsk(prompt: "Check Friday cutoff", primaryModel: ModelFixtures.codex)
        let scratchRequest = try XCTUnwrap(store.emittedEnvelopes.last?.id)
        XCTAssertEqual(store.activeScratchTurns.first?.userPrompt, "Check Friday cutoff")

        let serverScratch = ThreadSummary(
            threadId: "thr-scr-live",
            mode: .scratch,
            title: "Check Friday cutoff",
            domain: .general,
            activeBranchId: "main",
            updatedAt: "2026-12-19T12:05:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_scr_1", replyTo: scratchRequest, timestamp: "2026-12-19T12:05:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(serverScratch)))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_scr_2", replyTo: scratchRequest, timestamp: "2026-12-19T12:05:01Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(ThreadStreamPayload(threadId: "thr-scr-live", branchId: "main", turnId: "turn-scr-live", entryId: "e-scr-live", modelId: ModelFixtures.codex, eventKind: .textDelta, delta: "17:00 JST"))))
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_scr_3", replyTo: scratchRequest, timestamp: "2026-12-19T12:05:02Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(ThreadStreamPayload(threadId: "thr-scr-live", branchId: "main", turnId: "turn-scr-live", entryId: "e-scr-live", modelId: ModelFixtures.codex, eventKind: .turnComplete))))

        let reconciledScratchTurn = try XCTUnwrap(store.turns(for: "thr-scr-live").first)
        XCTAssertEqual(reconciledScratchTurn.userPrompt, "Check Friday cutoff")
        XCTAssertEqual(reconciledScratchTurn.responsesByModel[ModelFixtures.codex]?.text, "17:00 JST")
        XCTAssertTrue(reconciledScratchTurn.isComplete)

        // 3. `CURSOR_EXPIRED` triggers automatic `refreshBootstrap()` healing.
        let expiredErr = ServerErrorPayload(code: "CURSOR_EXPIRED", message: "Replay window expired", recoverable: true)
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "", timestamp: "2026-12-19T12:10:00Z", type: .serverError, payload: try ShionJSONValue.encodeModel(expiredErr)))
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.sidebarThreads.contains { $0.threadId == "thr-healed" })
        XCTAssertNil(store.lastError)
    }
}

private struct ReducerStubHTTPExecutor: ShionHTTPExecuting {
    let handler: @Sendable (URLRequest, Data?) throws -> (Data, HTTPURLResponse)
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        try handler(request, bodyData)
    }
}
