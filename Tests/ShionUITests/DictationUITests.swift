#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import ShionKit
import ShionMacSystem
@testable import ShionUI

@MainActor
private final class FakeRecognizer: Recognizer {
    let steps: AsyncThrowingStream<Hearing, any Error>
    let continuation: AsyncThrowingStream<Hearing, any Error>.Continuation
    private(set) var finishCalled = false

    init() {
        (steps, continuation) = AsyncThrowingStream.makeStream(of: Hearing.self)
    }

    func finish() {
        finishCalled = true
    }

    func yield(_ items: Hearing...) {
        for item in items {
            continuation.yield(item)
        }
    }

    func finishStream() {
        continuation.finish()
    }

    func failStream(_ error: any Error) {
        continuation.finish(throwing: error)
    }
}

@MainActor
private final class FakeDictationHarness {
    private(set) var requestedLocales: [[Locale]] = []
    private(set) var recognizers: [FakeRecognizer] = []
    private(set) var dictations: [Dictation] = []

    var latestRecognizer: FakeRecognizer? {
        recognizers.last
    }

    var latestDictation: Dictation? {
        dictations.last
    }

    var makeDictationHandler: @MainActor () -> Dictation {
        { [weak self] in
            guard let self else { return Dictation() }
            return self.makeDictation()
        }
    }

    func makeDictation() -> Dictation {
        let tools = Tools(
            sleep: { duration in
                if duration >= .seconds(30) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: duration)
                }
            }
        )
        let dictation = Dictation(tools: tools) { [weak self] locales in
            let recognizer = FakeRecognizer()
            self?.requestedLocales.append(locales)
            self?.recognizers.append(recognizer)
            return recognizer
        }
        dictations.append(dictation)
        return dictation
    }

    func yield(_ items: Hearing...) {
        guard let recognizer = recognizers.last else { return }
        for item in items {
            recognizer.continuation.yield(item)
        }
    }

    func finishStream() {
        recognizers.last?.finishStream()
    }

    func failStream(_ error: any Error) {
        recognizers.last?.failStream(error)
    }
}

