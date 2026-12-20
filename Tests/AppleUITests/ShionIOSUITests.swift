import XCTest

final class ShionIOSUITests: XCTestCase {
    @MainActor
    func testDiscussionContextAndSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-demo-preview", "--shion-lang", "zh-Hans"]
        app.launch()

        func button(_ identifier: String) -> XCUIElement {
            let control = app.buttons[identifier].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 20), identifier)
            XCTAssertTrue(control.isHittable, identifier)
            return control
        }

        button("shion.discussions.open").tap()
        button("shion.discussion.thr-scratch-1").tap()
        button("shion.context.manage").tap()
        button("shion.context.done").tap()
        button("shion.settings.open").tap()
        button("shion.settings.done").tap()
        button("shion.quick.open").tap()
        XCTAssertTrue(app.textFields["shion.quick.input"].waitForExistence(timeout: 15))
        button("shion.quick.close").tap()
        XCTAssertTrue(app.buttons["shion.discussions.open"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.state, .runningForeground)
    }
}
