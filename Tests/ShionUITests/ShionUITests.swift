import Foundation
import SwiftUI
import XCTest
@testable import ShionProtocol
@testable import ShionKit
@testable import ShionUI

@MainActor
private final class MockClientPlugin: ShionClientPlugin {
    let extId = "mock-radar"
    private(set) var receivedEventTypes: [ServerEnvelopeType] = []

    func contextPills() -> [ContextAttachment] {
        [
            ContextAttachment(
                sourceExtId: extId,
                pillId: "pill-mock-1",
                label: "Mock Zotero Selection",
                iconSymbol: "book.closed",
                untrusted: false,
                contentText: "DOI: 10.1000/xyz123"
            )
        ]
    }

    func handleServerEvent(_ envelope: ServerEnvelope, store: ShionStore) {
        receivedEventTypes.append(envelope.type)
    }
}

final class ShionUITests: XCTestCase {
    func testWorkspaceSectionDestinationAndLanguageIdentifiableTagParity() {
        XCTAssertTrue(ShionWorkspaceSection.ID.self == ShionWorkspaceSection.self)
        XCTAssertEqual(ShionWorkspaceSection.conversation.id, .conversation)
        XCTAssertEqual(ShionWorkspaceSection.insights.id, .insights)
        XCTAssertEqual(ShionWorkspaceSection.library.id, .library)

        XCTAssertTrue(ShionSidebarDestination.ID.self == ShionSidebarDestination.self)
        XCTAssertNotEqual(ShionSidebarDestination.core(.conversation), ShionSidebarDestination.extensionPanel("skysight"))

        XCTAssertTrue(ShionLanguage.ID.self == ShionLanguage.self)
        for language in ShionLanguage.allCases {
            XCTAssertEqual(language.id, language)
        }
    }

    @MainActor
    func testCrossSurfaceNavigationCitationJumpAndOptimisticThreadTransitions() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        XCTAssertEqual(store.activeWorkspaceSection, .conversation)

        // 1. Insights -> clickable citation jumps directly to Library & sets activeCitationTarget.
        store.focusInsights("ins-gap-1")
        XCTAssertEqual(store.activeWorkspaceSection, .insights)
        XCTAssertEqual(store.selectedInsightId, "ins-gap-1")

        let gap = try XCTUnwrap(store.insights.first { $0.insightId == "ins-gap-1" })
        let audioCite = try XCTUnwrap(gap.evidence?.first { $0.sourceType == .audioRecording })
        store.openCitation(audioCite)
        XCTAssertEqual(store.activeWorkspaceSection, .library)
        XCTAssertEqual(store.selectedLibraryFileId, "file-audio-1")
        XCTAssertEqual(store.activeCitationTarget?.seekSeconds, 862)

        // 2. Extension panel navigation & return to core section.
        store.focusExtensionPanel("demo-methods")
        XCTAssertEqual(store.selectedExtensionPanelId, "demo-methods")
        store.activeWorkspaceSection = .conversation
        XCTAssertNil(store.selectedExtensionPanelId)

        // 3. Creating a pinned topic immediately navigates to `.conversation` and reconciles on `thread.updated`.
        let initialSidebarCount = store.sidebarThreads.count
        let creationRequestId = try await store.createThread(
            mode: .pinned,
            title: "新纵向队列敏感性分析",
            domain: .research,
            primaryModel: ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5"),
            initialPrompt: "对比随机斜率与分层先验"
        )

        XCTAssertEqual(store.activeWorkspaceSection, .conversation)
        let optimisticId = try XCTUnwrap(store.selectedThreadId)
        XCTAssertTrue(optimisticId.hasPrefix("pending-pinned-"))
        XCTAssertEqual(store.sidebarThreads.count, initialSidebarCount + 1)

