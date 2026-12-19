import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

final class ProtocolRoundtripTests: XCTestCase {
    func testClientHelloAndEnvelopeRoundtrip() throws {
        let hello = ClientHelloPayload(
            deviceId: "mac-studio-01",
            platform: .macos,
            appVersion: "1.0.0",
            apnsDeviceToken: "deadbeef",
            apnsEnvironment: .production,
            lastEventCursor: "cur_42"
        )
        let envelope = ClientEnvelope(
            v: "1.0",
            id: "req-001",
            timestamp: "2026-12-19T09:00:00Z",
            type: .clientHello,
            payload: try ShionJSONValue.encodeModel(hello)
        )
        let data = try JSONEncoder().encode(envelope)
        let decoded = try JSONDecoder().decode(ClientEnvelope.self, from: data)
        XCTAssertEqual(decoded.type, .clientHello)
        XCTAssertEqual(try decoded.payload.decodeModel(ClientHelloPayload.self), hello)
    }

    func testInsightsLibraryExtensionSlotsAndBootstrapRoundtrip() throws {
        let timelineBlock = ShionUIBlock(
            blockId: "blk-tl-1",
            kind: .timeline,
            title: "Activity Timeline",
            timelineItems: [
                TimelineBlockItem(itemId: "i1", timestampLabel: "09:10", durationLabel: "20m", title: "REML Check", subtitle: "p.12", iconSymbol: "eye", badge: "Research")
            ]
        )
        let tableBlock = ShionUIBlock(
            blockId: "blk-dt-1",
            kind: .dataTable,
            title: "Comparison",
            dataTable: DataTableBlockPayload(columns: ["Model", "Power"], rows: [["REML", "0.89"]])
        )
        let mcp = McpAppResourceDescriptor(
            resourceUri: "ui://skysight/radar",
            sourceExtId: "skysight",
            htmlContent: "<div>Radar</div>",
            csp: McpAppCspPolicy(connectDomains: [], resourceDomains: ["https://cdn.example.com"], frameDomains: []),
            toolName: "render_radar",
            preferredHeight: 260
        )
        let ext = LoadedExtensionCapability(
            extId: "skysight",
            displayName: "Skysight",
            version: "1.2.0",
            status: .active,
            statusBadge: "10m Active",
            iconSymbol: "eye.circle.fill",
            macSidecarBundleId: "org.shion.mac.skysight-agent",
            hasPanel: true,
            efficacyScore: 0.94,
            commands: [ExtensionCommandDescriptor(commandId: "flush", label: "Flush", iconSymbol: "sparkles")]
        )
        let insight = InsightItem(
            insightId: "ins-1",
            kind: .problemGap,
            domain: .research,
            status: .active,
            pinned: true,
            title: "Collider Bias",
            summary: "Check MAR assumption.",
            markdownDetail: "$$E[Y \\mid R=1]$$",
            evidence: [EvidenceCite(sourceType: .vpsLibrary, label: "Methods.pdf p.12", fileId: "file-1", pageNumber: 12)],
            uiBlocks: [timelineBlock, tableBlock],
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:05:00Z"
        )
        let file = LibraryFileItem(
            fileId: "file-1",
            filename: "Methods.pdf",
            relativePath: "research/Methods.pdf",
            mimeType: "application/pdf",
            sizeBytes: 128_000,
            etag: "\"etag-1\"",
            mediaKind: .pdf,
            indexStatus: .indexed,
            pageCount: 24,
            summary: "LMM reference",
            extractedInsightsCount: 1,
            omnifocusTasksCount: 2,
            downloadPath: "/api/v1/library/files/file-1/content",
            createdAt: "2026-12-19T09:00:00Z",
            updatedAt: "2026-12-19T09:00:00Z"
        )
        let panel = ExtensionPanelStatePayload(
            extId: "skysight",
            title: "Skysight",
            uiBlocks: [timelineBlock],
            mcpAppUi: mcp,
            updatedAt: "2026-12-19T09:05:00Z"
        )
        let bootstrap = BootstrapSnapshotResponse(
            welcome: ServerWelcomePayload(
                presence: .idle,
                pendingCardCount: 0,
                activeWatchCount: 0,
                insightCount: 1,
                libraryFileCount: 1,
                models: [ModelSlotStatus(slotId: .auto, displayName: "Auto", provider: .openaiAcp, available: true)],
                extensions: [ext]
            ),
            threads: [],
            insights: [insight],
            libraryFiles: [file],
            audits: [],
            cards: [],
            watches: [],
            extensionPanels: [panel]
        )

        let encoded = try JSONEncoder().encode(bootstrap)
        let decoded = try JSONDecoder().decode(BootstrapSnapshotResponse.self, from: encoded)
        XCTAssertEqual(decoded, bootstrap)

        let consentReq = LocalConsentRequestPayload(
            requestId: "consent-1",
            extId: "skysight",
            title: "Read Window Summaries",
            summary: "Inspect active research apps for 10m.",
            timeRangeLabel: "Last 10m",
            scopeLabel: "Window Metadata",
            requireUnlockedScreen: true,
            timeoutSeconds: 30,
            selectableFilters: [
                LocalConsentFilterItem(filterId: "safari", label: "Safari", iconSymbol: "safari", defaultSelected: true),
                LocalConsentFilterItem(filterId: "wechat", label: "WeChat", defaultSelected: false)
            ]
        )
        let reqData = try JSONEncoder().encode(consentReq)
        XCTAssertEqual(try JSONDecoder().decode(LocalConsentRequestPayload.self, from: reqData), consentReq)

        let consentResp = LocalConsentResponsePayload(
            requestId: "consent-1",
            extId: "skysight",
            approved: true,
            allowedFilterIds: ["safari"]
        )
        let respData = try JSONEncoder().encode(consentResp)
        XCTAssertEqual(try JSONDecoder().decode(LocalConsentResponsePayload.self, from: respData), consentResp)
    }

