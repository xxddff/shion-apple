import Foundation
import XCTest
#if canImport(UserNotifications)
import UserNotifications
#endif
@testable import ShionProtocol
@testable import ShionKit

final class ShionExtensionSupportTests: XCTestCase {
    func testApnsPayloadDecodingAndQuickActionResolutionMapping() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": [
                "alert": [
                    "title": "Assign Task Project",
                    "subtitle": "Shion",
                    "body": "Choose destination"
                ],
                "category": "SHION_MICRO_ASK",
                "thread-id": "card-555",
                "interruption-level": "active",
                "mutable-content": 1
            ],
            "shion": [
                "card_id": "card-555",
                "pi_ui_request_id": "pi-ui-12",
                "kind": "micro_ask",
                "quick_actions": [
                    ["action_identifier": "ACT_SEMINAR", "option_id": "opt_seminar", "title": "Research Seminar"],
                    ["action_identifier": "ACT_ADMIN", "option_id": "opt_admin", "title": "Academic Admin"]
                ]
            ]
        ]

        let decoded = try ShionNotificationSupport.decodePayload(from: userInfo)
        XCTAssertEqual(decoded.aps.category, .shionMicroAsk)
        XCTAssertEqual(decoded.shion.cardId, "card-555")
        XCTAssertEqual(decoded.shion.quickActions.count, 2)

        let fixedNow = try XCTUnwrap(ShionTimestamp.date(from: "2026-12-19T14:00:00Z"))

        let selected = try XCTUnwrap(ShionNotificationSupport.buildResolvePayload(for: "ACT_SEMINAR", payload: decoded, now: fixedNow))
        XCTAssertEqual(selected.resolution, .selectOption)
        XCTAssertEqual(selected.selectedOptionIds, ["opt_seminar"])

        let approved = try XCTUnwrap(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.approve, payload: decoded, now: fixedNow))
        XCTAssertEqual(approved.resolution, .approve)

        let rejected = try XCTUnwrap(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.reject, payload: decoded, userText: "Keep local", now: fixedNow))
        XCTAssertEqual(rejected.resolution, .reject)
        XCTAssertEqual(rejected.userNote, "Keep local")
        XCTAssertEqual(rejected.rememberPreference, true)

        let snoozed = try XCTUnwrap(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.snooze1Hour, payload: decoded, now: fixedNow))
        XCTAssertEqual(snoozed.resolution, .snooze)
        XCTAssertEqual(snoozed.snoozeUntil, "2026-12-19T15:00:00Z")

        let upgraded = try XCTUnwrap(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.expandToThread, payload: decoded, now: fixedNow))
        XCTAssertEqual(upgraded.resolution, .upgradeToThread)

        XCTAssertNil(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.appleDefaultTap, payload: decoded, now: fixedNow))
        XCTAssertNil(ShionNotificationSupport.buildResolvePayload(for: ShionNotificationActionID.appleDismiss, payload: decoded, now: fixedNow))
    }

    func testNotificationCategoriesAndExtensionAuthGuard() {
        let specs = ShionNotificationSupport.defaultCategorySpecs()
        XCTAssertEqual(Set(specs.map(\.categoryIdentifier)), Set(["SHION_MICRO_ASK", "SHION_PROPOSAL", "SHION_DISCUSSION", "SHION_EXTENSION"]))

        let extSpec = specs.first { $0.categoryIdentifier == "SHION_EXTENSION" }
        let approveSpec = extSpec?.actions.first { $0.identifier == ShionNotificationActionID.approve }
        XCTAssertEqual(approveSpec?.requiresAuthentication, true)

        #if canImport(UserNotifications)
        XCTAssertEqual(ShionNotificationSupport.defaultNotificationCategories().count, 4)
        let sampleApns = ApnsNotificationPayload(
            aps: ApnsNotificationPayloadAps(alert: ApnsNotificationPayloadApsAlert(title: "Micro Ask", body: "Pick"), category: .shionMicroAsk),
            shion: ApnsNotificationPayloadShion(
                cardId: "c-42",
                kind: .microAsk,
                quickActions: [ApnsNotificationPayloadShionQuickActionsItem(actionIdentifier: "ACT_1", optionId: "opt_1", title: "Option A")]
            )
        )
        let (dynamicCategory, dynamicId) = ShionNotificationSupport.dynamicNotificationCategory(for: sampleApns)
        XCTAssertEqual(dynamicId, "SHION_MICRO_ASK_c-42")
        XCTAssertEqual(dynamicCategory.actions.first?.identifier, "ACT_1")
        #endif
    }

    func testBackgroundNotificationActionCallbackEndToEnd() async throws {
        let keychain = ShionKeychainStore.inMemory()
        try keychain.saveEndpointConfig(
            ShionEndpointConfig(
                baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
                cfAccessClientId: "ext-cf-id",
                cfAccessClientSecret: "ext-cf-secret",
                deviceBearerToken: "ext-bearer"
            )
        )

        let capture = SingleRequestCapture()
        let executor = CallbackHTTPExecutor { request, body in
            capture.store(request: request, body: body)
            let http = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
            let body = #"{"ok":true,"card":{"card_id":"card-bg-9","kind":"extension_approval","domain":"tooling","status":"resolved","title":"Extension","summary":"Approved","created_at":"2026-12-19T12:00:00Z"}}"#
            return (Data(body.utf8), http)
        }

        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "Extension", "body": "Enable self-extension"], "category": "SHION_EXTENSION"],
            "shion": ["card_id": "card-bg-9", "kind": "extension_approval", "quick_actions": [] as [[String: String]]]
        ]

        let resolved = try await ShionNotificationSupport.handleBackgroundAction(
            actionIdentifier: ShionNotificationActionID.approve,
            userInfo: userInfo,
            keychainStore: keychain,
            httpExecutor: executor
        )
        XCTAssertEqual(resolved?.cardId, "card-bg-9")
        XCTAssertEqual(resolved?.resolution, .approve)

        let recordedReq = try XCTUnwrap(capture.request())
        XCTAssertEqual(recordedReq.url?.absoluteString, "https://shion.example.org/api/v1/cards/card-bg-9/resolve")
        XCTAssertEqual(recordedReq.value(forHTTPHeaderField: "CF-Access-Client-Id"), "ext-cf-id")
    }

    func testShareExtensionClassifierAndTUSUploadQueue() async throws {
        let tempDir = FileManager.default.temporaryDirectory
        let audioURL = tempDir.appendingPathComponent("seminar-memo-\(UUID().uuidString).m4a")
        let pdfURL = tempDir.appendingPathComponent("course-guide-\(UUID().uuidString).pdf")
        let screenshotURL = tempDir.appendingPathComponent("Screenshot-2026-12-19.png")
        defer {
            try? FileManager.default.removeItem(at: audioURL)
            try? FileManager.default.removeItem(at: pdfURL)
            try? FileManager.default.removeItem(at: screenshotURL)
        }

        try Data("fake-audio-stream".utf8).write(to: audioURL)
        try Data("%PDF-1.7 sample".utf8).write(to: pdfURL)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: screenshotURL)

        let audioItem = ShionShareClassifier.classify(fileURL: audioURL)
        XCTAssertEqual(audioItem.kind, .audio)
        XCTAssertEqual(audioItem.mimeType, "audio/mp4")
        XCTAssertEqual(audioItem.sourceHint, .voiceMemo)

        let pdfItem = ShionShareClassifier.classify(fileURL: pdfURL)
        XCTAssertEqual(pdfItem.kind, .pdf)
        XCTAssertEqual(pdfItem.mimeType, "application/pdf")

        let shotItem = ShionShareClassifier.classify(fileURL: screenshotURL)
        XCTAssertEqual(shotItem.kind, .image)
        XCTAssertEqual(shotItem.sourceHint, .screenshot)

        let webItem = ShionShareClassifier.classify(
            webURL: try XCTUnwrap(URL(string: "https://campaign.example.com/points")),
            title: "Monthly Bonus Campaign"
        )
        XCTAssertEqual(webItem.kind, .webLink)
        XCTAssertEqual(webItem.mimeType, "application/json")

        let keychain = ShionKeychainStore.inMemory()
        try keychain.saveEndpointConfig(
            ShionEndpointConfig(
                baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
                cfAccessClientId: "share-id",
                cfAccessClientSecret: "share-secret"
            )
        )

        let tusUploader = StubShareTUSUploader()
        let queue = ShionShareUploadQueue()
        _ = await queue.enqueue(audioItem)
        _ = await queue.enqueue(webItem)

        let attachments = try await queue.processAll(using: keychain, tusUploader: tusUploader)
        XCTAssertEqual(attachments.count, 2)
        XCTAssertEqual(attachments[0].sourceHint, .voiceMemo)
        XCTAssertNotNil(attachments[0].sha256)
        XCTAssertEqual(attachments[1].mimeType, "application/json")

        let finalItems = await queue.items()
        if case .completed = finalItems[0].state, case .completed = finalItems[1].state {
            // Expected
        } else {
            XCTFail("Expected all queued share items to reach .completed state")
        }
    }
}

