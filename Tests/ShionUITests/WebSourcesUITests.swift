#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import Foundation
import Prose
import ShionProtocol
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

@MainActor
private final class CapturedWebSourceOpens {
    var files: [(attached: Attached, url: URL)] = []
    var webURLs: [URL] = []
}

private struct PairedWebSourcesKeys: Keys {
    let address: URL
    func load() throws -> Access? {
        Access(address: address, token: "web-sources-paired-token")
    }
    func save(_ access: Access?) throws {}
}

private actor WebSourcesTestServer: Server {
    private let sessionID: String
    private let hasOlder: Bool
    private let files: [String: Data]
    private var availableFiles: Set<String>
    private var summary: SessionSummary
    private let sessionLines: [ShionProtocol.Line]
    private var live: WebSourcesTestConnection?
    private var indexSub: (sub: String, n: Int)?
    private var sessionWatchers: [String: Int] = [:]
    private(set) var fetchCounts: [String: Int] = [:]
    private var gateFetches = false
    private var fetchGates: [CheckedContinuation<Bool, Never>] = []

    init(
        sessionID: String,
        title: String,
        hasOlder: Bool = false,
        files: [String: Data],
        initiallyAvailableFiles: Set<String>? = nil,
        sessionLines: [ShionProtocol.Line]
    ) {
        self.sessionID = sessionID
        self.hasOlder = hasOlder
        self.files = files
        self.availableFiles = initiallyAvailableFiles ?? Set(files.keys)

        let t1 = Date(timeIntervalSince1970: 1_798_115_205)
        self.summary = SessionSummary(
            sessionId: sessionID,
            title: title,
            activeBranchId: "B",
            origin: .user,
            modelId: "local",
            state: .idle,
            unread: true,
            needsAction: false,
            updatedAt: t1
        )
        self.sessionLines = sessionLines
    }

    func setFileAvailable(_ available: Bool, for fileHash: String) {
        if available {
            availableFiles.insert(fileHash)
        } else {
            availableFiles.remove(fileHash)
        }
    }

    func fetchCount(for fileHash: String) -> Int {
        fetchCounts[fileHash, default: 0]
    }

    func setGateFetches(_ enabled: Bool) {
        gateFetches = enabled
    }

    func gatedFetchCount() -> Int {
        fetchGates.count
    }

    func releaseFetch(at index: Int, succeed: Bool) {
        guard fetchGates.indices.contains(index) else { return }
        fetchGates[index].resume(returning: succeed)
    }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        PairResponse(deviceId: "dev-web", deviceToken: "web-sources-paired-token")
    }

    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        throw .refused(status: 409, Problem(code: "model_busy", params: [:]))
    }

    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        StopResult(requestId: stop.requestId, target: stop.target, stopApplied: false, outcome: .alreadyFinished)
    }

    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        throw .refused(status: 409, Problem(code: "retry_unavailable", params: [:]))
    }

    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary {
        guard session == sessionID else {
            throw .refused(status: 404, Problem(code: "unavailable", params: [:]))
        }
        if summary.unread && read.seenThrough >= summary.updatedAt {
            summary.unread = false
            if var idx = indexSub {
                idx.n += 1
                indexSub = idx
                sendFrame(.put(Put(sub: idx.sub, n: idx.n, item: .summary(summary))))
            }
            for (sub, n) in sessionWatchers {
                let nextN = n + 1
                sessionWatchers[sub] = nextN
                sendFrame(.put(Put(sub: sub, n: nextN, item: .summary(summary))))
            }
        }
        return summary
    }

    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        UploadState(received: size, complete: true)
    }

    func fetch(_ file: String, to place: URL) async throws(ServerError) {
        fetchCounts[file, default: 0] += 1
        if gateFetches {
            let shouldSucceed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                fetchGates.append(cont)
            }
            if !shouldSucceed {
                throw .unreachable(Problem(.serverNotFound))
            }
        }
        guard availableFiles.contains(file), let data = files[file] else {
            throw .refused(status: 404, Problem(code: "file_missing", params: [:]))
        }
        do {
            try FileManager.default.createDirectory(
                at: place.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: place, options: .atomic)
        } catch {
            throw .unreachable(Problem(.disk))
        }
    }

    func connect() async throws(ServerError) -> any Connection {
        let conn = WebSourcesTestConnection(server: self)
        live = conn
        indexSub = nil
        sessionWatchers = [:]
        return conn
    }

    fileprivate func heard(_ data: Data) {
        guard let frame = try? Wire.decode(ClientFrame.self, from: data) else { return }
        switch frame {
        case .subscribeIndex(let ask):
            indexSub = (ask.sub, 0)
            let models = [
                Model(
                    id: "local",
                    name: "Local Demo",
                    provider: "Shion",
                    account: "本机",
                    billing: "local",
                    supportsImages: false,
                    efforts: [],
                    available: true
                )
            ]
            let bootstrap = Bootstrap(
                serverVersion: "0.2.0",
                models: models,
                sessions: [summary],
                pendingActionCount: 0
            )
            sendFrame(.snapshot(Snapshot(sub: ask.sub, n: 0, value: .index(bootstrap))))

        case .subscribeSession(let ask):
            guard ask.sessionId == sessionID else {
                sendFrame(.gone(Gone(sub: ask.sub, n: 0, reason: .unavailable)))
                return
            }
            sessionWatchers[ask.sub] = 0
            sendFrame(
                .snapshot(
                    Snapshot(
                        sub: ask.sub,
                        n: 0,
                        value: .session(SessionView(summary: summary, lines: sessionLines, hasOlder: hasOlder))
                    )
                )
            )

        case .unsubscribe(let ask):
            sessionWatchers.removeValue(forKey: ask.sub)

        case .unknown:
            break
        }
    }

    private func sendFrame(_ frame: ServerFrame) {
        if let encoded = try? Wire.encode(frame) {
            live?.deliver(encoded)
        }
    }
}

private final class WebSourcesTestConnection: Connection {
    private let server: WebSourcesTestServer
    private let stream: AsyncStream<Data>
    private let input: AsyncStream<Data>.Continuation
    private let reader: Reader

    actor Reader {
        var next: AsyncStream<Data>.Iterator
        init(_ s: AsyncStream<Data>) { next = s.makeAsyncIterator() }
        func read() async -> Data? {
            var i = next
            let d = await i.next(isolation: self)
            next = i
            return d
        }
    }

    init(server: WebSourcesTestServer) {
        self.server = server
        (stream, input) = AsyncStream.makeStream()
        reader = Reader(stream)
    }

    func deliver(_ data: Data) { input.yield(data) }
    func send(_ message: Data) async throws(ServerError) { await server.heard(message) }
    func receive() async throws(ServerError) -> Data {
        guard let data = await reader.read() else {
            throw .unreachable(Problem(.connectionLost))
        }
        return data
    }
    func ping() async throws(ServerError) {}
    func close() { input.finish() }
}