    func testApnsHyphenatedKeysEncoding() throws {
        let apns = ApnsNotificationPayload(
            aps: ApnsNotificationPayloadAps(
                alert: ApnsNotificationPayloadApsAlert(title: "Extension Permission", subtitle: "Shion", body: "Review staged capability"),
                category: .shionExtension,
                threadId: "card-123",
                interruptionLevel: .active,
                mutableContent: 1
            ),
            shion: ApnsNotificationPayloadShion(
                cardId: "card-123",
                piUiRequestId: "ui-99",
                kind: .extensionApproval,
                quickActions: [
                    ApnsNotificationPayloadShionQuickActionsItem(actionIdentifier: "ACT_OPT_1", optionId: "opt_1", title: "Inspect")
                ]
            )
        )
        let jsonData = try JSONEncoder().encode(apns)
        let rawString = try XCTUnwrap(String(data: jsonData, encoding: .utf8))
        XCTAssertTrue(rawString.contains("\"thread-id\":\"card-123\""))
        XCTAssertTrue(rawString.contains("\"interruption-level\":\"active\""))
        XCTAssertTrue(rawString.contains("\"mutable-content\":1"))
        XCTAssertEqual(try JSONDecoder().decode(ApnsNotificationPayload.self, from: jsonData), apns)
    }

    func testCloudflareAccessAndZeroTrustEndpointURLs() throws {
        let cfg = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.com")),
            cfAccessClientId: "id-123.access",
            cfAccessClientSecret: "sec-456",
            deviceBearerToken: "dev-789"
        )
        let headers = cfg.authHeaders()
        XCTAssertEqual(headers["CF-Access-Client-Id"], "id-123.access")
        XCTAssertEqual(headers["CF-Access-Client-Secret"], "sec-456")
        XCTAssertEqual(headers["Authorization"], "Bearer dev-789")
        XCTAssertEqual(cfg.webSocketURL().absoluteString, "wss://shion.example.com/api/v1/ws")
        XCTAssertEqual(cfg.bootstrapURL().absoluteString, "https://shion.example.com/api/v1/bootstrap")
        XCTAssertEqual(cfg.tusUploadsURL().absoluteString, "https://shion.example.com/api/v1/uploads")
        XCTAssertEqual(cfg.cardResolveURL(cardId: "c1").absoluteString, "https://shion.example.com/api/v1/cards/c1/resolve")
    }
}
