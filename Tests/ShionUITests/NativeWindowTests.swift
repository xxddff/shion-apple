#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class NativeWindowTests: XCTestCase {
    private func firstEditor(in root: NSView) -> NSTextView? {
        if let editor = root as? NSTextView, editor.isEditable, editor.enclosingScrollView != nil {
            return editor
        }
        for child in root.subviews {
            if let editor = firstEditor(in: child) {
                return editor
            }
        }
        return nil
    }

    private func pumpEvents(for seconds: Double) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            while let event = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func verifyEmptyDeskWindow(scheme: ColorScheme, filename: String) async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let size = NSSize(width: 980, height: 640)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let shion = try Shion.replay()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.colorScheme, scheme)

        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.sceneBridgingOptions = [.all]
        window.contentView = host
        window.setContentSize(size)
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }

        try await pumpEvents(for: 0.45)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let searchRoot = window.contentView?.superview ?? host
        let rawEditor = try XCTUnwrap(firstEditor(in: searchRoot), "Missing MacMessageInput NSTextView in \(filename)")
        let editor = try XCTUnwrap(rawEditor as? MacMessageInput.Editor, "Expected MacMessageInput.Editor in \(filename)")
        let scroll = try XCTUnwrap(editor.enclosingScrollView)

        XCTAssertGreaterThan(scroll.frame.width, 300, "Composer input too narrow in \(filename)")
        XCTAssertLessThanOrEqual(scroll.frame.height, MacMessageInput.maximumHeight + 12)
        XCTAssertTrue(editor.showsHint, "Empty composer must display placeholder hint before typing")

        // Verify CJK IME marked text hides placeholder without committing prematurely
        window.makeFirstResponder(editor)
        editor.setMarkedText(
            "bangwo",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(editor.hasMarkedText(), "Expected marked CJK composition state")
        XCTAssertFalse(editor.showsHint, "Placeholder hint must not paint underneath marked IME text")

        // Commit Chinese draft text into the live NSTextView
        editor.insertText("帮我整理这封回信", replacementRange: editor.markedRange())
        try await Task.sleep(for: .milliseconds(140))
        host.layoutSubtreeIfNeeded()

        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertFalse(editor.showsHint)
        XCTAssertEqual(editor.string, "帮我整理这封回信")

        // Verify warm linen-paper (#FBF7F0 light / #191715 dark) opaque detail canvas pixels
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)

        let sampleX = max(1, min(bitmap.pixelsWide - 4, Int(Double(bitmap.pixelsWide) * 0.985)))
        let sampleY = max(1, bitmap.pixelsHigh / 2)
        let paperPixel = try XCTUnwrap(
            bitmap.colorAt(x: sampleX, y: sampleY)?.usingColorSpace(.sRGB),
            "Could not sample detail canvas paper pixel in \(filename)"
        )
        XCTAssertGreaterThan(paperPixel.alphaComponent, 0.96, "\(filename) detail paper pixel must be opaque")
        if scheme == .dark {
            XCTAssertLessThan(paperPixel.redComponent, 0.22, "\(filename) dark paper red out of range")
            XCTAssertLessThan(paperPixel.greenComponent, 0.22, "\(filename) dark paper green out of range")
            XCTAssertLessThan(paperPixel.blueComponent, 0.20, "\(filename) dark paper blue out of range")
            XCTAssertGreaterThanOrEqual(
                paperPixel.redComponent + 0.01,
                paperPixel.blueComponent,
                "\(filename) dark linen paper should retain warm bias"
            )
        } else {
            XCTAssertGreaterThan(paperPixel.redComponent, 0.90, "\(filename) light paper red out of range")
            XCTAssertGreaterThan(paperPixel.greenComponent, 0.89, "\(filename) light paper green out of range")
            XCTAssertGreaterThan(paperPixel.blueComponent, 0.85, "\(filename) light paper blue out of range")
            XCTAssertGreaterThanOrEqual(
                paperPixel.redComponent + 0.01,
                paperPixel.blueComponent,
                "\(filename) light linen paper should retain warm bias"
            )
        }

        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !dir.isEmpty {
            let outputDir = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try pngData.write(to: outputDir.appendingPathComponent(filename), options: .atomic)
        }
    }

    func testRebornNativeEmptyDeskLightAndDarkWindows() async throws {
        try await verifyEmptyDeskWindow(scheme: .light, filename: "03-reborn-native-window-light.png")
        try await verifyEmptyDeskWindow(scheme: .dark, filename: "04-reborn-native-window-dark.png")
    }
}
#endif
