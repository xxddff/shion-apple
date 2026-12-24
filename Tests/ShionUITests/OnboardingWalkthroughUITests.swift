#if os(macOS)
import AppKit
import ShionProtocol
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
final class OnboardingWalkthroughUITests: XCTestCase {
    private static var syntheticEventCounter: Int = 500

    // MARK: - Real-Window & AppKit Hierarchy Helpers

    private func makeMountedWindow<Content: View>(
        rootView: Content,
        size: NSSize,
        scheme: ColorScheme = .light,
        settleSeconds: Double = 0.55
    ) async throws -> (window: NSWindow, host: NSHostingView<Content>) {
        WindowPicture.activateApp()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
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

        try await WindowPicture.settle(settleSeconds)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (window, host)
    }

    private func waitUntil(
        timeout: TimeInterval = 4.5,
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

    private func allTextFields(in root: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        if let field = root as? NSTextField {
            found.append(field)
        }
        for child in root.subviews {
            found.append(contentsOf: allTextFields(in: child))
        }
        return found
    }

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

    private struct WindowSnapshotSummary {
        var probeWindowFrames: [String: NSRect] = [:]
        var axWindowFrames: [String: NSRect] = [:]
        var allTexts: [String] = []
        var toolTipsByProbe: [String: String] = [:]

        func windowFrame(for id: String) -> NSRect? {
            probeWindowFrames[id]
                ?? axWindowFrames[id]
                ?? axWindowFrames.first(where: { $0.key.hasSuffix(id) })?.value
        }
    }

    private func collectWindowSummary(window: NSWindow) -> WindowSnapshotSummary {
        var summary = WindowSnapshotSummary()
        guard let rootView = window.contentView?.superview ?? window.contentView else {
            return summary
        }
        var visited = Set<ObjectIdentifier>()

        func recordView(_ view: NSView) {
            let winRect = view.convert(view.bounds, to: nil)
            #if DEBUG
            if let probe = view as? ShionDebugFrameProbeNSView,
               !probe.probeID.isEmpty,
               !view.isHiddenOrHasHiddenAncestor,
               !winRect.isEmpty {
                summary.probeWindowFrames[probe.probeID] = winRect
                var cursor: NSView? = view.superview
                while let ancestor = cursor {
                    if let tip = ancestor.toolTip, !tip.isEmpty {
                        summary.toolTipsByProbe[probe.probeID] = tip
                        break
                    }
                    cursor = ancestor.superview
                }
            }
            #endif
            let axID = view.accessibilityIdentifier()
            if !axID.isEmpty, !winRect.isEmpty {
                summary.axWindowFrames[axID] = winRect
            }
            if let tf = view as? NSTextField, !tf.isHiddenOrHasHiddenAncestor {
                if !tf.stringValue.isEmpty {
                    summary.allTexts.append(tf.stringValue)
                }
            }
            if let btn = view as? NSButton, !btn.isHiddenOrHasHiddenAncestor {
                if !btn.title.isEmpty {
                    summary.allTexts.append(btn.title)
                }
                if let label = btn.accessibilityLabel(), !label.isEmpty {
                    summary.allTexts.append(label)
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
                let ident = proto.accessibilityIdentifier() ?? ""
                let frame = proto.accessibilityFrame()
                if !ident.isEmpty, frame.width > 0, frame.height > 0 {
                    summary.axWindowFrames[ident] = window.convertFromScreen(frame)
                }
                for text in [
                    proto.accessibilityLabel() ?? "",
                    proto.accessibilityTitle() ?? "",
                    (proto.accessibilityValue() as? String) ?? "",
                    proto.accessibilityHelp() ?? ""
                ] where !text.isEmpty {
                    summary.allTexts.append(text)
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
                   summary.axWindowFrames[legacy.identifier] == nil {
                    summary.axWindowFrames[legacy.identifier] = window.convertFromScreen(legacy.frame)
                }
                summary.allTexts.append(contentsOf: legacy.texts)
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

    private func matchesID(_ candidate: String?, targetID: String) -> Bool {
        guard let candidate, !candidate.isEmpty else { return false }
        return candidate == targetID || candidate.hasSuffix(targetID)
    }

    private func clickRealControl(
        identifiedBy targetID: String,
        localizedTitle: String? = nil,
        in window: NSWindow
    ) async throws -> Bool {
        guard let searchRoot = window.contentView?.superview ?? window.contentView else {
            return false
        }

        if !window.isKeyWindow {
            window.makeKey()
            try await WindowPicture.settle(0.08)
        }

        for button in allButtons(in: searchRoot) where button.isEnabled && !button.isHiddenOrHasHiddenAncestor {
            let titleMatch = if let localizedTitle, !localizedTitle.isEmpty {
                button.title == localizedTitle
                    || button.attributedTitle.string == localizedTitle
                    || button.accessibilityLabel() == localizedTitle
            } else {
                false
            }
            if matchesID(button.identifier?.rawValue, targetID: targetID)
                || matchesID(button.accessibilityIdentifier(), targetID: targetID)
                || titleMatch {
                button.performClick(nil)
                try await WindowPicture.settle(0.18)
                return true
            }
        }

        #if DEBUG
        func findProbe(in view: NSView) -> ShionDebugFrameProbeNSView? {
            if let probe = view as? ShionDebugFrameProbeNSView,
               probe.probeID == targetID,
               probe.window === window,
               !probe.isHiddenOrHasHiddenAncestor,
               probe.bounds.width > 2,
               probe.bounds.height > 2 {
                return probe
            }
            for sub in view.subviews {
                if let hit = findProbe(in: sub) {
                    return hit
                }
            }
            return nil
        }

        if let probe = findProbe(in: searchRoot) {
            var ancestor = probe.superview
            while let current = ancestor {
                if let enclosingButton = current as? NSButton,
                   enclosingButton.isEnabled,
                   !enclosingButton.isHiddenOrHasHiddenAncestor {
                    enclosingButton.performClick(nil)
                    try await WindowPicture.settle(0.18)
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

            Self.syntheticEventCounter &+= 1
            let eventNum = Self.syntheticEventCounter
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

    private func enclosingControl(for hitView: NSView?) -> NSControl? {
        var current = hitView
        while let view = current {
            if let control = view as? NSControl {
                return control
            }
            current = view.superview
        }
        return nil
    }

    private func replaceTextFieldValue(
        _ newText: String,
        in field: NSTextField,
        window: NSWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        if !window.isKeyWindow {
            window.makeKey()
            try await WindowPicture.settle(0.06)
        }
        XCTAssertTrue(
            window.makeFirstResponder(field),
            "Expected NSTextField to become first responder in sheet window",
            file: file,
            line: line
        )
        try await WindowPicture.settle(0.05)

        if let editor = (field.currentEditor() as? NSTextView) ?? (window.firstResponder as? NSTextView) {
            let fullRange = NSRange(location: 0, length: (editor.string as NSString).length)
            editor.insertText(newText, replacementRange: fullRange)
        } else {
            field.stringValue = newText
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        }
        try await WindowPicture.settle(0.15)
    }

    private func sendKeyPress(
        keyCode: UInt16,
        characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        to window: NSWindow
    ) async throws {
        if !window.isKeyWindow {
            window.makeKey()
            try await WindowPicture.settle(0.06)
        }
        let now = ProcessInfo.processInfo.systemUptime
        let down = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: now,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
        )
        let up = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyUp,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: now + 0.02,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
        )
        NSApp.sendEvent(down)
        NSApp.sendEvent(up)
        try await WindowPicture.settle(0.25)
    }

    // MARK: - 1. Full-Capsule Hit-Target Geometry on Model & Effort Menu Pills (#1)

    func testModelAndEffortMenuPillsExposeFullCapsuleHitTargetsInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }

        let talk = shion.newTalk(in: .main)
        talk.draft.model = "anthropic/claude-sonnet-4-6"
        shion.show(talk, in: .main)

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
        let summary = collectWindowSummary(window: window)

        for pillID in ["shion.desk.composer.model", "shion.desk.composer.effort"] {
            let capsuleRect = try XCTUnwrap(
                summary.windowFrame(for: pillID),
                "Expected visible capsule frame for '\(pillID)'"
            )
            XCTAssertGreaterThan(capsuleRect.width, 52, "'\(pillID)' capsule width too narrow: \(capsuleRect)")
            XCTAssertGreaterThanOrEqual(capsuleRect.height, 24, "'\(pillID)' capsule height too short: \(capsuleRect)")

            // Hit-test across leading padding, center text, AND trailing chevron region of the capsule!
            let sampleWindowPoints = [
                NSPoint(x: capsuleRect.minX + 6, y: capsuleRect.midY),
                NSPoint(x: capsuleRect.midX, y: capsuleRect.midY),
                NSPoint(x: capsuleRect.maxX - 6, y: capsuleRect.midY)
            ]

            var hitControls: [NSControl] = []
            for winPt in sampleWindowPoints {
                let rootPt = searchRoot.superview == nil ? winPt : searchRoot.convert(winPt, from: nil)
                let hitView = try XCTUnwrap(
                    searchRoot.hitTest(rootPt),
                    "'\(pillID)' hitTest returned nil at point \(winPt) inside capsule \(capsuleRect)"
                )
                let control = try XCTUnwrap(
                    enclosingControl(for: hitView),
                    "'\(pillID)' point \(winPt) inside capsule \(capsuleRect) did not hit an interactive NSControl (hit \(type(of: hitView)))"
                )
                XCTAssertTrue(control.isEnabled, "'\(pillID)' underlying NSControl must be enabled")
                hitControls.append(control)
            }

            let primaryControl = try XCTUnwrap(hitControls.first)
            for other in hitControls.dropFirst() {
                XCTAssertTrue(
                    other === primaryControl,
                    "Leading, center, and trailing chevron points of '\(pillID)' must all resolve to the same full-capsule Menu button control"
                )
            }

            let controlRect = primaryControl.convert(primaryControl.bounds, to: nil)
            XCTAssertGreaterThanOrEqual(
                controlRect.width,
                capsuleRect.width - 4.0,
                "'\(pillID)' interactive button frame (\(controlRect.width)pt) must span the full capsule width (\(capsuleRect.width)pt)"
            )
            XCTAssertGreaterThanOrEqual(
                controlRect.height,
                capsuleRect.height - 4.0,
                "'\(pillID)' interactive button frame (\(controlRect.height)pt) must span the full capsule height (\(capsuleRect.height)pt)"
            )
        }
    }

    // MARK: - 2. Pairing Sheet Plain Monospaced Code Field, 10-Min Hint & Return Key Submission (#2 & #6)

    func testPairingSheetPlainMonospacedCodeFieldHintAndReturnKeySubmitsWithoutDismissing() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-onboard-pair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let serverURL = URL(string: "https://onboard.shion.test")!
        let server = UITestFakeServer(tokenPrefix: "onboard")
        let keys = UITestMemoryKeys()
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [serverURL: server],
            keys: keys,
            shelfFolder: shelfFolder
        )
        defer { shion.stop() }
        shion.start()

        let view = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
            window.orderOut(nil)
            window.close()
        }

        // Open Pairing Settings sheet via sidebar status pill
        let openedSheet = try await clickRealControl(identifiedBy: "shion.sidebar.pairingStatus", in: window)
        XCTAssertTrue(openedSheet, "Expected clickable 'shion.sidebar.pairingStatus' in workspace window")
        try await waitUntil(timeout: 2.0, description: "Pairing sheet presentation") {
            window.attachedSheet != nil
        }
        let sheetWindow = try XCTUnwrap(window.attachedSheet)
        try await WindowPicture.settle(0.25)

        let sheetRoot = try XCTUnwrap(sheetWindow.contentView?.superview ?? sheetWindow.contentView)
        let initialSummary = collectWindowSummary(window: sheetWindow)

        // Verify 10-minute one-time pairing code hint is visible
        let expectedHint = ShionL10n.string("pairing.code_once_hint", language: .zhHans)
        XCTAssertNotNil(
            initialSummary.windowFrame(for: "shion.pairing.codeOnceHint"),
            "Expected visible 'shion.pairing.codeOnceHint' caption beneath pairing code field"
        )
        XCTAssertTrue(
            initialSummary.allTexts.contains(where: { $0.contains(expectedHint) }),
            "Expected 10-minute one-time pairing code hint '\(expectedHint)' in pairing sheet"
        )

        // Locate editable text fields while Cloudflare proxy disclosure is collapsed:
        // Neither address nor pairing code may be an NSSecureTextField!
        let visibleEditableFields = allTextFields(in: sheetRoot)
            .filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }
            .sorted { a, b in
                let ay = a.convert(a.bounds, to: nil).midY
                let by = b.convert(b.bounds, to: nil).midY
                return ay > by // AppKit window coordinates: higher Y is nearer the top of the sheet
            }
        XCTAssertGreaterThanOrEqual(
            visibleEditableFields.count,
            2,
            "Expected editable Server Address and Pairing Code NSTextFields in pairing form"
        )
        XCTAssertFalse(
            visibleEditableFields.contains(where: { $0 is NSSecureTextField }),
            "Pairing code field MUST be a plain visible TextField, NOT NSSecureTextField"
        )

        let addressPlaceholder = ShionL10n.string("pairing.address_placeholder", language: .zhHans)
        let codePlaceholder = ShionL10n.string("pairing.code_placeholder", language: .zhHans)
        let addressField = visibleEditableFields.first(where: {
            matchesID($0.accessibilityIdentifier(), targetID: "shion.pairing.address")
                || $0.placeholderString == addressPlaceholder
        }) ?? visibleEditableFields[0]
        let codeField = visibleEditableFields.first(where: {
            $0 !== addressField && (
                matchesID($0.accessibilityIdentifier(), targetID: "shion.pairing.code")
                    || $0.placeholderString == codePlaceholder
            )
        }) ?? visibleEditableFields[1]

        XCTAssertFalse(codeField is NSSecureTextField, "Pairing code field must not mask characters with dots")
        if let codeFont = codeField.font {
            let traits = codeFont.fontDescriptor.symbolicTraits
            let isMono = codeFont.isFixedPitch
                || traits.contains(.monoSpace)
                || codeFont.fontName.localizedCaseInsensitiveContains("mono")
                || codeFont.familyName?.localizedCaseInsensitiveContains("mono") == true
            XCTAssertTrue(isMono, "Pairing code TextField must use a monospaced font (got \(codeFont.fontName))")
        }

        // Verify Done button does NOT steal Return (\r), while Cloudflare Client Secret remains NSSecureTextField when expanded
        for btn in allButtons(in: sheetRoot) where matchesID(btn.accessibilityIdentifier(), targetID: "shion.pairing.done")
            || btn.title == ShionL10n.string("pairing.done_button", language: .zhHans) {
            XCTAssertNotEqual(
                btn.keyEquivalent,
                "\r",
                "Done button must be .cancellationAction (never bound to Return '\\r')"
            )
        }

        let (proxyCheckWin, _) = try await makeMountedWindow(
            rootView: PairingSettingsView(shion: shion, expandProxyByDefault: true)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale),
            size: NSSize(width: 540, height: 560),
            scheme: .light,
            settleSeconds: 0.35
        )
        let proxyRoot = try XCTUnwrap(proxyCheckWin.contentView?.superview ?? proxyCheckWin.contentView)
        let proxySecureFields = allTextFields(in: proxyRoot).filter {
            ($0 is NSSecureTextField) && !$0.isHiddenOrHasHiddenAncestor
        }
        proxyCheckWin.orderOut(nil)
        proxyCheckWin.close()
        sheetWindow.makeKeyAndOrderFront(nil)
        try await WindowPicture.settle(0.1)
        XCTAssertEqual(
            proxySecureFields.count,
            1,
            "Cloudflare Access Client Secret must remain the sole NSSecureTextField when proxy headers are expanded"
        )

        // Step A: Type address + INVALID pairing code ("000000") and press Return (keyCode: 36) while focused in codeField.
        // The sheet MUST stay open, keep both typed values intact, and display the server's invalid-code error!
        try await replaceTextFieldValue(serverURL.absoluteString, in: addressField, window: sheetWindow)
        try await replaceTextFieldValue("000000", in: codeField, window: sheetWindow)
        try await sendKeyPress(keyCode: 36, characters: "\r", to: sheetWindow)

        let invalidCodeText = Problem(code: "pairing_code_invalid", params: [:]).localizedDescription(in: .zhHans)
        try await waitUntil(timeout: 2.5, description: "Invalid pairing code feedback shown without closing sheet") {
            let snap = self.collectWindowSummary(window: sheetWindow)
            return window.attachedSheet != nil && snap.allTexts.contains(where: { $0.contains(invalidCodeText) })
        }
        XCTAssertNotNil(window.attachedSheet, "Pressing Return in pairing sheet must NOT dismiss the sheet")
        XCTAssertEqual(addressField.stringValue, serverURL.absoluteString, "Typed server address must not be wiped")
        XCTAssertEqual(codeField.stringValue, "000000", "Typed pairing code must not be wiped on error")

        // Step B: Enter valid pairing code ("654321"), resign text field focus to test sheet-level .defaultAction Return too,
        // and press Return (keyCode: 36) -> pairs and brings shion.link to .online!
        try await replaceTextFieldValue(UITestFakeServer.validPairingCode, in: codeField, window: sheetWindow)
        sheetWindow.makeFirstResponder(nil)
        try await WindowPicture.settle(0.08)
        try await sendKeyPress(keyCode: 36, characters: "\r", to: sheetWindow)

        try await waitUntil(timeout: 3.5, description: "Return key submits Connect & Pair and reaches .online") {
            shion.link == .online && shion.serverAddress?.host() == "onboard.shion.test"
        }
        XCTAssertNotNil(window.attachedSheet, "Pairing sheet remains open showing success until user dismisses via Esc or Done")

        // Dismiss cleanly via Done button
        let clickedDone = try await clickRealControl(
            identifiedBy: "shion.pairing.done",
            localizedTitle: ShionL10n.string("pairing.done_button", language: .zhHans),
            in: sheetWindow
        )
        XCTAssertTrue(clickedDone, "Expected clickable Done button to close pairing sheet")
        try await waitUntil(timeout: 2.0, description: "Pairing sheet closes on Done") {
            window.attachedSheet == nil
        }
    }

    // MARK: - 3. Zero Server Models Driven by sendProblem ("no_models") Without False Positives (#5)

    func testZeroServerModelsDrivenBySendProblemWithoutCatalogPendingFalsePositive() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        // Part A: When models catalog has not arrived yet (models.isEmpty && sendProblem == nil),
        // ComposerView must NOT falsely display an unconfigured-models problem row.
        let pendingShion = try Shion.replay()
        defer { pendingShion.stop() }
        let pendingTalk = pendingShion.newTalk(in: .main)
        pendingTalk.draft.model = "anthropic/claude-sonnet-4-6"
        pendingShion.show(pendingTalk, in: .main)

        var calmComposer = ComposerView(shion: pendingShion, talk: pendingTalk, isReplyMode: false)
        calmComposer.debugSendProblemOverride = nil
        let (calmWin, _) = try await makeMountedWindow(
            rootView: calmComposer
                .padding(24)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale),
            size: NSSize(width: 720, height: 260),
            scheme: .light,
            settleSeconds: 0.3
        )
        let calmSummary = collectWindowSummary(window: calmWin)
        calmWin.orderOut(nil)
        calmWin.close()
        XCTAssertNil(
            calmSummary.windowFrame(for: "shion.desk.composer.problem"),
            "Empty draft without a non-quiet sendProblem must not falsely render a server models error"
        )

