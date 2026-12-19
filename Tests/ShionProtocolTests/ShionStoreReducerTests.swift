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
            models: [
                ModelSlotStatus(slotId: .auto, displayName: "Auto", provider: .openaiAcp, available: true),
                ModelSlotStatus(slotId: .claudeOpus, displayName: "Claude Opus", provider: .anthropicAcp, available: true)
            ],
            extensions: [ext]
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_10",
                timestamp: "2026-12-19T10:00:00Z",
                type: .serverWelcome,
                payload: try ShionJSONValue.encodeModel(welcome)
            )
        )

        XCTAssertEqual(store.presence, .working)
        XCTAssertEqual(store.models.count, 2)
        XCTAssertEqual(store.extensions, [ext])
        XCTAssertEqual(store.panelExtensions.map(\.extId), ["skysight"])
        XCTAssertEqual(store.lastEventCursor, "cur_10")
        XCTAssertEqual(try keychain.loadLastEventCursor(), "cur_10")

        let presenceUpdate = ServerPresencePayload(presence: .focusDnd, statusLine: "Deep writing session", focusUntil: "2026-12-19T12:00:00Z")
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_11", timestamp: "2026-12-19T10:05:00Z", type: .serverPresence, payload: try ShionJSONValue.encodeModel(presenceUpdate)))
        XCTAssertEqual(store.presence, .focusDnd)
        XCTAssertEqual(store.presenceStatusLine, "Deep writing session")

        let fatalErr = ServerErrorPayload(code: "DB_UNAVAILABLE", message: "Storage offline", recoverable: false)
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_12", timestamp: "2026-12-19T10:07:00Z", type: .serverError, payload: try ShionJSONValue.encodeModel(fatalErr)))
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
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_t_\(idx)", timestamp: summary.updatedAt, type: .threadUpdated, payload: try ShionJSONValue.encodeModel(summary)))
        }

        XCTAssertEqual(Set(store.threads.map(\.threadId)), Set(["thr-scratch-fresh", "thr-pinned-topic"]))
        XCTAssertEqual(store.sidebarThreads.map(\.threadId), ["thr-pinned-topic"])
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
        store.apply(ServerEnvelope(v: "1.0", cursor: "c1", timestamp: "2026-12-19T09:00:00Z", type: .libraryUpserted, payload: try ShionJSONValue.encodeModel(pdfFile)))
        store.apply(ServerEnvelope(v: "1.0", cursor: "c2", timestamp: "2026-12-19T09:00:00Z", type: .libraryUpserted, payload: try ShionJSONValue.encodeModel(audioFile)))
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
        store.apply(ServerEnvelope(v: "1.0", cursor: "c3", timestamp: "2026-12-19T09:05:00Z", type: .insightUpserted, payload: try ShionJSONValue.encodeModel(gapInsight)))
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
        store.apply(ServerEnvelope(v: "1.0", cursor: "c4", timestamp: "2026-12-19T09:10:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(serverSpawned)))
        XCTAssertEqual(store.selectedThreadId, "thr-from-ins-1")
        XCTAssertFalse(store.allThreads.contains { $0.threadId == "pending-insight-thread-ins-gap-1" })

        // Promote workflow suggestion to self-extension.
        try await store.updateInsight(InsightUpdatePayload(insightId: "ins-gap-1", operation: .promoteToExtension))
        XCTAssertEqual(store.insights.first?.status, .promotedToExtension)

        store.apply(ServerEnvelope(v: "1.0", cursor: "c5", timestamp: "2026-12-19T09:12:00Z", type: .libraryDeleted, payload: try ShionJSONValue.encodeModel(LibraryDeletedPayload(fileId: "file-pdf-1"))))
        XCTAssertEqual(store.libraryFiles.map(\.fileId), ["file-audio-1"])
    }

    @MainActor
    func testMultiModelStreamingUIBlocksAndCompaction() async throws {
        let store = ShionStore(keychainStore: .inMemory())
        let thread = ThreadSummary(threadId: "thr-seminar", mode: .pinned, title: "Model Comparison", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T09:00:00Z")
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_1", timestamp: "2026-12-19T09:00:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(thread)))

        try await store.sendPrompt(threadId: "thr-seminar", content: "Evaluate identification assumptions", branchId: "main", compareModels: [.claudeOpus, .gptCodex])
        XCTAssertTrue(store.isThreadStreaming("thr-seminar"))

        let metricBlock = ShionUIBlock(blockId: "blk-m1", kind: .metricStrip, metrics: [MetricBlockItem(label: "Power", value: "0.89", trend: .up)])
        let events: [ThreadStreamPayload] = [
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .claudeOpus, eventKind: .memoryRecalled, recalledFactsCount: 6),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .claudeOpus, eventKind: .toolCallStart, toolName: "zotero_search", toolSummary: "Searching papers"),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .claudeOpus, eventKind: .toolCallEnd, toolName: "zotero_search", toolSummary: "Found 3 papers"),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", entryId: "e-opus", modelId: .claudeOpus, eventKind: .textDelta, delta: "Use clustered SEs.", uiBlocks: [metricBlock]),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", entryId: "e-gpt", modelId: .gptCodex, eventKind: .textDelta, delta: "Verify pre-trend placebo."),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .claudeOpus, eventKind: .turnComplete),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .gptCodex, eventKind: .turnComplete),
            ThreadStreamPayload(threadId: "thr-seminar", branchId: "main", turnId: "turn-500", modelId: .auto, eventKind: .compactionUpdated, delta: "Consensus: Clustered SEs + placebo.")
        ]

        for (i, ev) in events.enumerated() {
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_s_\(i)", timestamp: "2026-12-19T09:01:00Z", type: .threadStream, payload: try ShionJSONValue.encodeModel(ev)))
        }

        let turn = try XCTUnwrap(store.turns(for: "thr-seminar", branchId: "main").first)
        XCTAssertTrue(turn.isMultiModelComparison)
        XCTAssertTrue(turn.isComplete)
        XCTAssertFalse(store.isThreadStreaming("thr-seminar"))
        XCTAssertEqual(turn.responsesByModel[.claudeOpus]?.uiBlocks, [metricBlock])
        XCTAssertEqual(turn.responsesByModel[.claudeOpus]?.recalledFactsCount, 6)
        XCTAssertEqual(store.selectedThread?.pinnedConsensusSummary, "Consensus: Clustered SEs + placebo.")
    }

    @MainActor
    func testLocalConsentExtensionPanelAuditUndoAndWatches() async throws {
        let store = ShionStore(keychainStore: .inMemory())

        let panel = ExtensionPanelStatePayload(extId: "skysight", title: "Skysight", updatedAt: "2026-12-19T11:00:00Z")
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_p1", timestamp: "2026-12-19T11:00:00Z", type: .extPanelUpdated, payload: try ShionJSONValue.encodeModel(panel)))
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
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_c1", timestamp: "2026-12-19T11:01:00Z", type: .extConsentRequest, payload: try ShionJSONValue.encodeModel(consentReq)))
        XCTAssertEqual(store.activeConsentRequest, consentReq)

        try await store.respondToLocalConsent(LocalConsentResponsePayload(requestId: "req-c1", extId: "skysight", approved: true, allowedFilterIds: ["safari"]))
        XCTAssertNil(store.activeConsentRequest)
        XCTAssertEqual(store.emittedEnvelopes.last?.type, .extConsentResponse)

        let audit = SilentAuditEntry(auditId: "aud-100", targetSystem: .omnifocus, actionType: .inboxFiled, summary: "Routed task to OmniFocus #Shion", undoAvailable: true, createdAt: "2026-12-19T11:02:00Z")
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_a1", timestamp: "2026-12-19T11:02:00Z", type: .auditRecorded, payload: try ShionJSONValue.encodeModel(audit)))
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
        store.apply(ServerEnvelope(v: "1.0", cursor: "cur_w1", timestamp: "2026-12-19T11:03:00Z", type: .watchUpserted, payload: try ShionJSONValue.encodeModel(watch)))
        try await store.controlWatch(watchId: "watch-1", operation: .pause)
        XCTAssertEqual(store.watches.first?.status, .paused)
    }
}
