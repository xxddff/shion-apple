#if os(macOS)
import AppKit
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor final class QuickAskPanelTests: XCTestCase {
    private func input(in view: NSView) -> NSTextView? {
        if let editor = view as? NSTextView, editor.isEditable, editor.enclosingScrollView != nil { return editor }
        for child in view.subviews { if let editor = input(in: child) { return editor } }
        return nil
    }

    private func settle(_ panel: NSPanel) async throws {
        try await Task.sleep(for: .milliseconds(230))
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    private func inspect(_ panel: NSPanel, name: String, expectSingle: Bool = false) throws {
        let root = try XCTUnwrap(panel.contentView)
        let editor = try XCTUnwrap(input(in: root))
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        XCTAssertEqual(scroll.contentInsets.top, 0, name)
        XCTAssertEqual((editor as? MacMessageInput.Editor)?.showsHint, editor.string.isEmpty && !editor.hasMarkedText(), name)
        let container = try XCTUnwrap(editor.textContainer)
        let manager = try XCTUnwrap(editor.layoutManager)
        manager.ensureLayout(for: container)
        var used = manager.usedRect(for: container)
        used.origin.x += editor.textContainerOrigin.x
        used.origin.y += editor.textContainerOrigin.y
        let box = editor.convert(used, to: root)
        let clip = scroll.contentView.bounds
        print("Input geometry \(name), panel \(root.bounds), scroll \(scroll.frame), insets \(scroll.contentInsets), clip \(clip), editor \(editor.frame), visible \(editor.visibleRect), text in panel \(box), vertical \(scroll.hasVerticalScroller)")
        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"], !dir.isEmpty {
            let path = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            // AppKit composites the scrolling editor in its own layer.
            // Its parent's cached bitmap omits glyphs while scrolling.
            let surface: NSView = scroll.hasVerticalScroller ? editor : root
            let bounds = surface.visibleRect
            let bitmap = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: bounds))
            surface.cacheDisplay(in: bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: path.appendingPathComponent(name + ".png"))
        }
        if expectSingle {
            XCTAssertLessThanOrEqual(panel.frame.height, 76, name)
            XCTAssertLessThanOrEqual(abs(clip.minY), 0.51, name)
            XCTAssertLessThanOrEqual(editor.frame.height, clip.height + 1, name)
            if !editor.string.isEmpty {
                XCTAssertLessThanOrEqual(abs(box.midY - root.bounds.midY), 3.0, name)
                XCTAssertGreaterThanOrEqual(used.minY, editor.visibleRect.minY - 0.5, name)
                XCTAssertLessThanOrEqual(used.maxY, editor.visibleRect.maxY + 0.5, name)
            }
            XCTAssertFalse(scroll.hasVerticalScroller, name)
        }
    }

    func testInteractivePanelMeasuresTheChartAndKeepsTheEditorVisible() async throws {
        _ = NSApplication.shared
        let store = ShionStore.previewStore(language: .zhHans, interactive: true)
        let thread = try XCTUnwrap(store.selectedThread)
        let response = try XCTUnwrap(store.activeScratchTurns.first?.orderedResponses.first)
        guard response.orderedContent.count == 3, case let .interactive(view, _) = response.orderedContent[1] else {
            return XCTFail("Missing preview")
        }
        let key = ShionInteractiveEdits.Key(
            branch: ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId),
            turn: view.viewId, model: response.modelId, after: "", index: 0, program: view.source)
        store.interactiveEdits[key] = #"{"$n":63,"$show":"柱状图"}"#
        let controller = QuickAskPanelController(store: store)
        controller.showPanel()
        defer { controller.hidePanel() }
        let panel = try XCTUnwrap(controller.panel)
        store.resumeQuickAsk(thread.location)
        for _ in 0..<12 {
            try await settle(panel)
            if panel.frame.height > 500 { break }
        }
        try inspect(panel, name: "52-openui-panel")
        XCTAssertGreaterThan(panel.frame.height, 500)
        XCTAssertLessThan(panel.frame.height, 660)
        let root = try XCTUnwrap(panel.contentView)
        let editor = try XCTUnwrap(input(in: root))
        XCTAssertTrue(root.bounds.contains(editor.convert(editor.bounds, to: root)))
    }

    func testRealFloatingPanelWithInputMethodAndWrapping() async throws {
        _ = NSApplication.shared
        let store = ShionStore.previewStore(language: .zhHans)
        store.activeScratchThreadId = nil
        let controller = QuickAskPanelController(store: store)
        controller.showPanel()
        defer { controller.hidePanel() }
        let panel = try XCTUnwrap(controller.panel)
        try await settle(panel)
        try inspect(panel, name: "30-quick-empty", expectSingle: true)
        let editor = try XCTUnwrap(input(in: try XCTUnwrap(panel.contentView)))
        panel.makeFirstResponder(editor)
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(panel)
        XCTAssertTrue(editor.hasMarkedText())
        try inspect(panel, name: "39-quick-pinyin", expectSingle: true)
        editor.insertText("", replacementRange: editor.markedRange())
        try await settle(panel)
        XCTAssertTrue(editor.string.isEmpty)
        try inspect(panel, name: "40-quick-cancel", expectSingle: true)
        let jp = "にほう"
        let replace = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText(jp, selectedRange: NSRange(location: jp.utf16.count, length: 0), replacementRange: replace)
        try await settle(panel)
        try inspect(panel, name: "31-quick-jp-marked", expectSingle: true)
        editor.insertText(jp, replacementRange: replace)
        try await settle(panel)
        XCTAssertEqual(store.quickDraft.promptText, jp)
        try inspect(panel, name: "32-quick-jp", expectSingle: true)
        store.quickDraft.promptText = "那第二种呢？"
        try await settle(panel)
        try inspect(panel, name: "33-quick-zh", expectSingle: true)
        store.quickDraft.promptText = "第一行\n第二行\n第三行"
        try await settle(panel)
        try inspect(panel, name: "34-quick-three")
        XCTAssertGreaterThan(panel.frame.height, 90)
        XCTAssertFalse(try XCTUnwrap(editor.enclosingScrollView).hasVerticalScroller)
        XCTAssertLessThanOrEqual(editor.frame.height, editor.visibleRect.height + 0.5)
        store.quickDraft.promptText = String(repeating: "自然に折り返すテキスト。", count: 6)
        try await settle(panel)
        try inspect(panel, name: "35-quick-wrap")
        XCTAssertGreaterThan(panel.frame.height, 90)
        store.quickDraft.promptText = String(repeating: "Longer text for overflow\n", count: 16) + "End"
        try await settle(panel)
        try inspect(panel, name: "36-quick-overflow")
        XCTAssertTrue(try XCTUnwrap(editor.enclosingScrollView).hasVerticalScroller)
        XCTAssertLessThanOrEqual(panel.frame.height, 195)
        let end = NSRange(location: editor.string.utf16.count - 3, length: 3)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: end, actualCharacterRange: nil)
        let last = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
        XCTAssertTrue(editor.visibleRect.insetBy(dx: -1, dy: -1).contains(last), "Last line is outside the viewport")
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.needsLayout = true
        try await settle(panel)
        XCTAssertLessThan(abs(editor.visibleRect.minY), 1, "Layout must not override a manual scroll")
        store.quickDraft.promptText = "Back to one line"
        try await settle(panel)
        try inspect(panel, name: "37-quick-shrink", expectSingle: true)
        controller.hidePanel()
        controller.showPanel()
        try await settle(panel)
        try inspect(panel, name: "38-quick-reopen", expectSingle: true)
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }
}
#endif