        // Part B: When sendProblem is 'no_models' (from Core's Talk.sendProblem when online server has models: []),
        // ComposerView immediately displays shion.desk.composer.problem even on an empty draft AND highlights the model pill as '无可用模型'!
        let noModelsProblem = Problem(code: "no_models", params: [:])
        let emptyModelsTalk = pendingShion.newTalk(in: .main)
        pendingShion.show(emptyModelsTalk, in: .main)
        XCTAssertTrue(emptyModelsTalk.draft.isEmpty)

        var noModelsComposer = ComposerView(shion: pendingShion, talk: emptyModelsTalk, isReplyMode: false)
        if emptyModelsTalk.sendProblem?.code != "no_models" {
            noModelsComposer.debugSendProblemOverride = noModelsProblem
        }

        let (problemWin, _) = try await makeMountedWindow(
            rootView: noModelsComposer
                .padding(24)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale),
            size: NSSize(width: 720, height: 260),
            scheme: .light,
            settleSeconds: 0.3
        )
        defer {
            problemWin.orderOut(nil)
            problemWin.close()
        }

        let problemSummary = collectWindowSummary(window: problemWin)
        XCTAssertNotNil(
            problemSummary.windowFrame(for: "shion.desk.composer.problem"),
            "no_models sendProblem must surface 'shion.desk.composer.problem' immediately even before the user types"
        )
        let expectedExpectedProblemText = noModelsProblem.localizedDescription(in: .zhHans)
        XCTAssertTrue(
            problemSummary.allTexts.contains(where: { $0.contains(expectedExpectedProblemText) }),
            "Expected localized no_models problem description '\(expectedExpectedProblemText)' in composer notice row"
        )
        let expectedModelNoneLabel = ShionL10n.string("desk.composer.model_none", language: .zhHans)
        XCTAssertTrue(
            problemSummary.allTexts.contains(where: { $0.contains(expectedModelNoneLabel) }),
            "Expected static model pill to display '\(expectedModelNoneLabel)' instead of '尚未选择模型' when sendProblem is no_models"
        )
    }

    // MARK: - 4. Cold-Launch Offline Shows "Connecting…" (Never False "Connected"), Mid-Session Blip Smooths to "Connected" (#9)

    func testColdLaunchNeverConnectedShowsConnectingWhileMidSessionDropSmoothsWithinTwoSecondGrace() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let connectingTitle = ShionL10n.string("link.short.connecting", language: .zhHans)
        let onlineTitle = ShionL10n.string("link.short.online", language: .zhHans)
        let offlineTitle = ShionL10n.string("link.short.offline", language: .zhHans)

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-onboard-grace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let serverURL = URL(string: "https://cold.shion.test")!
        let server = UITestFakeServer(tokenPrefix: "cold", initiallyUp: false)
        let keys = UITestMemoryKeys(Access(address: serverURL, token: "cold-tok-1"))
        let tools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(350))
                }
            }
        )
        let shion = Shion(keys: keys, shelf: Shelf(folder: shelfFolder), tools: tools) { _ in server }
        defer { shion.stop() }

        // 1. Cold-launch against stopped server: connection immediately fails into .offline(since: .now, problem: .serverNotFound)
        shion.start()
        try await waitUntil(timeout: 1.0, description: "Cold-launch enters initial .offline within 2s grace") {
            if case .offline = shion.link { return true }
            return false
        }
        XCTAssertTrue(shion.link.isWithinOfflineGrace(at: .now), "Expected initial offline state to be within 2s grace window")

        let view = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 1080, height: 735),
            scheme: .light,
            settleSeconds: 0.22
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        // Within the initial 2s grace window on cold launch (never connected once):
        // MUST show "正在连接…" (.connecting), NEVER false "已连接" (.online)!
        let coldGraceSummary = collectWindowSummary(window: window)
        XCTAssertTrue(
            coldGraceSummary.allTexts.contains(connectingTitle),
            "Cold-launch unreachable server within 2s grace MUST show '\(connectingTitle)', got texts: \(coldGraceSummary.allTexts)"
        )
        XCTAssertFalse(
            coldGraceSummary.allTexts.contains(onlineTitle),
            "Cold-launch unreachable server must NEVER falsely claim '\(onlineTitle)' during initial 2s grace"
        )
        XCTAssertNil(
            coldGraceSummary.windowFrame(for: "shion.desk.statusBanner"),
            "Offline error banner must remain suppressed during initial 2s grace window"
        )

        // After the 2s grace window expires, UI transitions from "正在连接…" to "离线" + status banner!
        try await waitUntil(timeout: 3.5, description: "Cold-launch transitions to .offline after 2s grace expires") {
            let snap = self.collectWindowSummary(window: window)
            return snap.allTexts.contains(offlineTitle) && snap.windowFrame(for: "shion.desk.statusBanner") != nil
        }

        // 2. Now start the server and connect -> reaches .online ("已连接") at least once in this pairing session
        await server.setUp(true)
        shion.reconnect()
        try await waitUntil(timeout: 3.0, description: "Workspace connects and displays online") {
            let snap = self.collectWindowSummary(window: window)
            return shion.link == .online && snap.allTexts.contains(onlineTitle)
        }

        // 3. Simulate a mid-session network drop (.online -> .offline(since: .now)):
        // Within the 2s grace window, because hasReachedOnlineInCurrentPairing == true, it MUST smooth to .online ("已连接")!
        await server.setUp(false)
        await server.drop()
        try await waitUntil(timeout: 1.0, description: "Mid-session drop enters .offline") {
            if case .offline = shion.link { return true }
            return false
        }
        try await WindowPicture.settle(0.12)

        let midGraceSummary = collectWindowSummary(window: window)
        XCTAssertTrue(
            midGraceSummary.allTexts.contains(onlineTitle),
            "Mid-session brief (<2s) drop after having connected MUST smooth to '\(onlineTitle)' without flicker"
        )
        XCTAssertFalse(
            midGraceSummary.allTexts.contains(offlineTitle),
            "Mid-session brief (<2s) drop must not flash '\(offlineTitle)'"
        )
        XCTAssertNil(
            midGraceSummary.windowFrame(for: "shion.desk.statusBanner"),
            "Mid-session brief (<2s) drop must not flash offline status banner"
        )

        // And once the 2s grace expires without recovery, it transitions cleanly to .offline ("离线") + status banner
        try await waitUntil(timeout: 3.5, description: "Prolonged mid-session drop transitions to .offline after 2s") {
            let snap = self.collectWindowSummary(window: window)
            return snap.allTexts.contains(offlineTitle) && snap.windowFrame(for: "shion.desk.statusBanner") != nil
        }
    }

    // MARK: - 5. Global HotKey Conflict Pill Opens Settings in 1 Click & Honest Steer Tooltip (#8 & #10)

    func testQuickAskShortcutConflictPillOpensSettingsSheetAndSteerButtonExposesHonestTooltip() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-onboard-hotkey-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let serverURL = URL(string: "https://hotkey.shion.test")!
        let server = UITestFakeServer(tokenPrefix: "hk")
        let keys = UITestMemoryKeys(Access(address: serverURL, token: "hk-1"))
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [serverURL: server],
            keys: keys,
            shelfFolder: shelfFolder
        )
        defer { shion.stop() }
        shion.start()
        try await waitUntil(description: "Connected to fake server") {
            shion.link == .online
        }

        // Seed an active streaming turn so we can also inspect the live Steer button tooltip in the real window
        await server.startStreamingTurn(
            session: "s-steer",
            inputId: "q-steer-1",
            questionText: "请分步整理实验记录",
            answerId: "a-steer-1",
            runId: "r-steer-1",
            partialText: "第一步正在整理原始采样数据……",
            at: .now
        )
        let streamingTalk = shion.talk("s-steer")
        streamingTalk.draft.model = UITestFakeServer.defaultModelID
        streamingTalk.draft.text = "顺便把异常值单独列一栏"
        shion.show(streamingTalk, in: .main)
        try await waitUntil(description: "Streaming session loaded with active stopTarget") {
            streamingTalk.lines.count == 2 && streamingTalk.stopTarget != nil
        }

        var quickAskToggleCount = 0
        let view = ShionRootWorkspaceView(
            shion: shion,
            deskStyle: .flatEditorialPaper,
            onQuickAsk: { quickAskToggleCount += 1 }
        )
        .environment(\.shionQuickAskShortcutConflict, true)
        .environment(\.shionLanguage, .zhHans)
        .environment(\.shionLanguageOverride, .zhHans)
        .environment(\.locale, ShionLanguage.zhHans.locale)
        .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: view,
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
            window.orderOut(nil)
            window.close()
        }

        let summary = collectWindowSummary(window: window)

        // 1. Verify honest next-step steer tooltip on live shion.desk.composer.steer control (#8)
        let expectedSteerHelp = ShionL10n.string("desk.composer.steer_help", language: .zhHans)
        XCTAssertEqual(expectedSteerHelp, "在她下一步之前补充，已经开始的这一步会先做完。")
        XCTAssertNotNil(
            summary.windowFrame(for: "shion.desk.composer.steer"),
            "Expected visible 'shion.desk.composer.steer' split control while turn is running and draft is non-empty"
        )
        let steerTipMatches = (summary.toolTipsByProbe["shion.desk.composer.steer"] == expectedSteerHelp)
            || summary.allTexts.contains(expectedSteerHelp)
        XCTAssertTrue(
            steerTipMatches,
            "Expected live Steer button to expose honest next-step tooltip '\(expectedSteerHelp)'"
        )

        // 2. Verify ⌥Space conflict hint pill replaces normal shortcut hint and clicking it opens Settings sheet (#10)
        let expectedConflictLabel = ShionL10n.string("quickask.shortcut_conflict_hint", language: .zhHans)
        XCTAssertEqual(expectedConflictLabel, "⌥Space 已被占用")
        XCTAssertNotNil(
            summary.windowFrame(for: "shion.desk.composer.quickAskConflictHint"),
            "Expected 'shion.desk.composer.quickAskConflictHint' pill when shionQuickAskShortcutConflict == true"
        )
        XCTAssertNil(
            summary.windowFrame(for: "shion.desk.composer.quickAskHint"),
            "Normal 'shion.desk.composer.quickAskHint' must be replaced while shortcut conflict is active"
        )
        XCTAssertTrue(
            summary.allTexts.contains(where: { $0.contains(expectedConflictLabel) }),
            "Expected conflict pill text '\(expectedConflictLabel)' in composer bottom bar"
        )

        XCTAssertNil(window.attachedSheet)
        let clickedConflictPill = try await clickRealControl(
            identifiedBy: "shion.desk.composer.quickAskConflictHint",
            localizedTitle: expectedConflictLabel,
            in: window
        )
        XCTAssertTrue(clickedConflictPill, "Expected clickable 'shion.desk.composer.quickAskConflictHint' pill")
        try await waitUntil(timeout: 2.0, description: "Clicking conflict hint pill opens Settings / Pairing sheet") {
            window.attachedSheet != nil
        }
        XCTAssertEqual(
            quickAskToggleCount,
            0,
            "Clicking conflict hint pill must open Settings to rebind shortcut rather than invoking Quick Ask"
        )
    }
}
#endif
