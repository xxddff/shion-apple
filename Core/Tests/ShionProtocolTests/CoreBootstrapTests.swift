import Foundation
import XCTest
import ShionProtocol
import ShionKit

final class CoreBootstrapTests: XCTestCase {
    func testGeneratedProtocolRoundtrip() throws {
        XCTAssertEqual(shionProtocolVersion, "3.0")
        let problem = ProblemPayload(
            code: "session_not_found",
            params: ["sessionId": .string("ses_01")]
        )
        let encoded = try JSONEncoder().encode(problem)
        let decoded = try JSONDecoder().decode(ProblemPayload.self, from: encoded)
        XCTAssertEqual(decoded, problem)
    }

    @MainActor
    func testShionBootstrapDefaults() async throws {
        let app = Shion()
        XCTAssertEqual(app.link, .unpaired())
        XCTAssertNil(app.serverAddress)
        XCTAssertEqual(app.pendingActionCount, 0)

        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8787"))
        do {
            try await app.pair(address: url, code: "123456")
            XCTFail("Bootstrap Shion.pair must not fake online state before M1 transport is connected")
        } catch let error as ShionBootstrapError {
            XCTAssertEqual(error, .transportNotConnected)
        }
        XCTAssertEqual(app.link, .unpaired())
        XCTAssertNil(app.serverAddress)

        let previewPaired = Shion(link: .online, serverAddress: url, pendingActionCount: 1)
        XCTAssertEqual(previewPaired.link, .online)
        XCTAssertEqual(previewPaired.serverAddress, url)
        XCTAssertEqual(previewPaired.pendingActionCount, 1)

        await previewPaired.unpair()
        XCTAssertEqual(previewPaired.link, .unpaired())
        XCTAssertNil(previewPaired.serverAddress)
    }
}
