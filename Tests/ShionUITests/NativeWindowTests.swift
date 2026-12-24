#if os(macOS)
import AppKit
import ShionProtocol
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
        var debugProbeScreenFrames: [String: NSRect] = [:]
        var debugProbeWindowFrames: [String: NSRect] = [:]
        var allTexts: [String] = []
        var buttonDescriptions: [String] = []

        func screenFrame(for id: String) -> NSRect? {
            debugProbeScreenFrames[id]
                ?? framesByIdentifier[id]
                ?? framesByIdentifier.first(where: { $0.key.hasSuffix(id) })?.value
        }

        @MainActor
        func windowFrame(for id: String, in window: NSWindow) -> NSRect? {
            if let rect = debugProbeWindowFrames[id] {
                return rect
            }
            if let screenRect = framesByIdentifier[id]
                ?? framesByIdentifier.first(where: { $0.key.hasSuffix(id) })?.value {
                return window.convertFromScreen(screenRect)
            }
            return nil
        }
    }

    private static var syntheticMouseEventCounter: Int = 100

    /// Walks both the AppKit `NSView` hierarchy and in-process `NSAccessibility` children
    /// (zero TCC required because all calls stay inside our own `NSWindow` process).
    private func collectAccessibilitySummary(window: NSWindow, rootView: NSView) -> AXSummary {
        var summary = AXSummary()
        var visited = Set<ObjectIdentifier>()

        func recordView(_ view: NSView) {
            let winRect = view.convert(view.bounds, to: nil)
            let screenRect = window.convertToScreen(winRect)
            #if DEBUG
            if let probe = view as? ShionDebugFrameProbeNSView,
               !probe.probeID.isEmpty,
               !view.isHiddenOrHasHiddenAncestor,
               !screenRect.isEmpty {
                summary.debugProbeScreenFrames[probe.probeID] = screenRect
                summary.debugProbeWindowFrames[probe.probeID] = winRect
            } else if let rawID = view.identifier?.rawValue,
                      !rawID.isEmpty,
                      !rawID.hasPrefix("debug.probe."),
                      !screenRect.isEmpty {
                summary.framesByIdentifier[rawID] = screenRect
            }
            #else
            if let rawID = view.identifier?.rawValue,
               !rawID.isEmpty,
               !screenRect.isEmpty {
                summary.framesByIdentifier[rawID] = screenRect
            }
            #endif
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

    private func replaceEditorText(
        _ text: String,
        in window: NSWindow,
        rootView: NSView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let editor = try XCTUnwrap(
            firstEditor(in: rootView),
            "Missing MacMessageInput.Editor in workspace window",
            file: file,
            line: line
        )
        window.makeFirstResponder(editor)
        let fullRange = NSRange(location: 0, length: (editor.string as NSString).length)
        editor.insertText(text, replacementRange: fullRange)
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

    /// Clicks a real UI control in `window` via genuine AppKit `NSButton`, `NSToolbarItem`, in-process `NSAccessibility`,
    /// or real in-window coordinate hit-testing (`NSEvent.mouseEvent` `.leftMouseDown` + `.leftMouseUp`).
    /// Contains zero closure backdoors: if the underlying real control is deleted, this method returns `false` or hits inert background.
    private func clickRealControl(
        identifiedBy targetID: String,
        localizedTitle: String? = nil,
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
                let titleMatch = if let localizedTitle, !localizedTitle.isEmpty {
                    button.title == localizedTitle
                        || button.attributedTitle.string == localizedTitle
                        || button.accessibilityLabel() == localizedTitle
                } else {
                    false
                }
                if matchesAccessibilityIdentifier(button.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(button.accessibilityIdentifier(), targetID: targetID)
                    || titleMatch {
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

        for item in window.toolbar?.items ?? [] {
            let labelMatch = if let localizedTitle, !localizedTitle.isEmpty {
                item.label == localizedTitle || item.paletteLabel == localizedTitle
            } else {
                false
            }
            if matchesAccessibilityIdentifier(item.itemIdentifier.rawValue, targetID: targetID) || labelMatch {
                if let button = item.view as? NSButton, button.isEnabled {
                    try await ensureWindowKey()
                    button.performClick(nil)
                    try await WindowPicture.settle(0.15)
                    return true
                }
                if let view = item.view,
                   let button = allButtons(in: view).first(where: { $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }) {
                    try await ensureWindowKey()
                    button.performClick(nil)
                    try await WindowPicture.settle(0.15)
                    return true
                }
                if let action = item.action {
                    try await ensureWindowKey()
                    if NSApp.sendAction(action, to: item.target, from: item) {
                        try await WindowPicture.settle(0.15)
                        return true
                    }
                }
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
        // Finally, locate a DEBUG geometry probe attached directly to the real SwiftUI button label and
        // dispatch a real hit-tested mouse click through NSApplication -> NSWindow -> NSHostingView.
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

            // If the SwiftUI view was wrapped inside a native AppKit NSButton (e.g. NSToolbarButton), click that NSButton.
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

    private func findSplitViewController(for splitView: NSSplitView) -> NSSplitViewController? {
        if let controller = splitView.delegate as? NSSplitViewController {
            return controller
        }

        var viewQueue: [NSView] = [splitView]
        if let sup = splitView.superview {
            viewQueue.append(sup)
        }
        var index = 0
        while index < viewQueue.count {
            let view = viewQueue[index]
            index += 1
            for sub in view.subviews {
                viewQueue.append(sub)
            }
            var responder: NSResponder? = view
            while let current = responder {
                if let splitController = current as? NSSplitViewController {
                    return splitController
                }
                if let vc = current as? NSViewController {
                    var parentVC = vc.parent
                    while let p = parentVC {
                        if let splitController = p as? NSSplitViewController {
                            return splitController
                        }
                        parentVC = p.parent
                    }
                }
                responder = current.nextResponder
            }
        }
        return nil
    }

    private func isSidebarCollapsed(splitView: NSSplitView, sidebarColumn: NSView) -> Bool {
        if splitView.isSubviewCollapsed(sidebarColumn) || sidebarColumn.isHiddenOrHasHiddenAncestor {
            return true
        }
        if let controller = findSplitViewController(for: splitView),
           let firstItem = controller.splitViewItems.first,
           firstItem.isCollapsed {
            return true
        }
        let visibleInSplit = splitView.bounds.intersection(sidebarColumn.frame)
        return visibleInSplit.isNull || visibleInSplit.width <= 2.0
    }

    private struct SidebarGeometrySample: Equatable {
        let isCollapsed: Bool
        let isSubviewCollapsed: Bool
        let isHidden: Bool
        let frameMinXHalfPt: Int
        let frameWidthHalfPt: Int
        let visibleWidthHalfPt: Int
    }

    private func sampleSidebarGeometry(splitView: NSSplitView, sidebarColumn: NSView) -> SidebarGeometrySample {
        let visible = splitView.bounds.intersection(sidebarColumn.frame)
        let visibleWidthHalfPt = visible.isNull ? 0 : Int((visible.width * 2.0).rounded())
        return SidebarGeometrySample(
            isCollapsed: isSidebarCollapsed(splitView: splitView, sidebarColumn: sidebarColumn),
            isSubviewCollapsed: splitView.isSubviewCollapsed(sidebarColumn),
            isHidden: sidebarColumn.isHiddenOrHasHiddenAncestor,
            frameMinXHalfPt: Int((sidebarColumn.frame.minX * 2.0).rounded()),
            frameWidthHalfPt: Int((sidebarColumn.frame.width * 2.0).rounded()),
            visibleWidthHalfPt: visibleWidthHalfPt
        )
    }

    /// Waits until the sidebar reaches `expectedCollapsed` AND its physical subview frame/visibility remains
    /// completely unchanged for `quietDuration` continuous seconds so in-flight AppKit/SwiftUI split-view
    /// animations and completion callbacks have fully settled before issuing the next toggle.
    private func waitForStableSidebarState(
        splitView: NSSplitView,
        sidebarColumn: NSView,
        expectedCollapsed: Bool,
        minimumExpandedVisibleWidth: CGFloat = 200.0,
        quietDuration: TimeInterval = 0.55,
        timeout: TimeInterval = 4.5,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        var stableSample: SidebarGeometrySample?
        var stableSince: Date?

        while Date() < deadline {
            let current = sampleSidebarGeometry(splitView: splitView, sidebarColumn: sidebarColumn)
            let visible = splitView.bounds.intersection(sidebarColumn.frame)
            let widthSatisfied = expectedCollapsed
                || (!visible.isNull && visible.width >= minimumExpandedVisibleWidth)
            if current.isCollapsed == expectedCollapsed && widthSatisfied {
                if current == stableSample, let since = stableSince {
                    if Date().timeIntervalSince(since) >= quietDuration {
                        return
                    }
                } else {
                    stableSample = current
                    stableSince = Date()
                }
            } else {
                stableSample = nil
                stableSince = nil
            }
            try await WindowPicture.settle(0.04)
        }
        XCTFail("Timed out waiting for stable sidebar state: \(description)", file: file, line: line)
    }

    /// Triggers the window toolbar / split-view sidebar toggle control (`toggleSidebar:`).
    private func triggerSidebarToggle(window: NSWindow, splitView: NSSplitView) -> Bool {
        let toggleSel = #selector(NSSplitViewController.toggleSidebar(_:))
        let searchRoot = window.contentView?.superview ?? window.contentView
        let sidebarSubview = splitView.subviews.first
        let detailSubview = splitView.subviews.count > 1 ? splitView.subviews.last : nil

        // Ensure firstResponder lies in the non-collapsed detail side of splitView so nil-targeted toggleSidebar:
        // always reaches NSSplitViewController even after a modal sheet closes or the sidebar column collapses.
        let currentResponderView = window.firstResponder as? NSView
        let responderInSidebar = sidebarSubview.map { currentResponderView === $0 || currentResponderView?.isDescendant(of: $0) == true } ?? false
        if currentResponderView == nil
            || currentResponderView?.isHiddenOrHasHiddenAncestor == true
            || responderInSidebar
            || !(currentResponderView === splitView || currentResponderView?.isDescendant(of: splitView) == true) {
            if let detailSubview, let editor = firstEditor(in: detailSubview) {
                window.makeFirstResponder(editor)
            } else if let detailSubview {
                window.makeFirstResponder(detailSubview)
            } else {
                window.makeFirstResponder(splitView)
            }
        }

        if let searchRoot {
            for button in allButtons(in: searchRoot) where button.isEnabled && !button.isHiddenOrHasHiddenAncestor {
                let rawID = button.identifier?.rawValue ?? ""
                let axIDOpt: String? = button.accessibilityIdentifier()
                let axID = axIDOpt ?? ""
                if button.action == toggleSel
                    || rawID.localizedCaseInsensitiveContains("toggleSidebar")
                    || axID.localizedCaseInsensitiveContains("toggleSidebar") {
                    let effectiveAction = button.action ?? toggleSel
                    if button.target != nil
                        || NSApp.target(forAction: effectiveAction, to: nil, from: button) != nil {
                        button.performClick(nil)
                        return true
                    }
                }
            }
        }

        for item in window.toolbar?.items ?? [] {
            let itemID = item.itemIdentifier.rawValue
            if item.action == toggleSel
                || itemID.localizedCaseInsensitiveContains("toggleSidebar")
                || itemID.localizedCaseInsensitiveContains("sidebar") {
                if let button = item.view as? NSButton,
                   button.isEnabled,
                   (button.target != nil || NSApp.target(forAction: button.action ?? toggleSel, to: nil, from: button) != nil) {
                    button.performClick(nil)
                    return true
                }
                if let view = item.view,
                   let button = allButtons(in: view).first(where: \.isEnabled),
                   (button.target != nil || NSApp.target(forAction: button.action ?? toggleSel, to: nil, from: button) != nil) {
                    button.performClick(nil)
                    return true
                }
                if let action = item.action, NSApp.sendAction(action, to: item.target, from: item) {
                    return true
                }
            }
        }

        if NSApp.sendAction(toggleSel, to: nil, from: window) {
            return true
        }

        if let controller = findSplitViewController(for: splitView) {
            controller.toggleSidebar(nil)
            return true
        }

        return false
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
            defer { shion.stop() }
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

            // Guard against the 1393pt / 2818pt vertical stretch bug: convert splitView.bounds into host coordinates
            // and verify it matches either full host height (fullSizeContentView) or contentLayoutRect, while top & bottom
            // sidebar controls stay strictly within the toolbar-excluded contentLayoutRect.
            let splitInHost = host.convert(splitView.bounds, from: splitView)
            let matchesFullHost = abs(splitInHost.height - host.bounds.height) <= 2.0
            let matchesLayoutRect = abs(splitInHost.height - window.contentLayoutRect.height) <= 2.0
            XCTAssertTrue(
                matchesFullHost || matchesLayoutRect,
                "\(scenario.label): NSSplitView height in host (\(splitInHost.height)) matches neither host (\(host.bounds.height)) nor contentLayoutRect (\(window.contentLayoutRect.height))"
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
            let toolbarExcludedScreenBounds = window.convertToScreen(window.contentLayoutRect).insetBy(dx: -3, dy: -3)

            for requiredID in ["shion.sidebar.newDiscussion", "shion.sidebar.pairingStatus"] {
                let buttonFrame = try XCTUnwrap(
                    ax.screenFrame(for: requiredID),
                    "\(scenario.label): Sidebar control '\(requiredID)' missing from window hierarchy"
                )
                XCTAssertGreaterThan(buttonFrame.width, 20, "\(scenario.label): '\(requiredID)' has zero/tiny width")
                XCTAssertGreaterThan(buttonFrame.height, 12, "\(scenario.label): '\(requiredID)' has zero/tiny height")
                XCTAssertTrue(
                    toolbarExcludedScreenBounds.contains(buttonFrame),
                    "\(scenario.label): '\(requiredID)' frame \(buttonFrame) fell outside toolbar-excluded contentLayoutRect \(toolbarExcludedScreenBounds)"
                )
            }
        }
    }

    // MARK: - 2. CJK IME Composition, Draft Survival Across Link Transitions & Refused Ask Recovery

    func testCJKIMECompositionAndDraftSurvivalAcrossLinkStateTransitions() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        // Part A: Unpaired desk CJK IME marked composition -> commit into Core's unpaired Shelf talk (surviving ⌘N and quit/reopen)
        let unpairedFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-ui-unpaired-ime-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: unpairedFolder) }

        let unpaired = M2SampleFixtures.makeMultiServerShion(servers: [:], shelfFolder: unpairedFolder)
        unpaired.start()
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
        let initialUnpairedTalk = try XCTUnwrap(unpaired.shown(in: .main))
        XCTAssertEqual(initialUnpairedTalk.sendProblem, Problem(.notPaired))

        window.makeFirstResponder(editor)
        editor.setMarkedText(
            "bangwo",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        try await WindowPicture.settle(0.15)
        XCTAssertTrue(editor.hasMarkedText(), "Expected active CJK marked text composition")
        XCTAssertFalse(editor.showsHint, "Placeholder hint must hide while IME marked text is active")

        let committedDraft = "帮我整理这封回信的开篇语气"
        editor.insertText(committedDraft, replacementRange: editor.markedRange())
        try await WindowPicture.settle(0.2)
        host.layoutSubtreeIfNeeded()

        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertFalse(editor.showsHint)
        XCTAssertEqual(editor.string, committedDraft)
        XCTAssertEqual(unpaired.shown(in: .main)?.draft.text, committedDraft)

        // Pressing ⌘N (newTalk(in: .main)) while unpaired keeps the unsent unpaired draft intact
        let afterCmdN = unpaired.newTalk(in: .main)
        unpaired.show(afterCmdN, in: .main)
        try await WindowPicture.settle(0.15)
        XCTAssertEqual(afterCmdN.draft.text, committedDraft, "Unpaired draft must survive ⌘N newTalk(in: .main)")
        XCTAssertEqual(editor.string, committedDraft)

        // Quitting (stop()) and reopening on the same Shelf folder while unpaired restores the draft from disk
        unpaired.stop()
        let reopenedUnpaired = M2SampleFixtures.makeMultiServerShion(servers: [:], shelfFolder: unpairedFolder)
        defer { reopenedUnpaired.stop() }
        reopenedUnpaired.start()
        XCTAssertEqual(
            reopenedUnpaired.newTalk(in: .main).draft.text,
            committedDraft,
            "Unpaired draft must survive app quit and reopen via Core's unpaired/ Shelf"
        )

        // Part B: Online conversation draft survival & refused-ask Move-to-Draft recovery
        let onlineWithRefused = try Shion.replay(
            M2SampleFixtures.onlineEditorialConversation(language: .zhHans, includeRefusedAsk: true),
            address: M2SampleFixtures.serverURL
        )
        defer { onlineWithRefused.stop() }
        let activeTalk = try XCTUnwrap(onlineWithRefused.shown(in: .main))
        activeTalk.draft.text = "在线讨论里暂存的补充段落"
        XCTAssertEqual(activeTalk.draft.text, "在线讨论里暂存的补充段落")

        let refusedLineExists = activeTalk.lines.contains { line in
            if case .asked(let asked) = line.content {
                return asked.id == "Q3-refused"
                    && asked.unsent
                    && asked.phase == .failed
                    && asked.problem?.code == "unsupported_effort"
            }
            return false
        }
        XCTAssertTrue(refusedLineExists, "Expected refused ask Q3-refused with unsent=true, phase .failed, and unsupported_effort problem")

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
        defer { shion.stop() }
        let talk = try XCTUnwrap(shion.shown(in: .main))
        let expectedFallback = M2SampleFixtures.unknownBlockFallbackText(for: .zhHans)

        let hasUnknownExtensionBlock = talk.lines.contains { line in
            guard case .answered(let answered) = line.content else { return false }
            return answered.blocks.contains { block in
                block.kind == .unknown(type: "future.card", fallback: expectedFallback)
            }
        }
        XCTAssertTrue(
            hasUnknownExtensionBlock,
            "Replay fixture must decode future.card into Block.Kind.unknown"
        )

        // Verify linear-time Markdown image scrubbing against unclosed streaming Wikipedia image URLs (zero ReDoS backtracking)
        let wikiPrefix = "参见示意图 ![architecture](https://upload.wikimedia.org/wikipedia/commons/thumb/a/a7/React-icon.svg/"
        let start = CFAbsoluteTimeGetCurrent()
        for step in 1...25 {
            let chunk = wikiPrefix + String(repeating: "1024px-Long_Segment_Name_", count: step)
            _ = ShionTheme.scrubExternalMarkdownImages(chunk, language: .zhHans)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.25, "Streaming partial image URLs must never trigger catastrophic regex backtracking")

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

        let inertWinRect = try XCTUnwrap(
            ax.windowFrame(for: "shion.talk.inertBlock", in: window),
            "Expected inert extension block frame 'shion.talk.inertBlock' in conversation window"
        )
        XCTAssertGreaterThan(inertWinRect.width, 160)
        XCTAssertGreaterThan(inertWinRect.height, 20)

        // Falsifiable WindowServer glyph check: exclude the leading 34pt info.circle icon and assert rendered text ink pixels
        let captured = try await WindowPicture.capture(window: window)
        let fallbackInkPixels = try WindowPicture.countContrastingInkPixels(
            in: captured,
            window: window,
            rectInWindow: inertWinRect,
            insetLeading: 34
        )
        XCTAssertGreaterThan(
            fallbackInkPixels,
            80,
            "Inert extension block trailing text region must render real visible fallback glyph pixels (got \(fallbackInkPixels))"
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
        XCTAssertEqual(briefDrop.effectiveState(at: now, hasConnectedOnce: true), .online)
        XCTAssertEqual(briefDrop.effectiveState(at: now, hasConnectedOnce: false), .connecting)
        XCTAssertEqual(briefDrop.effectiveState(at: now), .connecting)
        XCTAssertNotNil(briefDrop.remainingOfflineGrace(at: now))
        XCTAssertEqual(briefDrop.remainingOfflineGrace(at: now) ?? 0, 1.2, accuracy: 0.05)

        let prolongedDrop = LinkState.offline(since: now.addingTimeInterval(-2.5), problem: problem)
        XCTAssertFalse(prolongedDrop.isWithinOfflineGrace(at: now))
        XCTAssertEqual(prolongedDrop.effectiveState(at: now, hasConnectedOnce: true), prolongedDrop)
        XCTAssertEqual(prolongedDrop.effectiveState(at: now, hasConnectedOnce: false), prolongedDrop)
        XCTAssertNil(prolongedDrop.remainingOfflineGrace(at: now))
    }

    // MARK: - 5. Interactive Sidebar Collapse/Expand & Pairing Sheet Open/Dismiss Press Verification

    func testInteractiveSidebarToggleAndPairingSheetPressInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shion = try Shion.replay()
        defer { shion.stop() }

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
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
            window.orderOut(nil)
            window.close()
        }

        let searchRoot = window.contentView?.superview ?? host
        let doneButtonTitle = ShionL10n.string("pairing.done_button", language: .zhHans)
        XCTAssertNil(window.attachedSheet, "Pairing Settings sheet must not be attached before clicking pairing status")

        // 0. Negative self-check: when PairingSettingsView omits the real Done ToolbarItem (onDismiss == nil),
        // clickRealControl("shion.pairing.done") MUST return false (zero backdoor closures).
        let (headlessSheetWin, _) = try await makeMountedWindow(
            rootView: PairingSettingsView(shion: shion, onDismiss: nil)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale)
                .environment(\.colorScheme, .light),
            size: NSSize(width: 540, height: 520),
            scheme: .light
        )
        let absentDoneClick = try await clickRealControl(
            identifiedBy: "shion.pairing.done",
            localizedTitle: doneButtonTitle,
            in: headlessSheetWin
        )
        headlessSheetWin.orderOut(nil)
        headlessSheetWin.close()
        window.makeKeyAndOrderFront(nil)
        try await WindowPicture.settle(0.15)
        XCTAssertFalse(
            absentDoneClick,
            "Negative self-check: clicking 'shion.pairing.done' MUST fail when the real Done ToolbarItem is absent"
        )

        // 1. Actually click shion.sidebar.pairingStatus -> verify window.attachedSheet opens -> click real Done ToolbarItem -> verify dismissal
        let clickedPairingStatus = try await clickRealControl(
            identifiedBy: "shion.sidebar.pairingStatus",
            in: window
        )
        XCTAssertTrue(
            clickedPairingStatus,
            "Failed to locate and click 'shion.sidebar.pairingStatus' in workspace window"
        )
        try await waitUntil(timeout: 2.0, description: "Pairing Settings sheet presentation") {
            window.attachedSheet != nil
        }
        let attachedSheet = try XCTUnwrap(
            window.attachedSheet,
            "Clicking 'shion.sidebar.pairingStatus' must open the Pairing Settings sheet"
        )
        try await WindowPicture.settle(0.25)

        let clickedPairingDone = try await clickRealControl(
            identifiedBy: "shion.pairing.done",
            localizedTitle: doneButtonTitle,
            in: attachedSheet
        )
        XCTAssertTrue(
            clickedPairingDone,
            "Failed to locate and click real 'shion.pairing.done' ToolbarItem inside Pairing Settings sheet"
        )
        try await waitUntil(timeout: 2.0, description: "Pairing Settings sheet dismissal") {
            window.attachedSheet == nil
        }
        XCTAssertNil(window.attachedSheet, "Clicking 'shion.pairing.done' must dismiss the Pairing Settings sheet")

        // 2. Collapse and re-expand the real NavigationSplitView sidebar column
        window.makeKeyAndOrderFront(nil)
        try await WindowPicture.settle(0.2)
        let splitView = try XCTUnwrap(firstSplitView(in: searchRoot), "Missing NSSplitView in workspace window")
        let sidebarColumn = try XCTUnwrap(splitView.subviews.first, "Missing sidebar column subview in NSSplitView")
        XCTAssertFalse(isSidebarCollapsed(splitView: splitView, sidebarColumn: sidebarColumn))

        XCTAssertTrue(
            triggerSidebarToggle(window: window, splitView: splitView),
            "Failed to trigger sidebar collapse toggle"
        )
        try await waitForStableSidebarState(
            splitView: splitView,
            sidebarColumn: sidebarColumn,
            expectedCollapsed: true,
            quietDuration: 0.55,
            description: "NSSplitView sidebar column collapse settled"
        )
        XCTAssertTrue(
            isSidebarCollapsed(splitView: splitView, sidebarColumn: sidebarColumn),
            "Sidebar column must collapse after toggleSidebar:"
        )

        if let detailColumn = splitView.subviews.last {
            window.makeFirstResponder(detailColumn)
        }
        XCTAssertTrue(
            triggerSidebarToggle(window: window, splitView: splitView),
            "Failed to trigger sidebar expand toggle"
        )
        try await waitForStableSidebarState(
            splitView: splitView,
            sidebarColumn: sidebarColumn,
            expectedCollapsed: false,
            minimumExpandedVisibleWidth: 200.0,
            quietDuration: 0.45,
            description: "NSSplitView sidebar column expand settled"
        )
        XCTAssertFalse(
            isSidebarCollapsed(splitView: splitView, sidebarColumn: sidebarColumn),
            "Sidebar column must expand back after second toggleSidebar:"
        )
        XCTAssertGreaterThanOrEqual(splitView.bounds.intersection(sidebarColumn.frame).width, 200.0)
    }

    // MARK: - 6. Real-Window Multi-Server Draft Isolation, Device Revocation & First-Pairing Carry-Over

    func testMultiServerDraftIsolationAndFirstPairingCarryOverInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-ui-multiserver-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let serverA = UITestFakeServer(tokenPrefix: "tok-a")
        let serverB = UITestFakeServer(tokenPrefix: "tok-b")
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [
                M2SampleFixtures.serverAURL: serverA,
                M2SampleFixtures.serverBURL: serverB
            ],
            shelfFolder: tempFolder
        )
        defer { shion.stop() }
        shion.start()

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

        // 1) Cold never-paired start: type draft into real MacMessageInput.Editor -> Core stores in unpaired/ -> pair to Server A -> carries over!
        let coldStartDraft = "初次未配对写下的草稿"
        XCTAssertNotNil(shion.shown(in: .main))
        XCTAssertEqual(shion.shown(in: .main)?.sendProblem, Problem(.notPaired))
        try replaceEditorText(coldStartDraft, in: window, rootView: searchRoot)
        try await WindowPicture.settle(0.2)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, coldStartDraft)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, coldStartDraft)

        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "First pairing to Server A reaches .online") {
            shion.link == .online && shion.shown(in: .main) != nil
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverAURL)
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, coldStartDraft)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, coldStartDraft)

        // Complete the initial talk so starting a fresh new talk on Server A allocates a distinct new-main slot
        let firstTalkA = try XCTUnwrap(shion.shown(in: .main))
        firstTalkA.draft.model = UITestFakeServer.defaultModelID
        firstTalkA.send()
        try await waitUntil(description: "Initial talk on Server A receives answer") {
            firstTalkA.lines.count == 2
        }
        try await WindowPicture.settle(0.25)

        // 2) Start a fresh new talk on Server A, set draft "只写给 A 的专属草稿" -> unpair -> pair to Server B (zero leak!)
        let exclusiveDraftA1 = "只写给 A 的专属草稿"
        let freshTalkA = shion.newTalk(in: .main)
        shion.show(freshTalkA, in: .main)
        try await WindowPicture.settle(0.3)
        host.layoutSubtreeIfNeeded()
        XCTAssertNotEqual(freshTalkA.id, firstTalkA.id)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, "")

        try replaceEditorText(exclusiveDraftA1, in: window, rootView: searchRoot)
        try await WindowPicture.settle(0.25)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, exclusiveDraftA1)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, exclusiveDraftA1)

        shion.unpair()
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(shion.shown(in: .main)?.sendProblem, Problem(.notPaired))
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, "")

        try await shion.pair(
            address: M2SampleFixtures.serverBURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Pairing to Server B reaches .online") {
            shion.link == .online && shion.shown(in: .main) != nil
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverBURL)
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, "")

        // 3) Pair back to Server A -> "只写给 A 的专属草稿" is restored automatically!
        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Re-pairing to Server A restores Server A new talk") {
            shion.link == .online && shion.shown(in: .main) != nil
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverAURL)
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, exclusiveDraftA1)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, exclusiveDraftA1)

        // 4) Device revocation on Server A while "被撤权前写给 A 的第二段草稿" is active -> pair to Server B (zero leak!) -> pair back to Server A
        let exclusiveDraftA2 = "被撤权前写给 A 的第二段草稿"
        try replaceEditorText(exclusiveDraftA2, in: window, rootView: searchRoot)
        try await WindowPicture.settle(0.25)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, exclusiveDraftA2)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, exclusiveDraftA2)

        await serverA.revoke()
        try await waitUntil(description: "Server A device revocation transitions shion.link to .unpaired(revoked)") {
            if case .unpaired(let problem) = shion.link {
                return problem?.code == "revoked"
            }
            return false
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(shion.shown(in: .main)?.sendProblem, Problem(.notPaired))
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, "")

        try await shion.pair(
            address: M2SampleFixtures.serverBURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Pairing to Server B after Server A revocation reaches .online") {
            shion.link == .online && shion.shown(in: .main) != nil
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverBURL)
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, "")
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, "")

        await serverA.setRevoked(false)
        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Test Mac"
        )
        try await waitUntil(description: "Re-enabling and pairing back to Server A reaches .online") {
            shion.link == .online && shion.shown(in: .main) != nil
        }
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(shion.serverAddress, M2SampleFixtures.serverAURL)
        XCTAssertEqual(shion.shown(in: .main)?.draft.text, exclusiveDraftA2)
        XCTAssertEqual(try XCTUnwrap(firstEditor(in: searchRoot)).string, exclusiveDraftA2)
    }

    // MARK: - 7. Read Receipts (seen()) Gate: Host Key Window, Tail-in-Viewport & In-Place running -> done

    func testSeenReceiptsRespectHostKeyWindowScrollPositionAndInPlaceTurnCompletion() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-ui-seen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        let baseTime = Date(timeIntervalSince1970: 1_800_100_000)
        let server = UITestFakeServer(tokenPrefix: "tok-seen")
        await server.seed("s-bg", turns: 1, title: "后台主窗讨论", unread: false, updatedAt: baseTime)
        await server.seed("s-scroll", turns: 14, title: "长对话滚动验证", unread: false, longAnswers: true, updatedAt: baseTime)

        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            shelfFolder: tempFolder
        )
        defer { shion.stop() }

        try await shion.pair(
            address: M2SampleFixtures.serverAURL,
            code: UITestFakeServer.validPairingCode,
            deviceName: "Seen Test Mac"
        )
        try await waitUntil(description: "Paired online for seen() tests") {
            shion.link == .online
        }

        let mainTalk = shion.talk("s-bg")
        shion.show(mainTalk, in: .main)
        try await waitUntil(description: "s-bg loaded in main") {
            mainTalk.lines.count == 2
        }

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
        let quickController = QuickAskPanelController(shion: shion)
        quickController.setAppearanceOverride(.light)
        defer {
            quickController.hidePanel()
            window.orderOut(nil)
            window.close()
        }

        // Sequence A: Open Quick Ask so QuickAskVibrancyPanel is keyWindow and main workspace window is behind (not key).
        // Pushing a new unread result to s-bg MUST NOT clear s-bg's unread state while Quick Ask holds key focus!
        quickController.showPanel()
        try await WindowPicture.settle(0.35)
        let quickPanel = try XCTUnwrap(quickController.panel)
        XCTAssertTrue(quickPanel.isKeyWindow, "Quick Ask panel must become keyWindow")
        XCTAssertFalse(window.isKeyWindow, "Main workspace window must resign keyWindow while Quick Ask is active")

        let tBgDone = baseTime.addingTimeInterval(30)
        await server.startStreamingTurn(
            session: "s-bg",
            inputId: "q-bg-2",
            questionText: "后台新来的一问",
            answerId: "a-bg-2",
            runId: "r-bg-2",
            partialText: "正在生成...",
            at: baseTime.addingTimeInterval(20)
        )
        await server.finishStreamingTurn(
            session: "s-bg",
            inputId: "q-bg-2",
            answerId: "a-bg-2",
            runId: "r-bg-2",
            finalText: "后台回答已完成，等待用户切回主窗阅读。",
            finishedAt: tBgDone
        )
        try await waitUntil(description: "s-bg receives 4th line and unread=true while behind Quick Ask") {
            mainTalk.lines.count == 4 && mainTalk.head?.unread == true
        }
        try await WindowPicture.settle(0.45)

        let bgReceiptsWhileBehind = await server.readReceipts.filter { $0.session == "s-bg" }
        XCTAssertTrue(
            bgReceiptsWhileBehind.isEmpty,
            "Background non-key main window must NEVER report seen() while Quick Ask is the keyWindow"
        )
        XCTAssertEqual(mainTalk.head?.unread, true)

        // Sequence B (Quick Ask in-place running -> done without lines.count changing):
        // Bind a 2-line streaming session "q-inplace" in Quick Ask (keyWindow): running -> done keeps lines.count == 2!
        let tQuickStart = baseTime.addingTimeInterval(50)
        let tQuickDone = baseTime.addingTimeInterval(60)
        await server.startStreamingTurn(
            session: "q-inplace",
            inputId: "q-ip-1",
            questionText: "速问原位完成测试",
            answerId: "a-ip-1",
            runId: "r-ip-1",
            partialText: "前半句流式内容",
            at: tQuickStart
        )
        let quickStreamTalk = shion.talk("q-inplace")
        shion.show(quickStreamTalk, in: .quick)
        try await waitUntil(description: "Quick Ask loads 2-line running session") {
            quickStreamTalk.lines.count == 2
        }
        try await WindowPicture.settle(0.35)
        let preFinishQuickReceipts = await server.readReceipts.filter { $0.session == "q-inplace" }
        XCTAssertTrue(preFinishQuickReceipts.isEmpty, "Running turn with unread=false must not emit read receipts")

        await server.finishStreamingTurn(
            session: "q-inplace",
            inputId: "q-ip-1",
            answerId: "a-ip-1",
            runId: "r-ip-1",
            finalText: "前半句流式内容，现已原位完成（行数仍为 2 行）。",
            finishedAt: tQuickDone
        )
        try await waitUntil(description: "Quick Ask reports seen() on running -> done with unchanged line count 2") {
            let receipts = await server.readReceipts.filter { $0.session == "q-inplace" }
            return quickStreamTalk.lines.count == 2
                && receipts.contains(where: { $0.seenThrough == tQuickDone })
                && quickStreamTalk.head?.unread == false
        }

        // Now close Quick Ask and bring Main Window back as keyWindow -> s-bg (at bottom) immediately clears unread!
        quickController.hidePanel()
        window.makeKeyAndOrderFront(nil)
        try await WindowPicture.settle(0.35)
        XCTAssertTrue(window.isKeyWindow)
        try await waitUntil(description: "Focusing Main Window at bottom marks s-bg seen") {
            let receipts = await server.readReceipts.filter { $0.session == "s-bg" }
            return receipts.contains(where: { $0.seenThrough == tBgDone }) && mainTalk.head?.unread == false
        }

        // Sequence C: Scrolled up reading older lines in Main Window -> new unread result at bottom MUST NOT be marked seen
        // until the user actually scrolls down to the tail!
        let scrollTalk = shion.talk("s-scroll")
        scrollTalk.reading = "s-scroll-q0"
        shion.show(scrollTalk, in: .main)
        try await waitUntil(description: "14-turn s-scroll loaded in Main Window") {
            scrollTalk.lines.count == 28
        }
        try await WindowPicture.settle(0.55)
        host.layoutSubtreeIfNeeded()

        let tScrollDone = baseTime.addingTimeInterval(120)
        await server.startStreamingTurn(
            session: "s-scroll",
            inputId: "q-scroll-new",
            questionText: "用户翻看旧记录时新到的一问",
            answerId: "a-scroll-new",
            runId: "r-scroll-new",
            partialText: "底部流式回答...",
            at: baseTime.addingTimeInterval(110)
        )
        await server.finishStreamingTurn(
            session: "s-scroll",
            inputId: "q-scroll-new",
            answerId: "a-scroll-new",
            runId: "r-scroll-new",
            finalText: "底部回答已完成，但此时用户视口仍在顶部第 1 问。",
            finishedAt: tScrollDone
        )
        try await waitUntil(description: "s-scroll receives 30th line and unread=true while scrolled to top") {
            scrollTalk.lines.count == 30 && scrollTalk.head?.unread == true
        }
        try await WindowPicture.settle(0.45)

        let receiptsWhileScrolledUp = await server.readReceipts.filter { $0.session == "s-scroll" }
        XCTAssertTrue(
            receiptsWhileScrolledUp.isEmpty,
            "Scrolled-up conversation must NOT clear unread when tail is outside viewport"
        )
        XCTAssertEqual(scrollTalk.head?.unread, true)

        // Sequence D1: Shrinking window height while the user has scrolled up MUST preserve their reading position
        // (never yanking down to the bottom or clearing unread).
        window.setContentSize(NSSize(width: 780, height: 600))
        try await WindowPicture.settle(0.45)
        host.layoutSubtreeIfNeeded()
        let scrolledUpShrinkAX = collectAccessibilitySummary(window: window, rootView: window.contentView?.superview ?? host)
        XCTAssertNotNil(
            scrolledUpShrinkAX.screenFrame(for: "shion.talk.jumpToLatest"),
            "Shrinking window while scrolled up must preserve scrolled-up state and keep Jump-to-Latest visible"
        )
        let receiptsAfterScrolledUpShrink = await server.readReceipts.filter { $0.session == "s-scroll" }
        XCTAssertTrue(
            receiptsAfterScrolledUpShrink.isEmpty,
            "Shrinking window while scrolled up must NOT yank to bottom or mark unread lines seen"
        )
        XCTAssertEqual(scrollTalk.head?.unread, true)

        // Restore 1080x735 and click "回到最新" (shion.talk.jumpToLatest) to scroll to the tail -> now seen() fires for tScrollDone!
        window.setContentSize(NSSize(width: 1080, height: 735))
        try await WindowPicture.settle(0.35)
        host.layoutSubtreeIfNeeded()
        let clickedJumpToLatest = try await clickRealControl(
            identifiedBy: "shion.talk.jumpToLatest",
            in: window
        )
        XCTAssertTrue(
            clickedJumpToLatest,
            "Expected floating 'shion.talk.jumpToLatest' button while scrolled to top of 30-line conversation"
        )
        try await WindowPicture.settle(0.55)
        host.layoutSubtreeIfNeeded()
        try await waitUntil(description: "Scrolling to bottom via Jump-to-Latest marks s-scroll seen") {
            let receipts = await server.readReceipts.filter { $0.session == "s-scroll" }
            return receipts.contains(where: { $0.seenThrough == tScrollDone })
                && scrollTalk.head?.unread == false
        }

        // Sequence D2: Shrinking window from 1080x735 down to 780x540 while pinned to bottom MUST keep the conversation
        // pinned to the latest answer (directly verifying the 30th answer's bottom copy button stays visible above the composer
        // BEFORE any subsequent message arrives)!
        window.setContentSize(NSSize(width: 780, height: 540))
        try await WindowPicture.settle(0.45)
        host.layoutSubtreeIfNeeded()

        let afterShrinkAX = collectAccessibilitySummary(window: window, rootView: window.contentView?.superview ?? host)
        XCTAssertNil(
            afterShrinkAX.screenFrame(for: "shion.talk.jumpToLatest"),
            "Shrinking window height while pinned to bottom must keep viewport at bottom without showing Jump-to-Latest"
        )
        let lastAnswerCopyRect = try XCTUnwrap(
            afterShrinkAX.windowFrame(for: "shion.talk.copy.a-scroll-new", in: window),
            "Bottom of latest answer row ('shion.talk.copy.a-scroll-new') must remain materialized in viewport right after shrinking to 780x540"
        )
        let composerEditor = try XCTUnwrap(
            firstEditor(in: window.contentView?.superview ?? host),
            "Expected composer MacMessageInput.Editor in shrunk 780x540 window"
        )
        let composerEditorRect = composerEditor.convert(composerEditor.bounds, to: nil)
        XCTAssertGreaterThan(
            lastAnswerCopyRect.minY,
            composerEditorRect.maxY,
            "Latest answer footer (\(lastAnswerCopyRect)) must remain visible above the composer editor (\(composerEditorRect)) right after shrinking to 780x540"
        )
        XCTAssertLessThan(
            lastAnswerCopyRect.maxY,
            window.frame.height,
            "Latest answer footer (\(lastAnswerCopyRect)) must be within the shrunk 780x540 window height"
        )
        let tAfterShrink = baseTime.addingTimeInterval(150)
        await server.startStreamingTurn(
            session: "s-scroll",
            inputId: "q-after-shrink",
            questionText: "窗口缩小至 780x540 后继续跟到底部验证",
            answerId: "a-after-shrink",
            runId: "r-after-shrink",
            partialText: "缩小后流式...",
            at: baseTime.addingTimeInterval(140)
        )
        await server.finishStreamingTurn(
            session: "s-scroll",
            inputId: "q-after-shrink",
            answerId: "a-after-shrink",
            runId: "r-after-shrink",
            finalText: "窗口缩小后底部依然紧贴最新回答，自动上报已读。",
            finishedAt: tAfterShrink
        )
        try await waitUntil(description: "Shrunk 780x540 window stays pinned at bottom and marks new turn seen") {
            let receipts = await server.readReceipts.filter { $0.session == "s-scroll" }
            return receipts.contains(where: { $0.seenThrough == tAfterShrink })
                && scrollTalk.head?.unread == false
        }
    }

    // MARK: - 8. PR #10 UI Wiring: Existing Unfetched Talk Placeholder, Default Effort Reset & ReadingPart Restoration

    func testExistingUnfetchedTalkPlaceholderDefaultEffortResetAndReadingPartRestorationInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-m2-pr10-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let serverURL = URL(string: "https://pr10.shion.test")!
        let server = UITestFakeServer(tokenPrefix: "pr10")
        let longBody = (1...45).map { "第 \($0) 段长回答正文：用于验证 Talk.readingPart 在多屏长回答中能恢复到中间阅读位置，而不是直接跳到底部。" }
            .joined(separator: "\n\n")
        await server.seed("s-existing", turns: 1, title: "既有讨论离线重开")
        await server.startStreamingTurn(
            session: "s-long",
            inputId: "q-long-1",
            questionText: "请写一段多屏长回答",
            answerId: "a-long-1",
            runId: "r-long-1",
            partialText: "思考中",
            at: Date(timeIntervalSince1970: 1_800_002_000)
        )
        await server.finishStreamingTurn(
            session: "s-long",
            inputId: "q-long-1",
            answerId: "a-long-1",
            runId: "r-long-1",
            finalText: longBody,
            finishedAt: Date(timeIntervalSince1970: 1_800_002_010)
        )

        let keys = UITestMemoryKeys(Access(address: serverURL, token: "pr10-1"))
        let first = M2SampleFixtures.makeMultiServerShion(
            servers: [serverURL: server],
            keys: keys,
            shelfFolder: shelfFolder
        )
        first.start()
        try await waitUntil(description: "First Shion connects") {
            first.link == .online
        }

        // 1. Default effort reset: send once with "high", then open a new talk -> inherits "high" -> reset to nil -> sends effort == nil
        let firstNew = first.newTalk(in: .main)
        first.show(firstNew, in: .main)
        firstNew.draft.model = UITestFakeServer.defaultModelID
        firstNew.effort = "high"
        firstNew.draft.text = "先用高强度发一句"
        firstNew.send()
        try await waitUntil(description: "First high-effort ask delivered") {
            await server.bodies.count == 1
        }

        let secondNew = first.newTalk(in: .main)
        first.show(secondNew, in: .main)
        XCTAssertEqual(secondNew.effort, "high", "New talk must initially inherit previous high effort")
        secondNew.effort = nil
        XCTAssertNil(secondNew.effort, "Setting talk.effort = nil must override inherited effort back to Default")
        secondNew.draft.text = "切回默认强度再发一句"
        secondNew.send()
        try await waitUntil(description: "Second default-effort ask delivered") {
            await server.bodies.count == 2
        }
        let allBodies = await server.bodies
        XCTAssertEqual(allBodies.count, 2)
        let secondBody = try XCTUnwrap(allBodies.dropFirst().first)
        let secondAsk = try XCTUnwrap(try? Wire.decode(Ask.self, from: secondBody))
        XCTAssertNil(secondAsk.effort, "Sending after talk.effort = nil must omit effort on the wire")

        // 2. Point .main to s-existing, quit, go offline, and reopen -> !talk.isNew && talk.lines.isEmpty must render pendingExisting (never emptyWelcome)
        let existingBeforeQuit = first.talk("s-existing")
        first.show(existingBeforeQuit, in: .main)
        try await waitUntil(description: "s-existing loads before quit") {
            existingBeforeQuit.lines.count == 2
        }
        first.stop()

        await server.setUp(false)
        let reopenedOffline = M2SampleFixtures.makeMultiServerShion(
            servers: [serverURL: server],
            keys: keys,
            shelfFolder: shelfFolder
        )
        defer { reopenedOffline.stop() }
        reopenedOffline.start()

        let reopenedTalk = try XCTUnwrap(reopenedOffline.shown(in: .main))
        XCTAssertFalse(reopenedTalk.isNew, "Reopened existing talk must have isNew == false even before lines arrive")
        XCTAssertTrue(reopenedTalk.lines.isEmpty)

        let view = ShionRootWorkspaceView(shion: reopenedOffline, deskStyle: .flatEditorialPaper)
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
        let offlineAX = collectAccessibilitySummary(window: window, rootView: searchRoot)
        XCTAssertNotNil(
            offlineAX.screenFrame(for: "shion.talk.pendingExisting"),
            "Unfetched existing talk (!isNew && lines.isEmpty) must display 'shion.talk.pendingExisting'"
        )
        XCTAssertNil(
            offlineAX.screenFrame(for: "shion.desk.emptyWelcome"),
            "Unfetched existing talk (!isNew) must NEVER display '今天想一起梳理什么？' empty-desk welcome"
        )

        // 3. Reconnect and open s-long with reading = "a-long-1", readingPart = 0.3 -> restores mid-answer (not pinned to bottom!)
        await server.setUp(true)
        reopenedOffline.reconnect()
        try await waitUntil(description: "reopenedOffline reconnects") {
            reopenedOffline.link == .online
        }

        let longTalk = reopenedOffline.talk("s-long")
        longTalk.reading = "a-long-1"
        longTalk.readingPart = 0.3
        reopenedOffline.show(longTalk, in: .main)
        try await waitUntil(description: "s-long loads 2 lines with multi-screen answer") {
            longTalk.lines.count == 2
        }
        try await WindowPicture.settle(0.65)
        host.layoutSubtreeIfNeeded()

        // Because readingPart = 0.3 positioned the viewport partway down the multi-screen answer (far above the bottom),
        // s-long's unread badge must NOT have been marked seen yet!
        let longReceiptsAtMid = await server.readReceipts.filter { $0.session == "s-long" }
        XCTAssertTrue(
            longReceiptsAtMid.isEmpty,
            "Restoring readingPart = 0.3 on a multi-screen answer must keep viewport mid-answer (not jump to bottom and clear unread)"
        )
        XCTAssertEqual(longTalk.reading, "a-long-1")
    }

    // MARK: - 9. PR #12 SearchBlock Rendering, WindowServer Glyph Verification & 3+ Search Folding

    func testSearchBlocksRenderFixture07AndFoldConsecutiveSearchesInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture07URL = repoRoot.appendingPathComponent("protocol/fixtures/07-search-handoff.jsonl")
        let rawFixture = try String(contentsOf: fixture07URL, encoding: .utf8)
        let replayLines = rawFixture
            .split(separator: "\n")
            .filter { !$0.contains(#""step":"expect""#) }
            .joined(separator: "\n")

        let shion = try Shion.replay(replayLines, address: M2SampleFixtures.serverURL)
        defer { shion.stop() }
        let talk = try XCTUnwrap(shion.shown(in: .main))
        XCTAssertEqual(talk.lines.count, 4, "Fixture 07 final state must contain Q1, A1, Q2, A2")

        let (window, host) = try await makeMountedWindow(
            rootView: ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale)
                .environment(\.colorScheme, .light),
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        let searchRoot = window.contentView?.superview ?? host
        let ax = collectAccessibilitySummary(window: window, rootView: searchRoot)
        let shot = try await WindowPicture.capture(window: window)

        for searchID in ["S1", "S2", "S3"] {
            let probeKey = "shion.talk.search.\(searchID)"
            let rect = try XCTUnwrap(
                ax.windowFrame(for: probeKey, in: window),
                "Expected rendered search row '\(probeKey)' from fixture 07 in conversation window"
            )
            let inkPixels = try WindowPicture.countContrastingInkPixels(
                in: shot,
                window: window,
                rectInWindow: rect,
                insetLeading: 30
            )
            XCTAssertGreaterThan(
                inkPixels,
                50,
                "Search block '\(searchID)' must render visible localized query text glyphs (got \(inkPixels) pixels)"
            )
        }

        // Unit-verify pure-search returns empty string/false and exact leading indentation & trailing newline preservation after a search block
        let pureSearchBlocks: [ShionKit.Block] = [
            ShionKit.Block(id: "s-pure", kind: .search(Search(query: "仅搜索", tool: "demo_search", state: .done)))
        ]
        XCTAssertFalse(ConversationLineRow.hasCopyableAnswerText(in: pureSearchBlocks))
        XCTAssertEqual(ConversationLineRow.copyableAnswerText(in: pureSearchBlocks), "")

        let searchThenIndentedBlocks: [ShionKit.Block] = [
            ShionKit.Block(id: "s-only", kind: .search(Search(query: "缩进规范", tool: "demo_search", state: .done))),
            ShionKit.Block(id: "t-indent", kind: .text("    print(1)\n    print(2)\n"))
        ]
        XCTAssertTrue(ConversationLineRow.hasCopyableAnswerText(in: searchThenIndentedBlocks))
        XCTAssertEqual(
            ConversationLineRow.copyableAnswerText(in: searchThenIndentedBlocks),
            "    print(1)\n    print(2)\n",
            "Leading indentation and trailing newline must never be stripped when copying an answer"
        )

        // Also verify 3 consecutive completed (.done) searches fold into one expandable summary pill,
        // and prose on BOTH sides of the search group (including CJK + 4-space indented code) copies verbatim
        // into an isolated NSPasteboard without touching NSPasteboard.general.
        let threeSearchJSONL = """
        {"step":"send","frame":{"type":"subscribe","sub":"s3","scope":"session","sessionId":"S-fold"}}
        {"step":"receive","frame":{"type":"snapshot","sub":"s3","n":0,"value":{"type":"session","summary":{"type":"summary","sessionId":"S-fold","activeBranchId":"B1","origin":"user","modelId":"anthropic/claude-sonnet-4-6","state":"idle","unread":false,"needsAction":false,"updatedAt":"2026-12-24T09:00:00Z","title":"三次连查"},"hasOlder":false,"lines":[{"type":"input","inputId":"QF1","phase":"done","at":"2026-12-24T09:00:00Z","text":"连查三处记录"},{"type":"answer","answerId":"AF1","runId":"RF1","inputIds":["QF1"],"modelId":"anthropic/claude-sonnet-4-6","blocks":[{"type":"text","id":"TF0","text":"先查三处中文记录，再给出缩进代码："},{"type":"search","id":"F1","fallbackText":"第一处","data":{"tool":"demo_search","query":"春季日程表","state":"done"}},{"type":"search","id":"F2","fallbackText":"第二处","data":{"tool":"demo_search","query":"教室借用单","state":"done"}},{"type":"search","id":"F3","fallbackText":"第三处","data":{"tool":"demo_search","query":"评委回执","state":"done"}},{"type":"text","id":"TF1","text":"    print(1)\\n    print(\\"三处都核对完毕。\\")\\n"}],"phase":"done","at":"2026-12-24T09:00:05Z"}]}}}
        """
        let foldedShion = try Shion.replay(threeSearchJSONL, address: M2SampleFixtures.serverURL)
        defer { foldedShion.stop() }

        let isolatedBoard = NSPasteboard.withUniqueName()
        let isolatedBoardName = isolatedBoard.name.rawValue
        defer { isolatedBoard.releaseGlobally() }

        let (foldWin, foldHost) = try await makeMountedWindow(
            rootView: ShionRootWorkspaceView(shion: foldedShion, deskStyle: .flatEditorialPaper)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale)
                .environment(\.colorScheme, .light)
                .environment(\.shionPasteboardName, isolatedBoardName),
            size: NSSize(width: 1080, height: 735),
            scheme: .light
        )
        defer {
            foldWin.orderOut(nil)
            foldWin.close()
        }

        let foldRoot = foldWin.contentView?.superview ?? foldHost
        let beforeExpandAX = collectAccessibilitySummary(window: foldWin, rootView: foldRoot)
        let groupKey = "shion.talk.searchGroup.search-group-F1"
        XCTAssertNotNil(beforeExpandAX.screenFrame(for: groupKey), "3 consecutive done searches must fold into '\(groupKey)'")
        XCTAssertNil(beforeExpandAX.screenFrame(for: "shion.talk.search.F2"), "Folded search F2 must stay hidden before expansion")

        let expanded = try await clickRealControl(identifiedBy: groupKey, in: foldWin)
        XCTAssertTrue(expanded, "Clicking folded search group summary pill must succeed")
        try await waitUntil(timeout: 1.5, description: "Folded search group expands to reveal F1, F2, F3") {
            let afterAX = self.collectAccessibilitySummary(window: foldWin, rootView: foldRoot)
            return afterAX.screenFrame(for: "shion.talk.search.F1") != nil
                && afterAX.screenFrame(for: "shion.talk.search.F2") != nil
                && afterAX.screenFrame(for: "shion.talk.search.F3") != nil
        }

        // Verify clicking the full-answer copy button writes prose on both sides of the tool search verbatim
        // (preserving 4-space indentation and trailing newline) into the isolated test pasteboard.
        try await WindowPicture.settle(0.15)
        foldHost.layoutSubtreeIfNeeded()
        let copied = try await clickRealControl(identifiedBy: "shion.talk.copy.AF1", in: foldWin)
        XCTAssertTrue(copied, "Expected 'shion.talk.copy.AF1' copy button on completed answer row")
        XCTAssertEqual(
            isolatedBoard.string(forType: .string),
            "先查三处中文记录，再给出缩进代码：\n\n    print(1)\n    print(\"三处都核对完毕。\")\n",
            "Copy Full Answer must preserve CJK prose on both sides of tool blocks plus leading indentation and trailing newlines"
        )
    }
}
#endif