@MainActor
final class WebSourcesUITests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 3_400

    private static let calendarSnapshotHash = "ee8177f617c03df8d0e05810535c5afe17ec87a5ee002faa3b329ec08738b5b3"
    private static let calendarSnapshotText = "示例图书馆开放时间\n本周六 10:00 至 16:00 开放。\n"

    private static let eventsUncitedHash = "c4066314efe40b1bec32465907596b1e064890a4e2e3f40bf1ea85ef6d76388c"
    private static let eventsUncitedText = "活动通知\n周日下午二楼阅览室举办古籍修复讲座。\n"

    private static let rosterUnsafeHash = "91ab72d5e804c6b12f3a884107d92e55c13b70f4a66d8e123490ab56cd78ef01"
    private static let rosterUnsafeText = "内网排班表\n周六值班馆员：林、佐藤。\n"

    private static let ftpMirrorHash = "55bc89e1f203d4c56a7b992108e43f66d24c81a5b77e9f234501bc67de89fa12"
    private static let ftpMirrorText = "旧版归档镜像\n历史冬季闭馆时间记录。\n"

    // MARK: - Window, Popover & Real Control Inspection / Click Helpers

    private struct AXSummary {
        var framesByIdentifier: [String: NSRect] = [:]
        var labelsByIdentifier: [String: String] = [:]
        var debugProbeScreenFrames: [String: NSRect] = [:]
        var debugProbeRootWindowFrames: [String: NSRect] = [:]
        var allTexts: [String] = []

        func containsText(_ needle: String) -> Bool {
            if allTexts.contains(where: { $0.contains(needle) }) {
                return true
            }
            return labelsByIdentifier.values.contains { $0.contains(needle) }
        }

        func screenFrame(for id: String) -> NSRect? {
            debugProbeScreenFrames[id]
                ?? framesByIdentifier[id]
                ?? framesByIdentifier.first(where: { $0.key.hasSuffix(id) })?.value
        }

        func label(for id: String) -> String? {
            labelsByIdentifier[id]
                ?? labelsByIdentifier.first(where: { $0.key.hasSuffix(id) })?.value
        }

        @MainActor
        func windowFrame(for id: String, in rootWindow: NSWindow) -> NSRect? {
            if let rect = debugProbeRootWindowFrames[id] {
                return rect
            }
            if let screenRect = screenFrame(for: id) {
                return rootWindow.convertFromScreen(screenRect)
            }
            return nil
        }

        func matchingIdentifiers(prefix: String) -> Set<String> {
            let probeMatches = debugProbeScreenFrames.keys.filter { $0.hasPrefix(prefix) }
            let axMatches = framesByIdentifier.keys.compactMap { key -> String? in
                if key.hasPrefix(prefix) { return key }
                if let range = key.range(of: prefix) {
                    return String(key[range.lowerBound...])
                }
                return nil
            }
            return Set(probeMatches).union(axMatches)
        }
    }

    private func associatedWindows(for rootWindow: NSWindow, popoversFirst: Bool = false) -> [NSWindow] {
        var descendants: [NSWindow] = []
        var seen = Set<ObjectIdentifier>([ObjectIdentifier(rootWindow)])

        func collectChildren(of parent: NSWindow) {
            if let sheet = parent.attachedSheet, seen.insert(ObjectIdentifier(sheet)).inserted {
                descendants.append(sheet)
                collectChildren(of: sheet)
            }
            for child in parent.childWindows ?? [] where seen.insert(ObjectIdentifier(child)).inserted {
                descendants.append(child)
                collectChildren(of: child)
            }
        }

        collectChildren(of: rootWindow)

        for appWin in NSApp.windows where appWin.isVisible && appWin !== rootWindow {
            var ancestor = appWin.parent
            var attachedToRoot = false
            while let current = ancestor {
                if current === rootWindow {
                    attachedToRoot = true
                    break
                }
                ancestor = current.parent
            }
            let isPopoverWindow = NSStringFromClass(type(of: appWin)).localizedCaseInsensitiveContains("Popover")
            if (attachedToRoot || isPopoverWindow), seen.insert(ObjectIdentifier(appWin)).inserted {
                descendants.append(appWin)
                collectChildren(of: appWin)
            }
        }

        return popoversFirst ? (descendants + [rootWindow]) : ([rootWindow] + descendants)
    }

    private func collectAccessibilitySummary(rootWindow: NSWindow) -> AXSummary {
        var summary = AXSummary()
        var visited = Set<ObjectIdentifier>()

        for candidateWindow in associatedWindows(for: rootWindow, popoversFirst: false) {
            guard let candidateRoot = candidateWindow.contentView?.superview ?? candidateWindow.contentView else {
                continue
            }

            func recordView(_ view: NSView) {
                let winRect = view.convert(view.bounds, to: nil)
                let screenRect = candidateWindow.convertToScreen(winRect)
                #if DEBUG
                if let probe = view as? ShionDebugFrameProbeNSView,
                   !probe.probeID.isEmpty,
                   !view.isHiddenOrHasHiddenAncestor,
                   screenRect.width > 1,
                   screenRect.height > 1 {
                    summary.debugProbeScreenFrames[probe.probeID] = screenRect
                    if candidateWindow === rootWindow {
                        summary.debugProbeRootWindowFrames[probe.probeID] = winRect
                    }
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
                let axLabelOpt: String? = view.accessibilityLabel()
                let buttonTitleOpt: String? = (view as? NSButton)?.title
                for text in [axLabelOpt, buttonTitleOpt].compactMap({ $0 }) where !text.isEmpty {
                    summary.allTexts.append(text)
                }
                if !axID.isEmpty, !screenRect.isEmpty {
                    summary.framesByIdentifier[axID] = screenRect
                    if let resolvedLabel = [axLabelOpt, buttonTitleOpt].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
                        summary.labelsByIdentifier[axID] = resolvedLabel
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
                    let protoLabelOpt: String? = proto.accessibilityLabel()
                    let protoTitleOpt: String? = proto.accessibilityTitle()
                    let protoValueOpt: String? = proto.accessibilityValue() as? String
                    for text in [protoLabelOpt, protoTitleOpt, protoValueOpt].compactMap({ $0 }) where !text.isEmpty {
                        summary.allTexts.append(text)
                    }
                    let frame = proto.accessibilityFrame()
                    if !ident.isEmpty, frame.width > 0, frame.height > 0 {
                        summary.framesByIdentifier[ident] = frame
                        if let axLabel = protoLabelOpt ?? protoTitleOpt ?? protoValueOpt, !axLabel.isEmpty {
                            summary.labelsByIdentifier[ident] = axLabel
                        }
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
                    for text in legacy.texts where !text.isEmpty {
                        summary.allTexts.append(text)
                    }
                    if !legacy.identifier.isEmpty,
                       legacy.frame.width > 0,
                       legacy.frame.height > 0,
                       summary.framesByIdentifier[legacy.identifier] == nil {
                        summary.framesByIdentifier[legacy.identifier] = legacy.frame
                    }
                    if !legacy.identifier.isEmpty,
                       let firstText = legacy.texts.first(where: { !$0.isEmpty }),
                       summary.labelsByIdentifier[legacy.identifier] == nil {
                        summary.labelsByIdentifier[legacy.identifier] = firstText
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

            recordView(candidateRoot)
            walkAX(candidateWindow)
            walkAX(candidateRoot)
        }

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

        try await WindowPicture.settle(0.6)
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
            try await WindowPicture.settle(0.035)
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
        in rootWindow: NSWindow
    ) async throws -> Bool {
        let windows = associatedWindows(for: rootWindow, popoversFirst: true)

        func prepareKeyWindowIfAppropriate(for targetWindow: NSWindow) async throws {
            let hasOpenChildPopover = windows.contains { $0 !== rootWindow && $0.isVisible }
            if targetWindow === rootWindow, !hasOpenChildPopover, !rootWindow.isKeyWindow {
                rootWindow.makeKey()
                try await WindowPicture.settle(0.08)
            }
        }

        for candidateWindow in windows {
            guard let searchRoot = candidateWindow.contentView?.superview ?? candidateWindow.contentView else {
                continue
            }

            for button in allButtons(in: searchRoot) where button.isEnabled && !button.isHiddenOrHasHiddenAncestor {
                let buttonAXID: String? = button.accessibilityIdentifier()
                if matchesAccessibilityIdentifier(button.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(buttonAXID, targetID: targetID) {
                    try await prepareKeyWindowIfAppropriate(for: candidateWindow)
                    button.performClick(nil)
                    try await WindowPicture.settle(0.18)
                    return true
                }
            }

            func findIdentifiedWrapperButton(in view: NSView) -> NSButton? {
                #if DEBUG
                let isDebugProbe = (view is ShionDebugFrameProbeNSView)
                #else
                let isDebugProbe = false
                #endif
                let viewAXID: String? = view.accessibilityIdentifier()
                if !isDebugProbe,
                   (matchesAccessibilityIdentifier(view.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(viewAXID, targetID: targetID)),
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
                try await prepareKeyWindowIfAppropriate(for: candidateWindow)
                wrappedButton.performClick(nil)
                try await WindowPicture.settle(0.18)
                return true
            }
        }

        var visited = Set<ObjectIdentifier>()

        func searchAX(_ node: AnyObject) -> Bool {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return false }

            if let proto = node as? any NSAccessibilityProtocol {
                let protoID: String? = proto.accessibilityIdentifier()
                if matchesAccessibilityIdentifier(protoID, targetID: targetID) {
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

        for candidateWindow in windows {
            let searchRoot = candidateWindow.contentView?.superview ?? candidateWindow.contentView
            if searchAX(candidateWindow) || (searchRoot.map(searchAX) == true) {
                try await WindowPicture.settle(0.18)
                return true
            }
        }

        #if DEBUG
        for candidateWindow in windows {
            guard let searchRoot = candidateWindow.contentView?.superview ?? candidateWindow.contentView else {
                continue
            }

            func findDebugProbe(in view: NSView) -> ShionDebugFrameProbeNSView? {
                if let probe = view as? ShionDebugFrameProbeNSView,
                   probe.probeID == targetID,
                   probe.window === candidateWindow,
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

            if let probe = findDebugProbe(in: searchRoot) {
                try await prepareKeyWindowIfAppropriate(for: candidateWindow)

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
                    continue
                }

                Self.syntheticMouseEventCounter &+= 1
                let eventNum = Self.syntheticMouseEventCounter
                let now = ProcessInfo.processInfo.systemUptime
                guard let down = NSEvent.mouseEvent(
                    with: .leftMouseDown,
                    location: windowPoint,
                    modifierFlags: [],
                    timestamp: now,
                    windowNumber: candidateWindow.windowNumber,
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
                    windowNumber: candidateWindow.windowNumber,
                    context: nil,
                    eventNumber: eventNum,
                    clickCount: 1,
                    pressure: 0.0
                ) else {
                    continue
                }

                NSApp.postEvent(down, atStart: false)
                NSApp.postEvent(up, atStart: false)
                try await WindowPicture.settle(0.25)
                return true
            }
        }
        #endif

        return false
    }

    private func dismissOpenPopoversIfNeeded(in rootWindow: NSWindow) async throws {
        func openDetailIDs() -> Set<String> {
            collectAccessibilitySummary(rootWindow: rootWindow)
                .matchingIdentifiers(prefix: "shion.talk.sourceDetail.")
        }

        let initialOpen = openDetailIDs()
        guard !initialOpen.isEmpty else { return }

        let targetWindow = NSApp.keyWindow ?? rootWindow
        let now = ProcessInfo.processInfo.systemUptime
        if let escDown = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: now,
            windowNumber: targetWindow.windowNumber,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: 53
        ),
        let escUp = NSEvent.keyEvent(
            with: .keyUp,
            location: .zero,
            modifierFlags: [],
            timestamp: now + 0.02,
            windowNumber: targetWindow.windowNumber,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: 53
        ) {
            NSApp.postEvent(escDown, atStart: false)
            NSApp.postEvent(escUp, atStart: false)
            try await WindowPicture.settle(0.22)
        }

        let remaining = openDetailIDs()
        if let detailID = remaining.sorted().first {
            let chipID = detailID.replacingOccurrences(of: "shion.talk.sourceDetail.", with: "shion.talk.source.")
            _ = try await clickRealControl(identifiedBy: chipID, in: rootWindow)
            try await WindowPicture.settle(0.22)
        }
    }

    private func findOpenCitationPopoverWindow(
        answerID: String,
        number: Int,
        rootWindow: NSWindow
    ) -> NSWindow? {
        let detailID = "shion.talk.sourceDetail.\(answerID).\(number)"
        let candidates = associatedWindows(for: rootWindow, popoversFirst: true)
            .filter { $0 !== rootWindow && $0.isVisible }

        func windowContainsIdentifier(_ candidate: NSWindow, targetID: String) -> Bool {
            guard let searchRoot = candidate.contentView?.superview ?? candidate.contentView else {
                return false
            }

            func checkView(_ view: NSView) -> Bool {
                #if DEBUG
                if let probe = view as? ShionDebugFrameProbeNSView,
                   probe.probeID == targetID,
                   !view.isHiddenOrHasHiddenAncestor {
                    return true
                }
                #endif
                let viewAXID: String? = view.accessibilityIdentifier()
                if matchesAccessibilityIdentifier(view.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(viewAXID, targetID: targetID) {
                    return true
                }
                return view.subviews.contains(where: checkView)
            }

            if checkView(searchRoot) {
                return true
            }

            var visited = Set<ObjectIdentifier>()
            func checkAX(_ node: AnyObject) -> Bool {
                guard visited.insert(ObjectIdentifier(node)).inserted else { return false }
                if let proto = node as? any NSAccessibilityProtocol {
                    let protoID: String? = proto.accessibilityIdentifier()
                    if matchesAccessibilityIdentifier(protoID, targetID: targetID) {
                        return true
                    }
                    for list in [
                        proto.accessibilityChildren(),
                        proto.accessibilityVisibleChildren(),
                        proto.accessibilityRows()
                    ] {
                        if let children = list, children.contains(where: { checkAX($0 as AnyObject) }) {
                            return true
                        }
                    }
                }
                if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                    if matchesAccessibilityIdentifier(legacy.identifier, targetID: targetID) {
                        return true
                    }
                    if legacy.children.contains(where: checkAX) {
                        return true
                    }
                }
                if let view = node as? NSView {
                    return view.subviews.contains { checkAX($0) }
                }
                return false
            }

            return checkAX(candidate) || checkAX(searchRoot)
        }

        if let exact = candidates.first(where: { windowContainsIdentifier($0, targetID: detailID) }) {
            return exact
        }

        let summary = collectAccessibilitySummary(rootWindow: rootWindow)
        if summary.screenFrame(for: detailID) != nil {
            return candidates.first {
                NSStringFromClass(type(of: $0)).localizedCaseInsensitiveContains("Popover")
            } ?? candidates.first
        }
        return nil
    }

    private func findInlineCitationBadgeWindowRects(
        number: Int,
        badgeText: String,
        in window: NSWindow,
        proseSearchRectInWindow: NSRect
    ) async throws -> [NSRect] {
        let expectedURL = CitationSupport.inlineCitationURL(number: number)
        var discovered: [NSRect] = []

        func isValidBadgeWindowRect(_ rect: NSRect) -> Bool {
            rect.width >= 5
                && rect.width <= 120
                && rect.height >= 5
                && rect.height <= 60
                && proseSearchRectInWindow.contains(NSPoint(x: rect.midX, y: rect.midY))
        }

        func appendIfDistinct(_ rect: NSRect) {
            guard isValidBadgeWindowRect(rect) else { return }
            let alreadyPresent = discovered.contains {
                hypot($0.midX - rect.midX, $0.midY - rect.midY) <= 2.0
            }
            if !alreadyPresent {
                discovered.append(rect)
            }
        }

        func legacyAXURL(of object: NSObject) -> URL? {
            let namesSel = NSSelectorFromString("accessibilityAttributeNames")
            let valueSel = NSSelectorFromString("accessibilityAttributeValue:")
            guard object.responds(to: namesSel), object.responds(to: valueSel),
                  let rawNames = object.perform(namesSel)?.takeUnretainedValue() as? [String],
                  rawNames.contains(NSAccessibility.Attribute.url.rawValue),
                  let rawVal = object.perform(valueSel, with: NSAccessibility.Attribute.url.rawValue)?.takeUnretainedValue()
            else {
                return nil
            }
            if let url = rawVal as? URL { return url }
            if let nsurl = rawVal as? NSURL { return nsurl as URL }
            if let str = rawVal as? String { return URL(string: str) }
            return nil
        }

        func legacyAXBounds(of object: NSObject, for range: NSRange) -> NSRect? {
            let paramNamesSel = NSSelectorFromString("accessibilityParameterizedAttributeNames")
            let paramValueSel = NSSelectorFromString("accessibilityAttributeValue:forParameter:")
            let boundsKey = "AXBoundsForRange"
            guard object.responds(to: paramNamesSel), object.responds(to: paramValueSel),
                  let paramNames = object.perform(paramNamesSel)?.takeUnretainedValue() as? [String],
                  paramNames.contains(boundsKey),
                  let rawVal = object.perform(paramValueSel, with: boundsKey, with: NSValue(range: range))?.takeUnretainedValue() as? NSValue
            else {
                return nil
            }
            return rawVal.rectValue
        }

        let searchRoot = window.contentView?.superview ?? window.contentView

        var visited = Set<ObjectIdentifier>()
        var rangeFallbackRects: [NSRect] = []

        func walkAX(_ node: AnyObject) {
            guard visited.insert(ObjectIdentifier(node)).inserted else { return }

            if let proto = node as? any NSAccessibilityProtocol {
                let role = proto.accessibilityRole()
                let texts = [
                    proto.accessibilityLabel(),
                    proto.accessibilityTitle(),
                    proto.accessibilityValue() as? String
                ].compactMap { $0 }

                if role == .link, texts.contains(where: { $0.contains(badgeText) }) {
                    let screenFrame = proto.accessibilityFrame()
                    if screenFrame.width > 0, screenFrame.height > 0 {
                        appendIfDistinct(window.convertFromScreen(screenFrame))
                    }
                }

                for list in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityRows()
                ] {
                    if let children = list {
                        for child in children {
                            walkAX(child as AnyObject)
                        }
                    }
                }
            }

            if let obj = node as? NSObject, let legacy = WindowPicture.legacyAXSnapshot(of: obj) {
                let urlMatch = (legacyAXURL(of: obj) == expectedURL)
                let linkTextMatch = (legacy.role == NSAccessibility.Role.link.rawValue)
                    && legacy.texts.contains(where: { $0.contains(badgeText) })
                if (urlMatch || linkTextMatch), legacy.frame.width > 0, legacy.frame.height > 0 {
                    appendIfDistinct(window.convertFromScreen(legacy.frame))
                } else if let hostText = legacy.texts.first(where: { $0.contains(badgeText) }) {
                    let nsRange = (hostText as NSString).range(of: badgeText)
                    if nsRange.location != NSNotFound,
                       let rangeScreenRect = legacyAXBounds(of: obj, for: nsRange),
                       rangeScreenRect.width > 0,
                       rangeScreenRect.height > 0 {
                        rangeFallbackRects.append(window.convertFromScreen(rangeScreenRect))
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

        walkAX(window)
        if let searchRoot {
            walkAX(searchRoot)
        }
        for rect in rangeFallbackRects {
            appendIfDistinct(rect)
        }

        func walkViews(_ view: NSView) {
            if let textView = view as? NSTextView,
               !textView.isEditable,
               !textView.isHiddenOrHasHiddenAncestor {
                let nsRange = (textView.string as NSString).range(of: badgeText)
                if nsRange.location != NSNotFound {
                    let screenRect = textView.firstRect(forCharacterRange: nsRange, actualRange: nil)
                    if screenRect.width > 0, screenRect.height > 0 {
                        appendIfDistinct(window.convertFromScreen(screenRect))
                    }
                }
            }
            for sub in view.subviews {
                walkViews(sub)
            }
        }
        if let searchRoot {
            walkViews(searchRoot)
        }

        let shot = try await WindowPicture.capture(window: window)
        let pxW = shot.width
        let pxH = shot.height
        let winW = max(1.0, window.frame.width)
        let winH = max(1.0, window.frame.height)
        let scaleX = CGFloat(pxW) / winW
        let scaleY = CGFloat(pxH) / winH

        let x0 = max(0, min(pxW - 1, Int((proseSearchRectInWindow.minX * scaleX).rounded())))
        let x1 = max(x0 + 1, min(pxW, Int((proseSearchRectInWindow.maxX * scaleX).rounded())))
        let y0 = max(0, min(pxH - 1, Int(((winH - proseSearchRectInWindow.maxY) * scaleY).rounded())))
        let y1 = max(y0 + 1, min(pxH, Int(((winH - proseSearchRectInWindow.minY) * scaleY).rounded())))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.draw(shot, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
            if let rawData = ctx.data {
                let rawBuffer = rawData.assumingMemoryBound(to: UInt8.self)
                var minPxX = Int.max
                var maxPxX = Int.min
                var minPxY = Int.max
                var maxPxY = Int.min
                var accentPixelCount = 0

                for py in y0..<y1 {
                    for px in x0..<x1 {
                        let offset = (py * pxW + px) * 4
                        let r = Double(rawBuffer[offset]) / 255.0
                        let g = Double(rawBuffer[offset + 1]) / 255.0
                        let b = Double(rawBuffer[offset + 2]) / 255.0
                        if r > 0.35, (r - b) > 0.18, (r - g) > 0.11 {
                            accentPixelCount += 1
                            if px < minPxX { minPxX = px }
                            if px > maxPxX { maxPxX = px }
                            if py < minPxY { minPxY = py }
                            if py > maxPxY { maxPxY = py }
                        }
                    }
                }

                if accentPixelCount >= 12, minPxX <= maxPxX, minPxY <= maxPxY {
                    let pixelRectInWindow = NSRect(
                        x: CGFloat(minPxX) / scaleX,
                        y: winH - (CGFloat(maxPxY + 1) / scaleY),
                        width: CGFloat(maxPxX - minPxX + 1) / scaleX,
                        height: CGFloat(maxPxY - minPxY + 1) / scaleY
                    )
                    appendIfDistinct(pixelRectInWindow)
                }
            }
        }

        return discovered
    }

    private func sendRealMouseClick(at windowPoint: NSPoint, in window: NSWindow) async throws {
        WindowPicture.activateApp()
        window.makeKeyAndOrderFront(nil)
        try await WindowPicture.settle(0.1)

        Self.syntheticMouseEventCounter &+= 1
        let eventNum = Self.syntheticMouseEventCounter
        let now = ProcessInfo.processInfo.systemUptime

        if let moved = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: windowPoint,
            modifierFlags: [],
            timestamp: now,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0.0
        ) {
            NSApp.postEvent(moved, atStart: false)
        }

        let down = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: windowPoint,
                modifierFlags: [],
                timestamp: now + 0.01,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: eventNum,
                clickCount: 1,
                pressure: 1.0
            )
        )
        let up = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: windowPoint,
                modifierFlags: [],
                timestamp: now + 0.035,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: eventNum,
                clickCount: 1,
                pressure: 0.0
            )
        )

        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
        try await WindowPicture.settle(0.28)
    }

    private func loadFixture14WebPagesJSONL() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("protocol/fixtures/14-web-pages.jsonl")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixtureURL.path),
            "Missing protocol/fixtures/14-web-pages.jsonl at \(fixtureURL.path)"
        )
        return try String(contentsOf: fixtureURL, encoding: .utf8)
    }

    private func removeCachedSnapshotDirectories() {
        let base = FileManager.default.temporaryDirectory.appending(path: "shion-files-\(getuid())")
        for hash in [
            Self.calendarSnapshotHash,
            Self.eventsUncitedHash,
            Self.rosterUnsafeHash,
            Self.ftpMirrorHash
        ] {
            try? FileManager.default.removeItem(at: base.appending(path: hash))
        }
    }

    private static var fastTools: Tools {
        Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )
    }

    // MARK: - Test 1: Trilingual Web Localization Keys, Search vs Page-Open Target Priority & Footnote Exports

    func testTrilingualWebLocalizationFootnotesAndTraceStrings() throws {
        // 1. Exact trilingual button copy parity
        XCTAssertEqual(ShionL10n.string("talk.cite.open_snapshot", language: .zhHans), "查看当时快照")
        XCTAssertEqual(ShionL10n.string("talk.cite.open_snapshot", language: .en), "Open Snapshot")
        XCTAssertEqual(ShionL10n.string("talk.cite.open_snapshot", language: .ja), "当時の控えを開く")

        XCTAssertEqual(ShionL10n.string("talk.cite.open_web_page", language: .zhHans), "打开原网址")
        XCTAssertEqual(ShionL10n.string("talk.cite.open_web_page", language: .en), "Open Web Page")
        XCTAssertEqual(ShionL10n.string("talk.cite.open_web_page", language: .ja), "元のページを開く")

        XCTAssertEqual(ShionL10n.string("talk.page.open_snapshot", language: .zhHans), "查看快照")
        XCTAssertEqual(ShionL10n.string("talk.page.open_snapshot", language: .en), "Snapshot")
        XCTAssertEqual(ShionL10n.string("talk.page.open_snapshot", language: .ja), "当時の控え")

        XCTAssertEqual(ShionL10n.string("talk.page.open_url", language: .zhHans), "原网址")
        XCTAssertEqual(ShionL10n.string("talk.page.open_url", language: .en), "Open Page")
        XCTAssertEqual(ShionL10n.string("talk.page.open_url", language: .ja), "元のページ")

        XCTAssertEqual(
            Problem(code: "search_rate_limited", params: [:]).localizedDescription(in: .zhHans),
            "搜索次数受限，稍后再试。若用完当天免费额度，明天再试。"
        )
        XCTAssertEqual(
            Problem(code: "search_rate_limited", params: [:]).localizedDescription(in: .en),
            "Search rate limit reached. Try again in a moment, or tomorrow if today’s free quota is used up."
        )
        XCTAssertEqual(
            Problem(code: "search_rate_limited", params: [:]).localizedDescription(in: .ja),
            "検索回数の上限に達しました。しばらくしてから試すか、本日の無料枠を使い切った場合は明日お試しください。"
        )

        // 2. Search vs Opened Webpage target preference: opened.name (if non-empty) -> url.absoluteString -> query
        let t0 = Date(timeIntervalSince1970: 1_798_115_000)
        let webURL = try XCTUnwrap(URL(string: "https://library.example.org/calendar"))
        let namedOpened = Search(
            query: "fallback query",
            tool: "open_page",
            state: .done,
            url: webURL,
            opened: OpenedPage(fileId: Self.calendarSnapshotHash, name: "示例图书馆开放时间", at: t0)
        )
        XCTAssertTrue(ConversationLineRow.isPageOpenSearch(namedOpened))
        XCTAssertEqual(ConversationLineRow.searchDisplayTarget(for: namedOpened), "示例图书馆开放时间")
        XCTAssertEqual(
            ConversationLineRow.localizedSearchTraceText(for: namedOpened, language: .zhHans),
            "打开了网页：示例图书馆开放时间"
        )
        XCTAssertEqual(
            ConversationLineRow.localizedSearchTraceText(for: namedOpened, language: .en),
            "Opened page: 示例图书馆开放时间"
        )
        XCTAssertEqual(
            ConversationLineRow.localizedSearchTraceText(for: namedOpened, language: .ja),
            "開いたページ：示例图书馆开放时间"
        )

        let emptyOpenedNameFallsBackToURL = Search(
            query: "fallback query",
            tool: "open_page",
            state: .running,
            url: webURL,
            opened: OpenedPage(fileId: Self.calendarSnapshotHash, name: "   ", at: t0)
        )
        XCTAssertEqual(
            ConversationLineRow.searchDisplayTarget(for: emptyOpenedNameFallsBackToURL),
            "https://library.example.org/calendar"
        )

        let noURLOpenedFallsBackToQuery = Search(
            query: "内部馆藏目录",
            tool: "open_page",
            state: .stopped,
            url: nil,
            opened: OpenedPage(fileId: Self.calendarSnapshotHash, name: "", at: t0)
        )
        XCTAssertTrue(ConversationLineRow.isPageOpenSearch(noURLOpenedFallsBackToQuery))
        XCTAssertEqual(ConversationLineRow.searchDisplayTarget(for: noURLOpenedFallsBackToQuery), "内部馆藏目录")

        let plainSearch = Search(query: "示例图书馆 周六 开放时间", tool: "web_search", state: .done)
        XCTAssertFalse(ConversationLineRow.isPageOpenSearch(plainSearch))
        XCTAssertEqual(
            ConversationLineRow.localizedSearchTraceText(for: plainSearch, language: .zhHans),
            "查了：示例图书馆 周六 开放时间"
        )

        // 3. Footnotes: non-web unchanged; valid web link included in plain & <a href="..."> HTML; credentialed/non-http excluded
        let localFileCite = Cite(
            mark: "f1",
            fileId: Self.calendarSnapshotHash,
            name: "馆藏目录.pdf",
            quote: "二楼古籍室。",
            found: true,
            page: 2
        )
        let validWebCite = Cite(
            mark: "w1",
            fileId: Self.calendarSnapshotHash,
            name: "示例图书馆开放时间",
            quote: "本周六 10:00 至 16:00 开放。",
            found: true,
            url: "https://library.example.org/calendar?lang=zh&view=week"
        )
        let credentialWebCite = Cite(
            mark: "w2",
            fileId: Self.rosterUnsafeHash,
            name: "内网排班表",
            quote: "周六值班馆员：林、佐藤。",
            found: true,
            url: "https://staff:secret@library.example.org/roster"
        )
        XCTAssertNil(localFileCite.link)
        XCTAssertNotNil(validWebCite.link)
        XCTAssertNil(credentialWebCite.link)

        let blocks: [ShionKit.Block] = [
            ShionKit.Block(
                id: "T-foot",
                kind: .text("馆藏位置[^f1]，开放时间[^w1]，排班记录[^w2]。"),
                cites: [localFileCite, validWebCite, credentialWebCite]
            )
        ]

        for lang in ShionLanguage.concreteCases {
            let plain = ConversationLineRow.copyableAnswerText(in: blocks, language: lang)
            let html = ConversationLineRow.copyableAnswerHTML(in: blocks, language: lang)

            XCTAssertTrue(
                plain.contains("示例图书馆开放时间 · https://library.example.org/calendar?lang=zh&view=week"),
                "Plain footnotes must include valid web URL in \(lang): \(plain)"
            )
            XCTAssertFalse(
                plain.contains("staff:secret"),
                "Credentialed URL must never leak into plain footnotes in \(lang): \(plain)"
            )
            XCTAssertTrue(plain.contains("内网排班表"))

            XCTAssertTrue(
                html.contains(
                    "<a href=\"https://library.example.org/calendar?lang=zh&amp;view=week\">https://library.example.org/calendar?lang=zh&amp;view=week</a>"
                ),
                "HTML footnotes must include escaped <a href=\"...\"> for valid web link in \(lang): \(html)"
            )
            XCTAssertFalse(
                html.contains("staff:secret"),
                "Credentialed URL must never leak into HTML footnotes in \(lang): \(html)"
            )
            XCTAssertFalse(
                html.contains("馆藏目录.pdf · <a"),
                "Non-web citation must remain 100% free of <a href> link metadata in \(lang): \(html)"
            )
        }
    }

    // MARK: - Test 2: Uncited Opened Webpage Row ("查看快照" + "原网址", P119) & search_rate_limited / page_unavailable Problems

    func testUncitedOpenedWebpageRowActionsAndLocalizedSearchAndPageProblemsInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        removeCachedSnapshotDirectories()
        defer { removeCachedSnapshotDirectories() }

        // --- Part A: Replay protocol/fixtures/14-web-pages.jsonl in a real @2x Light NSWindow ---
        let fixture14JSONL = try loadFixture14WebPagesJSONL()
        let replayShion = try Shion.replay(fixture14JSONL, address: M2SampleFixtures.serverURL)
        defer { replayShion.stop() }

        let replayRoot = ShionRootWorkspaceView(shion: replayShion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (replayWindow, replayHost) = try await makeMountedWindow(
            rootView: replayRoot,
            size: NSSize(width: 1080, height: 780),
            scheme: .light
        )
        var replayClosed = false
        defer {
            if !replayClosed {
                replayWindow.orderOut(nil)
                replayWindow.close()
            }
        }
        replayHost.layoutSubtreeIfNeeded()
        replayWindow.displayIfNeeded()

        // S1, S2, S3 (3 consecutive .done trace rows) fold into search-group-S1; S4 (failed search_rate_limited) renders inline
        try await waitUntil(description: "Fixture 14 mounts folded group search-group-S1, failed S4 problem, and web source chip A.1") {
            let ax = self.collectAccessibilitySummary(rootWindow: replayWindow)
            return ax.screenFrame(for: "shion.talk.searchGroup.search-group-S1") != nil
                && ax.screenFrame(for: "shion.talk.searchProblem.S4") != nil
                && ax.screenFrame(for: "shion.talk.source.A.1") != nil
        }

        let clickedExpand = try await clickRealControl(
            identifiedBy: "shion.talk.searchGroup.search-group-S1",
            in: replayWindow
        )
        XCTAssertTrue(clickedExpand, "Expected to expand folded mixed search/page group in fixture 14")

        try await waitUntil(description: "Expanded fixture 14 reveals uncited S3 '查看快照' and '原网址' pills") {
            let ax = self.collectAccessibilitySummary(rootWindow: replayWindow)
            return ax.screenFrame(for: "shion.talk.search.S3") != nil
                && ax.screenFrame(for: "shion.talk.searchSnapshot.S3") != nil
                && ax.screenFrame(for: "shion.talk.searchLink.S3") != nil
        }

        replayWindow.orderOut(nil)
        replayWindow.close()
        replayClosed = true

        // --- Part B: Live Server real-window test for unfolded P119 uncited opened page + search_rate_limited + page_unavailable ---
        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-web-sources-p119-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let t0 = Date(timeIntervalSince1970: 1_798_115_100)
        let t1 = Date(timeIntervalSince1970: 1_798_115_106)

        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q-TRACE",
                    text: "查一下示例图书馆周末活动和闭馆公告。",
                    files: [],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A-TRACE",
                    runId: "R-TRACE",
                    inputIds: ["Q-TRACE"],
                    modelId: "local",
                    blocks: [
                        // 1. Uncited opened webpage row (P119): opened != nil && url != nil, NOT cited in T-TRACE
                        .search(
                            SearchBlock(
                                id: "S-UNCITED",
                                fallbackText: "https://library.example.org/events",
                                data: SearchData(
                                    tool: "open_page",
                                    query: "https://library.example.org/events",
                                    state: .done,
                                    url: "https://library.example.org/events",
                                    opened: OpenedPage(
                                        fileId: Self.eventsUncitedHash,
                                        name: "活动通知",
                                        at: t0
                                    )
                                )
                            )
                        ),
                        // 2. Failed web search with search_rate_limited problem
                        .search(
                            SearchBlock(
                                id: "S-RATE",
                                fallbackText: "示例图书馆 临时闭馆",
                                data: SearchData(
                                    tool: "web_search",
                                    query: "示例图书馆 临时闭馆",
                                    state: .failed,
                                    problem: Problem(code: "search_rate_limited", params: [:])
                                )
                            )
                        ),
                        // 3. Failed webpage open with page_unavailable problem (url present, opened == nil)
                        .search(
                            SearchBlock(
                                id: "S-PAGE-FAIL",
                                fallbackText: "https://library.example.org/closed-notice",
                                data: SearchData(
                                    tool: "open_page",
                                    query: "https://library.example.org/closed-notice",
                                    state: .failed,
                                    url: "https://library.example.org/closed-notice",
                                    problem: Problem(code: "page_unavailable", params: [:])
                                )
                            )
                        ),
                        // Answer prose deliberately does NOT cite S-UNCITED (`活动通知`)
                        .text(
                            TextBlock(
                                id: "T-TRACE",
                                text: "我读过了活动通知页面，但临时闭馆公告暂时打不开。"
                            )
                        )
                    ],
                    phase: .done,
                    at: t1
                )
            )
        ]

        let testServer = WebSourcesTestServer(
            sessionID: "S-P119",
            title: "未引用的网页快照与错误提示",
            files: [
                Self.eventsUncitedHash: Data(Self.eventsUncitedText.utf8)
            ],
            // Initially mark uncited snapshot unavailable to verify inline fetch error -> recovery
            initiallyAvailableFiles: [],
            sessionLines: sessionLines
        )

        let shion = Shion(
            keys: PairedWebSourcesKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: Self.fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-P119") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-P119" })
        }

        let talk = shion.talk("S-P119")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-P119 loads Q-TRACE and A-TRACE") {
            talk.lines.count == 2
        }

        let captures = CapturedWebSourceOpens()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionOpenCitationFileAction, { attached, url in
                captures.files.append((attached: attached, url: url))
            })
            .environment(\.shionOpenWebURLAction, { webURL in
                captures.webURLs.append(webURL)
            })
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 780),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "Uncited opened-page actions and localized problem rows mount in window") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return ax.screenFrame(for: "shion.talk.searchSnapshot.S-UNCITED") != nil
                && ax.screenFrame(for: "shion.talk.searchLink.S-UNCITED") != nil
                && ax.screenFrame(for: "shion.talk.searchProblem.S-RATE") != nil
                && ax.screenFrame(for: "shion.talk.searchProblem.S-PAGE-FAIL") != nil
                && ax.screenFrame(for: "shion.talk.searchLink.S-PAGE-FAIL") != nil
        }

        let ax = collectAccessibilitySummary(rootWindow: window)
        // Confirm zero bottom citation chips (proving S-UNCITED is truly uncited)
        XCTAssertTrue(
            ax.matchingIdentifiers(prefix: "shion.talk.source.A-TRACE.").isEmpty,
            "Answer without citations must render zero bottom source pills"
        )
        // Failed page open without `opened` must NOT render a snapshot button, only the live URL button
        XCTAssertNil(
            ax.screenFrame(for: "shion.talk.searchSnapshot.S-PAGE-FAIL"),
            "Failed page open without `opened` snapshot must not mount shion.talk.searchSnapshot"
        )

        // Verify localized AX texts/labels & @2x rendered glyph ink pixels for P119 pills and localized problems
        XCTAssertTrue(ax.containsText("查看快照"), "Expected visible '查看快照' pill label in AX tree")
        XCTAssertTrue(ax.containsText("原网址"), "Expected visible '原网址' pill label in AX tree")
        if let snapLabel = ax.label(for: "shion.talk.searchSnapshot.S-UNCITED"), !snapLabel.isEmpty {
            XCTAssertEqual(snapLabel, "查看快照")
        }
        if let linkLabel = ax.label(for: "shion.talk.searchLink.S-UNCITED"), !linkLabel.isEmpty {
            XCTAssertEqual(linkLabel, "原网址")
        }

        let expectedRateLimitedText = Problem(code: "search_rate_limited", params: [:]).localizedDescription(in: .zhHans)
        let expectedPageUnavailableText = Problem(code: "page_unavailable", params: [:]).localizedDescription(in: .zhHans)
        XCTAssertEqual(expectedRateLimitedText, "搜索次数受限，稍后再试。若用完当天免费额度，明天再试。")
        XCTAssertEqual(expectedPageUnavailableText, "这个网页没打开。")
        XCTAssertTrue(
            ax.containsText(expectedRateLimitedText),
            "Expected visible localized search_rate_limited text in AX tree"
        )
        XCTAssertTrue(
            ax.containsText(expectedPageUnavailableText),
            "Expected visible localized page_unavailable text in AX tree"
        )
        XCTAssertTrue(
            ax.containsText("打开了网页：活动通知"),
            "Expected visible localized opened-page title in AX tree"
        )

        let shot = try await WindowPicture.capture(window: window)
        for probeID in [
            "shion.talk.searchSnapshot.S-UNCITED",
            "shion.talk.searchLink.S-UNCITED",
            "shion.talk.searchProblem.S-RATE",
            "shion.talk.searchProblem.S-PAGE-FAIL"
        ] {
            let rect = try XCTUnwrap(ax.windowFrame(for: probeID, in: window), "Missing window frame for \(probeID)")
            XCTAssertGreaterThan(rect.width, 28, "Expected positive width for \(probeID): \(rect)")
            XCTAssertGreaterThan(rect.height, 12, "Expected positive height for \(probeID): \(rect)")
            let ink = try WindowPicture.countContrastingInkPixels(
                in: shot,
                window: window,
                rectInWindow: rect,
                insetLeading: 2,
                insetTrailing: 2,
                insetVertical: 1
            )
            XCTAssertGreaterThan(ink, 15, "Expected contrasting @2x glyph ink pixels in \(probeID), got \(ink)")
        }

        // 1. Click '查看快照' while server file is unavailable -> renders inline error shion.talk.searchError.S-UNCITED
        let clickedSnapshotFail = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.S-UNCITED",
            in: window
        )
        XCTAssertTrue(clickedSnapshotFail, "Expected to click 'shion.talk.searchSnapshot.S-UNCITED'")

        try await waitUntil(description: "Snapshot fetch failure renders shion.talk.searchError.S-UNCITED") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchError.S-UNCITED") != nil
        }
        XCTAssertTrue(captures.files.isEmpty, "Failed snapshot fetch must not invoke shionOpenCitationFileAction")

        // 2. Enable snapshot bytes on server and click '查看快照' again -> fetches 活动通知.txt and opens via hook
        await testServer.setFileAvailable(true, for: Self.eventsUncitedHash)
        let clickedSnapshotOK = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.S-UNCITED",
            in: window
        )
        XCTAssertTrue(clickedSnapshotOK, "Expected to retry 'shion.talk.searchSnapshot.S-UNCITED'")

        try await waitUntil(description: "shionOpenCitationFileAction receives 活动通知.txt snapshot") {
            captures.files.count == 1
        }
        let openedSnapshot = try XCTUnwrap(captures.files.first)
        XCTAssertEqual(openedSnapshot.attached.hash, Self.eventsUncitedHash)
        XCTAssertEqual(openedSnapshot.attached.name, "活动通知.txt")
        XCTAssertEqual(openedSnapshot.attached.mediaType, "text/plain")
        XCTAssertEqual(openedSnapshot.url.lastPathComponent, "活动通知.txt")
        XCTAssertEqual(try String(contentsOf: openedSnapshot.url, encoding: .utf8), Self.eventsUncitedText)
        let uncitedFetches = await testServer.fetchCount(for: Self.eventsUncitedHash)
        XCTAssertEqual(uncitedFetches, 2)

        // 3. Click '原网址' (`shion.talk.searchLink.S-UNCITED`) -> invokes shionOpenWebURLAction with live URL
        let clickedLiveLink = try await clickRealControl(
            identifiedBy: "shion.talk.searchLink.S-UNCITED",
            in: window
        )
        XCTAssertTrue(clickedLiveLink, "Expected to click 'shion.talk.searchLink.S-UNCITED'")
        XCTAssertEqual(captures.webURLs.map(\.absoluteString), ["https://library.example.org/events"])
    }

    // MARK: - Test 3: Web Citation Popover (Bottom Pill & Detached Inline-Badge .inPopover) + Unsafe URL Hiding

    func testWebCitationPopoverBottomChipDetachedInlineBadgeAndUnsafeURLHiding() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        removeCachedSnapshotDirectories()
        defer { removeCachedSnapshotDirectories() }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-web-cite-popover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let boardName = "org.shion.tests.web-citations-copy.\(UUID().uuidString)"
        let board = NSPasteboard(name: NSPasteboard.Name(boardName))
        board.clearContents()
        defer {
            board.clearContents()
            board.releaseGlobally()
        }

        let t0 = Date(timeIntervalSince1970: 1_798_115_300)
        let t1 = Date(timeIntervalSince1970: 1_798_115_305)

        // Paragraph 1 places `[^w1]` (`[1]`) ~21 CJK chars from left margin so inline badge `[1]` sits near prose center,
        // followed by 4 paragraphs pushing bottom strip >= 160pt lower while keeping everything visible in 1080x780.
        let answerMarkdown = """
        第一部分确认示例图书馆本周六下午四点准时闭馆[^w1]，读者需提前办理借阅手续。

        第二部分核对馆员值班记录[^w2]与历史冬季开放时间归档镜像[^w3]，两份文字快照均已留存备查。

        第三部分整理二楼古籍阅览室的预约时段与现场登记规则，周末仅开放线上预约名额核验。

        第四部分说明跨馆通借通还的投递箱清点时间，周六闭馆后投入的书册统一顺延至周二登记入库。

        第五部分汇总节假日顺延与临时设备维护通知渠道，后续如有变更以馆方主页最新公告为准。
        """

        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q-WEB",
                    text: "核对示例图书馆周六闭馆时间、排班与历史归档。",
                    files: [],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A-WEB",
                    runId: "R-WEB",
                    inputIds: ["Q-WEB"],
                    modelId: "local",
                    blocks: [
                        .text(
                            TextBlock(
                                id: "T-WEB-1",
                                text: answerMarkdown,
                                cites: [
                                    // [1]: Valid https web citation -> shows domain + "查看当时快照" + "打开原网址"
                                    Cite(
                                        mark: "w1",
                                        fileId: Self.calendarSnapshotHash,
                                        name: "示例图书馆开放时间",
                                        quote: "本周六 10:00 至 16:00 开放。",
                                        found: true,
                                        url: "https://library.example.org/calendar"
                                    ),
                                    // [2]: Web citation with credentials -> cite.url != nil, cite.link == nil -> hides "打开原网址"
                                    Cite(
                                        mark: "w2",
                                        fileId: Self.rosterUnsafeHash,
                                        name: "内网排班表",
                                        quote: "周六值班馆员：林、佐藤。",
                                        found: true,
                                        url: "https://staff:secret@library.example.org/roster"
                                    ),
                                    // [3]: Web citation with non-http ftp:// scheme -> cite.url != nil, cite.link == nil -> hides "打开原网址"
                                    Cite(
                                        mark: "w3",
                                        fileId: Self.ftpMirrorHash,
                                        name: "旧版归档镜像",
                                        quote: "历史冬季闭馆时间记录。",
                                        found: true,
                                        url: "ftp://mirror.example.org/calendar.txt"
                                    )
                                ]
                            )
                        )
                    ],
                    phase: .done,
                    at: t1
                )
            )
        ]

        let testServer = WebSourcesTestServer(
            sessionID: "S-WEB-CITES",
            title: "网页出处快照与原网址浮层",
            files: [
                Self.calendarSnapshotHash: Data(Self.calendarSnapshotText.utf8),
                Self.rosterUnsafeHash: Data(Self.rosterUnsafeText.utf8),
                Self.ftpMirrorHash: Data(Self.ftpMirrorText.utf8)
            ],
            sessionLines: sessionLines
        )

        let shion = Shion(
            keys: PairedWebSourcesKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: Self.fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-WEB-CITES") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-WEB-CITES" })
        }

        let talk = shion.talk("S-WEB-CITES")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-WEB-CITES loads Q-WEB and A-WEB") {
            talk.lines.count == 2
        }

        let captures = CapturedWebSourceOpens()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionOpenCitationFileAction, { attached, url in
                captures.files.append((attached: attached, url: url))
            })
            .environment(\.shionOpenWebURLAction, { webURL in
                captures.webURLs.append(webURL)
            })
            .environment(\.shionPasteboardName, boardName)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 780),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "S-WEB-CITES mounts all 3 bottom citation chips and copy button") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return (1...3).allSatisfy { ax.screenFrame(for: "shion.talk.source.A-WEB.\($0)") != nil }
                && ax.screenFrame(for: "shion.talk.copy.A-WEB") != nil
        }

        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await WindowPicture.settle(0.2)

        // --- Step A: Bottom strip pill [1] opens 340pt popover with domain + "查看当时快照" + "打开原网址" ---
        let clickedChip1 = try await clickRealControl(identifiedBy: "shion.talk.source.A-WEB.1", in: window)
        XCTAssertTrue(clickedChip1, "Expected to click bottom source chip 'shion.talk.source.A-WEB.1'")

        try await waitUntil(description: "Web citation popover A-WEB.1 mounts domain, snapshot button, and web page button") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return ax.screenFrame(for: "shion.talk.sourceDetail.A-WEB.1") != nil
                && ax.screenFrame(for: "shion.talk.sourceDomain.A-WEB.1") != nil
                && ax.screenFrame(for: "shion.talk.sourceOpen.A-WEB.1") != nil
                && ax.screenFrame(for: "shion.talk.sourceLink.A-WEB.1") != nil
        }

        let axPop1 = collectAccessibilitySummary(rootWindow: window)
        XCTAssertTrue(axPop1.containsText("library.example.org"), "Expected visible domain 'library.example.org' in popover AX tree")
        XCTAssertTrue(axPop1.containsText("查看当时快照"), "Expected visible '查看当时快照' button label in popover AX tree")
        XCTAssertTrue(axPop1.containsText("打开原网址"), "Expected visible '打开原网址' button label in popover AX tree")
        if let domLabel = axPop1.label(for: "shion.talk.sourceDomain.A-WEB.1"), !domLabel.isEmpty {
            XCTAssertEqual(domLabel, "library.example.org")
        }
        if let openLabel = axPop1.label(for: "shion.talk.sourceOpen.A-WEB.1"), !openLabel.isEmpty {
            XCTAssertEqual(openLabel, "查看当时快照")
        }
        if let linkLabel = axPop1.label(for: "shion.talk.sourceLink.A-WEB.1"), !linkLabel.isEmpty {
            XCTAssertEqual(linkLabel, "打开原网址")
        }

        let detail1Rect = try XCTUnwrap(axPop1.screenFrame(for: "shion.talk.sourceDetail.A-WEB.1"))
        let open1Rect = try XCTUnwrap(axPop1.screenFrame(for: "shion.talk.sourceOpen.A-WEB.1"))
        let link1Rect = try XCTUnwrap(axPop1.screenFrame(for: "shion.talk.sourceLink.A-WEB.1"))

        XCTAssertEqual(detail1Rect.width, 340, accuracy: 3.0, "Expected 340pt web citation popover width")
        XCTAssertGreaterThanOrEqual(open1Rect.minX, detail1Rect.minX - 1.0)
        XCTAssertLessThanOrEqual(open1Rect.maxX, detail1Rect.maxX + 1.0)
        XCTAssertGreaterThanOrEqual(link1Rect.minX, detail1Rect.minX - 1.0)
        XCTAssertLessThanOrEqual(
            link1Rect.maxX,
            detail1Rect.maxX + 1.0,
            "'打开原网址' button (\(link1Rect)) must fit cleanly inside 340pt popover (\(detail1Rect)) without clipping"
        )
        XCTAssertFalse(
            open1Rect.insetBy(dx: 1, dy: 1).intersects(link1Rect.insetBy(dx: 1, dy: 1)),
            "'查看当时快照' and '打开原网址' buttons must not overlap"
        )

        // Click '查看当时快照' inside bottom-chip popover
        let clickedOpenSnap1 = try await clickRealControl(identifiedBy: "shion.talk.sourceOpen.A-WEB.1", in: window)
        XCTAssertTrue(clickedOpenSnap1, "Expected to click 'shion.talk.sourceOpen.A-WEB.1'")
        try await waitUntil(description: "shionOpenCitationFileAction receives 示例图书馆开放时间.txt") {
            captures.files.count == 1
        }
        let firstOpenedFile = try XCTUnwrap(captures.files.first)
        XCTAssertEqual(firstOpenedFile.attached.name, "示例图书馆开放时间.txt")
        XCTAssertEqual(firstOpenedFile.attached.mediaType, "text/plain")
        XCTAssertEqual(try String(contentsOf: firstOpenedFile.url, encoding: .utf8), Self.calendarSnapshotText)

        // Click '打开原网址' inside bottom-chip popover
        let clickedOpenWeb1 = try await clickRealControl(identifiedBy: "shion.talk.sourceLink.A-WEB.1", in: window)
        XCTAssertTrue(clickedOpenWeb1, "Expected to click 'shion.talk.sourceLink.A-WEB.1'")
        XCTAssertEqual(captures.webURLs.map(\.absoluteString), ["https://library.example.org/calendar"])

        try await dismissOpenPopoversIfNeeded(in: window)
        try await waitUntil(description: "Bottom-chip popover A-WEB.1 closes cleanly") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.sourceDetail.A-WEB.1") == nil
        }

        // --- Step B: Detached inline-badge `.inPopover` in ConversationView forwards shionOpenWebURLAction & shionOpenCitationFileAction ---
        let axBeforeInline = collectAccessibilitySummary(rootWindow: window)
        let strip1WindowRect = try XCTUnwrap(axBeforeInline.windowFrame(for: "shion.talk.source.A-WEB.1", in: window))
        let upperProseMaxY: CGFloat = if let askedRect = axBeforeInline.windowFrame(for: "shion.talk.asked.Q-WEB", in: window) {
            min(window.contentLayoutRect.maxY - 16, askedRect.minY - 36)
        } else {
            window.contentLayoutRect.maxY - 24
        }
        let proseSearchRect = NSRect(
            x: max(0, strip1WindowRect.minX + 60),
            y: strip1WindowRect.maxY + 120,
            width: max(120, window.frame.width - (strip1WindowRect.minX + 80)),
            height: max(60, upperProseMaxY - (strip1WindowRect.maxY + 120))
        )

        let badgeRects = try await findInlineCitationBadgeWindowRects(
            number: 1,
            badgeText: "[1]",
            in: window,
            proseSearchRectInWindow: proseSearchRect
        )
        var inlineBadgeRect = try XCTUnwrap(
            badgeRects.first,
            "Expected to locate inline '[1]' badge in paragraph 1 inside \(proseSearchRect)"
        )

        try await sendRealMouseClick(
            at: NSPoint(x: inlineBadgeRect.midX, y: inlineBadgeRect.midY),
            in: window
        )
        if findOpenCitationPopoverWindow(answerID: "A-WEB", number: 1, rootWindow: window) == nil {
            if badgeRects.count > 1 {
                inlineBadgeRect = badgeRects[1]
                try await sendRealMouseClick(
                    at: NSPoint(x: inlineBadgeRect.midX, y: inlineBadgeRect.midY),
                    in: window
                )
            } else {
                try await sendRealMouseClick(
                    at: NSPoint(x: inlineBadgeRect.midX, y: inlineBadgeRect.midY - 2.5),
                    in: window
                )
            }
        }

        try await waitUntil(description: "Detached inline-badge popover window opens for A-WEB.1") {
            self.findOpenCitationPopoverWindow(answerID: "A-WEB", number: 1, rootWindow: window) != nil
                && self.collectAccessibilitySummary(rootWindow: window)
                    .screenFrame(for: "shion.talk.sourceLink.A-WEB.1") != nil
        }

        // Click '打开原网址' inside the detached inline-badge NSPopover window -> proves shionOpenWebURLAction is forwarded!
        let clickedInlineWebLink = try await clickRealControl(
            identifiedBy: "shion.talk.sourceLink.A-WEB.1",
            in: window
        )
        XCTAssertTrue(clickedInlineWebLink, "Expected to click 'shion.talk.sourceLink.A-WEB.1' in detached inline popover")
        XCTAssertEqual(
            captures.webURLs.map(\.absoluteString),
            ["https://library.example.org/calendar", "https://library.example.org/calendar"],
            "Detached inline-badge .inPopover must forward shionOpenWebURLAction"
        )

        // Click '查看当时快照' inside the detached inline-badge NSPopover window -> proves shionOpenCitationFileAction is forwarded!
        let clickedInlineSnap = try await clickRealControl(
            identifiedBy: "shion.talk.sourceOpen.A-WEB.1",
            in: window
        )
        XCTAssertTrue(clickedInlineSnap, "Expected to click 'shion.talk.sourceOpen.A-WEB.1' in detached inline popover")
        try await waitUntil(description: "Detached inline popover invokes shionOpenCitationFileAction") {
            captures.files.count == 2
        }

        try await dismissOpenPopoversIfNeeded(in: window)
        try await waitUntil(description: "Detached inline popover closes cleanly") {
            self.findOpenCitationPopoverWindow(answerID: "A-WEB", number: 1, rootWindow: window) == nil
        }

        // --- Step C: Credentialed URL [2] & non-http ftp:// URL [3] keep "查看当时快照" but hide "打开原网址" & domain ---
        let clickedChip2 = try await clickRealControl(identifiedBy: "shion.talk.source.A-WEB.2", in: window)
        XCTAssertTrue(clickedChip2, "Expected to click credentialed-URL source chip 'shion.talk.source.A-WEB.2'")

        try await waitUntil(description: "Popover A-WEB.2 mounts snapshot button") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.sourceOpen.A-WEB.2") != nil
        }
        let axPop2 = collectAccessibilitySummary(rootWindow: window)
        XCTAssertTrue(axPop2.containsText("查看当时快照"), "Expected '查看当时快照' in credentialed web citation popover")
        if let open2Label = axPop2.label(for: "shion.talk.sourceOpen.A-WEB.2"), !open2Label.isEmpty {
            XCTAssertEqual(open2Label, "查看当时快照")
        }
        XCTAssertNil(
            axPop2.screenFrame(for: "shion.talk.sourceLink.A-WEB.2"),
            "'打开原网址' must be hidden when cite.url contains credentials (cite.link == nil)"
        )
        XCTAssertNil(
            axPop2.screenFrame(for: "shion.talk.sourceDomain.A-WEB.2"),
            "Subtle domain must not be shown when cite.link == nil"
        )

        let clickedOpenSnap2 = try await clickRealControl(identifiedBy: "shion.talk.sourceOpen.A-WEB.2", in: window)
        XCTAssertTrue(clickedOpenSnap2)
        try await waitUntil(description: "Credentialed web citation still opens safe local .txt snapshot") {
            captures.files.count == 3
        }
        XCTAssertEqual(captures.files.last?.attached.name, "内网排班表.txt")

        try await dismissOpenPopoversIfNeeded(in: window)

        let clickedChip3 = try await clickRealControl(identifiedBy: "shion.talk.source.A-WEB.3", in: window)
        XCTAssertTrue(clickedChip3, "Expected to click ftp:// source chip 'shion.talk.source.A-WEB.3'")

        try await waitUntil(description: "Popover A-WEB.3 mounts snapshot button") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.sourceOpen.A-WEB.3") != nil
        }
        let axPop3 = collectAccessibilitySummary(rootWindow: window)
        XCTAssertTrue(axPop3.containsText("查看当时快照"), "Expected '查看当时快照' in ftp:// web citation popover")
        if let open3Label = axPop3.label(for: "shion.talk.sourceOpen.A-WEB.3"), !open3Label.isEmpty {
            XCTAssertEqual(open3Label, "查看当时快照")
        }
        XCTAssertNil(
            axPop3.screenFrame(for: "shion.talk.sourceLink.A-WEB.3"),
            "'打开原网址' must be hidden when cite.url uses non-http/https scheme (cite.link == nil)"
        )
        XCTAssertNil(axPop3.screenFrame(for: "shion.talk.sourceDomain.A-WEB.3"))

        try await dismissOpenPopoversIfNeeded(in: window)

        // Verify Copy Full Answer writes valid web link for [1] and hides unsafe URLs for [2] & [3]
        let clickedCopy = try await clickRealControl(identifiedBy: "shion.talk.copy.A-WEB", in: window)
        XCTAssertTrue(clickedCopy)
        try await waitUntil(description: "Isolated pasteboard receives copied A-WEB answer") {
            board.string(forType: .string) != nil
        }
        let copiedPlain = try XCTUnwrap(board.string(forType: .string))
        let copiedHTML = try XCTUnwrap(
            board.string(forType: .html)
                ?? board.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
        )
        XCTAssertTrue(copiedPlain.contains("https://library.example.org/calendar"))
        XCTAssertFalse(copiedPlain.contains("staff:secret"))
        XCTAssertFalse(copiedPlain.contains("ftp://mirror.example.org"))
        XCTAssertTrue(copiedHTML.contains("<a href=\"https://library.example.org/calendar\">https://library.example.org/calendar</a>"))
        XCTAssertFalse(copiedHTML.contains("staff:secret"))
        XCTAssertFalse(copiedHTML.contains("ftp://mirror.example.org"))
    }

    // MARK: - Test 4: 780x540 Narrow Window Bounds Check & Compact Inline Layout Verification

    func testNarrow780x540WindowWebTraceRowsPopoverAndCompactCardStayWithinBounds() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        removeCachedSnapshotDirectories()
        defer { removeCachedSnapshotDirectories() }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-web-narrow-780x540-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let t0 = Date(timeIntervalSince1970: 1_798_115_500)
        let t1 = Date(timeIntervalSince1970: 1_798_115_505)

        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q-N780",
                    text: "核对馆藏开放时间与周末讲座通知。",
                    files: [],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A-N780",
                    runId: "R-N780",
                    inputIds: ["Q-N780"],
                    modelId: "local",
                    blocks: [
                        .search(
                            SearchBlock(
                                id: "SN-OPEN",
                                fallbackText: "https://library.example.org/events/2026-spring-special-collections",
                                data: SearchData(
                                    tool: "open_page",
                                    query: "https://library.example.org/events/2026-spring-special-collections",
                                    state: .done,
                                    url: "https://library.example.org/events/2026-spring-special-collections",
                                    opened: OpenedPage(
                                        fileId: Self.eventsUncitedHash,
                                        name: "2026春季古籍特藏展与周末修复讲座安排通知",
                                        at: t0
                                    )
                                )
                            )
                        ),
                        .search(
                            SearchBlock(
                                id: "SN-FAIL",
                                fallbackText: "https://library.example.org/closed-notice",
                                data: SearchData(
                                    tool: "open_page",
                                    query: "https://library.example.org/closed-notice",
                                    state: .failed,
                                    url: "https://library.example.org/closed-notice",
                                    problem: Problem(code: "page_unavailable", params: [:])
                                )
                            )
                        ),
                        .text(
                            TextBlock(
                                id: "TN-1",
                                text: "周六 16:00 闭馆[^nw1]。",
                                cites: [
                                    Cite(
                                        mark: "nw1",
                                        fileId: Self.calendarSnapshotHash,
                                        name: "示例图书馆开放时间",
                                        quote: "本周六 10:00 至 16:00 开放。",
                                        found: true,
                                        url: "https://library.example.org/calendar"
                                    )
                                ]
                            )
                        )
                    ],
                    phase: .done,
                    at: t1
                )
            )
        ]

        let testServer = WebSourcesTestServer(
            sessionID: "S-NARROW-780x540",
            title: "780x540 窄窗网页出处排布",
            files: [
                Self.calendarSnapshotHash: Data(Self.calendarSnapshotText.utf8),
                Self.eventsUncitedHash: Data(Self.eventsUncitedText.utf8)
            ],
            sessionLines: sessionLines
        )

        let shion = Shion(
            keys: PairedWebSourcesKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: Self.fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-NARROW-780x540") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-NARROW-780x540" })
        }

        let talk = shion.talk("S-NARROW-780x540")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-NARROW-780x540 loads lines") {
            talk.lines.count == 2
        }

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let narrowSize = NSSize(width: 780, height: 540)
        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: narrowSize,
            scheme: .light
        )
        var narrowClosed = false
        defer {
            if !narrowClosed {
                window.orderOut(nil)
                window.close()
            }
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "780x540 narrow window mounts web trace pills, citation chip, and composer send") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return ax.screenFrame(for: "shion.talk.searchSnapshot.SN-OPEN") != nil
                && ax.screenFrame(for: "shion.talk.searchLink.SN-OPEN") != nil
                && ax.screenFrame(for: "shion.talk.searchProblem.SN-FAIL") != nil
                && ax.screenFrame(for: "shion.talk.source.A-N780.1") != nil
                && ax.screenFrame(for: "shion.desk.composer.send") != nil
        }

        let ax = collectAccessibilitySummary(rootWindow: window)
        let layoutWidth = window.contentLayoutRect.width
        let layoutHeight = window.contentLayoutRect.height
        XCTAssertEqual(layoutWidth, 780, accuracy: 2.0)
        XCTAssertEqual(layoutHeight, 540, accuracy: 2.0)

        for controlID in [
            "shion.talk.search.SN-OPEN",
            "shion.talk.searchSnapshot.SN-OPEN",
            "shion.talk.searchLink.SN-OPEN",
            "shion.talk.search.SN-FAIL",
            "shion.talk.searchProblem.SN-FAIL",
            "shion.talk.searchLink.SN-FAIL",
            "shion.talk.source.A-N780.1",
            "shion.desk.composer.send"
        ] {
            let rect = try XCTUnwrap(ax.windowFrame(for: controlID, in: window), "Missing \(controlID) in 780x540 window")
            XCTAssertGreaterThan(rect.width, 20, "\(controlID) width too small: \(rect)")
            XCTAssertGreaterThan(rect.height, 12, "\(controlID) height too small: \(rect)")
            XCTAssertGreaterThanOrEqual(rect.minX, 0, "\(controlID) clipped past left edge: \(rect)")
            XCTAssertLessThanOrEqual(
                rect.maxX,
                layoutWidth + 0.5,
                "\(controlID) overflowed right edge of 780x540 window (\(layoutWidth)): \(rect)"
            )
        }

        let snapRect = try XCTUnwrap(ax.windowFrame(for: "shion.talk.searchSnapshot.SN-OPEN", in: window))
        let urlRect = try XCTUnwrap(ax.windowFrame(for: "shion.talk.searchLink.SN-OPEN", in: window))
        let cardRect = try XCTUnwrap(ax.windowFrame(for: "shion.talk.search.SN-OPEN", in: window))
        XCTAssertFalse(snapRect.insetBy(dx: 0.5, dy: 0.5).intersects(urlRect.insetBy(dx: 0.5, dy: 0.5)))
        XCTAssertGreaterThanOrEqual(snapRect.minX, cardRect.minX - 0.5)
        XCTAssertLessThanOrEqual(urlRect.maxX, cardRect.maxX + 0.5)

        // Open web citation popover inside 780x540 window and verify 340pt popover actions fit without clipping
        let clickedSource = try await clickRealControl(identifiedBy: "shion.talk.source.A-N780.1", in: window)
        XCTAssertTrue(clickedSource)
        try await waitUntil(description: "Popover shion.talk.sourceDetail.A-N780.1 opens in 780x540 window") {
            let popAX = self.collectAccessibilitySummary(rootWindow: window)
            return popAX.screenFrame(for: "shion.talk.sourceOpen.A-N780.1") != nil
                && popAX.screenFrame(for: "shion.talk.sourceLink.A-N780.1") != nil
        }

        let popAX = collectAccessibilitySummary(rootWindow: window)
        let detailScreen = try XCTUnwrap(popAX.screenFrame(for: "shion.talk.sourceDetail.A-N780.1"))
        let openScreen = try XCTUnwrap(popAX.screenFrame(for: "shion.talk.sourceOpen.A-N780.1"))
        let linkScreen = try XCTUnwrap(popAX.screenFrame(for: "shion.talk.sourceLink.A-N780.1"))
        XCTAssertGreaterThanOrEqual(openScreen.minX, detailScreen.minX - 1.0)
        XCTAssertLessThanOrEqual(linkScreen.maxX, detailScreen.maxX + 1.0)
        XCTAssertFalse(openScreen.insetBy(dx: 1, dy: 1).intersects(linkScreen.insetBy(dx: 1, dy: 1)))

        try await dismissOpenPopoversIfNeeded(in: window)
        window.orderOut(nil)
        window.close()
        narrowClosed = true

        // Also verify compact inline layout (e.g. Quick Ask 340pt compact card) renders both buttons without overflow
        let answerLine = try XCTUnwrap(talk.lines.last)
        let compactContainer = ScrollView(.vertical) {
            ConversationLineRow(
                shion: shion,
                talk: talk,
                line: answerLine,
                deskStyle: .flatEditorialPaper,
                compact: true
            )
            .padding(12)
        }
        .frame(width: 340, height: 420)
        .environment(\.shionLanguage, .zhHans)
        .environment(\.shionLanguageOverride, .zhHans)
        .environment(\.locale, ShionLanguage.zhHans.locale)
        .environment(\.colorScheme, .light)

        let (compactWin, compactHost) = try await makeMountedWindow(
            rootView: compactContainer,
            size: NSSize(width: 340, height: 420),
            scheme: .light
        )
        defer {
            compactWin.orderOut(nil)
            compactWin.close()
        }
        compactHost.layoutSubtreeIfNeeded()
        compactWin.displayIfNeeded()

        try await waitUntil(description: "Compact 340pt row mounts compact trace pills and source chip") {
            let cAX = self.collectAccessibilitySummary(rootWindow: compactWin)
            return cAX.screenFrame(for: "shion.talk.searchSnapshot.SN-OPEN") != nil
                && cAX.screenFrame(for: "shion.talk.searchLink.SN-OPEN") != nil
                && cAX.screenFrame(for: "shion.talk.source.A-N780.1") != nil
        }

        let clickedCompactChip = try await clickRealControl(
            identifiedBy: "shion.talk.source.A-N780.1",
            in: compactWin
        )
        XCTAssertTrue(clickedCompactChip)
        try await waitUntil(description: "Compact inline detail card mounts snapshot and web page buttons") {
            let cAX = self.collectAccessibilitySummary(rootWindow: compactWin)
            return cAX.screenFrame(for: "shion.talk.sourceOpen.A-N780.1") != nil
                && cAX.screenFrame(for: "shion.talk.sourceLink.A-N780.1") != nil
        }

        let cAX = collectAccessibilitySummary(rootWindow: compactWin)
        for compactID in [
            "shion.talk.searchSnapshot.SN-OPEN",
            "shion.talk.searchLink.SN-OPEN",
            "shion.talk.sourceOpen.A-N780.1",
            "shion.talk.sourceLink.A-N780.1"
        ] {
            let rect = try XCTUnwrap(cAX.windowFrame(for: compactID, in: compactWin))
            XCTAssertGreaterThanOrEqual(rect.minX, 0)
            XCTAssertLessThanOrEqual(
                rect.maxX,
                340.5,
                "Compact control \(compactID) overflowed 340pt container: \(rect)"
            )
        }
    }

    // MARK: - 5. Search Snapshot Token Ownership Across Disappear & Immediate Re-Click

    @MainActor
    @Observable
    private final class SnapshotRowVisibilityToggle {
        var isVisible = true
    }

    private struct ToggleableSnapshotRowHost: View {
        let shion: Shion
        let talk: Talk
        let line: ShionKit.Line
        @Bindable var toggle: SnapshotRowVisibilityToggle

        var body: some View {
            VStack {
                if toggle.isVisible {
                    ConversationLineRow(
                        shion: shion,
                        talk: talk,
                        line: line,
                        deskStyle: .flatEditorialPaper,
                        compact: false
                    )
                }
            }
            .padding(16)
            .frame(width: 640, height: 340)
        }
    }

    func testSearchSnapshotDisappearAndImmediateReopenPreservesNewTaskCancellationAndOwnership() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-websources-token-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let t0 = Date(timeIntervalSince1970: 1_798_115_300)
        let t1 = Date(timeIntervalSince1970: 1_798_115_305)
        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    id: "QT-1",
                    requestId: "RT-1",
                    text: "核对快照取消与重开归属",
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    id: "AT-1",
                    blocks: [
                        .search(
                            SearchData(
                                id: "SG-OPEN-1",
                                query: "馆藏开放公告",
                                tool: "open_page",
                                state: .done,
                                url: "https://library.example.org/calendar",
                                opened: OpenedPage(
                                    fileId: Self.calendarSnapshotHash,
                                    name: "示例图书馆开放时间",
                                    at: t1
                                )
                            )
                        ),
                        .search(
                            SearchData(
                                id: "SG-OPEN-2",
                                query: "周末讲座安排",
                                tool: "open_page",
                                state: .done,
                                url: "https://library.example.org/events",
                                opened: OpenedPage(
                                    fileId: Self.eventsUncitedHash,
                                    name: "周末专题讲座日程",
                                    at: t1
                                )
                            )
                        ),
                        .search(
                            SearchData(
                                id: "SG-OPEN-3",
                                query: "馆际互借规则",
                                tool: "web_search",
                                state: .done
                            )
                        ),
                        .text(TextBlock(id: "TT-1", text: "已核对两份页面。", cites: []))
                    ],
                    phase: .done,
                    at: t1
                )
            )
        ]

        let testServer = WebSourcesTestServer(
            sessionID: "S-SNAPSHOT-TOKEN",
            title: "快照重开归属测试",
            files: [
                Self.calendarSnapshotHash: Data(Self.calendarSnapshotText.utf8),
                Self.eventsUncitedHash: Data(Self.eventsUncitedText.utf8)
            ],
            sessionLines: sessionLines
        )
        await testServer.setGateFetches(true)

        let shion = Shion(
            keys: PairedWebSourcesKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: Self.fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion loads S-SNAPSHOT-TOKEN") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-SNAPSHOT-TOKEN" })
        }

        let talk = shion.talk("S-SNAPSHOT-TOKEN")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-SNAPSHOT-TOKEN loads lines") {
            talk.lines.count == 2
        }
        let answerLine = try XCTUnwrap(talk.lines.last)

        let captured = CapturedWebSourceOpens()
        let toggle = SnapshotRowVisibilityToggle()
        let hostView = ToggleableSnapshotRowHost(
            shion: shion,
            talk: talk,
            line: answerLine,
            toggle: toggle
        )
        .environment(\.shionLanguage, .zhHans)
        .environment(\.shionLanguageOverride, .zhHans)
        .environment(\.locale, ShionLanguage.zhHans.locale)
        .environment(\.colorScheme, .light)
        .environment(\.shionOpenCitationFileAction) { attached, url in
            captured.files.append((attached: attached, url: url))
        }

        let (window, host) = try await makeMountedWindow(
            rootView: hostView,
            size: NSSize(width: 640, height: 340),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let groupButtonID = "shion.talk.searchGroup.search-group-SG-OPEN-1"
        try await waitUntil(description: "Folded search group button mounts") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: groupButtonID) != nil
        }

        // Expand folded group on the same ConversationLineRow @State instance
        let expanded1 = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        XCTAssertTrue(expanded1)

        // Case A ("第二次也离开时应为 0 次"):
        // 1. Click SG-OPEN-1 -> fetch #0 suspended
        try await waitUntil(description: "SG-OPEN-1 snapshot button mounts") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-1") != nil
        }
        let clickedFirst = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.SG-OPEN-1",
            in: window
        )
        XCTAssertTrue(clickedFirst)
        try await waitUntil(description: "First fetch suspended at gate #0") {
            await testServer.gatedFetchCount() == 1
        }

        // 2. Collapse folded group on the SAME ConversationLineRow @State instance (cancelling #0 and clearing active dictionary),
        //    then re-expand and click SG-OPEN-1 again -> fetch #1 suspended on the SAME @State dictionary!
        let collapsed1 = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        XCTAssertTrue(collapsed1)
        try await waitUntil(description: "SG-OPEN-1 unmounts on first collapse") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-1") == nil
        }
        let expanded2 = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        XCTAssertTrue(expanded2)
        try await waitUntil(description: "SG-OPEN-1 remounts on re-expand") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-1") != nil
        }
        let clickedSecond = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.SG-OPEN-1",
            in: window
        )
        XCTAssertTrue(clickedSecond)
        try await waitUntil(description: "Second fetch suspended at gate #1") {
            await testServer.gatedFetchCount() == 2
        }

        // 3. Let stale fetch #0 finish late -> its defer MUST NOT evict active task #1 from ConversationLineRow's @State
        await testServer.releaseFetch(at: 0, succeed: false)
        try await Task.sleep(for: .milliseconds(80))

        // 4. Leave the view (unmount ConversationLineRow via onDisappear) -> active task #1 MUST still be in searchSnapshotTasks, get cancelled, and open 0 files
        toggle.isVisible = false
        try await waitUntil(description: "Row unmounts on second leave") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: groupButtonID) == nil
        }
        await testServer.releaseFetch(at: 1, succeed: true)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(
            captured.files.count,
            0,
            "Leaving the view after stale task #0 exited late on the same @State must still cancel task #1 and open 0 snapshots"
        )

        // Case B ("留在页面时新快照打开一次"):
        // Remount, expand, click SG-OPEN-2 (#2) -> collapse -> re-expand -> click SG-OPEN-2 (#3) -> release #2 late -> stay on view -> release #3 -> opens 1 file
        toggle.isVisible = true
        try await waitUntil(description: "Folded group remounts for control check") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: groupButtonID) != nil
        }
        _ = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        try await waitUntil(description: "SG-OPEN-2 mounts for third click") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-2") != nil
        }
        let clickedThird = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.SG-OPEN-2",
            in: window
        )
        XCTAssertTrue(clickedThird)
        try await waitUntil(description: "Third fetch suspended at gate #2") {
            await testServer.gatedFetchCount() == 3
        }

        _ = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        try await waitUntil(description: "SG-OPEN-2 unmounts on collapse before fourth click") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-2") == nil
        }
        _ = try await clickRealControl(identifiedBy: groupButtonID, in: window)
        try await waitUntil(description: "SG-OPEN-2 remounts for fourth click") {
            self.collectAccessibilitySummary(rootWindow: window)
                .screenFrame(for: "shion.talk.searchSnapshot.SG-OPEN-2") != nil
        }
        let clickedFourth = try await clickRealControl(
            identifiedBy: "shion.talk.searchSnapshot.SG-OPEN-2",
            in: window
        )
        XCTAssertTrue(clickedFourth)
        try await waitUntil(description: "Fourth fetch suspended at gate #3") {
            await testServer.gatedFetchCount() == 4
        }

        await testServer.releaseFetch(at: 2, succeed: false)
        try await Task.sleep(for: .milliseconds(80))
        await testServer.releaseFetch(at: 3, succeed: true)
        try await waitUntil(description: "Staying on view opens new snapshot once") {
            captured.files.count == 1
        }
        XCTAssertEqual(captured.files.first?.attached.hash, Self.eventsUncitedHash)
    }
}
#endif
