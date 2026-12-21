#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class NativeWindowTests: XCTestCase {
    // Exercise AppKit controls that ImageRenderer cannot render, without
    // requesting accessibility or screen-capture access on the build host.
    private func testHost<V: View>(_ root: V, size: CGSize, name: String) async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root.environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans).environment(\.colorScheme, .light))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(firstEditor(host), "Missing native input in \(name)")
        XCTAssertGreaterThan(editor.enclosingScrollView?.frame.width ?? 0, 130)
        XCTAssertLessThanOrEqual(editor.enclosingScrollView?.frame.height ?? .infinity, 160)
        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"], !dir.isEmpty {
            let path = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: path.appendingPathComponent(name + ".png"))
        }
        // No real input devices or online connections required.
        window.makeFirstResponder(editor)
        editor.insertText("那第二种呢？", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.string.hasPrefix("那第二种呢？"))
    }

    private func firstEditor(_ root: NSView) -> NSTextView? {
        if let editor = root as? NSTextView, editor.isEditable, editor.enclosingScrollView != nil { return editor }
        for child in root.subviews {
            if let editor = firstEditor(child) { return editor }
        }
        return nil
    }

    func testAppKitWorkspaceAndFloatingEditor() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 1050, height: 735), name: "25-live-workspace")
        XCTAssertTrue(store.composerDraft(for: store.selectedThread).promptText.contains("那第二种呢"))
        store.readBesideConversation("file-pdf-1", location: store.selectedThread?.location)
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 1090, height: 735), name: "26-live-reader")
        store.endReading()
        store.sidebarOpen = false
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 825, height: 630), name: "28-live-collapsed")
        store.activeScratchThreadId = nil
        try await testHost(QuickAskFloatingView(store: store, onClosePanel: {}), size: CGSize(width: 628, height: 74), name: "27-live-quick")
        XCTAssertTrue(store.quickDraft.promptText.contains("那第二种呢"))
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }
}
#endif
