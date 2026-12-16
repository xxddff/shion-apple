import Foundation
import XCTest
@testable import ShionProtocol
@testable import ShionKit

final class ProtocolRoundtripTests: XCTestCase {
    func testCardAndEnvelopeRoundtrip() throws {
        let hello = ClientHelloPayload(
            deviceId: "mac-studio-01",
            platform: .macos,
            appVersion: "0.1.0",
            apnsDeviceToken: "deadbeef",
            apnsEnvironment: .production,
            lastEventCursor: "cur_42"
        )

        let envelope = ClientEnvelope(
            v: "1.0",
            id: "req-001",
            timestamp: "2026-12-16T18:55:00Z",
            type: .clientHello,
            payload: try ShionJSONValue.encodeModel(hello)
        )

        let data = try JSONEncoder().encode(envelope)
        let decoded = try JSONDecoder().decode(ClientEnvelope.self, from: data)
        XCTAssertEqual(decoded.type, .clientHello)

        let unpackedHello = try decoded.payload.decodeModel(ClientHelloPayload.self)
        XCTAssertEqual(unpackedHello, hello)
    }

    func testApnsHyphenatedKeysEncoding() throws {
        let apns = ApnsNotificationPayload(
            aps: ApnsNotificationPayloadAps(
                alert: ApnsNotificationPayloadApsAlert(
                    title: "Inbox Filing",
                    subtitle: "Shion",
                    body: "Select target project"
                ),
                category: .shionMicroAsk,
                threadId: "card-123",
                interruptionLevel: .active,
                mutableContent: 1
            ),
            shion: ApnsNotificationPayloadShion(
                cardId: "card-123",
                piUiRequestId: "ui-99",
                kind: .microAsk,
                quickActions: [
                    ApnsNotificationPayloadShionQuickActionsItem(
                        actionIdentifier: "ACT_OPT_1",
                        optionId: "opt_1",
                        title: "Thesis"
                    )
                ]
            )
        )

        let jsonData = try JSONEncoder().encode(apns)
        let rawString = try XCTUnwrap(String(data: jsonData, encoding: .utf8))
        XCTAssertTrue(rawString.contains("\"thread-id\":\"card-123\""))
        XCTAssertTrue(rawString.contains("\"interruption-level\":\"active\""))
        XCTAssertTrue(rawString.contains("\"mutable-content\":1"))

        let roundtripped = try JSONDecoder().decode(ApnsNotificationPayload.self, from: jsonData)
        XCTAssertEqual(roundtripped, apns)
    }

    func testCloudflareAccessEndpointHeaders() throws {
        let cfg = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.com")),
            cfAccessClientId: "id-123.access",
            cfAccessClientSecret: "sec-456",
            deviceBearerToken: "dev-789"
        )
        let headers = cfg.authHeaders()
        XCTAssertEqual(headers["CF-Access-Client-Id"], "id-123.access")
        XCTAssertEqual(headers["CF-Access-Client-Secret"], "sec-456")
        XCTAssertEqual(cfg.webSocketURL().absoluteString, "wss://shion.example.com/api/v1/ws")
        XCTAssertEqual(cfg.cardResolveURL(cardId: "c1").absoluteString, "https://shion.example.com/api/v1/cards/c1/resolve")
    }
}
