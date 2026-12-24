#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class QuickAskPanelTests: XCTestCase {
    private func findEditor(in view: NSView) -> NSTextView? {
        if let editor = view as? NSTextView, editor.isEditable, editor.enclosingScrollView != nil {
            return editor
        }
        for child in view.subviews {
            if let editor = findEditor(in: child) {
                return editor
            }
        }
        return nil
    }

    private func settle(_ panel: NSPanel) async throws {
        try await Task.sleep(for: .milliseconds(220))
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    func testQuickAskPanelLifecycleCJKCompositionAndSnapshot() async throws {
        _ = NSApplication.shared
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay()
        let controller = QuickAskPanelController(shion: shion)
        controller.setAppearanceOverride(.light)
        controller.showPanel()
        defer { controller.hidePanel() }

        XCTAssertTrue(controller.isVisible)
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertTrue(panel.isVisible)
        try await settle(panel)

        let rootView = try XCTUnwrap(panel.contentView)
        let rawEditor = try XCTUnwrap(findEditor(in: rootView))
        let editor = try XCTUnwrap(rawEditor as? MacMessageInput.Editor)
        let scroll = try XCTUnwrap(editor.enclosingScrollView)

        XCTAssertEqual(scroll.contentInsets.top, 0)
        XCTAssertFalse(scroll.hasVerticalScroller)
        XCTAssertTrue(editor.showsHint)
        XCTAssertLessThanOrEqual(panel.frame.height, 84)

        // CJK marked composition inside floating NSPanel
        panel.makeFirstResponder(editor)
        editor.setMarkedText(
            "bangwo",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        try await settle(panel)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(editor.showsHint)

        // Commit CJK draft text
        editor.insertText("帮我整理这封回信", replacementRange: editor.markedRange())
        try await settle(panel)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(controller.state.promptText, "帮我整理这封回信")

        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !dir.isEmpty {
            let outputDir = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let bounds = rootView.visibleRect
            let bitmap = try XCTUnwrap(rootView.bitmapImageRepForCachingDisplay(in: bounds))
            rootView.cacheDisplay(in: bounds, to: bitmap)
            let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try pngData.write(
                to: outputDir.appendingPathComponent("05-reborn-quickask-panel-light.png"),
                options: .atomic
            )
        }

        // Multiline growth & shrink back to one line
        controller.state.promptText = "第一行\n第二行\n第三行"
        try await settle(panel)
        XCTAssertGreaterThan(panel.frame.height, 88)

        controller.state.promptText = "单行随手问"
        try await settle(panel)
        XCTAssertLessThanOrEqual(panel.frame.height, 84)

        controller.togglePanel()
        XCTAssertFalse(controller.isVisible)
    }
}
#endif