        let serverConfirmed = ThreadSummary(
            threadId: "thr-server-confirmed-1",
            mode: .pinned,
            title: "新纵向队列敏感性分析",
            domain: .research,
            activeBranchId: "main",
            updatedAt: "2026-12-19T10:30:00Z"
        )
        // A broadcast for a different client must leave this pending draft alone.
        let remote = ThreadSummary(threadId: "thr-other-device", mode: .pinned, title: "Other", domain: .research,
                                   activeBranchId: "main", updatedAt: "2026-12-19T10:29:59Z")
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_remote", timestamp: remote.updatedAt, type: .threadUpdated,
                                   payload: try ShionJSONValue.encodeModel(remote)))
        XCTAssertEqual(store.selectedThreadId, optimisticId)
        XCTAssertTrue(store.turns(for: remote.threadId).isEmpty)
        store.apply(
            ServerEnvelope(
                v: shionProtocolVersion,
                cursor: "cur_new_topic_1",
                replyTo: creationRequestId,
                timestamp: "2026-12-19T10:30:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(serverConfirmed)
            )
        )

        XCTAssertEqual(store.selectedThreadId, "thr-server-confirmed-1")
        XCTAssertFalse(store.allThreads.contains { $0.threadId == optimisticId })
        XCTAssertEqual(store.turns(for: "thr-server-confirmed-1").first?.userPrompt, "对比随机斜率与分层先验")

        // 4. Pinning a Quick Ask scratch thread promotes it into `.conversation`.
        let scratch = try XCTUnwrap(store.activeScratchThread)
        try await store.pinThread(threadId: scratch.threadId, pinned: true, title: "钉选的速问话题", domain: .academicAdmin)
        XCTAssertEqual(store.activeWorkspaceSection, .conversation)
        XCTAssertEqual(store.selectedThreadId, scratch.threadId)

        // 5. Quick Ask focus trigger & closed-window Settings request latching.
        let prevFocus = store.quickAskFocusTrigger
        store.requestQuickAskFocus()
        XCTAssertEqual(store.quickAskFocusTrigger, prevFocus + 1)

        XCTAssertFalse(store.consumePendingSettingsRequest())
        store.requestOpenSettings()
        XCTAssertTrue(store.hasPendingSettingsRequest)
        XCTAssertTrue(store.consumePendingSettingsRequest())
        XCTAssertFalse(store.consumePendingSettingsRequest())
    }

    @MainActor
    func testLiveConnectionRequirementSurfacesErrorsAndRollsBackOptimisticState() async throws {
        let store = ShionStore(keychainStore: .inMemory())
        store.requiresLiveConnection = true

        let seedThread = ThreadSummary(
            threadId: "thr-live-1",
            mode: .pinned,
            title: "Live Check",
            domain: .general,
            activeBranchId: "main",
            updatedAt: "2026-12-19T09:00:00Z"
        )
        store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_seed_1", timestamp: "2026-12-19T09:00:00Z", type: .threadUpdated, payload: try ShionJSONValue.encodeModel(seedThread)))

        do {
            try await store.sendPrompt(threadId: "thr-live-1", content: "Are we online?")
            XCTFail("Expected ShionWebSocketError.notConnected when disconnected")
        } catch {
            let message = store.recordClientError(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertEqual(store.lastError?.code, "NOT_CONFIGURED")
        }
        XCTAssertFalse(store.isThreadStreaming("thr-live-1"))
        XCTAssertTrue(store.turns(for: "thr-live-1").isEmpty)

        try store.saveConfiguration(ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org"))))
        do {
            _ = try await store.createThread(mode: .pinned, title: "Should Roll Back")
            XCTFail("Expected ShionWebSocketError.notConnected while offline")
        } catch {
            _ = store.recordClientError(error)
            XCTAssertEqual(store.lastError?.code, "NOT_CONNECTED")
        }
        XCTAssertFalse(store.allThreads.contains { $0.title == "Should Roll Back" })
    }

    @MainActor
    func testZeroRefactorClientPluginRegistryAndSEP1865SandboxedEnvelope() throws {
        let store = ShionStore(keychainStore: .inMemory())
        let registry = ShionPluginRegistry()
        let plugin = MockClientPlugin()
        registry.register(plugin, attachTo: store)

        XCTAssertTrue(store.availableContextPills.contains { $0.pillId == "pill-mock-1" })
        store.apply(
            ServerEnvelope(
                v: shionProtocolVersion,
                cursor: "cur_ext_1",
                timestamp: "2026-12-19T10:00:00Z",
                type: .extEvent,
                payload: .object(["ext_id": .string("mock-radar")])
            )
        )
        XCTAssertEqual(plugin.receivedEventTypes, [.extEvent])
        registry.unregister(extId: plugin.extId)

        let descriptor = McpAppResourceDescriptor(
            resourceUri: "ui://skysight/chart",
            sourceExtId: "skysight",
            htmlContent: "<div id=\"app\">Hello</div>",
            csp: McpAppCspPolicy(connectDomains: ["https://api.example.com"], resourceDomains: ["https://cdn.example.com"]),
            toolName: "plot_sensitivity",
            toolInputJson: "{\"n\":48}",
            toolResultJson: "{\"power\":0.89}",
            preferredHeight: 300
        )
        let html = McpAppWebView.buildSandboxedEnvelopeHTML(for: descriptor)
        XCTAssertTrue(html.contains("sandbox=\"allow-scripts\""))
        XCTAssertTrue(html.contains("srcdoc=\""))
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertTrue(html.contains("connect-src https://api.example.com"))
        XCTAssertTrue(html.contains("\"method\":\"ui\\/initialize\"") || html.contains("\"method\":\"ui/initialize\""))
    }

    func testSidebarThreadFilterCompareModelSelectionAndUnifiedDiffParser() {
        let threads = [
            ThreadSummary(threadId: "t-pin", mode: .pinned, title: "Pinned", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T10:00:00Z"),
            ThreadSummary(threadId: "t-arch", mode: .pinned, title: "Archived Pinned", domain: .research, activeBranchId: "main", updatedAt: "2026-12-19T12:00:00Z", archived: true),
            ThreadSummary(threadId: "t-ins", mode: .scratch, title: "From Insight", domain: .tooling, originInsightId: "ins-1", activeBranchId: "main", updatedAt: "2026-12-19T09:00:00Z"),
            ThreadSummary(threadId: "t-scr", mode: .scratch, title: "Hidden Scratch", domain: .general, activeBranchId: "main", updatedAt: "2026-12-19T11:00:00Z")
        ]
        let filtered = ShionThreadFilter.sidebarThreads(from: threads)
        XCTAssertEqual(filtered.map(\.threadId), ["t-pin", "t-ins"])
        XCTAssertEqual(ShionThreadFilter.groupedByDomain(threads).map(\.domain), [.research, .tooling])

        var selection: [ModelSlotId] = []
        selection = ShionCompareModelSelection.toggle(.auto, in: selection)
        XCTAssertTrue(selection.isEmpty)
        selection = ShionCompareModelSelection.toggle(ModelSlotId(rawValue: "pi/openai-codex/gpt-6.2-sol"), in: selection)
        selection = ShionCompareModelSelection.toggle(ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5"), in: selection)
        selection = ShionCompareModelSelection.toggle(ModelSlotId(rawValue: "pi/antigravity-acp-cli/gemini-4-neon"), in: selection)
        selection = ShionCompareModelSelection.toggle(ModelSlotId(rawValue: "pi/openai-codex/gpt-6.3-astra"), in: selection)
        XCTAssertEqual(selection, [ModelSlotId(rawValue: "pi/openai-codex/gpt-6.2-sol"), ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5"), ModelSlotId(rawValue: "pi/antigravity-acp-cli/gemini-4-neon")])
        selection = ShionCompareModelSelection.toggle(ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5"), in: selection)
        XCTAssertEqual(selection, [ModelSlotId(rawValue: "pi/openai-codex/gpt-6.2-sol"), ModelSlotId(rawValue: "pi/antigravity-acp-cli/gemini-4-neon")])

        let diff = """
        --- a/extensions/checker/index.ts
        +++ b/extensions/checker/index.ts
        @@ -1,3 +1,4 @@
         const strictMode = true;
        -return false;
        +return strictMode;
        """
        let parsed = ShionUnifiedDiffLine.parse(diff)
        XCTAssertEqual(parsed.map(\.kind), [.fileHeader, .fileHeader, .hunkHeader, .context, .deletion, .addition])
    }

    func testSEP1865CSPInjectionRejectionScriptEscapeAndBidirectionalHandshake() throws {
        XCTAssertTrue(McpAppWebView.isValidCSPHostSource("https://*.cdn.example.com:8443/assets_v1"))
        XCTAssertFalse(McpAppWebView.isValidCSPHostSource("https://api.example.com; script-src 'unsafe-eval'"))
        XCTAssertFalse(McpAppWebView.isValidCSPHostSource("'unsafe-inline'"))
        XCTAssertFalse(McpAppWebView.isValidCSPHostSource("https://evil.example.com\" onload=\"alert(1)"))

        let maliciousDescriptor = McpAppResourceDescriptor(
            resourceUri: "ui://skysight/interactive",
            sourceExtId: "skysight",
            htmlContent: "<div id=\"root\">Widget</div>",
            csp: McpAppCspPolicy(
                connectDomains: ["https://api.example.com", "https://bad.example.com; script-src 'unsafe-eval'", "'unsafe-inline'"],
                resourceDomains: ["https://cdn.example.com", "; connect-src *"],
                frameDomains: ["https://frames.example.com", "https://evil.example.com\" onload=\"alert(1)"]
            ),
            toolName: "analyze_cohort",
            toolInputJson: "{\"raw\":\"</script><script>window.pwned=1</script>\"}",
            toolResultJson: "{\"summary\":\"</script>\\u2028\\u2029ok\"}",
            preferredHeight: 320
        )

        let html = McpAppWebView.buildSandboxedEnvelopeHTML(for: maliciousDescriptor)

        // 1. Injected CSP directives MUST be stripped while valid domains remain intact.
        XCTAssertTrue(html.contains("connect-src https://api.example.com"))
        XCTAssertTrue(html.contains("frame-src https://frames.example.com"))
        XCTAssertFalse(html.contains("unsafe-eval"))
        XCTAssertFalse(html.contains("connect-src *"))
        XCTAssertFalse(html.contains("onload="))

        // 2. `<` inside embedded JSON MUST be escaped as `\u003c` so `</script>` cannot break out of the outer `<script>`.
        let scriptRange = try XCTUnwrap(html.range(of: "<script>"))
        let scriptTail = String(html[scriptRange.upperBound...])
        XCTAssertTrue(scriptTail.hasSuffix("</script></body></html>"))
        let scriptBody = String(scriptTail.dropLast("</script></body></html>".count))
        XCTAssertFalse(scriptBody.lowercased().contains("</script"))
        XCTAssertTrue(scriptBody.contains("\\u003c/script\\u003e"))

        // 3. SEP-1865 bidirectional host<->guest `postMessage` handshake markers MUST be present.
        XCTAssertTrue(scriptBody.contains("window.addEventListener('message'"))
        XCTAssertTrue(scriptBody.contains("ev.source!==f.contentWindow"))
        XCTAssertTrue(scriptBody.contains("\"method\":\"ui/initialize\""))
        XCTAssertTrue(scriptBody.contains("protocolVersion:'2026-01-26'"))
        XCTAssertTrue(scriptBody.contains("ui/notifications/initialized"))
        XCTAssertTrue(scriptBody.contains("ui/notifications/tool-input"))
        XCTAssertTrue(scriptBody.contains("ui/notifications/tool-result"))
    }

    func testPDFCitationJumpTrackerDeduplicatesStreamingUpdates() throws {
        var tracker = ShionPDFCitationJumpTracker()
        let pdfA = try XCTUnwrap(URL(string: "file:///tmp/methods-a.pdf"))
        let pdfB = try XCTUnwrap(URL(string: "file:///tmp/methods-b.pdf"))
        let cite1 = ShionCitationTarget(fileId: "f-a", label: "Methods p.12", pageNumber: 12)
        let cite2 = ShionCitationTarget(fileId: "f-a", label: "Methods p.18", pageNumber: 18)

        XCTAssertTrue(tracker.checkDocumentReload(fileURL: pdfA))
        XCTAssertFalse(tracker.checkDocumentReload(fileURL: pdfA))
        XCTAssertEqual(tracker.pageToJump(for: cite1, documentPageCount: 28), 12)
        // Repeated re-renders with the same citation target during streaming chat MUST NOT jump again.
        XCTAssertNil(tracker.pageToJump(for: cite1, documentPageCount: 28))
        // Clicking a new citation target jumps once.
        XCTAssertEqual(tracker.pageToJump(for: cite2, documentPageCount: 28), 18)
        XCTAssertNil(tracker.pageToJump(for: cite2, documentPageCount: 28))
        // Switching PDFs reloads and resets applied citation tracking.
        XCTAssertTrue(tracker.checkDocumentReload(fileURL: pdfB))
        XCTAssertEqual(tracker.pageToJump(for: cite2, documentPageCount: 28), 18)
    }

    @MainActor
    func testAllMultiplatform3ViewsAnd4ExtensionSlotsInstantiate() {
        let store = ShionStore.previewStore()

        _ = ShionRootWorkspaceView(store: store)
        _ = ThreadsWorkspaceView(store: store)
        _ = ThreadsSidebarColumnView(store: store)
        _ = InsightsWorkspaceView(store: store)
        _ = LibraryWorkspaceView(store: store)
        _ = QuickAskFloatingView(store: store)
        _ = ConnectionSettingsView(store: store)
        _ = NewTopicComposerSheet(store: store, onFinish: {})

        if let audit = store.undoableAudits.first {
            _ = ReversibleActivityStripView(audit: audit, store: store)
        }
        _ = ExtensionSlotControlsMenuContent(store: store)
        _ = ComposerContextPillBar(store: store)
        _ = ExtensionPanelView(extId: "demo-methods", store: store)

        let blocks: [ShionUIBlock] = [
            ShionUIBlock(blockId: "b1", kind: .timeline, timelineItems: [TimelineBlockItem(itemId: "1", timestampLabel: "09:00", title: "Read")]),
            ShionUIBlock(blockId: "b2", kind: .keyValueGrid, keyValues: [KeyValueBlockItem(key: "K", value: "V")]),
            ShionUIBlock(blockId: "b3", kind: .dataTable, dataTable: DataTableBlockPayload(columns: ["A"], rows: [["1"]])),
            ShionUIBlock(blockId: "b4", kind: .metricStrip, metrics: [MetricBlockItem(label: "M", value: "1")])
        ]
        for b in blocks { _ = ShionUIBlockView(block: b) }

        _ = McpAppWebView(descriptor: McpAppResourceDescriptor(resourceUri: "ui://test/view", htmlContent: "<p>OK</p>"))
        _ = LocalConsentSheetView(
            request: LocalConsentRequestPayload(
                requestId: "r1",
                extId: "skysight",
                title: "Consent",
                summary: "Summary",
                requireUnlockedScreen: true,
                timeoutSeconds: 30
            ),
            store: store
        )
        _ = ExtensionCapabilityReviewSheet(
            card: ShionCard(
                cardId: "c1",
                kind: .extensionApproval,
                domain: .tooling,
                status: .pending,
                title: "Self-Extension",
                summary: "Zero-network CSV normalizer",
                createdAt: "2026-12-19T09:00:00Z"
            ),
            store: store,
            onDismiss: {}
        )
    }
}