private struct StubShareTUSUploader: ShionTUSUploading {
    func uploadFile(
        at fileURL: URL,
        config: ShionEndpointConfig,
        mimeType: String,
        sourceHint: AttachmentRefSourceHint?,
        onProgress: (@Sendable (UploadProgress) -> Void)?
    ) async throws -> AttachmentRef {
        let size = ((try FileManager.default.attributesOfItem(atPath: fileURL.path))[.size] as? NSNumber)?.intValue ?? 0
        onProgress?(UploadProgress(uploadId: "u1", bytesSent: size, totalBytes: size))
        return AttachmentRef(
            attachmentId: "att-\(UUID().uuidString.lowercased())",
            filename: fileURL.lastPathComponent,
            mimeType: mimeType,
            sizeBytes: size,
            sha256: TUSKitFileUploader.computeSHA256(of: fileURL),
            sourceHint: sourceHint
        )
    }
}

private struct CallbackHTTPExecutor: ShionHTTPExecuting {
    let callback: @Sendable (URLRequest, Data?) throws -> (Data, HTTPURLResponse)
    func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
        try callback(request, bodyData)
    }
}

private final class SingleRequestCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var capturedRequest: URLRequest?
    func store(request: URLRequest, body: Data?) { lock.withLock { capturedRequest = request } }
    func request() -> URLRequest? { lock.withLock { capturedRequest } }
}