@MainActor
final class DictationUITests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 1_400

    // MARK: - Window Mounting, Editor Lookup, Geometry Probes & Real Click Helpers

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

    private func matchesAccessibilityIdentifier(_ candidate: String?, targetID: String) -> Bool {
        guard let candidate, !candidate.isEmpty else { return false }
        return candidate == targetID || candidate.hasSuffix(targetID)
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

    private func collectVisibleTexts(window: NSWindow, rootView: NSView) -> [String] {
        var texts: [String] = []
        var visited = Set<ObjectIdentifier>()

        func walkView(_ view: NSView) {
            if !view.isHiddenOrHasHiddenAncestor {
                if let textField = view as? NSTextField {
                    let value = textField.stringValue
                    if !value.isEmpty {
                        texts.append(value)
                    }
                }
                let viewLabel: String? = view.accessibilityLabel()
                if let viewLabel, !viewLabel.isEmpty {
                    texts.append(viewLabel)
                }
            }
            for sub in view.subviews {
                walkView(sub)
            }
        }

        func walkAX(_ node: AnyObject) {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return }

            if let proto = node as? any NSAccessibilityProtocol {
                let label = proto.accessibilityLabel() ?? ""
                let title = proto.accessibilityTitle() ?? ""
                let rawValue = proto.accessibilityValue()
                let value = (rawValue as? String) ?? (rawValue as? NSAttributedString)?.string ?? ""
                let help = proto.accessibilityHelp() ?? ""
                for candidate in [label, title, value, help] where !candidate.isEmpty {
                    texts.append(candidate)
                }
                for list in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows(),
                    proto.accessibilityContents()
                ] {
                    if let children = list {
                        for child in children {
                            walkAX(child as AnyObject)
                        }
                    }
                }
            }

            if let obj = node as? NSObject {
                if let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                    texts.append(contentsOf: legacy.texts)
                    for child in legacy.children {
                        walkAX(child)
                    }
                }
                if !(node is any NSAccessibilityProtocol) {
                    for selName in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                        let sel = NSSelectorFromString(selName)
                        if obj.responds(to: sel), let raw = obj.perform(sel)?.takeUnretainedValue() {
                            if let str = raw as? String, !str.isEmpty {
                                texts.append(str)
                            } else if let attr = raw as? NSAttributedString, !attr.string.isEmpty {
                                texts.append(attr.string)
                            }
                        }
                    }
                    for selName in ["accessibilityChildren", "accessibilityVisibleChildren"] {
                        let sel = NSSelectorFromString(selName)
                        if obj.responds(to: sel),
                           let children = obj.perform(sel)?.takeUnretainedValue() as? [AnyObject] {
                            for child in children {
                                walkAX(child)
                            }
                        }
                    }
                }
            }

            if let view = node as? NSView {
                for sub in view.subviews {
                    walkAX(sub)
                }
            }
        }

        walkView(rootView)
        walkAX(window)
        walkAX(rootView)
        return texts
    }

    private func windowFrame(for targetID: String, in window: NSWindow) -> NSRect? {
        guard let searchRoot = window.contentView?.superview ?? window.contentView else {
            return nil
        }

        #if DEBUG
        func findProbe(in view: NSView) -> NSRect? {
            if let probe = view as? ShionDebugFrameProbeNSView,
               probe.probeID == targetID,
               !view.isHiddenOrHasHiddenAncestor {
                let rect = view.convert(view.bounds, to: nil)
                if !rect.isEmpty { return rect }
            }
            for sub in view.subviews {
                if let hit = findProbe(in: sub) { return hit }
            }
            return nil
        }
        if let probeRect = findProbe(in: searchRoot) {
            return probeRect
        }
        #endif

        func findIdentifiedView(in view: NSView) -> NSRect? {
            let rawID = view.identifier?.rawValue
            let axID: String? = view.accessibilityIdentifier()
            if !view.isHiddenOrHasHiddenAncestor,
               (matchesAccessibilityIdentifier(rawID, targetID: targetID)
                || matchesAccessibilityIdentifier(axID, targetID: targetID)) {
                let rect = view.convert(view.bounds, to: nil)
                if !rect.isEmpty { return rect }
            }
            for sub in view.subviews {
                if let hit = findIdentifiedView(in: sub) { return hit }
            }
            return nil
        }
        if let viewRect = findIdentifiedView(in: searchRoot) {
            return viewRect
        }

        var visited = Set<ObjectIdentifier>()
        func findAXScreenFrame(_ node: AnyObject) -> NSRect? {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return nil }

            if let proto = node as? any NSAccessibilityProtocol {
                if matchesAccessibilityIdentifier(proto.accessibilityIdentifier(), targetID: targetID) {
                    let frame = proto.accessibilityFrame()
                    if frame.width > 0, frame.height > 0 { return frame }
                }
                for list in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows()
                ] {
                    if let children = list {
                        for child in children {
                            if let hit = findAXScreenFrame(child as AnyObject) { return hit }
                        }
                    }
                }
            }

            if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                if matchesAccessibilityIdentifier(legacy.identifier, targetID: targetID),
                   legacy.frame.width > 0,
                   legacy.frame.height > 0 {
                    return legacy.frame
                }
                for child in legacy.children {
                    if let hit = findAXScreenFrame(child) { return hit }
                }
            }

            if let view = node as? NSView {
                for sub in view.subviews {
                    if let hit = findAXScreenFrame(sub) { return hit }
                }
            }
            return nil
        }

        if let screenRect = findAXScreenFrame(window) ?? findAXScreenFrame(searchRoot) {
            return window.convertFromScreen(screenRect)
        }
        return nil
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
                    if performAXPress(on: node) { return true }
                    for child in (proto.accessibilityChildren() ?? []) where performAXPress(on: child as AnyObject) {
                        return true
                    }
                }
                for list in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows()
                ] {
                    if let children = list {
                        for child in children where searchAX(child as AnyObject) {
                            return true
                        }
                    }
                }
            }

            if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                if matchesAccessibilityIdentifier(legacy.identifier, targetID: targetID) {
                    if performAXPress(on: obj) { return true }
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
                if let hit = findDebugProbe(in: sub) { return hit }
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

    // MARK: - 1. Smart Bilingual/Trilingual Segment Joining & Locale Priority

    func testDictationSupportSmartJoiningAndLocalePriority() {
        let zhLocales = DictationSupport.preferredLocales(for: .zhHans)
        let jaLocales = DictationSupport.preferredLocales(for: .ja)
        let enLocales = DictationSupport.preferredLocales(for: .en)

        XCTAssertGreaterThanOrEqual(zhLocales.count, 3)
        XCTAssertGreaterThanOrEqual(jaLocales.count, 3)
        XCTAssertGreaterThanOrEqual(enLocales.count, 3)

        XCTAssertEqual(zhLocales.first?.language.languageCode?.identifier, "zh")
        XCTAssertTrue(
            zhLocales.first?.identifier.replacingOccurrences(of: "_", with: "-").hasPrefix("zh-Hans") == true,
            "Expected zh-Hans first for .zhHans, got \(zhLocales.map(\.identifier))"
        )
        XCTAssertEqual(jaLocales.first?.language.languageCode?.identifier, "ja")
        XCTAssertEqual(enLocales.first?.language.languageCode?.identifier, "en")

        let expectedCodes: Set<String> = ["zh", "ja", "en"]
        XCTAssertEqual(Set(zhLocales.compactMap { $0.language.languageCode?.identifier }), expectedCodes)
        XCTAssertEqual(Set(jaLocales.compactMap { $0.language.languageCode?.identifier }), expectedCodes)
        XCTAssertEqual(Set(enLocales.compactMap { $0.language.languageCode?.identifier }), expectedCodes)

        let cases: [(existing: String, segment: String, expected: String)] = [
            ("", "明天下午三点", "明天下午三点"),
            ("明天下午三点", "", "明天下午三点"),
            ("明天下午三点", "开会。", "明天下午三点开会。"),
            ("Summarize.", "Next steps", "Summarize. Next steps"),
            ("Hello", ", world", "Hello, world"),
            ("Hello", "world", "Hello world"),
            ("明天下午三点讨论架构，", "Please bring the notes", "明天下午三点讨论架构，Please bring the notes"),
            ("資料は", "明日までに確認。", "資料は明日までに確認。"),
            ("第一行\n", "Next steps", "第一行\nNext steps")
        ]

        for item in cases {
            let joined = DictationSupport.appendSegment(item.segment, to: item.existing)
            let suffix = DictationSupport.pendingSuffix(for: item.segment, after: item.existing)
            XCTAssertEqual(
                joined,
                item.expected,
                "appendSegment(\(item.segment.debugDescription), to: \(item.existing.debugDescription)) mismatch"
            )
            XCTAssertEqual(
                item.existing + suffix,
                joined,
                "existing + pendingSuffix must equal appendSegment for (\(item.existing.debugDescription), \(item.segment.debugDescription))"
            )
        }
    }

    // MARK: - 2. Main Window Pending Ghost Overlay, Multiline Growth, Settling & @2x Captures

    func testMainWindowDictationPendingGhostOverlayMultilineSettlingAnd2xCapture() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }

        let talk = try XCTUnwrap(shion.shown(in: .main))
        XCTAssertEqual(talk.draft.text, "")

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let windowSize = NSSize(width: 1080, height: 740)
        let (window, host) = try await makeMountedWindow(rootView: rootView, size: windowSize, scheme: .light)
        defer {
            window.orderOut(nil)
            window.close()
        }
        let searchRoot = window.contentView?.superview ?? host

        XCTAssertNotNil(
            windowFrame(for: "shion.desk.composer.dictate", in: window),
            "Expected shion.desk.composer.dictate button in composer"
        )

        // Click dictate -> .preparing
        let clickedStart = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedStart, "Expected to click shion.desk.composer.dictate")

        try await waitUntil(description: "Dictation transitions to .preparing") {
            harness.latestDictation?.state == .preparing && harness.latestRecognizer != nil
        }
        XCTAssertEqual(harness.requestedLocales.first?.first?.language.languageCode?.identifier, "zh")

        // .preparing -> .downloading (verify status row & capture @2x PNG)
        harness.yield(.downloading)
        try await waitUntil(description: "Dictation transitions to .downloading with visible dictationStatus") {
            harness.latestDictation?.state == .downloading
                && self.windowFrame(for: "shion.desk.composer.dictationStatus", in: window) != nil
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let statusRect = try XCTUnwrap(windowFrame(for: "shion.desk.composer.dictationStatus", in: window))
        XCTAssertGreaterThan(statusRect.width, 60)
        XCTAssertGreaterThan(statusRect.height, 14)

        let downloadingShot = try await WindowPicture.capture(window: window)
        try WindowPicture.savePNG(
            downloadingShot,
            named: "m3-dictation-01-downloading-light.png",
            expectedPointSize: window.frame.size,
            backingScaleFactor: window.backingScaleFactor
        )

        // .downloading -> .listening
        harness.yield(.listening)
        try await waitUntil(description: "Dictation transitions to .listening") {
            harness.latestDictation?.state == .listening
        }

        let initialEditor = try XCTUnwrap(firstEditor(in: searchRoot), "Expected MacMessageInput.Editor in main composer")
        let initialScrollHeight = try XCTUnwrap(initialEditor.enclosingScrollView).frame.height

        // Yield pending text -> talk.draft.text MUST stay "" while editor.pendingText & displayedPreviewString show it
        let pendingString = "明天下午三点在第三会议室讨论新版架构与多语种本机听写细节"
        harness.yield(.pending(pendingString))
        try await waitUntil(description: "MacMessageInput.Editor renders pending ghost overlay") {
            self.firstEditor(in: searchRoot)?.pendingText == pendingString
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let pendingEditor = try XCTUnwrap(firstEditor(in: searchRoot))
        XCTAssertEqual(talk.draft.text, "", "Pending words must NOT prematurely commit into talk.draft.text")
        XCTAssertEqual(pendingEditor.string, "")
        XCTAssertEqual(pendingEditor.pendingText, pendingString)
        XCTAssertEqual(pendingEditor.displayedPreviewString, pendingString)
        XCTAssertFalse(pendingEditor.showsHint, "Placeholder hint must hide while pending ghost text is visible")

        let pendingShot = try await WindowPicture.capture(window: window)
        try WindowPicture.savePNG(
            pendingShot,
            named: "m3-dictation-02-pending-ghost-light.png",
            expectedPointSize: window.frame.size,
            backingScaleFactor: window.backingScaleFactor
        )

        // Verify multiline pending ghost text grows the input scroll height without touching talk.draft.text
        let multilinePending = "\(pendingString)\n第二行补充多语种混说断句与草稿无损衔接\n第三行验证未落定文字多行自动撑高输入框"
        harness.yield(.pending(multilinePending))
        try await waitUntil(description: "Multiline pending ghost text expands input height") {
            host.layoutSubtreeIfNeeded()
            guard let ed = self.firstEditor(in: searchRoot),
                  let scroll = ed.enclosingScrollView else { return false }
            return ed.pendingText == multilinePending && scroll.frame.height > initialScrollHeight + 10
        }
        XCTAssertEqual(talk.draft.text, "")

        // Yield settled CJK clause + pending English follow-up
        harness.yield(
            .settled("明天下午三点讨论架构，", language: 0),
            .pending("Please bring the notes")
        )
        try await waitUntil(description: "Settled CJK clause commits to talk.draft.text while English clause stays pending") {
            guard let ed = self.firstEditor(in: searchRoot) else { return false }
            return talk.draft.text == "明天下午三点讨论架构，"
                && ed.pendingText == "Please bring the notes"
        }

        let mixedEditor = try XCTUnwrap(firstEditor(in: searchRoot))
        XCTAssertEqual(talk.draft.text, "明天下午三点讨论架构，")
        XCTAssertEqual(mixedEditor.string, "明天下午三点讨论架构，")
        XCTAssertEqual(mixedEditor.pendingText, "Please bring the notes")
        XCTAssertEqual(mixedEditor.displayedPreviewString, "明天下午三点讨论架构，Please bring the notes")

        // Click shion.desk.composer.dictate to stop -> finish stream -> final pending words commit cleanly
        let clickedStop = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedStop, "Expected to click shion.desk.composer.dictate to stop dictation")

        try await waitUntil(description: "Recognizer receives finish() or dictation stops") {
            harness.latestRecognizer?.finishCalled == true || harness.latestDictation?.state == .off
        }
        harness.finishStream()

        try await waitUntil(description: "Dictation finishes stream and commits final words") {
            guard let ed = self.firstEditor(in: searchRoot) else { return false }
            return harness.latestDictation?.state == .off
                && talk.draft.text == "明天下午三点讨论架构，Please bring the notes"
                && ed.pendingText.isEmpty
        }

        let finalEditor = try XCTUnwrap(firstEditor(in: searchRoot))
        XCTAssertEqual(talk.draft.text, "明天下午三点讨论架构，Please bring the notes")
        XCTAssertEqual(finalEditor.string, "明天下午三点讨论架构，Please bring the notes")
        XCTAssertEqual(finalEditor.pendingText, "")
    }

    // MARK: - 3. Immediate Send While Listening Flushes Unsettled Words Into Asked Message

    func testImmediateSendWhileListeningFlushesPendingWordsIntoAskedMessage() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }

        let talk = try XCTUnwrap(shion.shown(in: .main))
        XCTAssertNil(talk.sendProblem, "Expected online replay talk to have nil sendProblem")
        XCTAssertEqual(talk.draft.text, "")
        let initialLineCount = talk.lines.count

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 740),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        let searchRoot = window.contentView?.superview ?? host

        let clickedDictate = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedDictate)
        try await waitUntil(description: "Dictation reaches .preparing") {
            harness.latestDictation?.state == .preparing
        }

        let unsettledPrompt = "帮我整理今天的会议纪要"
        harness.yield(.listening, .pending(unsettledPrompt))
        try await waitUntil(description: "Dictation is .listening with pending unsettled words") {
            harness.latestDictation?.state == .listening
                && self.firstEditor(in: searchRoot)?.pendingText == unsettledPrompt
        }
        XCTAssertEqual(talk.draft.text, "", "Words must still be unsettled right before clicking Send")

        // Click Send immediately while still .listening without settling first
        let clickedSend = try await clickRealControl(identifiedBy: "shion.desk.composer.send", in: window)
        XCTAssertTrue(clickedSend, "Expected to click shion.desk.composer.send while dictating")

        try await waitUntil(description: "Immediate Send flushes pending words into a new .asked line and stops dictation") {
            let allOff = !harness.dictations.isEmpty && harness.dictations.allSatisfy { $0.state == .off }
            return allOff && talk.lines.count > initialLineCount && talk.draft.text.isEmpty
        }

        XCTAssertEqual(harness.latestDictation?.state, .off)
        XCTAssertEqual(talk.draft.text, "")
        XCTAssertEqual(firstEditor(in: searchRoot)?.pendingText ?? "", "")

        let newAskedTexts = talk.lines.dropFirst(initialLineCount).compactMap { line -> String? in
            if case .asked(let asked) = line.content {
                return asked.text
            }
            return nil
        }
        XCTAssertEqual(newAskedTexts, [unsettledPrompt])
    }

    // MARK: - 4. Switching Talk Mid-Dictation Flushes To Original Talk With Zero Leakage

    func testSwitchingTalkMidDictationFlushesToOriginalTalkWithoutLeakingToNewTalk() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-dictation-switch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let server = UITestFakeServer(tokenPrefix: "dictation-switch")
        await server.seed("talk-a", turns: 1, title: "讨论 A")
        await server.seed("talk-b", turns: 1, title: "讨论 B")

        let sharedKeys = UITestMemoryKeys()
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: sharedKeys,
            shelfFolder: tempFolder
        )
        defer { shion.stop() }

        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Dictation Test Mac"
        )
        try await waitUntil(description: "Paired online to test server") {
            shion.link == .online && !shion.talks.isEmpty
        }

        shion.show(shion.talk("talk-a"), in: .main)
        try await waitUntil(description: "talk-a snapshot loaded") {
            shion.shown(in: .main)?.lines.count == 2
        }

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 740),
            scheme: .light
        )
        var windowClosed = false
        defer {
            if !windowClosed {
                window.orderOut(nil)
                window.close()
            }
        }
        let searchRoot = window.contentView?.superview ?? host

        let clickedDictate = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedDictate)
        try await waitUntil(description: "Dictation started on talk-a") {
            harness.latestDictation?.state == .preparing
        }

        harness.yield(.listening, .settled("第一段，"), .pending("还没说完的后半句"))
        try await waitUntil(description: "talk-a receives settled prefix and pending suffix") {
            harness.latestDictation?.state == .listening
                && shion.shown(in: .main)?.draft.text == "第一段，"
                && self.firstEditor(in: searchRoot)?.pendingText == "还没说完的后半句"
        }
        XCTAssertEqual(shion.talk("talk-b").draft.text, "")

        // Switch active main talk to talk-b mid-dictation without keeping a strong test reference to talk-a
        let talkB = shion.talk("talk-b")
        shion.show(talkB, in: .main)

        try await waitUntil(description: "Switching talk stops dictation immediately and flushes pending words to talk-a on Shelf") {
            let allOff = !harness.dictations.isEmpty && harness.dictations.allSatisfy { $0.state == .off }
            return allOff && shion.shown(in: .main)?.id == "talk-b"
        }
        try await WindowPicture.settle(0.12)

        // Emit a late event on the old recognizer to prove it cannot touch talk-a or talk-b after stopping
        harness.recognizers.first?.yield(.settled("绝不串台的迟到字"))
        try await WindowPicture.settle(0.08)

        XCTAssertTrue(harness.dictations.allSatisfy { $0.state == .off })
        XCTAssertEqual(talkB.draft.text, "", "Zero cross-talk dictation leakage allowed onto talkB")
        XCTAssertEqual(firstEditor(in: searchRoot)?.string ?? "", "")
        XCTAssertEqual(firstEditor(in: searchRoot)?.pendingText ?? "", "")

        // (a) Re-open talk-a by ID and verify both Talk.draft.text and MacMessageInput.Editor.string retain the flushed tail
        let reopenedA = shion.talk("talk-a")
        XCTAssertEqual(reopenedA.draft.text, "第一段，还没说完的后半句")
        shion.show(reopenedA, in: .main)
        try await waitUntil(description: "Switching back to talk-a restores full flushed draft in MacMessageInput.Editor") {
            self.firstEditor(in: searchRoot)?.string == "第一段，还没说完的后半句"
        }
        XCTAssertEqual(reopenedA.draft.text, "第一段，还没说完的后半句")
        XCTAssertEqual(firstEditor(in: searchRoot)?.string, "第一段，还没说完的后半句")
        XCTAssertEqual(firstEditor(in: searchRoot)?.pendingText ?? "", "")

        // (b) Relaunch a brand-new Shion instance on the exact same Shelf folder and verify disk persistence
        window.orderOut(nil)
        window.close()
        windowClosed = true
        shion.flush()
        shion.stop()

        let relaunchedShion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: sharedKeys,
            shelfFolder: tempFolder
        )
        defer { relaunchedShion.stop() }
        relaunchedShion.start()
        try await waitUntil(description: "Relaunched Shion reconnects on the same Shelf") {
            relaunchedShion.link == .online
        }
        XCTAssertEqual(relaunchedShion.talk("talk-a").draft.text, "第一段，还没说完的后半句")
        XCTAssertEqual(relaunchedShion.talk("talk-b").draft.text, "")
    }

    // MARK: - 5. Dictation Problem Banner Displays Localized Error, Captures @2x PNG & Dismisses

    func testDictationProblemBannerDisplaysLocalizedErrorAndDismisses() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 740),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        let searchRoot = window.contentView?.superview ?? host

        XCTAssertNil(windowFrame(for: "shion.desk.composer.dictationProblem", in: window))

        // Start dictation and fail recognizer with DictationProblem.microphoneDenied
        let clickedStart = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedStart)
        try await waitUntil(description: "Recognizer created on first dictation start") {
            harness.recognizers.count == 1
        }

        harness.failStream(DictationProblem.microphoneDenied)
        try await waitUntil(description: "shion.desk.composer.dictationProblem banner appears") {
            harness.latestDictation?.state == .off
                && self.windowFrame(for: "shion.desk.composer.dictationProblem", in: window) != nil
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let problemRect = try XCTUnwrap(windowFrame(for: "shion.desk.composer.dictationProblem", in: window))
        XCTAssertGreaterThan(problemRect.width, 120)
        XCTAssertGreaterThan(problemRect.height, 16)

        let expectedLocalized = Problem(
            code: DictationProblem.microphoneDenied.rawValue,
            params: [:]
        ).localizedDescription(in: .zhHans)
        let visibleTexts = collectVisibleTexts(window: window, rootView: searchRoot)
        XCTAssertTrue(
            visibleTexts.contains(where: { $0.contains(expectedLocalized) }),
            "Expected localized microphoneDenied copy '\(expectedLocalized)' in \(visibleTexts)"
        )

        let problemShot = try await WindowPicture.capture(window: window)
        try WindowPicture.savePNG(
            problemShot,
            named: "m3-dictation-03-problem-banner-light.png",
            expectedPointSize: window.frame.size,
            backingScaleFactor: window.backingScaleFactor
        )

        // Click shion.desk.composer.dictationProblemDismiss -> banner disappears
        let clickedDismiss = try await clickRealControl(
            identifiedBy: "shion.desk.composer.dictationProblemDismiss",
            in: window
        )
        XCTAssertTrue(clickedDismiss, "Expected to click shion.desk.composer.dictationProblemDismiss")

        try await waitUntil(description: "Dictation problem banner disappears after dismiss") {
            self.windowFrame(for: "shion.desk.composer.dictationProblem", in: window) == nil
        }

        // Trigger another problem, then verify starting dictation again automatically clears the problem banner
        _ = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        try await waitUntil(description: "Second recognizer created") {
            harness.recognizers.count == 2
        }
        harness.failStream(DictationProblem.nothingHeard)
        try await waitUntil(description: "Second dictation problem banner appears") {
            self.windowFrame(for: "shion.desk.composer.dictationProblem", in: window) != nil
        }

        _ = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        try await waitUntil(description: "Starting dictation again clears dictation.problem and hides banner") {
            harness.recognizers.count == 3
                && harness.latestDictation?.problem == nil
                && self.windowFrame(for: "shion.desk.composer.dictationProblem", in: window) == nil
        }
        harness.finishStream()
    }

    // MARK: - 6. Narrow 780x540 Window Keeps Dictate & Send Controls Inside Window Bounds

    func testNarrow780WindowKeepsDictateAndSendButtonsInsideWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        for language in [ShionLanguage.zhHans, .en] {
            ShionLocaleManager.shared.selectedLanguage = language
            let shion = try Shion.replay(
                M2SampleFixtures.onlineEditorialConversation(language: language),
                address: M2SampleFixtures.serverURL
            )
            defer { shion.stop() }

            let harness = FakeDictationHarness()
            let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
                .environment(\.shionMakeDictation, harness.makeDictationHandler)
                .environment(\.shionLanguage, language)
                .environment(\.shionLanguageOverride, language)
                .environment(\.locale, language.locale)
                .environment(\.colorScheme, .light)

            let narrowSize = NSSize(width: 780, height: 540)
            let (window, _) = try await makeMountedWindow(
                rootView: rootView,
                size: narrowSize,
                scheme: .light
            )
            defer {
                window.orderOut(nil)
                window.close()
            }

            let dictateFrame = try XCTUnwrap(
                windowFrame(for: "shion.desk.composer.dictate", in: window),
                "Missing shion.desk.composer.dictate in 780x540 window (\(language))"
            )
            let sendFrame = try XCTUnwrap(
                windowFrame(for: "shion.desk.composer.send", in: window),
                "Missing shion.desk.composer.send in 780x540 window (\(language))"
            )

            XCTAssertGreaterThan(dictateFrame.width, 16)
            XCTAssertGreaterThan(dictateFrame.height, 16)
            XCTAssertGreaterThan(sendFrame.width, 16)
            XCTAssertGreaterThan(sendFrame.height, 16)

            XCTAssertGreaterThanOrEqual(dictateFrame.minX, 0, "dictate minX clipped in \(language): \(dictateFrame)")
            XCTAssertLessThanOrEqual(dictateFrame.maxX, 780, "dictate maxX overflowed 780 in \(language): \(dictateFrame)")
            XCTAssertGreaterThanOrEqual(sendFrame.minX, 0, "send minX clipped in \(language): \(sendFrame)")
            XCTAssertLessThanOrEqual(sendFrame.maxX, 780, "send maxX overflowed 780 in \(language): \(sendFrame)")
        }
    }

    // MARK: - 7. Quick Ask Escape Stops Dictation First Without Closing Panel & Hide Flushes

    func testQuickAskDictationEscapeStopsDictationBeforeClosingPanelAndHideFlushes() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-quickask-dictation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let server = UITestFakeServer(tokenPrefix: "quickask-dictation")
        await server.seed("seed-main", turns: 1, title: "主窗讨论")

        let sharedKeys = UITestMemoryKeys()
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: sharedKeys,
            shelfFolder: tempFolder
        )
        defer { shion.stop() }

        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "QuickAsk Dictation Mac"
        )
        try await waitUntil(description: "Paired online to test server for QuickAsk") {
            shion.link == .online
        }

        let harness = FakeDictationHarness()
        let controller = QuickAskPanelController(shion: shion)
        controller.setAppearanceOverride(.light)
        controller.setMakeDictationHandler(harness.makeDictationHandler)
        defer { controller.hidePanel() }

        controller.showPanel()
        try await WindowPicture.settle(0.45)

        let panel = try XCTUnwrap(controller.panel, "Expected QuickAskVibrancyPanel after showPanel()")
        panel.animationBehavior = .none
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(controller.isVisible)

        let quickTalkID = try XCTUnwrap(controller.activeTalk?.id, "Expected activeTalk after showPanel()")
        XCTAssertEqual(controller.activeTalk?.draft.text, "")

        let panelContentView = try XCTUnwrap(panel.contentView)
        panelContentView.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        let panelSearchRoot = panelContentView.superview ?? panelContentView

        // Start dictation via shion.quick.dictate
        let clickedQuickDictate = try await clickRealControl(identifiedBy: "shion.quick.dictate", in: panel)
        XCTAssertTrue(clickedQuickDictate, "Expected to click shion.quick.dictate")
        try await waitUntil(description: "Quick Ask dictation enters .preparing") {
            harness.latestDictation?.state == .preparing
        }

        harness.yield(.listening, .pending("第一段，"))
        try await waitUntil(description: "Quick Ask editor renders pending dictation text") {
            harness.latestDictation?.state == .listening
                && self.firstEditor(in: panelSearchRoot)?.pendingText == "第一段，"
        }
        XCTAssertEqual(controller.activeTalk?.draft.text, "")

        // Send 1st Escape (keyCode: 53) to the focused MacMessageInput.Editor -> stops dictation WITHOUT closing panel
        let editor = try XCTUnwrap(firstEditor(in: panelSearchRoot), "Expected MacMessageInput.Editor in Quick Ask")
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
        try await WindowPicture.settle(0.08)

        let firstEscape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}",
                isARepeat: false,
                keyCode: 53
            )
        )
        panel.sendEvent(firstEscape)
        try await WindowPicture.settle(0.12)

        XCTAssertTrue(panel.isVisible, "First Escape while dictating must NOT close the Quick Ask panel")
        XCTAssertTrue(controller.isVisible, "First Escape while dictating must keep Quick Ask controller visible")
        XCTAssertTrue(harness.latestRecognizer?.finishCalled == true || harness.latestDictation?.state == .off)

        if harness.latestDictation?.state == .finishing {
            harness.finishStream()
        }

        try await waitUntil(description: "First Escape stops dictation and commits pending draft without closing panel") {
            harness.latestDictation?.state == .off && controller.activeTalk?.draft.text == "第一段，"
        }
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(editor.pendingText, "")
        XCTAssertEqual(editor.string, "第一段，")

        // Verify hidePanel() mid-dictation immediately flushes unsettled words AND persists to Shelf so showPanel() reloads them
        let clickedQuickDictateAgain = try await clickRealControl(identifiedBy: "shion.quick.dictate", in: panel)
        XCTAssertTrue(clickedQuickDictateAgain)
        try await waitUntil(description: "Second Quick Ask dictation reaches .preparing") {
            harness.recognizers.count == 2 && harness.latestDictation?.state == .preparing
        }

        harness.yield(.listening, .pending("收起时自动落稿"))
        try await waitUntil(description: "Second Quick Ask pending words visible") {
            harness.latestDictation?.state == .listening
                && self.firstEditor(in: panelSearchRoot)?.pendingText == "收起时自动落稿"
        }
        XCTAssertEqual(controller.activeTalk?.draft.text, "第一段，")

        controller.hidePanel()
        try await waitUntil(description: "hidePanel() stops dictation and flushes pending tail to Shelf") {
            harness.latestDictation?.state == .off
        }
        try await WindowPicture.settle(0.10)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(controller.isVisible)

        // Re-open Quick Ask via showPanel() -> must reload full flushed draft into BOTH activeTalk.draft.text AND Editor.string
        controller.showPanel()
        try await waitUntil(description: "Re-opened Quick Ask panel mounts full flushed draft in Editor") {
            panel.isVisible
                && controller.activeTalk?.draft.text == "第一段，收起时自动落稿"
                && self.firstEditor(in: panelSearchRoot)?.string == "第一段，收起时自动落稿"
        }
        let reopenedEditor = try XCTUnwrap(firstEditor(in: panelSearchRoot))
        XCTAssertEqual(controller.activeTalk?.id, quickTalkID)
        XCTAssertEqual(controller.activeTalk?.draft.text, "第一段，收起时自动落稿")
        XCTAssertEqual(reopenedEditor.string, "第一段，收起时自动落稿")
        XCTAssertEqual(reopenedEditor.pendingText, "")

        // Escape while dictation is .off closes the panel normally while keeping the persisted draft on disk
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(reopenedEditor)
        try await WindowPicture.settle(0.08)

        let closeEscape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}",
                isARepeat: false,
                keyCode: 53
            )
        )
        panel.sendEvent(closeEscape)
        try await WindowPicture.settle(0.15)
        XCTAssertFalse(panel.isVisible, "Escape when dictation is .off must close the Quick Ask panel")

        // Relaunch a fresh Shion instance on the exact same Shelf and verify the Quick Ask draft persisted on disk
        shion.flush()
        shion.stop()
        let relaunchedShion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: sharedKeys,
            shelfFolder: tempFolder
        )
        defer { relaunchedShion.stop() }
        relaunchedShion.start()
        try await waitUntil(description: "Relaunched Shion reconnects on the same Shelf for QuickAsk") {
            relaunchedShion.link == .online
        }
        let relaunchedQuickTalk = relaunchedShion.quickTalk()
        XCTAssertEqual(relaunchedQuickTalk.id, quickTalkID)
        XCTAssertEqual(relaunchedQuickTalk.draft.text, "第一段，收起时自动落稿")

        let relaunchedController = QuickAskPanelController(shion: relaunchedShion)
        relaunchedController.setAppearanceOverride(.light)
        defer { relaunchedController.hidePanel() }
        relaunchedController.showPanel()
        let relaunchedPanel = try XCTUnwrap(relaunchedController.panel)
        relaunchedPanel.animationBehavior = .none
        let relaunchedContent = try XCTUnwrap(relaunchedPanel.contentView)
        let relaunchedSearchRoot = relaunchedContent.superview ?? relaunchedContent
        try await waitUntil(description: "Fresh QuickAskPanelController on relaunched Shion mounts persisted draft in Editor") {
            relaunchedController.activeTalk?.draft.text == "第一段，收起时自动落稿"
                && self.firstEditor(in: relaunchedSearchRoot)?.string == "第一段，收起时自动落稿"
        }
        XCTAssertEqual(firstEditor(in: relaunchedSearchRoot)?.string, "第一段，收起时自动落稿")
    }

    // MARK: - 8. IME Marked Text Interleaved With Settled Dictation & Mid-Sentence Editing Caret Preservation

    func testIMEMarkedTextCompositionInterleavedWithSettledDictationPreservesBothAndCaret() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
            address: M2SampleFixtures.serverURL
        )
        defer { shion.stop() }

        let talk = try XCTUnwrap(shion.shown(in: .main))
        XCTAssertEqual(talk.draft.text, "")

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 740),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        let searchRoot = window.contentView?.superview ?? host

        let editor = try XCTUnwrap(firstEditor(in: searchRoot), "Expected MacMessageInput.Editor in main composer")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        try await WindowPicture.settle(0.08)

        // 1. Type initial committed prefix "上午"
        editor.insertText("上午", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil(description: "Initial prefix committed to talk.draft.text") {
            talk.draft.text == "上午" && editor.string == "上午"
        }

        // 2. Start dictation (.listening)
        let clickedDictate = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedDictate)
        try await waitUntil(description: "Dictation reaches .preparing") {
            harness.latestDictation?.state == .preparing
        }
        harness.yield(.listening)
        try await waitUntil(description: "Dictation reaches .listening") {
            harness.latestDictation?.state == .listening
        }

        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        try await WindowPicture.settle(0.05)

        // 3. Simulate Chinese IME marked text composition "jiudian" at the end of "上午"
        editor.setMarkedText(
            "jiudian",
            selectedRange: NSRange(location: 7, length: 0),
            replacementRange: NSRange(location: 2, length: 0)
        )
        XCTAssertTrue(editor.hasMarkedText(), "Editor must hold active IME marked text")
        XCTAssertEqual(editor.string, "上午jiudian")
        XCTAssertEqual(talk.draft.text, "上午", "Uncommitted Pinyin must NOT enter talk.draft.text")

        // 4. Dictation settles "开会" while editor.hasMarkedText() == true
        harness.yield(.settled("开会"))
        try await waitUntil(description: "Settled dictation words append to talk.draft.text without interrupting IME") {
            talk.draft.text == "上午开会"
        }
        XCTAssertTrue(editor.hasMarkedText(), "Settled dictation must NOT cancel active IME marked text")
        XCTAssertEqual(editor.string, "上午jiudian")

        // 5. Commit IME candidate "九点" -> must preserve both "九点" and "开会" AND keep caret right after "九点"
        editor.insertText("九点", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil(description: "IME commit reconciles settled dictation and syncs draft") {
            !editor.hasMarkedText()
                && editor.string == "上午九点开会"
                && talk.draft.text == "上午九点开会"
        }
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "上午九点开会")
        XCTAssertEqual(talk.draft.text, "上午九点开会")
        XCTAssertEqual(
            editor.selectedRange(),
            NSRange(location: 4, length: 0),
            "Caret must stay right after IME-committed '九点' instead of jumping past dictated '开会'"
        )

        // 6. Verify editing earlier text while dictating does NOT yank caret to the end when new words settle
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        harness.yield(.settled("，准时开始"))
        try await waitUntil(description: "Settled dictation appends incrementally while preserving mid-sentence caret") {
            talk.draft.text == "上午九点开会，准时开始"
                && editor.string == "上午九点开会，准时开始"
        }
        XCTAssertEqual(
            editor.selectedRange(),
            NSRange(location: 2, length: 0),
            "Editing earlier text must keep caret in place when dictation appends at the end"
        )
        XCTAssertTrue(editor.undoManager?.canUndo == true, "Incremental dictation append must remain undoable via ⌘Z")

        // 7. Verify IME cancellation (setMarkedText("") + unmarkText()) still appends settled words even when draft == agreed + late
        let endOffset = (editor.string as NSString).length
        editor.setSelectedRange(NSRange(location: endOffset, length: 0))
        editor.setMarkedText(
            "ceshi",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: endOffset, length: 0)
        )
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(talk.draft.text, "上午九点开会，准时开始")

        harness.yield(.settled("，记得带材料"))
        try await waitUntil(description: "Settled dictation recorded in draft while second IME composition is active") {
            talk.draft.text == "上午九点开会，准时开始，记得带材料"
        }
        XCTAssertTrue(editor.hasMarkedText())

        editor.setMarkedText(
            "",
            selectedRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        editor.unmarkText()
        try await waitUntil(description: "Cancelling IME composition still materializes queued settled dictation in editor") {
            !editor.hasMarkedText()
                && editor.string == "上午九点开会，准时开始，记得带材料"
                && talk.draft.text == "上午九点开会，准时开始，记得带材料"
        }
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "上午九点开会，准时开始，记得带材料")
        XCTAssertEqual(talk.draft.text, "上午九点开会，准时开始，记得带材料")

        // 8. Also verify QuickAskPanelController uses the same MacMessageInput IME + dictation reconciliation
        let quickHarness = FakeDictationHarness()
        let quickController = QuickAskPanelController(shion: shion)
        quickController.setAppearanceOverride(.light)
        quickController.setMakeDictationHandler(quickHarness.makeDictationHandler)
        defer { quickController.hidePanel() }

        quickController.showPanel()
        try await WindowPicture.settle(0.35)
        let panel = try XCTUnwrap(quickController.panel)
        panel.animationBehavior = .none
        let panelContent = try XCTUnwrap(panel.contentView)
        let panelSearchRoot = panelContent.superview ?? panelContent
        let quickEditor = try XCTUnwrap(firstEditor(in: panelSearchRoot))
        let quickTalk = try XCTUnwrap(quickController.activeTalk)

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(quickEditor)
        try await WindowPicture.settle(0.05)

        quickEditor.insertText("下午", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil(description: "Quick Ask initial prefix committed") {
            quickTalk.draft.text == "下午"
        }

        let clickedQuickDictate = try await clickRealControl(identifiedBy: "shion.quick.dictate", in: panel)
        XCTAssertTrue(clickedQuickDictate)
        try await waitUntil(description: "Quick Ask dictation reaches .preparing") {
            quickHarness.latestDictation?.state == .preparing
        }
        quickHarness.yield(.listening)
        try await waitUntil(description: "Quick Ask dictation reaches .listening") {
            quickHarness.latestDictation?.state == .listening
        }

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(quickEditor)
        quickEditor.setMarkedText(
            "sandian",
            selectedRange: NSRange(location: 7, length: 0),
            replacementRange: NSRange(location: 2, length: 0)
        )
        XCTAssertTrue(quickEditor.hasMarkedText())
        quickHarness.yield(.settled("评审"))
        try await waitUntil(description: "Quick Ask draft receives settled dictation during IME") {
            quickTalk.draft.text == "下午评审"
        }
        XCTAssertTrue(quickEditor.hasMarkedText())

        quickEditor.insertText("三点", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil(description: "Quick Ask IME commit merges settled dictation and preserves caret") {
            !quickEditor.hasMarkedText()
                && quickEditor.string == "下午三点评审"
                && quickTalk.draft.text == "下午三点评审"
        }
        XCTAssertEqual(quickEditor.selectedRange(), NSRange(location: 4, length: 0))
    }

    // MARK: - 9. Cross-Talk IME Marked Text & Undo Stack Isolation Onto Non-Empty Target Draft

    func testSwitchingTalkDuringIMEMarkedTextToNonEmptyDraftIsolatesIMEAndUndo() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-ime-cross-talk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let server = UITestFakeServer(tokenPrefix: "ime-cross-talk")
        await server.seed("talk-a", turns: 1, title: "讨论甲")
        await server.seed("talk-b", turns: 1, title: "讨论乙")

        let sharedKeys = UITestMemoryKeys()
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: sharedKeys,
            shelfFolder: tempFolder
        )
        defer { shion.stop() }

        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "IME Isolation Test Mac"
        )
        try await waitUntil(description: "Paired online with two seeded talks") {
            shion.link == .online && shion.talks.count >= 2
        }

        let talkA = shion.talk("talk-a")
        let talkB = shion.talk("talk-b")
        talkA.draft.text = "上午"
        talkB.draft.text = "给乙的草稿"
        shion.show(talkA, in: .main)

        try await waitUntil(description: "talk-a shown in main workspace") {
            shion.shown(in: .main)?.id == talkA.id && talkA.lines.count == 2
        }

        let harness = FakeDictationHarness()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionMakeDictation, harness.makeDictationHandler)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 740),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        let searchRoot = window.contentView?.superview ?? host

        try await waitUntil(description: "MacMessageInput.Editor mounts talkA initial draft") {
            self.firstEditor(in: searchRoot)?.string == "上午"
        }
        let editorA = try XCTUnwrap(firstEditor(in: searchRoot))
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editorA)
        try await WindowPicture.settle(0.08)

        // Start dictation on talkA and record a real undoable edit on talkA before IME composition
        let clickedDictate = try await clickRealControl(identifiedBy: "shion.desk.composer.dictate", in: window)
        XCTAssertTrue(clickedDictate)
        try await waitUntil(description: "Dictation reaches .preparing on talkA") {
            harness.latestDictation?.state == .preparing
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editorA)
        harness.yield(.listening, .settled("先沟通，"))
        try await waitUntil(description: "First settled dictation appends to talkA and registers undo action") {
            harness.latestDictation?.state == .listening
                && talkA.draft.text == "上午先沟通，"
                && self.firstEditor(in: searchRoot)?.string == "上午先沟通，"
        }
        XCTAssertTrue(editorA.undoManager?.canUndo == true, "Expected talkA undo stack to be non-empty before switching talks")

        // Begin IME marked text composition on talkA and yield settled dictation while marked text is active
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editorA)
        let endOfA = (editorA.string as NSString).length
        editorA.setSelectedRange(NSRange(location: endOfA, length: 0))
        editorA.setMarkedText(
            "jiu",
            selectedRange: NSRange(location: 3, length: 0),
            replacementRange: editorA.selectedRange()
        )
        XCTAssertTrue(editorA.hasMarkedText())
        XCTAssertEqual(editorA.string, "上午先沟通，jiu")
        XCTAssertEqual(talkA.draft.text, "上午先沟通，")

        harness.yield(.settled("开会"))
        try await waitUntil(description: "Settled dictation queues into talkA.draft.text while IME marked text remains active") {
            talkA.draft.text == "上午先沟通，开会"
        }
        XCTAssertTrue(editorA.hasMarkedText())
        XCTAssertEqual(editorA.string, "上午先沟通，jiu")
        XCTAssertEqual(talkB.draft.text, "给乙的草稿")

        // While editor.hasMarkedText() == true, switch to talkB (which already has non-empty draft "给乙的草稿")
        shion.show(talkB, in: .main)
        try await waitUntil(description: "Switching to talkB discards talkA IME marked text and loads talkB draft") {
            guard let ed = self.firstEditor(in: searchRoot) else { return false }
            return shion.shown(in: .main)?.id == talkB.id
                && !ed.hasMarkedText()
                && ed.string == "给乙的草稿"
        }
        try await WindowPicture.settle(0.12)

        let editorB = try XCTUnwrap(firstEditor(in: searchRoot))
        XCTAssertFalse(editorB.hasMarkedText(), "talkB editor must not retain talkA's marked text")
        XCTAssertEqual(editorB.string, "给乙的草稿")
        XCTAssertEqual(talkB.draft.text, "给乙的草稿")
        XCTAssertFalse(editorB.undoManager?.canUndo == true, "talkA's ⌘Z undo history must not leak into talkB")

        // Even if unmarkText() or undoManager?.undo() (⌘Z) is invoked on talkB, talkB's draft must stay untouched
        editorB.unmarkText()
        editorB.undoManager?.undo()
        try await WindowPicture.settle(0.08)

        XCTAssertFalse(editorB.hasMarkedText())
        XCTAssertEqual(editorB.string, "给乙的草稿")
        XCTAssertEqual(talkB.draft.text, "给乙的草稿")
        XCTAssertEqual(talkA.draft.text, "上午先沟通，开会")

        // Switching back to talkA preserves talkA's agreed draft + settled dictation words (without uncommitted "jiu")
        shion.show(talkA, in: .main)
        try await waitUntil(description: "Switching back to talkA restores talkA's agreed draft plus settled dictation") {
            guard let ed = self.firstEditor(in: searchRoot) else { return false }
            return shion.shown(in: .main)?.id == talkA.id
                && !ed.hasMarkedText()
                && ed.string == "上午先沟通，开会"
        }
        try await WindowPicture.settle(0.08)

        let editorBackA = try XCTUnwrap(firstEditor(in: searchRoot))
        XCTAssertFalse(editorBackA.hasMarkedText())
        XCTAssertEqual(editorBackA.string, "上午先沟通，开会")
        XCTAssertEqual(talkA.draft.text, "上午先沟通，开会")
        XCTAssertEqual(talkB.draft.text, "给乙的草稿")
    }
}
#endif
