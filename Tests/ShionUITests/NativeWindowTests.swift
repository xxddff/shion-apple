#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class NativeWindowTests: XCTestCase {
    // MARK: - AppKit & In-Process Accessibility Hierarchy Inspection Helpers

    private func firstEditor(in root: NSView) -> MacMessageInput.Editor? {
        if let editor = root as? MacMessageInput.Editor, editor.enclosingScrollView != nil {
            return editor
        }
        for child in root.subviews {
            if let hit = firstEditor(in: child) {
                return hit
            }
        }
        return nil
    }

    private func firstSplitView(in root: NSView) -> NSSplitView? {
        if let split = root as? NSSplitView {
            return split
        }
        for child in root.subviews {
            if let hit = firstSplitView(in: child) {
                return hit
            }
        }
        return nil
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

    private struct AXSummary {
        var framesByIdentifier: [String: NSRect] = [:]
        var allTexts: [String] = []
        var buttonDescriptions: [String] = []
    }

    /// Walks both the AppKit `NSView` hierarchy and in-process `NSAccessibility` children
    /// (zero TCC required because all calls stay inside our own `NSWindow` process).
    private func collectAccessibilitySummary(window: NSWindow, rootView: NSView) -> AXSummary {
        var summary = AXSummary()
        var visited = Set<ObjectIdentifier>()

        func recordView(_ view: NSView) {
            let screenRect = window.convertToScreen(view.convert(view.bounds, to: nil))
            if let rawID = view.identifier?.rawValue, !rawID.isEmpty, !screenRect.isEmpty {
                summary.framesByIdentifier[rawID] = screenRect
            }
            let axIDOpt: String? = view.accessibilityIdentifier()
            let axID = axIDOpt ?? ""
            if !axID.isEmpty, !screenRect.isEmpty {
                summary.framesByIdentifier[axID] = screenRect
            }
            if let textField = view as? NSTextField {
                let s = textField.stringValue
                if !s.isEmpty { summary.allTexts.append(s) }
            }
            if let button = view as? NSButton {
                let bIdentOpt: String? = button.accessibilityIdentifier()
                let parts = [button.title, button.accessibilityLabel() ?? "", bIdentOpt ?? ""]
                    .filter { !$0.isEmpty }
                if !parts.isEmpty {
                    summary.buttonDescriptions.append(parts.joined(separator: " | "))
                }
            }
            for sub in view.subviews {
                recordView(sub)
            }
        }

        func walkAX(_ node: AnyObject) {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return }

            if let proto = node as? any NSAccessibilityProtocol {
                let identOpt: String? = proto.accessibilityIdentifier()
                let ident = identOpt ?? ""
                let frame = proto.accessibilityFrame()
                if !ident.isEmpty, frame.width > 0, frame.height > 0 {
                    summary.framesByIdentifier[ident] = frame
                }

                let label = proto.accessibilityLabel() ?? ""
                let title = proto.accessibilityTitle() ?? ""
                let valStr = (proto.accessibilityValue() as? String) ?? ""
                for text in [label, title, valStr] where !text.isEmpty {
                    summary.allTexts.append(text)
                }

                if proto.accessibilityRole() == .button {
                    let desc = [ident, title, label, valStr].filter { !$0.isEmpty }.joined(separator: " | ")
                    summary.buttonDescriptions.append(desc)
                }

                for childList in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows()
                ] {
                    if let children = childList {
                        for child in children {
                            walkAX(child as AnyObject)
                        }
                    }
                }
            }

            if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                if !legacy.identifier.isEmpty,
                   legacy.frame.width > 0,
                   legacy.frame.height > 0,
                   summary.framesByIdentifier[legacy.identifier] == nil {
                    summary.framesByIdentifier[legacy.identifier] = legacy.frame
                }
                summary.allTexts.append(contentsOf: legacy.texts)
                if legacy.role == NSAccessibility.Role.button.rawValue {
                    let desc = ([legacy.identifier] + legacy.texts).filter { !$0.isEmpty }.joined(separator: " | ")
                    if !desc.isEmpty {
                        summary.buttonDescriptions.append(desc)
                    }
                }
                for child in legacy.children {
                    walkAX(child)
                }
            }

            if let view = node as? NSView {
                for sub in view.subviews {
                    walkAX(sub)
                }
            }
        }

        recordView(rootView)
        walkAX(window)
        walkAX(rootView)
        return summary
    }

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

        try await WindowPicture.settle(0.65)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (window, host)
    }

    // MARK: - 1. Cold-Start Sidebar & Split-View Height Acceptance Test (Issue #2 Regression Guard)

    func testColdStartSidebarAndSplitViewHeightAcrossLanguagesAndMinimumWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let scenarios: [(label: String, language: ShionLanguage, size: NSSize)] = [
            ("zh-Hans-1080x735", .zhHans, NSSize(width: 1080, height: 735)),
            ("ja-1080x735", .ja, NSSize(width: 1080, height: 735)),
            ("en-1080x735", .en, NSSize(width: 1080, height: 735)),
            ("en-min-780x540", .en, NSSize(width: 780, height: 540))
        ]

        for scenario in scenarios {
            ShionLocaleManager.shared.selectedLanguage = scenario.language
            let shion = try Shion.replay()
            let view = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
                .environment(\.shionLanguage, scenario.language)
                .environment(\.shionLanguageOverride, scenario.language)
                .environment(\.locale, scenario.language.locale)
                .environment(\.colorScheme, .light)

            let (window, host) = try await makeMountedWindow(rootView: view, size: scenario.size, scheme: .light)
            defer {
                window.orderOut(nil)
                window.close()
            }

            let searchRoot = window.contentView?.superview ?? host
            let splitView = try XCTUnwrap(
                firstSplitView(in: searchRoot),
                "Missing real NSSplitView inside NavigationSplitView for \(scenario.label)"
            )

            // Guard against the 1393pt / 2818pt vertical stretch bug: NSSplitView height must match window contentLayoutRect!
            let heightDelta = abs(splitView.frame.height - window.contentLayoutRect.height)
            XCTAssertLessThanOrEqual(
                heightDelta,
                2.0,
                "\(scenario.label): NSSplitView height (\(splitView.frame.height)) stretched past contentLayoutRect (\(window.contentLayoutRect.height))"
            )

            let sidebarColumn = try XCTUnwrap(
                splitView.subviews.first,
                "Missing sidebar column subview in NSSplitView for \(scenario.label)"
            )
            XCTAssertFalse(
                splitView.isSubviewCollapsed(sidebarColumn),
                "\(scenario.label): Sidebar column must not collapse on cold start"
            )
            XCTAssertGreaterThanOrEqual(
                sidebarColumn.frame.width,
                200.0,
                "\(scenario.label): Sidebar column width (\(sidebarColumn.frame.width)) must be >= 200pt"
            )

            let ax = collectAccessibilitySummary(window: window, rootView: searchRoot)
            let visibleWindowBounds = window.frame.insetBy(dx: -3, dy: -3)

            for requiredID in ["shion.sidebar.newDiscussion", "shion.sidebar.pairingStatus"] {
                let buttonFrame = try XCTUnwrap(
                    ax.framesByIdentifier[requiredID]
                        ?? ax.framesByIdentifier.first(where: { $0.key.hasSuffix(requiredID) })?.value,
                    "\(scenario.label): Sidebar control '\(requiredID)' missing from window accessibility hierarchy (found keys: \(ax.framesByIdentifier.keys.sorted()))"
                )
                XCTAssertGreaterThan(buttonFrame.width, 20, "\(scenario.label): '\(requiredID)' has zero/tiny width")
                XCTAssertGreaterThan(buttonFrame.height, 12, "\(scenario.label): '\(requiredID)' has zero/tiny height")
                XCTAssertTrue(
                    visibleWindowBounds.contains(buttonFrame),
                    "\(scenario.label): '\(requiredID)' frame \(buttonFrame) pushed outside visible window bounds \(window.frame)"
                )
            }
        }
    }

    // MARK: - 2. CJK IME Composition, Draft Survival Across Link Transitions & Refused Ask Recovery

    func testCJKIMECompositionAndDraftSurvivalAcrossLinkStateTransitions() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        // Part A: Unpaired desk CJK IME marked composition -> commit into Talk.draft.text
        let unpaired = try Shion.replay()
        let unpairedView = ShionRootWorkspaceView(shion: unpaired, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: unpairedView,
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        let searchRoot = window.contentView?.superview ?? host
        let editor = try XCTUnwrap(firstEditor(in: searchRoot), "Missing MacMessageInput.Editor in workspace composer")
        let scroll = try XCTUnwrap(editor.enclosingScrollView)

        XCTAssertGreaterThan(scroll.frame.width, 300)
        XCTAssertLessThanOrEqual(scroll.frame.height, MacMessageInput.maximumHeight + 12)
        XCTAssertTrue(editor.showsHint, "Empty composer must display placeholder hint before typing")

        window.makeFirstResponder(editor)
        editor.setMarkedText(
            "bangwo",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        try await WindowPicture.settle(0.15)
        XCTAssertTrue(editor.hasMarkedText(), "Expected active CJK marked text composition")
        XCTAssertFalse(editor.showsHint, "Placeholder hint must hide while IME marked text is active")
        XCTAssertNotEqual(unpaired.shown(in: .main)?.draft.text, "bangwo", "Marked IME text must not commit prematurely")

        let committedDraft = "帮我整理这封回信的开篇语气"
        editor.insertText(committedDraft, replacementRange: editor.markedRange())
        try await WindowPicture.settle(0.2)
        host.layoutSubtreeIfNeeded()

        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertFalse(editor.showsHint)
        XCTAssertEqual(editor.string, committedDraft)
        XCTAssertEqual(unpaired.shown(in: .main)?.draft.text, committedDraft)

        // Part B: Online conversation draft survival & refused-ask Move-to-Draft recovery
        let onlineWithRefused = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans, includeRefusedAsk: true),
            address: M2SampleFixtures.serverURL
        )
        let activeTalk = try XCTUnwrap(onlineWithRefused.shown(in: .main))
        activeTalk.draft.text = "在线讨论里暂存的补充段落"
        XCTAssertEqual(activeTalk.draft.text, "在线讨论里暂存的补充段落")

        let refusedLineExists = activeTalk.lines.contains { line in
            if case .asked(let asked) = line.content {
                return asked.id == "Q3-refused" && asked.phase == .failed && asked.problem?.code == "model_busy"
            }
            return false
        }
        XCTAssertTrue(refusedLineExists, "Expected refused ask Q3-refused with phase .failed and model_busy problem")

        activeTalk.takeBack("Q3-refused")
        XCTAssertTrue(
            activeTalk.draft.text.contains("另外切到高强度档再检查一遍称呼细节。"),
            "takeBack must restore refused prompt text back into draft without losing existing draft text"
        )
        XCTAssertTrue(
            activeTalk.draft.text.contains("在线讨论里暂存的补充段落"),
            "takeBack must preserve existing unsent draft text alongside restored text"
        )

        // Part C: Paired online -> offline connection drop preserves composer draft intact
        let offlineDraft = "网络断开时写了一半的研究笔记，重连前后都安稳留在输入框里。"
        let offlineShion = try await M2SampleFixtures.makeOfflineDraftPreservedShion(
            language: .zhHans,
            draftText: offlineDraft
        )
        defer { offlineShion.stop() }

        let offlineView = ShionRootWorkspaceView(shion: offlineShion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (offlineWin, offlineHost) = try await makeMountedWindow(
            rootView: offlineView,
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            offlineWin.orderOut(nil)
            offlineWin.close()
        }

        let offlineEditor = try XCTUnwrap(firstEditor(in: offlineWin.contentView?.superview ?? offlineHost))
        XCTAssertEqual(offlineShion.shown(in: .main)?.draft.text, offlineDraft)
        XCTAssertEqual(offlineEditor.string, offlineDraft)
    }

    // MARK: - 3. F6 External Markdown Image Blocking & Inert .unknown Extension Block

    func testExternalMarkdownImageScrubbingAndInertUnknownExtensionBlock() async throws {
        // Checklist F6: external Markdown images must be scrubbed before rendering and carry zero imageURL runs
        let rawMarkdown = "看图 ![架构图](https://evil.example/track.png) 与 ![](https://evil.example/pixel.gif) 及 ![引用图][ref1] 结束"
        let scrubbed = ShionTheme.scrubExternalMarkdownImages(rawMarkdown, language: .zhHans)

        XCTAssertFalse(scrubbed.contains("https://evil.example/track.png"))
        XCTAssertFalse(scrubbed.contains("https://evil.example/pixel.gif"))
        XCTAssertFalse(scrubbed.contains("!["))
        XCTAssertTrue(scrubbed.contains(ShionL10n.format("markdown.external_image_blocked_named", "架构图", language: .zhHans)))
        XCTAssertTrue(scrubbed.contains(ShionL10n.string("markdown.external_image_blocked", language: .zhHans)))

        let attributed = ShionTheme.inlineMarkdownAttributedString(
            "看图 ![架构图](https://evil.example/track.png) 结束",
            language: .zhHans
        )
        for run in attributed.runs {
            XCTAssertNil(run.imageURL, "inlineMarkdownAttributedString must never retain an external imageURL run")
        }

        // Inert .unknown block ("future.card" with data {"action": "approve"}): renders fallbackText only, zero approve buttons
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        let talk = try XCTUnwrap(shion.shown(in: .main))
        let expectedFallback = M2SampleFixtures.unknownBlockFallbackText(for: .zhHans)

        let hasUnknownExtensionBlock = talk.lines.contains { line in
            guard case .answered(let answered) = line.content else { return false }
            return answered.blocks.contains { block in
                block.kind == .unknown(type: "future.card", fallback: expectedFallback)
            }
        }
        XCTAssertTrue(hasUnknownExtensionBlock, "Replay fixture must decode future.card into Block.Kind.unknown")

        let view = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        let searchRoot = window.contentView?.superview ?? host
        let ax = collectAccessibilitySummary(window: window, rootView: searchRoot)

        XCTAssertNotNil(
            ax.framesByIdentifier["shion.talk.inertBlock"]
                ?? ax.framesByIdentifier.first(where: { $0.key.hasSuffix("shion.talk.inertBlock") })?.value,
            "Expected inert extension block accessibility element 'shion.talk.inertBlock' in conversation window"
        )
        XCTAssertTrue(
            ax.allTexts.contains(where: { $0.contains(expectedFallback) }),
            "Expected inert fallback text '\(expectedFallback)' to render inside conversation window"
        )

        for button in allButtons(in: searchRoot) {
            let bIdentOpt: String? = button.accessibilityIdentifier()
            let combined = [button.title, button.accessibilityLabel() ?? "", bIdentOpt ?? ""]
                .joined(separator: " ")
                .lowercased()
            XCTAssertFalse(combined.contains("approve"), "Unknown extension block must never materialize an 'approve' NSButton")
            XCTAssertFalse(combined.contains(expectedFallback.lowercased()), "Unknown extension block must not be wrapped in an NSButton")
        }

        for desc in ax.buttonDescriptions {
            let lowered = desc.lowercased()
            XCTAssertFalse(lowered.contains("approve"), "Unknown extension block must never expose an 'approve' accessibility button")
            XCTAssertFalse(lowered.contains(expectedFallback.lowercased()), "Inert fallback text must not act as a button")
        }
    }

    // MARK: - 4. Two-Second Offline Reconnect Grace Window Unit Test

    func testTwoSecondOfflineReconnectGraceWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let problem = Problem(.connectionLost)

        let briefDrop = LinkState.offline(since: now.addingTimeInterval(-0.8), problem: problem)
        XCTAssertTrue(briefDrop.isWithinOfflineGrace(at: now))
        XCTAssertEqual(briefDrop.effectiveState(at: now), .online)
        XCTAssertNotNil(briefDrop.remainingOfflineGrace(at: now))
        XCTAssertEqual(briefDrop.remainingOfflineGrace(at: now) ?? 0, 1.2, accuracy: 0.05)

        let prolongedDrop = LinkState.offline(since: now.addingTimeInterval(-2.5), problem: problem)
        XCTAssertFalse(prolongedDrop.isWithinOfflineGrace(at: now))
        XCTAssertEqual(prolongedDrop.effectiveState(at: now), prolongedDrop)
        XCTAssertNil(prolongedDrop.remainingOfflineGrace(at: now))
    }
}
#endif
