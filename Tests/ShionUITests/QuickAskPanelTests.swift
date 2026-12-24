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
        XCTAssertEqual(replayQuick.shown(in: .main)?.lines.count, 2)

        // Mount real main workspace window + warm desktop backdrop so floating QuickAsk Liquid Glass refracts real content
        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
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
}
#endif
