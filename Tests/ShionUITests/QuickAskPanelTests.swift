#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class QuickAskPanelTests: XCTestCase {
    private func findEditor(in view: NSView) -> MacMessageInput.Editor? {
        if let editor = view as? MacMessageInput.Editor, editor.enclosingScrollView != nil {
            return editor
        }
        for child in view.subviews {
            if let hit = findEditor(in: child) {
                return hit
            }
        }
        return nil
    }

    private func waitUntil(
        timeout: TimeInterval = 4.0,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while Date() < deadline {
            if condition() { return }
            try await WindowPicture.settle(0.03)
        }
        XCTAssertTrue(condition(), "Timed out waiting for: \(description)", file: file, line: line)
    }

    func testQuickAskPanelTalkBindingCJKCompositionMultilineResizeAndWindowServerScreenshot() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        // Verify compact Quick Ask JSONL fixture replays cleanly
        let replayQuick = try Shion.replay(
            M2SampleFixtures.quickAskConversation(),
            address: M2SampleFixtures.serverURL
        )
        defer { replayQuick.stop() }
        XCTAssertEqual(replayQuick.shown(in: .main)?.lines.count, 2)

        // Mount real main workspace window + warm desktop backdrop so floating QuickAsk Liquid Glass refracts real content
        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }
        let workspaceSize = NSSize(width: 1080, height: 735)
        let workspaceWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: workspaceSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        workspaceWindow.isReleasedWhenClosed = false
        workspaceWindow.titleVisibility = .hidden
        workspaceWindow.titlebarAppearsTransparent = true
        workspaceWindow.appearance = NSAppearance(named: .aqua)

        let workspaceRoot = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)
        let workspaceHost = NSHostingView(rootView: workspaceRoot)
        workspaceHost.sizingOptions = []
        workspaceHost.sceneBridgingOptions = [.all]
        workspaceWindow.contentView = workspaceHost
        workspaceWindow.setContentSize(workspaceSize)
        workspaceWindow.center()
        workspaceWindow.makeKeyAndOrderFront(nil)

        let backdrop = WindowPicture.makeWarmDesktopBackdrop(behind: workspaceWindow, scheme: .light, inset: 28)

        let controller = QuickAskPanelController(shion: shion)
        controller.setAppearanceOverride(.light)
        defer {
            controller.hidePanel()
            workspaceWindow.orderOut(nil)
            workspaceWindow.close()
            backdrop.orderOut(nil)
            backdrop.close()
        }

        XCTAssertNil(shion.shown(in: .quick), "Before showPanel(), .quick place must have no bound talk")

        controller.showPanel()
        try await WindowPicture.settle(0.45)

        let panel = try XCTUnwrap(controller.panel, "Expected QuickAskVibrancyPanel after showPanel()")
        XCTAssertTrue(panel.isVisible)
        let activeTalk = try XCTUnwrap(controller.activeTalk, "showPanel() must bind controller.activeTalk")
        XCTAssertTrue(shion.shown(in: .quick) === activeTalk, "controller.activeTalk must match shion.shown(in: .quick)")

        let panelRootView = try XCTUnwrap(panel.contentView)
        panelRootView.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(findEditor(in: panelRootView), "Expected MacMessageInput.Editor in QuickAsk panel")
        let scroll = try XCTUnwrap(editor.enclosingScrollView)

        XCTAssertEqual(scroll.contentInsets.top, 0)
        XCTAssertFalse(scroll.hasVerticalScroller)
        XCTAssertTrue(editor.showsHint)
        let singleLineHeight = panel.frame.height
        XCTAssertLessThanOrEqual(singleLineHeight, 128)

        // Exercise CJK IME marked composition -> commit into activeTalk.draft.text
        panel.makeFirstResponder(editor)
        editor.setMarkedText(
            "bangwo",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        try await WindowPicture.settle(0.2)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(editor.showsHint)

        let quickPrompt = "帮我整理这封回信的两句摘要"
        editor.insertText(quickPrompt, replacementRange: editor.markedRange())
        try await WindowPicture.settle(0.25)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(activeTalk.draft.text, quickPrompt)
        XCTAssertEqual(shion.shown(in: .quick)?.draft.text, quickPrompt)

        // Position QuickAsk panel cleanly over the upper workspace desk and capture real WindowServer composite #05
        panel.setFrameOrigin(
            NSPoint(
                x: workspaceWindow.frame.midX - panel.frame.width / 2,
                y: workspaceWindow.frame.midY + 64
            )
        )
        panel.orderFrontRegardless()
        try await WindowPicture.settle(0.55)
        panel.makeFirstResponder(nil)

        let screen = try XCTUnwrap(workspaceWindow.screen ?? NSScreen.main)
        let compositeImage = try await WindowPicture.capture(
            windows: [backdrop, workspaceWindow, panel],
            in: backdrop.frame,
            on: screen
        )
        let metrics = try WindowPicture.analyze(
            compositeImage,
            windowFrame: workspaceWindow.frame,
            captureRegion: backdrop.frame,
            hasSidebar: true
        )
        XCTAssertGreaterThan(metrics.luminanceStdDev, 0.02)
        XCTAssertGreaterThan(metrics.meanLuminance, 0.45)

        try WindowPicture.savePNG(
            compositeImage,
            named: "05-reborn-quickask-panel-light.png",
            expectedPointSize: backdrop.frame.size,
            backingScaleFactor: screen.backingScaleFactor
        )

        // Multiline draft growth & shrink back to single line via activeTalk.draft.text
        activeTalk.draft.text = "第一行问题背景\n第二行关键约束\n第三行输出要求\n第四行补充核对"
        try await WindowPicture.settle(0.35)
        panelRootView.layoutSubtreeIfNeeded()
        let multilineHeight = panel.frame.height
        XCTAssertGreaterThan(multilineHeight, singleLineHeight + 16, "Panel should grow vertically for 4-line draft")

        activeTalk.draft.text = "单行随手问"
        try await WindowPicture.settle(0.35)
        panelRootView.layoutSubtreeIfNeeded()
        XCTAssertLessThan(panel.frame.height, multilineHeight - 12, "Panel should shrink back when draft returns to 1 line")

        // hidePanel() clears shion.shown(in: .quick)
        controller.hidePanel()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(shion.shown(in: .quick), "hidePanel() must clear shion.shown(in: .quick)")

        controller.togglePanel()
        try await WindowPicture.settle(0.2)
        XCTAssertTrue(panel.isVisible)
        XCTAssertNotNil(shion.shown(in: .quick))

        controller.togglePanel()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(shion.shown(in: .quick))
    }

    func testQuickAskEvictsRevokedAndSwitchedServerTalksWhilePreservingOfflineAndHiddenDrafts() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-quickask-multiserver-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let serverA = UITestFakeServer(tokenPrefix: "quick-a")
        let serverB = UITestFakeServer(tokenPrefix: "quick-b")
        await serverA.seed("q-4lines", turns: 2)

        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [
                M2SampleFixtures.serverAURL: serverA,
                M2SampleFixtures.serverBURL: serverB
            ],
            shelfFolder: tempFolder
        )
        defer { shion.stop() }

        // 1) Pair to Server A, open Quick Ask, show 4-line seeded talk "q-4lines" in .quick
        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Paired online to Server A") {
            shion.link == .online
        }

        let controller = QuickAskPanelController(shion: shion)
        controller.setAppearanceOverride(.light)
        defer { controller.hidePanel() }

        controller.showPanel()
        try await WindowPicture.settle(0.35)
        let panel = try XCTUnwrap(controller.panel, "Expected QuickAskVibrancyPanel after showPanel()")
        let panelRootView = try XCTUnwrap(panel.contentView)

        let talk4 = shion.talk("q-4lines")
        shion.show(talk4, in: .quick)
        try await waitUntil(description: "4-line session snapshot arrives in Quick Ask") {
            talk4.lines.count == 4 && controller.activeTalk === talk4
        }
        try await WindowPicture.settle(0.35)
        panelRootView.layoutSubtreeIfNeeded()

        XCTAssertEqual(controller.activeTalk?.lines.count, 4)
        XCTAssertGreaterThan(panel.frame.height, 128, "Quick Ask panel must expand to render 4-line session")

        // 2) Device revocation on Server A immediately evicts the 4-line talk and collapses panel back to compact bar
        await serverA.revoke()
        try await waitUntil(description: "Server A revocation evicts 4-line talk and transitions to .unpaired") {
            if case .unpaired(let problem) = shion.link {
                return problem?.code == "revoked" && shion.shown(in: .quick) !== talk4
            }
            return false
        }
        try await WindowPicture.settle(0.35)
        panelRootView.layoutSubtreeIfNeeded()

        XCTAssertTrue(shion.shown(in: .quick) !== talk4)
        XCTAssertTrue(controller.activeTalk !== talk4, "Revoked Server A talk must be evicted immediately")
        XCTAssertEqual(controller.activeTalk?.lines.count, 0, "Revoked 4 lines must disappear immediately")
        XCTAssertLessThanOrEqual(panel.frame.height, 128, "Panel height must shrink back to single-line compact bar")

        // 3) Pair to Server B while Quick Ask remains open -> binds fresh empty Server B quick talk
        try await shion.pair(
            address: M2SampleFixtures.serverBURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Paired online to Server B while Quick Ask open") {
            shion.link == .online && shion.shown(in: .quick) != nil
        }
        try await WindowPicture.settle(0.35)
        panelRootView.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverBURL)
        XCTAssertNotNil(shion.shown(in: .quick))
        XCTAssertTrue(controller.activeTalk === shion.shown(in: .quick))
        XCTAssertTrue(controller.activeTalk !== talk4)
        XCTAssertEqual(controller.activeTalk?.lines.count, 0)

        // 4) Type unsent draft on Server B -> preserved across hide/show AND network drop offline; never leaks on unpair or pair back to Server A
        let serverBDraft = "暂存随手问草稿"
        let editorB = try XCTUnwrap(findEditor(in: panelRootView), "Expected MacMessageInput.Editor in Quick Ask panel")
        panel.makeFirstResponder(editorB)
        editorB.insertText(
            serverBDraft,
            replacementRange: NSRange(location: 0, length: (editorB.string as NSString).length)
        )
        try await WindowPicture.settle(0.25)
        panelRootView.layoutSubtreeIfNeeded()

        XCTAssertEqual(controller.activeTalk?.draft.text, serverBDraft)
        XCTAssertEqual(shion.shown(in: .quick)?.draft.text, serverBDraft)
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, serverBDraft)

        // Hide and re-show on Server B preserves unsent draft
        controller.hidePanel()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(shion.shown(in: .quick))

        controller.showPanel()
        try await WindowPicture.settle(0.25)
        panelRootView.layoutSubtreeIfNeeded()
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(controller.activeTalk?.draft.text, serverBDraft)
        XCTAssertEqual(shion.shown(in: .quick)?.draft.text, serverBDraft)
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, serverBDraft)

        // Cutting network offline on Server B (without revoking) also preserves unsent draft
        await serverB.setUp(false)
        await serverB.drop()
        try await waitUntil(description: "Server B drops offline without revoking") {
            if case .offline = shion.link { return true }
            return false
        }
        try await WindowPicture.settle(0.25)
        panelRootView.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.activeTalk?.draft.text, serverBDraft)
        XCTAssertEqual(shion.shown(in: .quick)?.draft.text, serverBDraft)
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, serverBDraft)

        // Calling shion.unpair() while hidden and re-opening Quick Ask binds Core's isolated unpaired newTalk(in: .quick)
        controller.hidePanel()
        shion.unpair()
        if case .unpaired = shion.link {} else {
            XCTFail("Expected .unpaired after shion.unpair()")
        }
        XCTAssertNil(shion.shown(in: .quick))

        controller.showPanel()
        try await WindowPicture.settle(0.25)
        panelRootView.layoutSubtreeIfNeeded()
        XCTAssertNotNil(shion.shown(in: .quick))
        XCTAssertTrue(controller.activeTalk === shion.shown(in: .quick))
        XCTAssertEqual(controller.activeTalk?.sendProblem, Problem(.notPaired))
        XCTAssertEqual(controller.activeTalk?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, "")

        // Pairing back to Server A never shows Server B's draft
        await serverA.setRevoked(false)
        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Re-paired online to Server A") {
            shion.link == .online && shion.shown(in: .quick) != nil
        }
        try await WindowPicture.settle(0.3)
        panelRootView.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverAURL)
        XCTAssertNotNil(shion.shown(in: .quick))
        XCTAssertTrue(controller.activeTalk === shion.shown(in: .quick))
        XCTAssertEqual(controller.activeTalk?.draft.text, "")
        XCTAssertNotEqual(controller.activeTalk?.draft.text, serverBDraft)
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, "")

        controller.hidePanel()
        controller.showPanel()
        try await WindowPicture.settle(0.25)
        panelRootView.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.activeTalk?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(findEditor(in: panelRootView)).string, "")
    }
}
#endif
