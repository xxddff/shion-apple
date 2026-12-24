#if os(macOS)
import AppKit
import Foundation
import Prose
import SwiftUI
@_spi(Textual) import SwiftUIMath
import XCTest
@testable import ShionKit
@testable import ShionUI

/// Intercepts and blocks any unexpected outbound HTTP/HTTPS fetches during Markdown rendering tests
/// so `F6` external image blocking is falsifiably enforced at the URL loading system boundary.
private final class RemoteFetchGuardURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var capturedURLs: [URL] = []

    static func reset() {
        lock.withLock { capturedURLs.removeAll() }
    }

    static var requestedURLs: [URL] {
        lock.withLock { capturedURLs }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            return false
        }
        if let url = request.url {
            lock.withLock { capturedURLs.append(url) }
        }
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
    }

    override func stopLoading() {}
}

@MainActor
final class EditorialProseTests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 500

    // MARK: - Window Mounting & Real Control Click Helpers

    private func makeMountedWindow<Content: View>(
        rootView: Content,
        size: NSSize,
        scheme: ColorScheme = .light
    ) async throws -> (window: NSWindow, host: NSHostingView<Content>) {
        WindowPicture.activateApp()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.sceneBridgingOptions = [.all]
        window.contentView = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)

        try await WindowPicture.settle(0.55)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (window, host)
    }

    private func waitUntil(
        timeout: TimeInterval = 4.0,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while Date() < deadline {
            if await condition() { return }
            try await WindowPicture.settle(0.03)
        }
        let satisfied = await condition()
        XCTAssertTrue(satisfied, "Timed out waiting for: \(description)", file: file, line: line)
    }

    private func allButtons(in root: NSView) -> [NSButton] {
        var found: [NSButton] = []
        if let button = root as? NSButton {
            found.append(button)
        }
        for child in root.subviews {
            found.append(contentsOf: allButtons(in: child))
        }
        return found
    }

    private func matchesAccessibilityIdentifier(_ candidate: String?, targetID: String) -> Bool {
        guard let candidate, !candidate.isEmpty else { return false }
        return candidate == targetID || candidate.hasSuffix(targetID)
    }

    private func performAXPress(on node: AnyObject) -> Bool {
        if let button = node as? NSButton, button.isEnabled {
            button.performClick(nil)
            return true
        }
        if let view = node as? NSView, let button = allButtons(in: view).first(where: \.isEnabled) {
            button.performClick(nil)
            return true
        }
        if let proto = node as? any NSAccessibilityProtocol, proto.accessibilityPerformPress() {
            return true
        }
        if let obj = node as? NSObject {
            let performSel = NSSelectorFromString("accessibilityPerformAction:")
            let actionsSel = NSSelectorFromString("accessibilityActionNames")
            if obj.responds(to: performSel) {
                if !obj.responds(to: actionsSel)
                    || ((obj.perform(actionsSel)?.takeUnretainedValue() as? [String])?
                        .contains(NSAccessibility.Action.press.rawValue) == true) {
                    _ = obj.perform(performSel, with: NSAccessibility.Action.press.rawValue)
                    return true
                }
            }
        }
        return false
    }

    private func clickRealControl(
        identifiedBy targetID: String,
        in window: NSWindow
    ) async throws -> Bool {
        let searchRoot = window.contentView?.superview ?? window.contentView

        func ensureWindowKey() async throws {
            if !window.isKeyWindow {
                window.makeKey()
                try await WindowPicture.settle(0.08)
            }
        }

        if let searchRoot {
            for button in allButtons(in: searchRoot) where button.isEnabled && !button.isHiddenOrHasHiddenAncestor {
                if matchesAccessibilityIdentifier(button.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(button.accessibilityIdentifier(), targetID: targetID) {
                    try await ensureWindowKey()
                    button.performClick(nil)
                    try await WindowPicture.settle(0.15)
                    return true
                }
            }

            func findIdentifiedWrapperButton(in view: NSView) -> NSButton? {
                #if DEBUG
                let isDebugProbe = (view is ShionDebugFrameProbeNSView)
                #else
                let isDebugProbe = false
                #endif
                if !isDebugProbe,
                   (matchesAccessibilityIdentifier(view.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(view.accessibilityIdentifier(), targetID: targetID)),
                   let inner = allButtons(in: view).first(where: { $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }) {
                    return inner
                }
                for sub in view.subviews {
                    if let found = findIdentifiedWrapperButton(in: sub) {
                        return found
                    }
                }
                return nil
            }

            if let wrappedButton = findIdentifiedWrapperButton(in: searchRoot) {
                try await ensureWindowKey()
                wrappedButton.performClick(nil)
                try await WindowPicture.settle(0.15)
                return true
            }
        }

        var visited = Set<ObjectIdentifier>()

        func searchAX(_ node: AnyObject) -> Bool {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return false }

            if let proto = node as? any NSAccessibilityProtocol {
                if matchesAccessibilityIdentifier(proto.accessibilityIdentifier(), targetID: targetID) {
                    if performAXPress(on: node) {
                        return true
                    }
                    for child in (proto.accessibilityChildren() ?? []) {
                        if performAXPress(on: child as AnyObject) {
                            return true
                        }
                    }
                }
                for childList in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows()
                ] {
                    if let children = childList {
                        for child in children where searchAX(child as AnyObject) {
                            return true
                        }
                    }
                }
            }

            if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                if matchesAccessibilityIdentifier(legacy.identifier, targetID: targetID) {
                    if performAXPress(on: obj) {
                        return true
                    }
                    for child in legacy.children where performAXPress(on: child) {
                        return true
                    }
                }
                for child in legacy.children where searchAX(child) {
                    return true
                }
            }

            if let view = node as? NSView {
                for sub in view.subviews where searchAX(sub) {
                    return true
                }
            }
            return false
        }

        if searchAX(window) || (searchRoot.map(searchAX) == true) {
            try await WindowPicture.settle(0.15)
            return true
        }

        #if DEBUG
        func findDebugProbe(in view: NSView) -> ShionDebugFrameProbeNSView? {
            if let probe = view as? ShionDebugFrameProbeNSView,
               probe.probeID == targetID,
               probe.window === window,
               !probe.isHiddenOrHasHiddenAncestor,
               probe.bounds.width > 2,
               probe.bounds.height > 2 {
                return probe
            }
            for sub in view.subviews {
                if let hit = findDebugProbe(in: sub) {
                    return hit
                }
            }
            return nil
        }

        if let searchRoot, let probe = findDebugProbe(in: searchRoot) {
            try await ensureWindowKey()

            var ancestor = probe.superview
            while let current = ancestor {
                if let enclosingButton = current as? NSButton,
                   enclosingButton.isEnabled,
                   !enclosingButton.isHiddenOrHasHiddenAncestor {
                    enclosingButton.performClick(nil)
                    try await WindowPicture.settle(0.15)
                    return true
                }
                ancestor = current.superview
            }

            let windowPoint = probe.convert(NSPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: nil)
            let hitCheckPoint = searchRoot.superview == nil
                ? windowPoint
                : searchRoot.convert(windowPoint, from: nil)
            guard searchRoot.hitTest(hitCheckPoint) != nil else {
                return false
            }

            Self.syntheticMouseEventCounter &+= 1
            let eventNum = Self.syntheticMouseEventCounter
            let now = ProcessInfo.processInfo.systemUptime
            guard let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: windowPoint,
                modifierFlags: [],
                timestamp: now,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: eventNum,
                clickCount: 1,
                pressure: 1.0
            ),
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: windowPoint,
                modifierFlags: [],
                timestamp: now + 0.025,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: eventNum,
                clickCount: 1,
                pressure: 0.0
            ) else {
                return false
            }

            NSApp.postEvent(down, atStart: false)
            NSApp.postEvent(up, atStart: false)
            try await WindowPicture.settle(0.25)
            return true
        }
        #endif

        return false
    }

    private func makeMultiBlockCopyReplayJSONL(
        answerID: String,
        part1: String,
        part2: String
    ) throws -> String {
        let summary: [String: Any] = [
            "type": "summary",
            "sessionId": "S-prose-copy",
            "title": "富文本复制双格式核对",
            "activeBranchId": "B-prose-copy",
            "origin": "user",
            "modelId": "anthropic/claude-sonnet-4-6",
            "state": "idle",
            "unread": false,
            "needsAction": false,
            "updatedAt": "2026-12-24T11:00:00Z"
        ]

        let steps: [[String: Any]] = [
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "idx-prose-copy",
                    "scope": "index"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "idx-prose-copy",
                    "n": 0,
                    "value": [
                        "type": "index",
                        "protocolVersion": 1,
                        "serverVersion": "0.2.0",
                        "models": M2SampleFixtures.catalogModels(),
                        "sessions": [summary],
                        "pendingActionCount": 0
                    ]
                ]
            ],
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "sub-prose-copy",
                    "scope": "session",
                    "sessionId": "S-prose-copy"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "sub-prose-copy",
                    "n": 0,
                    "value": [
                        "type": "session",
                        "summary": summary,
                        "hasOlder": false,
                        "lines": [
                            [
                                "type": "input",
                                "inputId": "Q-prose-1",
                                "phase": "done",
                                "at": "2026-12-24T10:59:00Z",
                                "text": "整理一份包含表格、列表嵌代码块、公式与外链安全过滤的核对清单。"
                            ],
                            [
                                "type": "answer",
                                "answerId": answerID,
                                "runId": "R-prose-1",
                                "inputIds": ["Q-prose-1"],
                                "modelId": "anthropic/claude-sonnet-4-6",
                                "phase": "done",
                                "at": "2026-12-24T11:00:00Z",
                                "blocks": [
                                    [
                                        "type": "text",
                                        "id": "T-prose-1",
                                        "text": part1
                                    ],
                                    [
                                        "type": "search",
                                        "id": "S-prose-mid",
                                        "fallbackText": "Prose HTML 安全外链与有序列表切分",
                                        "data": [
                                            "tool": "web",
                                            "query": "Prose HTML 安全外链与有序列表切分",
                                            "state": "done"
                                        ]
                                    ],
                                    [
                                        "type": "text",
                                        "id": "T-prose-2",
                                        "text": part2
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        return try steps.map { step in
            let data = try JSONSerialization.data(withJSONObject: step, options: [.sortedKeys])
            return String(decoding: data, as: UTF8.self)
        }
        .joined(separator: "\n")
    }

    // MARK: - 1. Copy Full Answer Dual-Format (.html + .string) in Real NSWindow

    func testCopyFullAnswerWritesBothHTMLAndPlainMarkdown() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let boardName = "org.shion.tests.editorial-copy.\(UUID().uuidString)"
        let board = NSPasteboard(name: NSPasteboard.Name(boardName))
        board.clearContents()
        defer {
            board.clearContents()
            board.releaseGlobally()
        }

        let generalChangeCountBefore = NSPasteboard.general.changeCount
        let answerID = "A-prose-dual-copy"

        let part1 = """
        ## 评审结论

        这里给出**重点：**先确认边界条件 $x < y$，再对照下表。

        | 模型 | 价格 | 备注 |
        |---|--:|:-:|
        | 甲 | $3 | 稳定 |
        """

        // Intentionally starts with 2-space indentation and ends with a trailing newline to verify
        // verbatim indentation & newline preservation across the intervening `.search` block.
        let part2 = "  3. 部署检查：\n     ```sh\n     echo \"ready\"\n     ```\n  4. 参考 ![架构图](https://example.com/arch.png) 并忽略 [恶意](javascript:alert(1))。\n"

        let replayJSONL = try makeMultiBlockCopyReplayJSONL(
            answerID: answerID,
            part1: part1,
            part2: part2
        )
        let shion = try Shion.replay(replayJSONL, address: M2SampleFixtures.serverURL)
        defer { shion.stop() }
        let talk = try XCTUnwrap(shion.shown(in: .main))

        let view = ConversationView(shion: shion, talk: talk, deskStyle: .flatEditorialPaper)
            .environment(\.shionPasteboardName, boardName)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 960, height: 860),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let copyButtonID = "shion.talk.copy.\(answerID)"
        let clicked = try await clickRealControl(identifiedBy: copyButtonID, in: window)
        XCTAssertTrue(clicked, "Expected to find and click real '\(copyButtonID)' button in ConversationView window")

        try await waitUntil(description: "Isolated NSPasteboard receives copied answer") {
            board.string(forType: .string) != nil
        }

        XCTAssertEqual(
            NSPasteboard.general.changeCount,
            generalChangeCountBefore,
            "Custom shionPasteboardName must isolate tests from NSPasteboard.general"
        )

        // 1. Plain Markdown (.string): exact verbatim concatenation across the `.search` split
        let expectedMarkdown = part1 + "\n\n" + part2
        let copiedPlain = try XCTUnwrap(board.string(forType: .string), "Expected .string on isolated NSPasteboard")
        XCTAssertEqual(
            copiedPlain,
            expectedMarkdown,
            "Copied .string must preserve exact verbatim Markdown (including leading indentation and trailing newline) across .search blocks"
        )
        XCTAssertFalse(
            copiedPlain.contains("Prose HTML 安全外链与有序列表切分"),
            "Intervening .search block query must not leak into copied answer Markdown"
        )

        // 2. Rich HTML (.html): UTF-8 meta header, table, split <ol start=...>, <pre><code>, safe external-image <a>, and stripped javascript: link
        let rawHTML = board.string(forType: .html)
            ?? board.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
        let copiedHTML = try XCTUnwrap(rawHTML, "Expected .html payload alongside .string on isolated NSPasteboard")

        XCTAssertTrue(
            copiedHTML.hasPrefix("<meta charset=\"utf-8\">"),
            "HTML pasteboard payload must begin with <meta charset=\"utf-8\"> so Apple apps decode CJK cleanly"
        )
        XCTAssertTrue(copiedHTML.contains("<h2>评审结论</h2>"))
        XCTAssertTrue(
            copiedHTML.contains("<strong>重点：</strong>"),
            "Chinese bold adjacent to full-width punctuation must render as <strong>重点：</strong>"
        )
        XCTAssertTrue(
            copiedHTML.contains("$x &lt; y$"),
            "Inline math must be HTML-escaped inside $...$ without corrupting surrounding markup"
        )
        XCTAssertTrue(copiedHTML.contains("<table"), "Expected GFM <table> in copied HTML")
        XCTAssertTrue(copiedHTML.contains("</table>"), "Expected closing </table> in copied HTML")
        XCTAssertTrue(
            copiedHTML.contains("<ol start=\"3\">") && copiedHTML.contains("<ol start=\"4\">"),
            "Ordered list broken around a fenced code block must close and resume numbering with <ol start=\"4\">: \(copiedHTML)"
        )
        XCTAssertTrue(
            copiedHTML.contains("<pre><code>echo &quot;ready&quot;</code></pre>"),
            "Expected escaped fenced <pre><code> block in copied HTML"
        )
        XCTAssertTrue(
            copiedHTML.contains("<a href=\"https://example.com/arch.png\">架构图</a>"),
            "External Markdown image must convert to a safe <a> link rather than an auto-loading <img>"
        )
        XCTAssertFalse(copiedHTML.contains("<img"), "Copied HTML must never embed remote <img> tracking tags")
        XCTAssertTrue(copiedHTML.contains("恶意"), "Unsafe link label text must remain preserved as plain text")
        XCTAssertFalse(
            copiedHTML.lowercased().contains("javascript:"),
            "Unsafe javascript: URL must be completely stripped from copied HTML"
        )
        XCTAssertEqual(
            copiedHTML.components(separatedBy: "<a ").count - 1,
            1,
            "Only the safe https://example.com/arch.png link may produce an <a> anchor tag"
        )
        let expectedBlockwiseHTML = Prose.html(
            Prose.parse(part1, finished: true) + Prose.parse(part2, finished: true)
        )
        XCTAssertEqual(
            copiedHTML,
            expectedBlockwiseHTML,
            "Copied .html must parse each text block independently and export a single Prose.html document"
        )
    }

    // MARK: - 1b. Cross-Search Unclosed Fence HTML Copy & Pre-Tool Finished Text Rendering

    func testCrossSearchUnclosedFenceCopyAndPreToolBlockFinishing() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        // Part A: Cross-search unclosed Swift fence in real NSWindow Copy Full Answer
        let boardName = "org.shion.tests.editorial-unclosed-fence.\(UUID().uuidString)"
        let board = NSPasteboard(name: NSPasteboard.Name(boardName))
        board.clearContents()
        defer {
            board.clearContents()
            board.releaseGlobally()
        }

        let answerID = "A-prose-unclosed-fence"
        let part1 = "```swift\nlet n = 48"
        let part2 = "**已查到**，周三。"

        let replayJSONL = try makeMultiBlockCopyReplayJSONL(
            answerID: answerID,
            part1: part1,
            part2: part2
        )
        let shion = try Shion.replay(replayJSONL, address: M2SampleFixtures.serverURL)
        defer { shion.stop() }
        let talk = try XCTUnwrap(shion.shown(in: .main))

        let view = ConversationView(shion: shion, talk: talk, deskStyle: .flatEditorialPaper)
            .environment(\.shionPasteboardName, boardName)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 920, height: 760),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let clicked = try await clickRealControl(identifiedBy: "shion.talk.copy.\(answerID)", in: window)
        XCTAssertTrue(clicked, "Expected to click real copy button for unclosed-fence multi-block answer")

        try await waitUntil(description: "Isolated NSPasteboard receives cross-search unclosed-fence copy") {
            board.string(forType: .string) != nil
        }

        let copiedPlain = try XCTUnwrap(board.string(forType: .string))
        XCTAssertEqual(
            copiedPlain,
            "```swift\nlet n = 48\n\n**已查到**，周三。",
            "Plain Markdown (.string) must preserve original Markdown text blocks across search"
        )

        let rawHTML = board.string(forType: .html)
            ?? board.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
        let copiedHTML = try XCTUnwrap(rawHTML)
        XCTAssertEqual(
            copiedHTML,
            "<meta charset=\"utf-8\"><pre><code>let n = 48</code></pre><p><strong>已查到</strong>，周三。</p>",
            "Second text block after search must render as a <p><strong> paragraph outside <pre><code> even when the first block had an unclosed fence"
        )

        // Part B: While answered.phase == .running, any text block followed by a search or subsequent block
        // is already complete (finished: true) and must neither hide trailing '[A' nor render an empty placeholder.
        func makeRunningSessionHeight(answerBlocks: [[String: Any]]) throws -> (blocks: [Block], height: CGFloat) {
            let summary: [String: Any] = [
                "type": "summary",
                "sessionId": "S-running-blocks",
                "title": "分块流式收尾核对",
                "activeBranchId": "B-running-blocks",
                "origin": "user",
                "modelId": "anthropic/claude-sonnet-4-6",
                "state": "running",
                "unread": false,
                "needsAction": false,
                "updatedAt": "2026-12-24T11:05:00Z"
            ]
            let frame: [String: Any] = [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "sub-running-blocks",
                    "n": 0,
                    "value": [
                        "type": "session",
                        "summary": summary,
                        "hasOlder": false,
                        "lines": [
                            [
                                "type": "input",
                                "inputId": "Q-run-1",
                                "phase": "running",
                                "at": "2026-12-24T11:04:55Z",
                                "text": "核对工具前文字与占位。"
                            ],
                            [
                                "type": "answer",
                                "answerId": "A-run-1",
                                "runId": "R-run-1",
                                "inputIds": ["Q-run-1"],
                                "modelId": "anthropic/claude-sonnet-4-6",
                                "phase": "running",
                                "at": "2026-12-24T11:05:00Z",
                                "blocks": answerBlocks
                            ]
                        ]
                    ]
                ]
            ]
            let subscribe: [String: Any] = [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "sub-running-blocks",
                    "scope": "session",
                    "sessionId": "S-running-blocks"
                ]
            ]
            let jsonl = try [subscribe, frame].map {
                String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self)
            }.joined(separator: "\n")

            let replayShion = try Shion.replay(jsonl, address: M2SampleFixtures.serverURL)
            defer { replayShion.stop() }
            let replayTalk = try XCTUnwrap(replayShion.shown(in: .main))
            let answerLine = try XCTUnwrap(replayTalk.lines.last)
            guard case .answered(let answered) = answerLine.content else {
                XCTFail("Expected answered line")
                return ([], 0)
            }

            let rowHost = NSHostingView(
                rootView: ConversationLineRow(
                    shion: replayShion,
                    talk: replayTalk,
                    line: answerLine,
                    deskStyle: .flatEditorialPaper
                )
                .frame(width: 560)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
            )
            rowHost.layoutSubtreeIfNeeded()
            return (answered.blocks, rowHost.fittingSize.height)
        }

        let runningSearchJSON: [String: Any] = [
            "type": "search",
            "id": "S-run",
            "fallbackText": "样例 A",
            "data": [
                "tool": "files",
                "query": "样例 A",
                "state": "running"
            ]
        ]

        // 1) Pre-tool text ending with unclosed `[A` on its second paragraph must NOT be held back once `S-run` arrives:
        let (twoBlockPreTool, preToolWithBracketHeight) = try makeRunningSessionHeight(answerBlocks: [
            ["type": "text", "id": "T-1", "text": "请先看样例\n\n[A"],
            runningSearchJSON
        ])
        let (_, preToolWithoutBracketHeight) = try makeRunningSessionHeight(answerBlocks: [
            ["type": "text", "id": "T-1", "text": "请先看样例"],
            runningSearchJSON
        ])
        XCTAssertFalse(
            ConversationLineRow.isGrowingTextBlock(at: 0, in: twoBlockPreTool, phase: .running),
            "Text block preceding a tool call is no longer growing even while answered.phase == .running"
        )
        XCTAssertGreaterThan(
            preToolWithBracketHeight,
            preToolWithoutBracketHeight + 18,
            "Pre-tool text ending with '[A' must immediately render its trailing '[A' paragraph instead of waiting for the whole answer to finish"
        )

        // 2) Only the trailing text block of a running answer is marked growing; empty pre-tool text renders no placeholder:
        let (threeBlocks, _) = try makeRunningSessionHeight(answerBlocks: [
            ["type": "text", "id": "T-1", "text": "请先看样例 [A"],
            runningSearchJSON,
            ["type": "text", "id": "T-2", "text": "续写 [B"]
        ])
        XCTAssertFalse(ConversationLineRow.isGrowingTextBlock(at: 0, in: threeBlocks, phase: .running))
        XCTAssertFalse(ConversationLineRow.isGrowingTextBlock(at: 1, in: threeBlocks, phase: .running))
        XCTAssertTrue(ConversationLineRow.isGrowingTextBlock(at: 2, in: threeBlocks, phase: .running))
        XCTAssertFalse(ConversationLineRow.isGrowingTextBlock(at: 2, in: threeBlocks, phase: .done))

        let (_, searchOnlyHeight) = try makeRunningSessionHeight(answerBlocks: [runningSearchJSON])
        let (_, emptyPreToolTextHeight) = try makeRunningSessionHeight(answerBlocks: [
            ["type": "text", "id": "T-empty-before", "text": ""],
            runningSearchJSON
        ])
        let (_, emptyTailTextHeight) = try makeRunningSessionHeight(answerBlocks: [
            runningSearchJSON,
            ["type": "text", "id": "T-empty-tail", "text": ""]
        ])
        XCTAssertLessThanOrEqual(
            abs(emptyPreToolTextHeight - searchOnlyHeight),
            2.0,
            "Empty text block before a tool call must not render a streaming placeholder"
        )
        XCTAssertGreaterThan(
            emptyTailTextHeight,
            searchOnlyHeight + 14.0,
            "Empty trailing text block that is actively growing must still render the streaming placeholder"
        )
    }

    // MARK: - 2. SwiftUIMath Bounds, CJK Normalization, Invalid TeX Fallback & @2x Window Streaming

    func testSwiftUIMathNormalizationAndBoundsForLatinCJKAndInvalidTeX() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        RemoteFetchGuardURLProtocol.reset()
        URLProtocol.registerClass(RemoteFetchGuardURLProtocol.self)
        defer {
            URLProtocol.unregisterClass(RemoteFetchGuardURLProtocol.self)
            RemoteFetchGuardURLProtocol.reset()
        }

        // Part A: Direct SwiftUIMath.Math.typographicBounds verification (@_spi(Textual))
        let inlineMathFont = Math.Font(name: .latinModern, size: 15.5)
        let displayMathFont = Math.Font(name: .latinModern, size: 18.0)

        let latinInlineBounds = Math.typographicBounds(
            for: "E = mc^2",
            fitting: .unspecified,
            font: inlineMathFont,
            style: .text
        )
        XCTAssertGreaterThan(latinInlineBounds.width, 24, "Latin inline math E = mc^2 must report positive width")
        XCTAssertGreaterThan(latinInlineBounds.ascent, 6, "Latin inline math E = mc^2 must report positive ascent")
        XCTAssertGreaterThan(latinInlineBounds.size.height, 8, "Latin inline math E = mc^2 must report positive height")

        let displayFractionBounds = Math.typographicBounds(
            for: "\\frac{TP}{N}",
            fitting: ProposedViewSize(width: 480, height: nil),
            font: displayMathFont,
            style: .display
        )
        XCTAssertGreaterThan(displayFractionBounds.width, 14)
        XCTAssertGreaterThan(
            displayFractionBounds.size.height,
            latinInlineBounds.size.height,
            "Display-style vertical fraction must be taller than single-line inline math"
        )

        let rhsOnlyBounds = Math.typographicBounds(
            for: "= 0.5",
            fitting: .unspecified,
            font: inlineMathFont,
            style: .text
        )
        let wrappedCJKBounds = Math.typographicBounds(
            for: "\\text{准确率} = 0.5",
            fitting: .unspecified,
            font: inlineMathFont,
            style: .text
        )
        XCTAssertGreaterThan(
            wrappedCJKBounds.width,
            rhsOnlyBounds.width + 20,
            "CJK wrapped in \\text{准确率} must measure real CoreText fallback glyph width"
        )
        XCTAssertGreaterThan(wrappedCJKBounds.size.height, 8)

        XCTAssertEqual(
            EditorialMathSupport.normalizeTeX("准确率 = \\frac{TP}{N}"),
            "\\text{准确率} = \\frac{TP}{N}"
        )
        XCTAssertEqual(
            EditorialMathSupport.normalizeTeX("\\text{准确率} = \\boldsymbol{x} + \\dfrac{1}{2}"),
            "\\text{准确率} = \\bm{x} + \\frac{1}{2}"
        )

        let unnormalizedBareCJKBounds = Math.typographicBounds(
            for: "准确率",
            fitting: .unspecified,
            font: inlineMathFont,
            style: .text
        )
        let normalizedBareCJKBounds = Math.typographicBounds(
            for: "\\text{准确率}",
            fitting: .unspecified,
            font: inlineMathFont,
            style: .text
        )
        XCTAssertEqual(
            unnormalizedBareCJKBounds.width,
            0,
            "Raw SwiftUIMath skips bare CJK outside \\text{}, confirming why ShionUI normalizes bare CJK runs"
        )
        XCTAssertGreaterThan(normalizedBareCJKBounds.width, 24)

        for invalidTeX in ["\\invalidmacro{", "x = \\fr", "\\frac{1}{", "\\left( x"] {
            let badBounds = Math.typographicBounds(
                for: invalidTeX,
                fitting: .unspecified,
                font: inlineMathFont,
                style: .text
            )
            XCTAssertEqual(
                badBounds.size,
                .zero,
                "Invalid or unclosed TeX '\(invalidTeX)' must return .zero typographicBounds without crashing"
            )
        }

        // Part B: Falsifiable intrinsic-layout checks on EditorialMarkdownView for bare CJK math & invalid TeX fallback
        let bareCJKView = NSHostingView(
            rootView: EditorialMarkdownView("$准确率 = \\frac{TP}{N}$")
                .fixedSize()
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        let strippedCJKView = NSHostingView(
            rootView: EditorialMarkdownView("$= \\frac{TP}{N}$")
                .fixedSize()
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        bareCJKView.layoutSubtreeIfNeeded()
        strippedCJKView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            bareCJKView.fittingSize.width,
            strippedCJKView.fittingSize.width + 18,
            "EditorialMarkdownView must preserve and render bare CJK in '$准确率 = \\frac{TP}{N}$' rather than dropping '准确率'"
        )
        XCTAssertGreaterThan(bareCJKView.fittingSize.height, 14)

        // Accented atoms with subscripts (\hat{y}_i = \hat{\beta}_0 + \hat{\beta}_1 x_i) in inline (@1x & @2x) & display math,
        // plus 4-column CJK table cell wrapping before horizontal scroll:
        let inlineHatWithSubs = NSHostingView(
            rootView: EditorialMarkdownView("$\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i$")
                .fixedSize()
                .environment(\.displayScale, 1.0)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        let inlineHatWithoutSubs = NSHostingView(
            rootView: EditorialMarkdownView("$\\hat{y} = \\hat{\\beta} + \\hat{\\beta} x$")
                .fixedSize()
                .environment(\.displayScale, 1.0)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        inlineHatWithSubs.layoutSubtreeIfNeeded()
        inlineHatWithoutSubs.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            inlineHatWithSubs.fittingSize.width,
            inlineHatWithoutSubs.fittingSize.width + 10,
            "Inline accented equation '\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i' at @1x must retain subscript width"
        )

        let fourColumnCJKTable = """
        | 阶段 | 负责模块与范围 | 关键验收条件 | 失败回退处理 |
        |---|---|---|---|
        | 第一阶段 | 本地钥匙串、会话连接与离线重连缓冲 | 断网两秒内静默不抖动，恢复后自动补发待发队列 | 保留原草稿并平实说明具体原因 |
        | 第二阶段 | 正文排版树、数学公式与双格式整条复制 | 四列中文表格优先在窗口内折行，放不下才横向滚动 | 坏公式回退为可复制的等宽原文 |
        """
        let tableAt420 = NSHostingView(
            rootView: EditorialMarkdownView(fourColumnCJKTable)
                .frame(width: 420)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        let tableAt860 = NSHostingView(
            rootView: EditorialMarkdownView(fourColumnCJKTable)
                .frame(width: 860)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        tableAt420.layoutSubtreeIfNeeded()
        tableAt860.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            tableAt420.fittingSize.height,
            tableAt860.fittingSize.height + 16,
            "4-column CJK table at 420pt (>= 4*68+3) must wrap cells vertically instead of staying single-line inside a horizontal ScrollView"
        )

        // Real NSWindow ink verification for display `\hat{y}_i = \hat{\beta}_0 + \hat{\beta}_1 x_i` vs stripped subscripts
        func measureDisplayEquationInk(_ equation: String) async throws -> Int {
            let p = RebornPalette(.light)
            let eqView = VStack(alignment: .leading, spacing: 0) {
                EditorialMarkdownView("$$\n\(equation)\n$$", finished: true)
                    .frame(width: 360, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(p.paper)
            .environment(\.colorScheme, .light)

            let (eqWin, eqHost) = try await makeMountedWindow(
                rootView: eqView,
                size: NSSize(width: 420, height: 180),
                scheme: .light
            )
            defer {
                eqWin.orderOut(nil)
                eqWin.close()
            }
            eqHost.layoutSubtreeIfNeeded()
            eqWin.displayIfNeeded()
            let shot = try await WindowPicture.capture(window: eqWin)
            return try WindowPicture.countContrastingInkPixels(
                in: shot,
                window: eqWin,
                rectInWindow: NSRect(x: 12, y: 12, width: eqWin.frame.width - 24, height: eqWin.frame.height - 24)
            )
        }

        let displayHatWithSubsInk = try await measureDisplayEquationInk("\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i")
        let displayHatWithoutSubsInk = try await measureDisplayEquationInk("\\hat{y} = \\hat{\\beta} + \\hat{\\beta} x")
        XCTAssertGreaterThan(displayHatWithSubsInk, 120)
        XCTAssertGreaterThan(
            displayHatWithSubsInk,
            displayHatWithoutSubsInk + 20,
            "Display '\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i' must render real subscript ink pixels (got \(displayHatWithSubsInk) vs \(displayHatWithoutSubsInk))"
        )

        let invalidInlineHost = NSHostingView(
            rootView: EditorialMarkdownView("$\\invalidmacro{$")
                .fixedSize()
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        let citeWithLiteralHost = NSHostingView(
            rootView: EditorialMarkdownView("研究结论[^a]。", finished: true, cites: ["a"])
                .fixedSize()
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        let citePlainWithoutMarkHost = NSHostingView(
            rootView: EditorialMarkdownView("研究结论。", finished: true)
                .fixedSize()
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        citeWithLiteralHost.layoutSubtreeIfNeeded()
        citePlainWithoutMarkHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            citeWithLiteralHost.fittingSize.width,
            citePlainWithoutMarkHost.fittingSize.width + 12,
            "Prose.Inline.cite must preserve literal '[^a]' ink until full citation badges land"
        )
        let invalidDisplayHost = NSHostingView(
            rootView: EditorialMarkdownView("$$\n\\invalidmacro{\n$$")
                .frame(width: 420)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
        )
        invalidInlineHost.layoutSubtreeIfNeeded()
        invalidDisplayHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            invalidInlineHost.fittingSize.width,
            30,
            "Invalid inline TeX must fall back to legible raw text instead of collapsing to 0pt Math()"
        )
        XCTAssertGreaterThan(invalidInlineHost.fittingSize.height, 14)
        XCTAssertGreaterThan(
            invalidDisplayHost.fittingSize.height,
            16,
            "Invalid display TeX must fall back to legible raw text with positive height"
        )

        // Part C: Mount comprehensive EditorialMarkdownView in a real @2x NSWindow across Light & Dark appearances
        let richEditorialSample = """
        ### 排版与公式综合核对

        行内公式 $E = mc^2$、显式文本 $\\text{准确率} = 0.5$、裸汉字公式 $准确率 = \\frac{TP}{N}$，以及坏公式回退 $\\invalidmacro{$。

        | 模型 | 价格 |
        |---|--:|
        | 甲 | $3 |

        - [x] 已完成
        - [ ] 待核对

        1. 外层步骤
           - 内层代码核对：
             ```swift
             let threshold = 0.95
             ```
           - 内层补充说明

        $$
        \\sum_{k=1}^{n} k = \\frac{n(n+1)}{2}
        $$

        $$
        \\invalidmacro{
        $$

        外部示意图 ![示意图](https://example.com/diagram.png) 与不安全链接 [本地](file:///etc/hosts) / [无主机](https:/settings) / [安全链接](https://example.com/docs)。
        """

        var openedURLs: [URL] = []
        for scheme in [ColorScheme.light, .dark] {
            let palette = RebornPalette(scheme)
            let canvas = VStack(alignment: .leading, spacing: 0) {
                EditorialMarkdownView(richEditorialSample, finished: true)
                    .frame(width: 640, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.paper)
            .environment(\.colorScheme, scheme)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.openURL, OpenURLAction { url in
                openedURLs.append(url)
                return .discarded
            })

            let (window, host) = try await makeMountedWindow(
                rootView: canvas,
                size: NSSize(width: 720, height: 780),
                scheme: scheme
            )
            defer {
                window.orderOut(nil)
                window.close()
            }

            if let screenScale = (window.screen ?? NSScreen.main)?.backingScaleFactor, screenScale >= 2.0 {
                XCTAssertEqual(
                    window.backingScaleFactor,
                    2.0,
                    "Expected real @2x HiDPI NSWindow on Retina / staged virtual display"
                )
            }

            let intrinsicProbe = NSHostingView(
                rootView: EditorialMarkdownView(richEditorialSample, finished: true)
                    .frame(width: 640)
                    .environment(\.colorScheme, scheme)
                    .environment(\.shionLanguage, .zhHans)
                    .environment(\.shionLanguageOverride, .zhHans)
            )
            intrinsicProbe.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(
                intrinsicProbe.fittingSize.height,
                320,
                "Rich EditorialMarkdownView (\(scheme)) must lay out to substantial positive height"
            )

            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let captured = try await WindowPicture.capture(window: window)
            if window.backingScaleFactor >= 2.0 {
                XCTAssertGreaterThanOrEqual(
                    captured.width,
                    Int((window.frame.width * 2.0).rounded()) - 16,
                    "WindowServer capture must render at @2x pixel width"
                )
            }

            let metrics = try WindowPicture.analyze(
                captured,
                windowFrame: window.frame,
                captureRegion: window.frame,
                hasSidebar: false
            )
            XCTAssertGreaterThan(
                metrics.luminanceStdDev,
                0.02,
                "EditorialMarkdownView (\(scheme)) window capture must exhibit real glyph contrast"
            )
            if scheme == .dark {
                XCTAssertLessThan(metrics.meanLuminance, 0.48, "Dark editorial canvas mean luminance too bright")
            } else {
                XCTAssertGreaterThan(metrics.meanLuminance, 0.48, "Light editorial canvas mean luminance too dim")
            }

            let inkPixels = try WindowPicture.countContrastingInkPixels(
                in: captured,
                window: window,
                rectInWindow: NSRect(x: 16, y: 16, width: window.frame.width - 32, height: window.frame.height - 32)
            )
            XCTAssertGreaterThan(
                inkPixels,
                600,
                "EditorialMarkdownView (\(scheme)) must render visible contrasting ink pixels (got \(inkPixels))"
            )
        }

        XCTAssertTrue(
            openedURLs.isEmpty,
            "Mounting EditorialMarkdownView must never auto-open external or unsafe URLs"
        )
        XCTAssertTrue(
            RemoteFetchGuardURLProtocol.requestedURLs.isEmpty,
            "F6 violation: EditorialMarkdownView must never issue remote HTTP/HTTPS image fetches (saw \(RemoteFetchGuardURLProtocol.requestedURLs))"
        )

        // Part D: Live NSHostingView streaming transitions (finished: false -> finished: true)
        func makeStreamingCanvas(_ markdown: String, finished: Bool) -> some View {
            let palette = RebornPalette(.light)
            return VStack(alignment: .leading, spacing: 0) {
                EditorialMarkdownView(markdown, finished: finished)
                    .frame(width: 620, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.paper)
            .environment(\.colorScheme, .light)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
        }

        let unclosedDisplayMathSample = "推导尚未收尾：\n\n$$\nx = \\fr"
        let unclosedStreamingLinkSample = "请先参考 [未完链接](https://exam"

        let (streamWindow, streamHost) = try await makeMountedWindow(
            rootView: makeStreamingCanvas(unclosedDisplayMathSample, finished: false),
            size: NSSize(width: 680, height: 640),
            scheme: .light
        )
        defer {
            streamWindow.orderOut(nil)
            streamWindow.close()
        }

        // Explicitly exercise the two required unclosed streaming states (finished: false -> finished: true)
        for partialSample in [unclosedDisplayMathSample, unclosedStreamingLinkSample] {
            for isFinished in [false, true] {
                streamHost.rootView = makeStreamingCanvas(partialSample, finished: isFinished)
                streamHost.layoutSubtreeIfNeeded()
                streamWindow.displayIfNeeded()
                try await WindowPicture.settle(0.05)

                let probe = NSHostingView(
                    rootView: EditorialMarkdownView(partialSample, finished: isFinished)
                        .frame(width: 620)
                        .environment(\.shionLanguage, .zhHans)
                        .environment(\.shionLanguageOverride, .zhHans)
                )
                probe.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(
                    probe.fittingSize.height,
                    14,
                    "Streaming sample '\(partialSample)' (finished: \(isFinished)) must lay out with positive height"
                )
            }
        }

        // Step character-by-character through the rich multi-construct sample in the live NSHostingView
        let streamingCharacters = Array(richEditorialSample)
        XCTAssertGreaterThan(streamingCharacters.count, 150)

        for count in 1...streamingCharacters.count {
            let prefix = String(streamingCharacters[..<count])
            streamHost.rootView = makeStreamingCanvas(prefix, finished: false)
            streamHost.layoutSubtreeIfNeeded()
            if count % 45 == 0 {
                streamWindow.displayIfNeeded()
                try await WindowPicture.settle(0.02)
            }
        }

        // Final transition from finished: false -> finished: true
        streamHost.rootView = makeStreamingCanvas(richEditorialSample, finished: true)
        streamHost.layoutSubtreeIfNeeded()
        streamWindow.displayIfNeeded()
        try await WindowPicture.settle(0.15)

        let finalCaptured = try await WindowPicture.capture(window: streamWindow)
        let finalInkPixels = try WindowPicture.countContrastingInkPixels(
            in: finalCaptured,
            window: streamWindow,
            rectInWindow: NSRect(
                x: 16,
                y: 16,
                width: streamWindow.frame.width - 32,
                height: streamWindow.frame.height - 32
            )
        )
        XCTAssertGreaterThan(
            finalInkPixels,
            400,
            "Completed streaming EditorialMarkdownView must render non-blank ink after finished: false -> true transition"
        )
        XCTAssertTrue(
            RemoteFetchGuardURLProtocol.requestedURLs.isEmpty,
            "Streaming EditorialMarkdownView must never fetch external images at any partial or completed step"
        )
    }
}
#endif
