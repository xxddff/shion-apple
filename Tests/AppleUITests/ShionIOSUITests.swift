import XCTest
import UIKit

final class ShionIOSUITests: XCTestCase {
    @MainActor
    func testInteractiveReplyChangesLocallyAndOnlyDraftsFollowUp() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-openui-preview", "--shion-lang", "zh-Hans"]
        app.launch()
        defer { app.terminate() }
        func button(_ label: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        func shot(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        let bars = button("柱状图")
        XCTAssertTrue(bars.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["讲义共 58 份"].waitForExistence(timeout: 5), app.debugDescription)
        shot("OpenUI-Table")
        // The adjustable track and its static caption share a label.
        let slider = app.otherElements.matching(NSPredicate(format: "label == %@", "到场人数")).firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5), app.debugDescription)
        // Resolve the track once. Re-querying its value-changing accessibility
        // element during the gesture can lose the touch on a busy simulator.
        let track = slider.frame
        XCTAssertTrue(slider.isHittable && track.width > 100, app.debugDescription)
        let center = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: track.midX, dy: track.midY))
        let start = center.withOffset(CGVector(dx: 0.19 * track.width, dy: 0))
        // Drag from the 55 thumb to the middle of 20...70, which selects 45.
        start.press(forDuration: 0.2, thenDragTo: center)
        let handouts = app.staticTexts["讲义共 48 份"].firstMatch
        XCTAssertTrue(handouts.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["45"].firstMatch.exists, app.debugDescription)
        bars.tap()
        XCTAssertTrue(bars.isSelected, app.debugDescription)
        XCTAssertTrue(handouts.exists)
        shot("OpenUI-Chart")
        let ask = button("按这个人数追问")
        if !ask.isHittable { app.swipeUp() }
        XCTAssertTrue(ask.isHittable, app.debugDescription)
        ask.tap()
        let draft = app.descendants(matching: .any).matching(identifier: "shion.discussion.input").firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue((draft.value as? String)?.contains("45 人") == true, app.debugDescription)
        XCTAssertTrue(bars.exists)
        shot("OpenUI-Draft")

        app.buttons["shion.composer.more"].firstMatch.tap()
        let format = app.buttons["shion.composer.interactive"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        let remove = app.buttons["shion.composer.interactive.remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertTrue((draft.value as? String)?.contains("45 人") == true)
    }

    @MainActor
    func testFreshInstallOpensSetupAndRejectsAnInsecureOrigin() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-lang", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
        let pad = model?.hasPrefix("iPad") ?? (UIDevice.current.userInterfaceIdiom == .pad)
        let platform = pad ? "ipados" : "ios"
        let status = app.descendants(matching: .any).matching(identifier: "shion.settings.transport." + platform).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 20), "Expected " + platform + " in device metadata")
        let field = app.textFields["shion.settings.address"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(field.placeholderValue, "Enter server address")
        XCTAssertFalse(app.links["https://shion.example.com"].exists)
        field.tap()
        field.typeText("http://shion.invalid")
        XCTAssertTrue(app.staticTexts["shion.settings.invalid"].waitForExistence(timeout: 8))
        let setup = XCTAttachment(screenshot: app.screenshot())
        setup.name = "First launch and URL validation"
        setup.lifetime = .keepAlways
        add(setup)
        app.terminate()
    }

    @MainActor
    func testEnteredServerShowsItsWebSocketPreviewWithoutALink() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-lang", "zh-Hans"]
        app.launch()
        let field = app.textFields["shion.settings.address"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(field.placeholderValue, "输入服务器地址")
        let endpoint = app.descendants(matching: .any).matching(identifier: "shion.settings.websocket").firstMatch
        XCTAssertFalse(endpoint.exists)
        field.tap()
        let address = "https://lab.invalid:8443"
        field.typeText(address)
        XCTAssertEqual(field.value as? String, address)
        XCTAssertTrue(endpoint.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(endpoint.value as? String, "wss://lab.invalid:8443/api/v1/ws")
        XCTAssertFalse(app.links["https://shion.example.com"].exists)
        XCTAssertFalse(app.links[address].exists)
        XCTAssertFalse(app.links["wss://lab.invalid:8443/api/v1/ws"].exists)
        let setup = XCTAttachment(screenshot: app.screenshot())
        setup.name = "Server address and WebSocket preview"
        setup.lifetime = .keepAlways
        add(setup)
        app.terminate()
    }

    @MainActor
    func testSelectingAnOptionAndReadingStayInOneDiscussion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-demo-preview", "--shion-lang", "zh-Hans"]
        app.launch()
        func tap(_ id: String) {
            let item = app.buttons[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), id + " " + app.debugDescription)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        let close = app.buttons["shion.reader.close"].firstMatch
        XCTAssertTrue(app.buttons["shion.answer.table"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(close.exists)
        let before = app.descendants(matching: .any).matching(identifier: "shion.answer.prose.first").firstMatch
        let after = app.descendants(matching: .any).matching(identifier: "shion.answer.prose.study-plan").firstMatch
        XCTAssertTrue(before.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(after.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertLessThan(before.frame.maxY, app.buttons["shion.answer.table"].firstMatch.frame.minY)
        XCTAssertGreaterThan(after.frame.minY, app.buttons["shion.answer.ask"].firstMatch.frame.maxY)
        let title = app.descendants(matching: .any).matching(identifier: "shion.discussion.title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let occupied = ["shion.new", "shion.quick.open", "shion.settings.open"]
        for id in occupied {
            let neighbor = app.buttons[id].firstMatch
            XCTAssertTrue(neighbor.exists)
            XCTAssertFalse(title.frame.insetBy(dx: 4, dy: 2).intersects(neighbor.frame.insetBy(dx: 4, dy: 2)),
                           "Title under navigation controls \(title.frame), \(neighbor.frame)")
        }
        tap("shion.answer.table")
        tap("shion.answer.option.0")
        tap("shion.answer.timeline")
        tap("shion.answer.read")
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        let reading = XCTAttachment(screenshot: app.screenshot())
        reading.name = "Source alongside a discussion"
        reading.lifetime = .keepAlways
        add(reading)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        tap("shion.answer.ask")
        let input = app.descendants(matching: .any).matching(identifier: "shion.discussion.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertTrue((input.value as? String ?? "").contains("这个方案"), app.debugDescription)
        XCTAssertTrue(app.buttons["shion.dictate"].firstMatch.exists)
    }

    @MainActor
    func testPaperGraphFindsSeminarThroughInsight() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-demo-preview", "--shion-lang", "zh-Hans"]
        app.launch()
        func find(_ identifier: String) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 12), identifier + " " + app.debugDescription)
            return element
        }
        let read = find("shion.answer.read")
        if !read.isHittable { app.swipeUp() }
        read.tap()
        find("shion.graph.file").tap()
        let search = find("shion.graph.search")
        let paper = XCTAttachment(screenshot: app.screenshot())
        paper.name = "Graph from a paper"
        paper.lifetime = .keepAlways
        add(paper)
        search.tap()
        search.typeText("Weekly")
        let path = find("shion.graph.path")
        let route = XCTAttachment(screenshot: app.screenshot())
        route.name = "Path through an insight"
        route.lifetime = .keepAlways
        add(route)
        path.tap()
        XCTAssertTrue(app.staticTexts["Weekly_Lab_Seminar_2026_12.m4a"].firstMatch.waitForExistence(timeout: 8))
        find("shion.graph.back").tap()
        XCTAssertTrue(app.staticTexts["第 8 周随访流失条件化导致的对撞偏倚风险"].firstMatch.waitForExistence(timeout: 8))
        find("shion.graph.close").tap()
        XCTAssertTrue(find("shion.reader.close").isHittable)
    }

    @MainActor
    func testProviderModelAndThinkingSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--shion-demo-preview", "--shion-lang", "zh-Hans"]
        app.launch()
        func tap(_ id: String) {
            let item = app.buttons[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), id + " " + app.debugDescription)
            item.tap()
        }
        tap("shion.model.choose")
        tap("shion.models.choose.pi/antigravity-acp-cli/claude-opus-5-5")
        tap("shion.models.level.high")
        XCTAssertFalse(app.buttons["shion.models.level.xhigh"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Antigravity Claude with supported reasoning levels"
        shot.lifetime = .keepAlways
        add(shot)
        tap("shion.models.done")
        let current = app.buttons["shion.model.choose"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        let title = current.value as? String ?? ""
        XCTAssertTrue(title.contains("Opus") && title.contains("高"), title)
    }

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
        let done = button("shion.context.done")
        let manager = XCTAttachment(screenshot: app.screenshot())
        manager.name = "Context manager"
        manager.lifetime = .keepAlways
        add(manager)
        button("shion.memory.open").tap()
        button("shion.memory.add").tap()
        XCTAssertTrue(app.textFields["shion.memory.subject"].waitForExistence(timeout: 15))
        let save = app.buttons["shion.memory.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        XCTAssertFalse(save.isEnabled)
        button("shion.memory.cancel").tap()
        button("shion.memory.done").tap()
        done.tap()
        button("shion.settings.open").tap()
        button("shion.settings.done").tap()
        button("shion.quick.open").tap()
        XCTAssertTrue(app.textFields["shion.quick.input"].waitForExistence(timeout: 15))
        button("shion.quick.close").tap()
        XCTAssertTrue(app.buttons["shion.discussions.open"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.state, .runningForeground)
    }
}
