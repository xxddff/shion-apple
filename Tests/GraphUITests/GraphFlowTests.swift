import XCTest

/// Dedicated schemes run on a clean Mac or simulator with an isolated, seeded
/// gateway. Connect through the normal settings sheet and use only visible UI.
final class GraphFlowTests: XCTestCase {
    @MainActor
    func testReviewChatProposals() throws {
        continueAfterFailure = false
        let token = try XCTUnwrap(ProcessInfo.processInfo.environment["SHION_GRAPH_UI_TOKEN"],
                                  "Start a fresh local graph test gateway before running this scheme.")
        let app = XCUIApplication()
        app.launchArguments = ["--shion-lang", "zh-Hans"]
        app.launch()
        defer { app.terminate() }

        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        func capture(_ name: String) {
            #if os(macOS)
            let shot = app.windows.firstMatch.screenshot()
            #else
            let shot = app.screenshot()
            #endif
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        @discardableResult
        func find(_ id: String, timeout: TimeInterval = 12) -> XCUIElement {
            let item = element(id)
            #if os(iOS)
            // Form rows below the fold are created as the collection scrolls.
            if ["shion.settings.token", "shion.settings.connect", "shion.change.approve",
                "shion.change.dismiss", "shion.change.restore", "shion.change.quote",
                "shion.graph.confirm"].contains(id) {
                for _ in 0..<3 {
                    if item.waitForExistence(timeout: 1), item.isHittable { break }
                    let form = app.collectionViews.firstMatch
                    if !form.exists { break }
                    form.swipeUp()
                }
            }
            #endif
            if !item.waitForExistence(timeout: timeout) {
                capture("Missing " + id)
                XCTFail("Missing \(id)\n" + app.debugDescription)
            }
            return item
        }

        func press(_ item: XCUIElement) {
            #if os(macOS)
            // AppKit exposes off-screen form fields to accessibility. Clicking
            // their reported position can hit the fixed footer of the sheet.
            if !item.identifier.isEmpty {
                let viewport = app.scrollViews.containing(.any, identifier: item.identifier).firstMatch
                if viewport.exists {
                    for _ in 0..<4 {
                        let bounds = viewport.frame.insetBy(dx: 0, dy: 8)
                        if bounds.contains(CGPoint(x: bounds.midX, y: item.frame.midY)) { break }
                        viewport.scroll(byDeltaX: 0, deltaY: bounds.midY - item.frame.midY)
                    }
                }
            }
            item.click()
            #else
            item.tap()
            #endif
        }

        func open(_ action: String, quote: String) {
            press(find("shion.change.open." + action))
            let evidence = find("shion.change.quote")
            XCTAssertTrue([evidence.label, evidence.value as? String ?? ""].contains(where: { $0.contains(quote) }),
                          "Expected the original words \(quote). \(evidence.debugDescription)")
        }

        func submit(_ id: String = "approve") {
            press(find("shion.change." + id))
            XCTAssertTrue(element("shion.change.quote").waitForNonExistence(timeout: 10), app.debugDescription)
            find("shion.review.close")
        }

        let address = find("shion.settings.address", timeout: 25)
        press(address)
        address.typeText("http://127.0.0.1:18088")
        #if os(iOS)
        address.typeText("\n")
        #endif
        let bearer = find("shion.settings.token")
        press(bearer)
        bearer.typeText(token)
        #if os(iOS)
        bearer.typeText("\n")
        #endif
        press(find("shion.settings.connect"))
        find("shion.settings.success")
        press(find("shion.settings.done"))

        let receipt = find("shion.answer.graphChanges", timeout: 20)
        #if os(iOS)
        if !receipt.isHittable { app.swipeUp() }
        #endif
        capture("01-chat")
        press(receipt)
        for action in ["create_object", "link", "merge", "correct"] {
            find("shion.change.open." + action)
        }
        capture("02-review")
        open("create_object", quote: "新项目叫追踪研究")
        capture("03-create")
        submit()
        open("link", quote: "追踪研究资助实验二")
        find("shion.change.approve")
        capture("04-link")
        submit()
        open("merge", quote: "小林和林遥是同一位助教")
        let merge = find("shion.change.approve")
        capture("05-merge")
        press(merge)
        let confirmation = element("shion.change.confirmMerge")
        if confirmation.waitForExistence(timeout: 3) {
            capture("06-confirm-merge")
            press(confirmation)
        } else {
            // System dialogs can strip custom identifiers on the action buttons.
            let button = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "确认合并", "shion.change.approve")).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4), app.debugDescription)
            capture("06-confirm-merge")
            press(button)
        }
        XCTAssertTrue(element("shion.change.quote").waitForNonExistence(timeout: 10))
        open("correct", quote: "正确的是两周")
        capture("07-correct")
        submit("dismiss")
        find("shion.review.empty")

        func selectTab(_ name: String) {
            let tab = app.descendants(matching: .any).matching(identifier: name).firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 8), app.debugDescription)
            press(tab)
        }
        selectTab("历史记录")
        open("correct", quote: "正确的是两周")
        find("shion.change.restore")
        capture("08-restore")
        submit("restore")
        selectTab("待核对")
        open("correct", quote: "正确的是两周")
        submit()
        find("shion.review.empty")
        capture("09-complete")
        selectTab("已确认")
        for action in ["create_object", "link", "merge", "correct"] {
            find("shion.change.open." + action)
        }
        capture("10-confirmed")
        press(find("shion.review.close"))
        let experiment = find("shion.graph.entity.lab:exp2")
        capture("11-discussion")
        press(experiment)
        find("shion.graph.entity.lab:lin")
        XCTAssertFalse(element("shion.graph.entity.lab:assistant1").exists)
        capture("12-experiment")
        // The global review desk also has one automatically extracted file
        // claim. It must remain pending when this answer's proposals are done.
        press(find("shion.graph.reviewDesk"))
        let revision = find("shion.review.file.lib_graph_version.1")
        capture("13-file-pending")
        press(revision)
        let quote = find("shion.graph.quote")
        XCTAssertTrue([quote.label, quote.value as? String ?? ""].contains { $0.contains("《方法稿V2》修订自《方法稿V1》") })
        let approve = find("shion.graph.confirm")
        XCTAssertTrue(approve.isEnabled)
        capture("14-file-evidence")
        press(approve)
        find("shion.review.empty")
        press(find("shion.review.close"))
        find("shion.graph.reviewDesk")
        capture("15-reviewed")
        #if os(macOS)
        // An unrelated file review must not pop us back to the discussion.
        find("shion.graph.back")
        find("shion.map.focus")
        let delay = app.buttons["实验二 → 后测间隔 → 两周"].firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: 8), app.debugDescription)
        press(delay)
        find("shion.change.withdraw")
        find("shion.change.quote")
        capture("16-connection-proof")
        press(find("shion.change.close"))
        press(find("shion.graph.entity.lab:lin"))
        find("shion.graph.entity.lab:survey")
        capture("17-alias")
        let responsibility = app.buttons["林遥 → 负责 → 实验二"].firstMatch
        XCTAssertTrue(responsibility.waitForExistence(timeout: 8), app.debugDescription)
        press(responsibility)
        let actual = find("shion.review.currentClaim")
        XCTAssertTrue([actual.label, actual.value as? String ?? ""].contains { $0.contains("林遥") })
        let original = find("shion.graph.quote")
        XCTAssertTrue([original.label, original.value as? String ?? ""].contains { $0.contains("小林") })
        capture("18-original")
        press(find("shion.review.related.merge"))
        find("shion.change.withdraw")
        find("shion.change.quote")
        capture("19-merge-source")

        // A new app process must recover the saved server and read approvals
        // from the gateway. Do not retain the old window's in-memory snapshot.
        app.terminate()
        app.launch()
        press(find("shion.answer.graphChanges", timeout: 24))
        press(find("shion.review.graph"))
        press(find("shion.graph.entity.lab:exp2"))
        find("shion.graph.entity.lab:lin")
        XCTAssertTrue(delay.waitForExistence(timeout: 8), app.debugDescription)
        capture("20-reopened")
        #endif
        press(find("shion.graph.close"))
        find("shion.answer.graphChanges")
    }
}
