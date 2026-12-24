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
private final class CapturedCitationOpens {
    var items: [(attached: Attached, url: URL)] = []
}

private struct PairedCitationKeys: Keys {
    let address: URL
    func load() throws -> Access? {
        Access(address: address, token: "citation-s09-paired-token")
    }
    func save(_ access: Access?) throws {}
}

private actor Citation09TestServer: Server {
    private let sessionID: String
    private let hasOlder: Bool
    private let fileHash: String
    private let files: [String: Data]
    private var fileAvailable: Bool
    private var summary: SessionSummary
    private let sessionLines: [ShionProtocol.Line]
    private var live: Citation09TestConnection?
    private var indexSub: (sub: String, n: Int)?
    private var sessionWatchers: [String: Int] = [:]
    private(set) var fetchCount = 0

    init(
        sessionID: String,
        title: String,
        hasOlder: Bool,
        fileHash: String,
        fileBytes: Data,
        initiallyFileAvailable: Bool = true,
        sessionLines: [ShionProtocol.Line]
    ) {
        self.sessionID = sessionID
        self.hasOlder = hasOlder
        self.fileHash = fileHash
        self.files = [fileHash: fileBytes]
        self.fileAvailable = initiallyFileAvailable

        let t1 = Date(timeIntervalSince1970: 1_798_111_205)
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

    init(fileHash: String, fileBytes: Data, initiallyFileAvailable: Bool = true) {
        let t0 = Date(timeIntervalSince1970: 1_798_111_200)
        let lines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q",
                    text: "要招几人，何时截止？",
                    files: [
                        InputFile(id: fileHash, name: "计划.txt", mediaType: "text/plain", size: fileBytes.count, unread: false),
                        InputFile(id: fileHash, name: "抄件.txt", mediaType: "text/plain", size: fileBytes.count, unread: false)
                    ],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A",
                    runId: "R",
                    inputIds: ["Q"],
                    modelId: "local",
                    blocks: [
                        .text(
                            TextBlock(
                                id: "T1",
                                text: "招 48 人。[^a] 再查一下。",
                                cites: [
                                    Cite(mark: "a", fileId: fileHash, name: "计划.txt", quote: "计划招募 ４８ 人。", found: true)
                                ]
                            )
                        ),
                        .search(
                            SearchBlock(
                                id: "S",
                                fallbackText: "报名时间",
                                data: SearchData(tool: "demo_search", query: "报名时间", state: .done)
                            )
                        ),
                        .text(
                            TextBlock(
                                id: "T2",
                                text: "周四截止？[^b] 原文写的是周三。[^c]",
                                cites: [
                                    Cite(mark: "b", fileId: fileHash, name: "抄件.txt", quote: "报名周四截止。", found: false),
                                    Cite(mark: "c", fileId: fileHash, name: "抄件.txt", quote: "报名周三截止。", found: true)
                                ]
                            )
                        )
                    ],
                    phase: .done,
                    at: t0
                )
            )
        ]
        self.init(
            sessionID: "S09",
            title: "要招几人，何时截止？",
            hasOlder: false,
            fileHash: fileHash,
            fileBytes: fileBytes,
            initiallyFileAvailable: initiallyFileAvailable,
            sessionLines: lines
        )
    }

    func setFileAvailable(_ available: Bool) {
        fileAvailable = available
    }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        PairResponse(deviceId: "dev-s09", deviceToken: "citation-s09-paired-token")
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
        fetchCount += 1
        guard fileAvailable, let data = files[file] else {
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
        let conn = Citation09TestConnection(server: self)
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

private final class Citation09TestConnection: Connection {
    private let server: Citation09TestServer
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

    init(server: Citation09TestServer) {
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
final class CitationUITests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 900
    private static let fixture09FileHash = "3620794429d20430e0fb8e0061f2385a55dc404ebb93a8e2f83267d61012a5aa"
    private static let fixture09FileText = "计划招募 ４８ 人。报名周三截止。\n"

    // MARK: - Window, Popover & Real Control Inspection / Click Helpers

    private struct AXSummary {
        var framesByIdentifier: [String: NSRect] = [:]
        var labelsByIdentifier: [String: String] = [:]
        var debugProbeScreenFrames: [String: NSRect] = [:]
        var debugProbeRootWindowFrames: [String: NSRect] = [:]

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
                if !axID.isEmpty, !screenRect.isEmpty {
                    summary.framesByIdentifier[axID] = screenRect
                    if let axLabel = view.accessibilityLabel(), !axLabel.isEmpty {
                        summary.labelsByIdentifier[axID] = axLabel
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
                        if let axLabel = proto.accessibilityLabel(), !axLabel.isEmpty {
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
                    if !legacy.identifier.isEmpty,
                       legacy.frame.width > 0,
                       legacy.frame.height > 0,
                       summary.framesByIdentifier[legacy.identifier] == nil {
                        summary.framesByIdentifier[legacy.identifier] = legacy.frame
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
                if matchesAccessibilityIdentifier(button.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(button.accessibilityIdentifier(), targetID: targetID) {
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
            // Toggle the corresponding source chip (`shion.talk.sourceDetail.<A>.<N>` -> `shion.talk.source.<A>.<N>`)
            let chipID = detailID.replacingOccurrences(of: "shion.talk.sourceDetail.", with: "shion.talk.source.")
            _ = try await clickRealControl(identifiedBy: chipID, in: rootWindow)
            try await WindowPicture.settle(0.22)
        }
    }

    private func loadFixture09CitationsJSONL() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("protocol/fixtures/09-citations.jsonl")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixtureURL.path),
            "Missing protocol/fixtures/09-citations.jsonl at \(fixtureURL.path)"
        )
        return try String(contentsOf: fixtureURL, encoding: .utf8)
    }

    // MARK: - Test 1: Reading Order, Deduplication, Code-Only Exclusion, Media/Page Locations & 3-Locale Copy Formats

    func testCitationPlanReadingOrderDeduplicationCodeExclusionAndCopyFormats() throws {
        // 1. Inline citation URL round-trip & non-citation URL rejection
        let inlineURL1 = CitationSupport.inlineCitationURL(number: 1)
        XCTAssertEqual(inlineURL1.absoluteString, "shion-cite://cite/1")
        XCTAssertEqual(CitationSupport.parseInlineCitationNumber(from: inlineURL1), 1)

        let inlineURL14 = CitationSupport.inlineCitationURL(number: 14)
        XCTAssertEqual(CitationSupport.parseInlineCitationNumber(from: inlineURL14), 14)

        let externalURL = try XCTUnwrap(URL(string: "https://example.com/cite/1"))
        XCTAssertNil(CitationSupport.parseInlineCitationNumber(from: externalURL))

        // 2. Media timestamps & 3-locale page/timestamp/range location formatting
        XCTAssertEqual(CitationSupport.formatMediaTimestamp(754_000), "12:34")
        XCTAssertEqual(CitationSupport.formatMediaTimestamp(761_000), "12:41")
        XCTAssertEqual(CitationSupport.formatMediaTimestamp(4_354_000), "1:12:34")

        let pageCite = Cite(
            mark: "p3",
            fileId: Self.fixture09FileHash,
            name: "讲义.pdf",
            quote: "样本量 48 例。",
            found: true,
            page: 3
        )
        XCTAssertEqual(CitationSupport.formatLocation(for: pageCite, language: .zhHans), "第 3 页")
        XCTAssertEqual(CitationSupport.formatLocation(for: pageCite, language: .en), "Page 3")
        XCTAssertEqual(CitationSupport.formatLocation(for: pageCite, language: .ja), "3 ページ")

        let singleTimeCite = Cite(
            mark: "t1",
            fileId: Self.fixture09FileHash,
            name: "研讨录音.m4a",
            quote: "周三截止。",
            found: true,
            startMs: 4_354_000
        )
        XCTAssertEqual(CitationSupport.formatLocation(for: singleTimeCite, language: .zhHans), "1:12:34")
        XCTAssertEqual(CitationSupport.formatLocation(for: singleTimeCite, language: .en), "1:12:34")
        XCTAssertEqual(CitationSupport.formatLocation(for: singleTimeCite, language: .ja), "1:12:34")

        let rangeTimeCite = Cite(
            mark: "t2",
            fileId: Self.fixture09FileHash,
            name: "研讨录音.m4a",
            quote: "确认招募人数。",
            found: true,
            startMs: 754_000,
            endMs: 761_000
        )
        XCTAssertEqual(CitationSupport.formatLocation(for: rangeTimeCite, language: .zhHans), "12:34–12:41")
        XCTAssertEqual(CitationSupport.formatLocation(for: rangeTimeCite, language: .en), "12:34–12:41")
        XCTAssertEqual(CitationSupport.formatLocation(for: rangeTimeCite, language: .ja), "12:34–12:41")

        let plainNoLocationCite = Cite(
            mark: "plain",
            fileId: Self.fixture09FileHash,
            name: "计划.txt",
            quote: "计划招募 ４８ 人。",
            found: true
        )
        XCTAssertNil(CitationSupport.formatLocation(for: plainNoLocationCite, language: .zhHans))

        // 3. Multi-block cross-search AnswerCitationPlan with 20-char server marks:
        //    - code-only mark (`c_code_only_89ab12cd`) excluded from displayedSources so prose starts at [1]
        //    - reading-order numbering (independent of `cites` array order)
        //    - repeated citation to same (fileId, name, quote, page) sharing [1] across search boundary
        //    - same fileId under different name (`计划.txt` vs `抄件.txt`) getting separate number [3]
        //    - unverified citation (`found: false`) getting `[2?]`
        //    - unbound footnote `[^注]` staying literal `[^注]`
        let markCodeOnly = "c_code_only_89ab12cd"
        let mark1a = "c3f9a1b2c4d5e6f70411"
        let mark2Unverified = "c3f9a1b2c4d5e6f71c22"
        let mark1b = "c3f9a1b2c4d5e6f79933"
        let mark3AltName = "c3f9a1b2c4d5e6f7aa44"

        XCTAssertEqual(markCodeOnly.count, 20)
        XCTAssertEqual(mark1a.count, 20)
        XCTAssertEqual(mark2Unverified.count, 20)
        XCTAssertEqual(mark1b.count, 20)
        XCTAssertEqual(mark3AltName.count, 20)

        let block1Text = "源码标记如 `[^\(markCodeOnly)]` 保持原样。首段确认招募规模[^\(mark1a)]，传闻周四截止[^\(mark2Unverified)][^注]。"
        let block1 = ShionKit.Block(
            id: "T-plan-1",
            kind: .text(block1Text),
            // Intentionally ordered [codeOnly, unverified, first] to prove reading-order numbering over array order
            cites: [
                Cite(
                    mark: markCodeOnly,
                    fileId: Self.fixture09FileHash,
                    name: "代码注释.txt",
                    quote: "不应出现在出处架。",
                    found: true,
                    page: 9
                ),
                Cite(
                    mark: mark2Unverified,
                    fileId: Self.fixture09FileHash,
                    name: "抄件.txt",
                    quote: "报名周四截止。",
                    found: false
                ),
                Cite(
                    mark: mark1a,
                    fileId: Self.fixture09FileHash,
                    name: "计划.txt",
                    quote: "计划招募 ４８ 人。",
                    found: true,
                    page: 3
                )
            ]
        )

        let searchBlock = ShionKit.Block(
            id: "S-plan-mid",
            kind: .search(Search(query: "核对原件与抄件页码", tool: "demo_search", state: .done))
        )

        let block2Text = """
        复核原件同页结论[^\(mark1b)]，另附[抄件归档[^\(mark3AltName)]](https://example.com/archive_[^\(mark1a)].html)。

        ```swift
        let literalMark = "[^\(mark1a)]"
        ```
        """
        let block2 = ShionKit.Block(
            id: "T-plan-2",
            kind: .text(block2Text),
            cites: [
                Cite(
                    mark: mark3AltName,
                    fileId: Self.fixture09FileHash,
                    name: "抄件.txt",
                    quote: "计划招募 ４８ 人。",
                    found: true,
                    page: 3
                ),
                Cite(
                    mark: mark1b,
                    fileId: Self.fixture09FileHash,
                    name: "计划.txt",
                    quote: "计划招募 ４８ 人。",
                    found: true,
                    page: 3
                )
            ]
        )

        let blocks: [ShionKit.Block] = [block1, searchBlock, block2]
        let plan = AnswerCitationPlan(blocks: blocks, phase: .done)
        let forcedPlan = AnswerCitationPlan(blocks: blocks, phase: .running, forceFinished: true)
        XCTAssertEqual(forcedPlan.displayedSources.map(\.badgeText), ["[1]", "[2?]", "[3]"])

        XCTAssertEqual(
            plan.displayedSources.count,
            3,
            "Code-only mark must be excluded from displayedSources so prose numbering starts at [1]"
        )
        XCTAssertEqual(plan.displayedSources.map(\.number), [1, 2, 3])
        XCTAssertEqual(plan.displayedSources.map(\.badgeText), ["[1]", "[2?]", "[3]"])
        XCTAssertEqual(plan.displayedSources.map(\.compactLabel), ["1", "2?", "3"])

        // [1] shares both mark1a (block 1) and mark1b (block 2 across search)
        XCTAssertEqual(plan.displayedSources[0].source.cite.name, "计划.txt")
        XCTAssertEqual(plan.displayedSources[0].source.cite.page, 3)
        XCTAssertTrue(plan.displayedSources[0].source.cite.found)
        XCTAssertEqual(plan.displayedSources[0].source.marks, [mark1a, mark1b])

        // [2?] is unverified (`found: false`)
        XCTAssertEqual(plan.displayedSources[1].source.cite.name, "抄件.txt")
        XCTAssertEqual(plan.displayedSources[1].source.cite.quote, "报名周四截止。")
        XCTAssertFalse(plan.displayedSources[1].source.cite.found)
        XCTAssertEqual(plan.displayedSources[1].source.marks, [mark2Unverified])

        // [3] has identical fileId + quote + page as [1], but under name `抄件.txt`, so it gets its own number
        XCTAssertEqual(plan.displayedSources[2].source.cite.name, "抄件.txt")
        XCTAssertEqual(plan.displayedSources[2].source.cite.quote, "计划招募 ４８ 人。")
        XCTAssertEqual(plan.displayedSources[2].source.cite.page, 3)
        XCTAssertTrue(plan.displayedSources[2].source.cite.found)
        XCTAssertEqual(plan.displayedSources[2].source.marks, [mark3AltName])

        let badges1 = plan.badges(for: block1)
        XCTAssertEqual(badges1[mark1a]?.badgeText, "[1]")
        XCTAssertEqual(badges1[mark2Unverified]?.badgeText, "[2?]")
        XCTAssertNil(badges1[markCodeOnly])

        let labels1 = plan.labels(for: block1)
        XCTAssertEqual(labels1[mark1a], "[1]")
        XCTAssertEqual(labels1[mark2Unverified], "[2?]")
        XCTAssertNil(labels1[markCodeOnly])

        let badges2 = plan.badges(for: block2)
        XCTAssertEqual(badges2[mark1b]?.badgeText, "[1]")
        XCTAssertEqual(badges2[mark3AltName]?.badgeText, "[3]")

        let labels2 = plan.labels(for: block2)
        XCTAssertEqual(labels2[mark1b], "[1]")
        XCTAssertEqual(labels2[mark3AltName], "[3]")

        // 4. Plain Markdown & Rich HTML copy formats across zh-Hans, en, and ja
        let localeExpectations: [(lang: ShionLanguage, page: String, unverified: String)] = [
            (.zhHans, "第 3 页", "原文未核对到"),
            (.en, "Page 3", "Not verified in original"),
            (.ja, "3 ページ", "原文未確認")
        ]

        for spec in localeExpectations {
            let plainFootnotes = CitationSupport.plainFootnoteSection(for: plan.displayedSources, language: spec.lang)
            let htmlFootnotes = CitationSupport.htmlFootnoteSection(for: plan.displayedSources, language: spec.lang)
            XCTAssertTrue(plainFootnotes.contains("[1]") && plainFootnotes.contains("[2?]") && plainFootnotes.contains("[3]"))
            XCTAssertTrue(plainFootnotes.contains(spec.page), "Missing '\(spec.page)' in plainFootnoteSection (\(spec.lang))")
            XCTAssertTrue(plainFootnotes.contains(spec.unverified), "Missing '\(spec.unverified)' in plainFootnoteSection (\(spec.lang))")
            XCTAssertFalse(plainFootnotes.contains("代码注释.txt"), "Code-only citation must not leak into plain footnotes")

            XCTAssertTrue(htmlFootnotes.contains("[1]") && htmlFootnotes.contains("[2?]") && htmlFootnotes.contains("[3]"))
            XCTAssertTrue(htmlFootnotes.contains(spec.page), "Missing '\(spec.page)' in htmlFootnoteSection (\(spec.lang))")
            XCTAssertTrue(htmlFootnotes.contains(spec.unverified), "Missing '\(spec.unverified)' in htmlFootnoteSection (\(spec.lang))")
            XCTAssertFalse(htmlFootnotes.contains("代码注释.txt"), "Code-only citation must not leak into HTML footnotes")

            let copiedText = ConversationLineRow.copyableAnswerText(in: blocks, language: spec.lang)
            XCTAssertTrue(
                copiedText.contains("`[^\(markCodeOnly)]`"),
                "Inline code citation syntax must stay untouched in copied Markdown"
            )
            XCTAssertTrue(
                copiedText.contains("首段确认招募规模[1]，传闻周四截止[2?][^注]。"),
                "Rendered prose marks must relabel to [1] and [2?] while unbound [^注] stays literal: \(copiedText)"
            )
            XCTAssertTrue(
                copiedText.contains("复核原件同页结论[1]，另附[抄件归档[3]](https://example.com/archive_[^\(mark1a)].html)。"),
                "Prose.relabel must relabel link text while keeping URL destination untouched: \(copiedText)"
            )
            XCTAssertTrue(
                copiedText.contains("let literalMark = \"[^\(mark1a)]\""),
                "Fenced code block must keep literal [^\(mark1a)] untouched: \(copiedText)"
            )
            XCTAssertFalse(copiedText.contains("[^\(mark1b)]"))
            XCTAssertFalse(copiedText.contains("[^\(mark2Unverified)]"))
            XCTAssertFalse(copiedText.contains("[^\(mark3AltName)]"))
            XCTAssertTrue(copiedText.contains("计划招募 ４８ 人。"))
            XCTAssertTrue(copiedText.contains("报名周四截止。"))
            XCTAssertTrue(copiedText.contains(spec.page))
            XCTAssertTrue(copiedText.contains(spec.unverified))

            let copiedHTML = ConversationLineRow.copyableAnswerHTML(in: blocks, language: spec.lang)
            XCTAssertTrue(copiedHTML.hasPrefix("<meta charset=\"utf-8\">"))
            XCTAssertTrue(copiedHTML.contains("<code>[^\(markCodeOnly)]</code>"))
            XCTAssertTrue(copiedHTML.contains("<sup>[1]</sup>"))
            XCTAssertTrue(copiedHTML.contains("<sup>[2?]</sup>"))
            XCTAssertTrue(copiedHTML.contains("<sup>[3]</sup>"))
            XCTAssertTrue(copiedHTML.contains("[^注]"))
            XCTAssertTrue(
                copiedHTML.contains("let literalMark = &quot;[^\(mark1a)]&quot;"),
                "Fenced code block inside HTML export must preserve literal [^\(mark1a)]"
            )
            XCTAssertTrue(copiedHTML.contains(spec.page))
            XCTAssertTrue(copiedHTML.contains(spec.unverified))
            XCTAssertFalse(copiedHTML.contains("[^\(mark1b)]"))
            XCTAssertFalse(copiedHTML.contains("[^\(mark2Unverified)]"))
            XCTAssertFalse(copiedHTML.contains("[^\(mark3AltName)]"))

            let unitBoardName = "org.shion.tests.citations-plan.\(spec.lang.rawValue).\(UUID().uuidString)"
            let unitBoard = NSPasteboard(name: NSPasteboard.Name(unitBoardName))
            unitBoard.clearContents()
            defer {
                unitBoard.clearContents()
                unitBoard.releaseGlobally()
            }
            XCTAssertTrue(
                ConversationLineRow.writeAnswerToPasteboard(
                    blocks: blocks,
                    language: spec.lang,
                    pasteboardName: unitBoardName
                )
            )
            XCTAssertEqual(unitBoard.string(forType: .string), copiedText)
            let unitRawHTML = unitBoard.string(forType: .html)
                ?? unitBoard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
            XCTAssertEqual(unitRawHTML, copiedHTML)
        }
    }

    // MARK: - Test 2: 09-citations.jsonl Step-by-Step @2x Real Window, Popover Open Original & Isolated Pasteboard Copy

    func testReplay09CitationsRealWindowPopoverOpenOriginalAndPasteboardCopy() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let jsonl = try loadFixture09CitationsJSONL()
        let windowSize = NSSize(width: 1080, height: 760)

        func makeReplayWorkspace(shion: Shion, tag: String, scheme: ColorScheme) -> AnyView {
            AnyView(
                ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
                    .id(tag)
                    .environment(\.shionLanguage, .zhHans)
                    .environment(\.shionLanguageOverride, .zhHans)
                    .environment(\.locale, ShionLanguage.zhHans.locale)
                    .environment(\.colorScheme, scheme)
            )
        }

        // --- Part A: Step-by-step replay progression in a real Light @2x NSWindow ---
        let shionStep0 = try Shion.replay(jsonl, steps: 2, address: M2SampleFixtures.serverURL)
        defer { shionStep0.stop() }

        let (lightWindow, lightHost) = try await makeMountedWindow(
            rootView: makeReplayWorkspace(shion: shionStep0, tag: "s09-n0", scheme: .light),
            size: windowSize,
            scheme: .light
        )
        var lightWindowClosed = false
        defer {
            if !lightWindowClosed {
                lightWindow.orderOut(nil)
                lightWindow.close()
            }
        }

        // Step n=0 (initial running text `"招 48 人。"` without cites): zero `shion.talk.source.A.*` chips
        let axStep0 = collectAccessibilitySummary(rootWindow: lightWindow)
        XCTAssertTrue(
            axStep0.matchingIdentifiers(prefix: "shion.talk.source.A.").isEmpty,
            "Initial running answer without citations must mount zero source chips"
        )

        // Step n=1 (`steps: 4`, `[^a]` `计划.txt` `"计划招募 ４８ 人。"` `found: true`): `shion.talk.source.A.1` appears
        let shionStep1 = try Shion.replay(jsonl, steps: 4, address: M2SampleFixtures.serverURL)
        defer { shionStep1.stop() }
        lightHost.rootView = makeReplayWorkspace(shion: shionStep1, tag: "s09-n1", scheme: .light)
        try await WindowPicture.settle(0.3)
        lightHost.layoutSubtreeIfNeeded()
        lightWindow.displayIfNeeded()

        try await waitUntil(description: "shion.talk.source.A.1 mounts after n=1") {
            self.collectAccessibilitySummary(rootWindow: lightWindow).screenFrame(for: "shion.talk.source.A.1") != nil
        }
        let axStep1 = collectAccessibilitySummary(rootWindow: lightWindow)
        XCTAssertNotNil(axStep1.screenFrame(for: "shion.talk.source.A.1"))
        XCTAssertNil(axStep1.screenFrame(for: "shion.talk.source.A.2"))
        XCTAssertNil(axStep1.screenFrame(for: "shion.talk.source.A.3"))

        // Step n=3 (`steps: 7`, `S` search + `[^b]` `抄件.txt` `"报名周四截止。"` `found: false`): `.1` and `.2` appear
        let shionStep3 = try Shion.replay(jsonl, steps: 7, address: M2SampleFixtures.serverURL)
        defer { shionStep3.stop() }
        lightHost.rootView = makeReplayWorkspace(shion: shionStep3, tag: "s09-n3", scheme: .light)
        try await WindowPicture.settle(0.3)
        lightHost.layoutSubtreeIfNeeded()
        lightWindow.displayIfNeeded()

        try await waitUntil(description: "shion.talk.source.A.1 and A.2 mount after n=3") {
            let ax = self.collectAccessibilitySummary(rootWindow: lightWindow)
            return ax.screenFrame(for: "shion.talk.source.A.1") != nil
                && ax.screenFrame(for: "shion.talk.source.A.2") != nil
        }
        let axStep3 = collectAccessibilitySummary(rootWindow: lightWindow)
        XCTAssertNotNil(axStep3.screenFrame(for: "shion.talk.source.A.1"))
        XCTAssertNotNil(axStep3.screenFrame(for: "shion.talk.source.A.2"))
        XCTAssertNil(axStep3.screenFrame(for: "shion.talk.source.A.3"))

        // Step n=7 (`steps: 13`, `phase == .done`) and final reconnect (`steps: .max`): `.1`, `.2`, `.3` all appear
        let shionStep7 = try Shion.replay(jsonl, steps: 13, address: M2SampleFixtures.serverURL)
        defer { shionStep7.stop() }
        if case .answered(let ans7)? = shionStep7.talk("S09").lines.last?.content {
            XCTAssertEqual(ans7.phase, .done)
        } else {
            XCTFail("Expected answered line A at n=7")
        }

        let shionFinal = try Shion.replay(jsonl, address: M2SampleFixtures.serverURL)
        defer { shionFinal.stop() }
        if case .answered(let ansFinal)? = shionFinal.talk("S09").lines.last?.content {
            XCTAssertEqual(ansFinal.phase, .done)
        } else {
            XCTFail("Expected answered line A after final reconnect snapshot")
        }

        lightHost.rootView = makeReplayWorkspace(shion: shionFinal, tag: "s09-final-light", scheme: .light)
        try await WindowPicture.settle(0.4)
        lightHost.layoutSubtreeIfNeeded()
        lightWindow.displayIfNeeded()

        try await waitUntil(description: "All three citation chips A.1, A.2, A.3 mount in Light window") {
            let ax = self.collectAccessibilitySummary(rootWindow: lightWindow)
            return (1...3).allSatisfy { ax.screenFrame(for: "shion.talk.source.A.\($0)") != nil }
        }

        // Verify positive frames + @2x WindowServer contrasting glyph ink pixels in Light mode
        let axFinalLight = collectAccessibilitySummary(rootWindow: lightWindow)
        let lightShot = try await WindowPicture.capture(window: lightWindow)
        let lightMetrics = try WindowPicture.analyze(
            lightShot,
            windowFrame: lightWindow.frame,
            captureRegion: lightWindow.frame,
            hasSidebar: true
        )
        XCTAssertGreaterThan(lightMetrics.meanLuminance, 0.48, "Expected Light window mean luminance > 0.48")
        XCTAssertGreaterThan(lightMetrics.luminanceStdDev, 0.02)
        try WindowPicture.savePNG(
            lightShot,
            named: "12-m3-citations-09-light.png",
            expectedPointSize: lightWindow.frame.size,
            backingScaleFactor: lightWindow.backingScaleFactor
        )

        for number in 1...3 {
            let chipID = "shion.talk.source.A.\(number)"
            let rect = try XCTUnwrap(
                axFinalLight.windowFrame(for: chipID, in: lightWindow),
                "Missing Light window frame for '\(chipID)'"
            )
            XCTAssertGreaterThan(rect.width, 32, "'\(chipID)' width too small in Light window: \(rect)")
            XCTAssertGreaterThan(rect.height, 16, "'\(chipID)' height too small in Light window: \(rect)")
            let inkPixels = try WindowPicture.countContrastingInkPixels(
                in: lightShot,
                window: lightWindow,
                rectInWindow: rect,
                insetLeading: 2,
                insetTrailing: 2,
                insetVertical: 2
            )
            XCTAssertGreaterThan(
                inkPixels,
                20,
                "Source chip '\(chipID)' must render visible contrasting glyph ink pixels in Light @2x window (got \(inkPixels))"
            )
        }

        lightWindow.orderOut(nil)
        lightWindow.close()
        lightWindowClosed = true

        // Verify positive frames + @2x WindowServer contrasting glyph ink pixels in Dark mode
        let shionDark = try Shion.replay(jsonl, address: M2SampleFixtures.serverURL)
        defer { shionDark.stop() }
        let (darkWindow, darkHost) = try await makeMountedWindow(
            rootView: makeReplayWorkspace(shion: shionDark, tag: "s09-final-dark", scheme: .dark),
            size: windowSize,
            scheme: .dark
        )
        var darkWindowClosed = false
        defer {
            if !darkWindowClosed {
                darkWindow.orderOut(nil)
                darkWindow.close()
            }
        }
        darkHost.layoutSubtreeIfNeeded()
        darkWindow.displayIfNeeded()

        try await waitUntil(description: "All three citation chips A.1, A.2, A.3 mount in Dark window") {
            let ax = self.collectAccessibilitySummary(rootWindow: darkWindow)
            return (1...3).allSatisfy { ax.screenFrame(for: "shion.talk.source.A.\($0)") != nil }
        }

        let axFinalDark = collectAccessibilitySummary(rootWindow: darkWindow)
        let darkShot = try await WindowPicture.capture(window: darkWindow)
        let darkMetrics = try WindowPicture.analyze(
            darkShot,
            windowFrame: darkWindow.frame,
            captureRegion: darkWindow.frame,
            hasSidebar: true
        )
        XCTAssertLessThan(darkMetrics.meanLuminance, 0.48, "Expected Dark window mean luminance < 0.48")
        XCTAssertGreaterThan(darkMetrics.luminanceStdDev, 0.02)
        try WindowPicture.savePNG(
            darkShot,
            named: "13-m3-citations-09-dark.png",
            expectedPointSize: darkWindow.frame.size,
            backingScaleFactor: darkWindow.backingScaleFactor
        )

        for number in 1...3 {
            let chipID = "shion.talk.source.A.\(number)"
            let rect = try XCTUnwrap(
                axFinalDark.windowFrame(for: chipID, in: darkWindow),
                "Missing Dark window frame for '\(chipID)'"
            )
            XCTAssertGreaterThan(rect.width, 32)
            XCTAssertGreaterThan(rect.height, 16)
            let inkPixels = try WindowPicture.countContrastingInkPixels(
                in: darkShot,
                window: darkWindow,
                rectInWindow: rect,
                insetLeading: 2,
                insetTrailing: 2,
                insetVertical: 2
            )
            XCTAssertGreaterThan(
                inkPixels,
                20,
                "Source chip '\(chipID)' must render visible contrasting glyph ink pixels in Dark @2x window (got \(inkPixels))"
            )
        }

        darkWindow.orderOut(nil)
        darkWindow.close()
        darkWindowClosed = true

        // --- Part B: Live Shion + Server double: Popover detail, Open Original (error -> retry success), Unverified popover & Isolated Pasteboard Copy ---
        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-citation-ui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        let namedCacheFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-files-\(getuid())/\(Self.fixture09FileHash)")
        try? FileManager.default.removeItem(at: namedCacheFolder)
        defer {
            try? FileManager.default.removeItem(at: shelfFolder)
            try? FileManager.default.removeItem(at: namedCacheFolder)
        }

        let boardName = "org.shion.tests.citations-09-copy.\(UUID().uuidString)"
        let board = NSPasteboard(name: NSPasteboard.Name(boardName))
        board.clearContents()
        defer {
            board.clearContents()
            board.releaseGlobally()
        }
        let generalChangeCountBefore = NSPasteboard.general.changeCount

        let testServer = Citation09TestServer(
            fileHash: Self.fixture09FileHash,
            fileBytes: Data(Self.fixture09FileText.utf8),
            initiallyFileAvailable: false
        )
        let fastTools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )
        let liveShion = Shion(
            keys: PairedCitationKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: fastTools
        ) { _ in
            testServer
        }
        defer { liveShion.stop() }

        liveShion.start()
        try await waitUntil(description: "Live Shion connects and loads S09 summary") {
            liveShion.link == .online && liveShion.talks.contains(where: { $0.id == "S09" })
        }

        let s09Talk = liveShion.talk("S09")
        liveShion.show(s09Talk, in: .main)
        try await waitUntil(description: "Session S09 snapshot loads Q and A lines") {
            s09Talk.lines.count == 2
        }

        let openRecords = CapturedCitationOpens()
        let liveView = ShionRootWorkspaceView(shion: liveShion, deskStyle: .flatEditorialPaper)
            .environment(\.shionOpenCitationFileAction, { attached, url in
                openRecords.items.append((attached: attached, url: url))
            })
            .environment(\.shionPasteboardName, boardName)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (liveWindow, liveHost) = try await makeMountedWindow(
            rootView: liveView,
            size: windowSize,
            scheme: .light
        )
        defer {
            liveWindow.orderOut(nil)
            liveWindow.close()
        }
        liveHost.layoutSubtreeIfNeeded()
        liveWindow.displayIfNeeded()

        try await waitUntil(description: "Live S09 mounts source chips A.1, A.2, A.3 and copy button") {
            let ax = self.collectAccessibilitySummary(rootWindow: liveWindow)
            return (1...3).allSatisfy { ax.screenFrame(for: "shion.talk.source.A.\($0)") != nil }
                && ax.screenFrame(for: "shion.talk.copy.A") != nil
        }

        // 1. Click source chip `shion.talk.source.A.1` -> popover `shion.talk.sourceDetail.A.1` opens
        let clickedChip1 = try await clickRealControl(identifiedBy: "shion.talk.source.A.1", in: liveWindow)
        XCTAssertTrue(clickedChip1, "Expected to click real source chip 'shion.talk.source.A.1'")

        try await waitUntil(description: "Popover shion.talk.sourceDetail.A.1 mounts with quote and Open Original button") {
            let ax = self.collectAccessibilitySummary(rootWindow: liveWindow)
            return ax.screenFrame(for: "shion.talk.sourceDetail.A.1") != nil
                && ax.screenFrame(for: "shion.talk.sourceQuote.A.1") != nil
                && ax.screenFrame(for: "shion.talk.sourceOpen.A.1") != nil
        }
        let axPopover1Initial = collectAccessibilitySummary(rootWindow: liveWindow)
        let detail1InitialFrame = try XCTUnwrap(axPopover1Initial.screenFrame(for: "shion.talk.sourceDetail.A.1"))
        let quote1Frame = try XCTUnwrap(axPopover1Initial.screenFrame(for: "shion.talk.sourceQuote.A.1"))
        XCTAssertGreaterThan(detail1InitialFrame.width, 120)
        XCTAssertGreaterThan(detail1InitialFrame.height, 50)
        XCTAssertGreaterThan(quote1Frame.width, 40)
        XCTAssertGreaterThan(quote1Frame.height, 12)
        XCTAssertNil(axPopover1Initial.screenFrame(for: "shion.talk.sourceError.A.1"))

        // First click Open Original while fileAvailable == false -> verifies inline fetch-failure error inside popover
        let clickedOpen1Fail = try await clickRealControl(identifiedBy: "shion.talk.sourceOpen.A.1", in: liveWindow)
        XCTAssertTrue(clickedOpen1Fail, "Expected to click 'shion.talk.sourceOpen.A.1' inside popover")

        try await waitUntil(description: "Fetch failure renders shion.talk.sourceError.A.1 inside popover") {
            self.collectAccessibilitySummary(rootWindow: liveWindow).screenFrame(for: "shion.talk.sourceError.A.1") != nil
        }
        XCTAssertTrue(openRecords.items.isEmpty, "Failed fetch must not invoke shionOpenCitationFileAction")

        // Now enable file bytes on server and click `shion.talk.sourceOpen.A.1` -> downloads & invokes shionOpenCitationFileAction
        await testServer.setFileAvailable(true)
        let clickedOpen1OK = try await clickRealControl(identifiedBy: "shion.talk.sourceOpen.A.1", in: liveWindow)
        XCTAssertTrue(clickedOpen1OK, "Expected to retry 'shion.talk.sourceOpen.A.1' after file becomes available")

        try await waitUntil(description: "shionOpenCitationFileAction receives downloaded local URL for 计划.txt") {
            openRecords.items.count == 1
        }

        let opened = try XCTUnwrap(openRecords.items.first)
        XCTAssertEqual(opened.attached.hash, Self.fixture09FileHash)
        XCTAssertEqual(opened.attached.name, "计划.txt")
        XCTAssertEqual(opened.url.lastPathComponent, "计划.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: opened.url.path))
        let downloadedContents = try String(contentsOf: opened.url, encoding: .utf8)
        XCTAssertEqual(downloadedContents, Self.fixture09FileText)
        let serverFetches = await testServer.fetchCount
        XCTAssertEqual(serverFetches, 2)

        try await dismissOpenPopoversIfNeeded(in: liveWindow)

        // 2. Click unverified source chip `shion.talk.source.A.2` (`found: false`) -> verifies unverified detail mounts cleanly
        let clickedChip2 = try await clickRealControl(identifiedBy: "shion.talk.source.A.2", in: liveWindow)
        XCTAssertTrue(clickedChip2, "Expected to click unverified source chip 'shion.talk.source.A.2'")

        try await waitUntil(description: "Unverified popover shion.talk.sourceDetail.A.2 mounts cleanly") {
            let ax = self.collectAccessibilitySummary(rootWindow: liveWindow)
            return ax.screenFrame(for: "shion.talk.sourceDetail.A.2") != nil
                && ax.screenFrame(for: "shion.talk.sourceQuote.A.2") != nil
                && ax.screenFrame(for: "shion.talk.sourceOpen.A.2") != nil
        }
        let axPopover2 = collectAccessibilitySummary(rootWindow: liveWindow)
        let detail2Frame = try XCTUnwrap(axPopover2.screenFrame(for: "shion.talk.sourceDetail.A.2"))
        let quote2Frame = try XCTUnwrap(axPopover2.screenFrame(for: "shion.talk.sourceQuote.A.2"))
        let open2Frame = try XCTUnwrap(axPopover2.screenFrame(for: "shion.talk.sourceOpen.A.2"))
        XCTAssertGreaterThan(detail2Frame.width, 120)
        XCTAssertGreaterThan(
            detail2Frame.height,
            detail1InitialFrame.height + 10,
            "Unverified popover A.2 (`found: false`) must mount the additional unverified explanation banner above the quote"
        )
        XCTAssertGreaterThan(quote2Frame.width, 40)
        XCTAssertGreaterThan(quote2Frame.height, 12)
        XCTAssertGreaterThan(open2Frame.width, 30)
        XCTAssertGreaterThan(open2Frame.height, 12)

        try await dismissOpenPopoversIfNeeded(in: liveWindow)

        // 3. Click real Copy Full Answer button `shion.talk.copy.A` -> inspect isolated NSPasteboard (.html & .string)
        let clickedCopy = try await clickRealControl(identifiedBy: "shion.talk.copy.A", in: liveWindow)
        XCTAssertTrue(clickedCopy, "Expected to click real Copy Full Answer button 'shion.talk.copy.A'")

        try await waitUntil(description: "Isolated NSPasteboard receives copied S09 answer") {
            board.string(forType: .string) != nil
        }
        XCTAssertEqual(
            NSPasteboard.general.changeCount,
            generalChangeCountBefore,
            "Custom shionPasteboardName must not touch NSPasteboard.general"
        )

        let copiedPlain = try XCTUnwrap(board.string(forType: .string), "Expected .string payload on pasteboard")
        let rawHTML = board.string(forType: .html)
            ?? board.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
        let copiedHTML = try XCTUnwrap(rawHTML, "Expected .html payload on pasteboard")

        for payload in [copiedPlain, copiedHTML] {
            XCTAssertTrue(payload.contains("[1]"), "Missing [1] in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("[2?]"), "Missing [2?] in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("[3]"), "Missing [3] in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("计划.txt"), "Missing 计划.txt in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("抄件.txt"), "Missing 抄件.txt in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("计划招募 ４８ 人。"), "Missing quote 1 in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("原文未核对到"), "Missing localized unverified note in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("报名周四截止。"), "Missing unverified quote 2 in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("报名周三截止。"), "Missing quote 3 in copied payload: \(payload)")
            XCTAssertFalse(payload.contains("[^a]"), "Raw mark [^a] leaked into copied payload: \(payload)")
            XCTAssertFalse(payload.contains("[^b]"), "Raw mark [^b] leaked into copied payload: \(payload)")
            XCTAssertFalse(payload.contains("[^c]"), "Raw mark [^c] leaked into copied payload: \(payload)")
        }

        XCTAssertTrue(copiedPlain.contains("招 48 人。[1] 再查一下。"))
        XCTAssertTrue(copiedPlain.contains("周四截止？[2?] 原文写的是周三。[3]"))
        XCTAssertFalse(copiedPlain.contains("报名时间"), "Intervening search block query must not leak into copied answer")

        XCTAssertTrue(copiedHTML.hasPrefix("<meta charset=\"utf-8\">"))
        XCTAssertTrue(copiedHTML.contains("<sup>[1]</sup>"))
        XCTAssertTrue(copiedHTML.contains("<sup>[2?]</sup>"))
        XCTAssertTrue(copiedHTML.contains("<sup>[3]</sup>"))
    }

    // MARK: - Test 3: Same-Hash Different-Name Citation From Unloaded Older Page Preserves Cited Name & Extension

    func testSameHashOlderPageCitationPreservesCitedNameOnChipOpenURLAndCopy() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-citation-older-page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        let namedCacheFolder = FileManager.default.temporaryDirectory
            .appending(path: "shion-files-\(getuid())/\(Self.fixture09FileHash)")
        try? FileManager.default.removeItem(at: namedCacheFolder)
        defer {
            try? FileManager.default.removeItem(at: shelfFolder)
            try? FileManager.default.removeItem(at: namedCacheFolder)
        }

        let boardName = "org.shion.tests.citations-older-page.\(UUID().uuidString)"
        let board = NSPasteboard(name: NSPasteboard.Name(boardName))
        board.clearContents()
        defer {
            board.clearContents()
            board.releaseGlobally()
        }

        let fileBytes = Data(Self.fixture09FileText.utf8)
        let t0 = Date(timeIntervalSince1970: 1_798_111_300)
        let t1 = Date(timeIntervalSince1970: 1_798_111_305)

        // Current loaded page (`hasOlder: true`) only contains `younger.txt` with the same SHA-256,
        // while the answer cites `prior.md` (which belonged to an unloaded older page).
        let currentPageLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q2",
                    text: "对照新抄本复核上一页原件的人数。",
                    files: [
                        InputFile(
                            id: Self.fixture09FileHash,
                            name: "younger.txt",
                            mediaType: "text/plain",
                            size: fileBytes.count,
                            unread: false
                        )
                    ],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A2",
                    runId: "R2",
                    inputIds: ["Q2"],
                    modelId: "local",
                    blocks: [
                        .text(
                            TextBlock(
                                id: "T2-1",
                                text: "前页原件写明招 48 人。[^p1]",
                                cites: [
                                    Cite(
                                        mark: "p1",
                                        fileId: Self.fixture09FileHash,
                                        name: "prior.md",
                                        quote: "计划招募 ４８ 人。",
                                        found: true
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

        let testServer = Citation09TestServer(
            sessionID: "S-OLDER",
            title: "复核前页原件",
            hasOlder: true,
            fileHash: Self.fixture09FileHash,
            fileBytes: fileBytes,
            initiallyFileAvailable: true,
            sessionLines: currentPageLines
        )
        let fastTools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )
        let shion = Shion(
            keys: PairedCitationKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-OLDER summary") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-OLDER" })
        }

        let talk = shion.talk("S-OLDER")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-OLDER current page loads Q2 (younger.txt) and A2 (citing prior.md)") {
            talk.lines.count == 2 && talk.hasOlder
        }

        // Verify current loaded page indeed only carries `younger.txt` on Q2, while A2's AnswerCitationPlan names `prior.md`
        let loadedInputFileNames = talk.lines.compactMap { line -> [String]? in
            if case .asked(let asked) = line.content {
                return asked.files.map(\.name)
            }
            return nil
        }.flatMap { $0 }
        XCTAssertEqual(loadedInputFileNames, ["younger.txt"])

        guard case .answered(let answeredA2)? = talk.lines.last?.content else {
            XCTFail("Expected answered line A2")
            return
        }
        let planA2 = AnswerCitationPlan(answered: answeredA2)
        XCTAssertEqual(planA2.displayedSources.map(\.source.cite.name), ["prior.md"])
        let chipAXLabel = CitationSupport.badgeAccessibilityLabel(for: planA2.displayedSources[0], language: .zhHans)
        XCTAssertTrue(chipAXLabel.contains("prior.md"), "Chip accessibility label must name 'prior.md': \(chipAXLabel)")
        XCTAssertFalse(chipAXLabel.contains("younger.txt"), "Chip accessibility label must not alias to 'younger.txt': \(chipAXLabel)")

        let openRecords = CapturedCitationOpens()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionOpenCitationFileAction, { attached, url in
                openRecords.items.append((attached: attached, url: url))
            })
            .environment(\.shionPasteboardName, boardName)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "S-OLDER mounts source chip shion.talk.source.A2.1 and copy button shion.talk.copy.A2") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return ax.screenFrame(for: "shion.talk.source.A2.1") != nil
                && ax.screenFrame(for: "shion.talk.copy.A2") != nil
        }

        // 1. Verify bottom chip geometry & mounted accessibility label
        let axMounted = collectAccessibilitySummary(rootWindow: window)
        let chipFrame = try XCTUnwrap(axMounted.windowFrame(for: "shion.talk.source.A2.1", in: window))
        XCTAssertGreaterThan(chipFrame.width, 32)
        XCTAssertGreaterThan(chipFrame.height, 16)
        if let mountedLabel = axMounted.label(for: "shion.talk.source.A2.1"), !mountedLabel.isEmpty {
            XCTAssertTrue(mountedLabel.contains("prior.md"), "Mounted source chip AX label must contain 'prior.md': \(mountedLabel)")
            XCTAssertFalse(mountedLabel.contains("younger.txt"), "Mounted source chip AX label must not contain 'younger.txt': \(mountedLabel)")
        }

        // 2. Click bottom source chip -> click Open Original -> verify opened Attached & materialized URL keep `prior.md`
        let clickedChip = try await clickRealControl(identifiedBy: "shion.talk.source.A2.1", in: window)
        XCTAssertTrue(clickedChip, "Expected to click 'shion.talk.source.A2.1'")
        try await waitUntil(description: "Popover shion.talk.sourceDetail.A2.1 opens") {
            self.collectAccessibilitySummary(rootWindow: window).screenFrame(for: "shion.talk.sourceOpen.A2.1") != nil
        }

        let clickedOpen = try await clickRealControl(identifiedBy: "shion.talk.sourceOpen.A2.1", in: window)
        XCTAssertTrue(clickedOpen, "Expected to click 'shion.talk.sourceOpen.A2.1'")
        try await waitUntil(description: "shionOpenCitationFileAction receives opened file for prior.md") {
            openRecords.items.count == 1
        }

        let opened = try XCTUnwrap(openRecords.items.first)
        XCTAssertEqual(opened.attached.hash, Self.fixture09FileHash)
        XCTAssertEqual(opened.attached.name, "prior.md")
        XCTAssertEqual(opened.attached.mediaType, "text/markdown")
        XCTAssertEqual(opened.url.lastPathComponent, "prior.md")
        XCTAssertEqual(opened.url.pathExtension, "md")
        XCTAssertNotEqual(opened.url.lastPathComponent, "younger.txt")
        XCTAssertEqual(try String(contentsOf: opened.url, encoding: .utf8), Self.fixture09FileText)

        try await dismissOpenPopoversIfNeeded(in: window)

        // 3. Click Copy Full Answer -> verify both .string and .html carry `prior.md` and never `younger.txt`
        let clickedCopy = try await clickRealControl(identifiedBy: "shion.talk.copy.A2", in: window)
        XCTAssertTrue(clickedCopy, "Expected to click 'shion.talk.copy.A2'")
        try await waitUntil(description: "Isolated pasteboard receives copied A2 answer") {
            board.string(forType: .string) != nil
        }

        let copiedPlain = try XCTUnwrap(board.string(forType: .string))
        let rawHTML = board.string(forType: .html)
            ?? board.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
        let copiedHTML = try XCTUnwrap(rawHTML)

        for payload in [copiedPlain, copiedHTML] {
            XCTAssertTrue(payload.contains("[1]"), "Expected [1] in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("prior.md"), "Expected cited filename 'prior.md' in copied payload: \(payload)")
            XCTAssertTrue(payload.contains("计划招募 ４８ 人。"), "Expected quote in copied payload: \(payload)")
            XCTAssertFalse(payload.contains("younger.txt"), "Must not alias cited name to 'younger.txt' in copied payload: \(payload)")
            XCTAssertFalse(payload.contains("[^p1]"), "Raw mark [^p1] must not leak into copied payload: \(payload)")
        }
    }

    // MARK: - Inline Citation Badge Lookup, Popover Window Lookup & Real Mouse Click Helpers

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
                if matchesAccessibilityIdentifier(view.identifier?.rawValue, targetID: targetID)
                    || matchesAccessibilityIdentifier(view.accessibilityIdentifier(), targetID: targetID) {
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
                    if matchesAccessibilityIdentifier(proto.accessibilityIdentifier(), targetID: targetID) {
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

        // 1. Accessibility AXLink & AXBoundsForRange discovery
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

        // 2. Non-editable NSTextView character-range rect discovery (if selectable prose mounts NSTextView)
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

        // 3. WindowServer @2x rendered russet-accent pixel cluster inside proseSearchRectInWindow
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
                        // Verified inline badge uses RebornPalette.accent (#A34828 in Light mode: R-B ≈ 0.48, R-G ≈ 0.36)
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

    // MARK: - Test 4: Narrow 780x720 Window Multi-Citation Flow Layout Keeps Composer Send Button Inside Window & Hugs Short Pill Width

    func testNarrow780WindowWithCitationsKeepsSendButtonInsideWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-citation-narrow-780-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let fileBytes = Data(Self.fixture09FileText.utf8)
        let t0 = Date(timeIntervalSince1970: 1_798_111_500)
        let t1 = Date(timeIntervalSince1970: 1_798_111_505)

        let citedSources: [(mark: String, name: String, quote: String, found: Bool, page: Int?, startMs: Int?, endMs: Int?)] = [
            ("n1", "计划.txt", "计划招募 ４８ 人。", true, nil, nil, nil),
            ("n2", "抄件.txt", "报名周四截止。", false, nil, nil, nil),
            ("n3", "2026年度春季实验招募与时间节点执行细则汇编_修订终稿_v3.pdf", "第三章第十二条招募规模上限。", true, 12, nil, nil),
            ("n4", "跨部门联合评审会议纪要与风险核对清单_附录B_完整版.docx", "各组按原定节点提交名单。", true, nil, nil, nil),
            ("n5", "研讨录音_第一场_上午主会场发言完整转写对轨.m4a", "现场确认周三十七点截止。", true, nil, 754_000, 761_000),
            ("n6", "预算科目与名额分配对照表_财务复核留档.xlsx", "总名额四十八席。", true, nil, nil, nil),
            ("n7", "备注.md", "补充核对说明。", true, nil, nil, nil),
            ("n8", "补充说明与报名截止日期顺延条件核验报告_2026Q2.pdf", "逾期通道自动关闭。", true, 4, nil, nil)
        ]

        let answerProse = "综合八份归档材料的逐项核对：总规模[^n1]与初稿传闻[^n2]、执行细则[^n3]、会议纪要[^n4]、现场录音[^n5]、名额对照表[^n6]、备注[^n7]及核验报告[^n8]均已对齐。"
        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q-NARROW",
                    text: "汇总八份归档材料的核对出处。",
                    files: [],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A-NARROW",
                    runId: "R-NARROW",
                    inputIds: ["Q-NARROW"],
                    modelId: "local",
                    blocks: [
                        .text(
                            TextBlock(
                                id: "T-NARROW-1",
                                text: answerProse,
                                cites: citedSources.map { spec in
                                    Cite(
                                        mark: spec.mark,
                                        fileId: Self.fixture09FileHash,
                                        name: spec.name,
                                        quote: spec.quote,
                                        found: spec.found,
                                        page: spec.page,
                                        startMs: spec.startMs,
                                        endMs: spec.endMs
                                    )
                                }
                            )
                        )
                    ],
                    phase: .done,
                    at: t1
                )
            )
        ]

        let testServer = Citation09TestServer(
            sessionID: "S-NARROW-780",
            title: "窄窗多出处流式排布核对",
            hasOlder: false,
            fileHash: Self.fixture09FileHash,
            fileBytes: fileBytes,
            initiallyFileAvailable: true,
            sessionLines: sessionLines
        )
        let fastTools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )
        let shion = Shion(
            keys: PairedCitationKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-NARROW-780") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-NARROW-780" })
        }

        let talk = shion.talk("S-NARROW-780")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-NARROW-780 loads Q-NARROW and A-NARROW") {
            talk.lines.count == 2
        }

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let narrowSize = NSSize(width: 780, height: 720)
        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: narrowSize,
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "Narrow 780x720 window mounts all 8 citation pills and composer send button") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return (1...8).allSatisfy { ax.screenFrame(for: "shion.talk.source.A-NARROW.\($0)") != nil }
                && ax.screenFrame(for: "shion.desk.composer.send") != nil
        }

        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await WindowPicture.settle(0.15)

        let ax = collectAccessibilitySummary(rootWindow: window)
        let layoutWidth = window.contentLayoutRect.width
        XCTAssertEqual(layoutWidth, 780, accuracy: 2.0, "Expected 780pt narrow window layout width")

        // 1. Composer send button must remain completely inside the 780pt window (never pushed off-screen right)
        let sendRect = try XCTUnwrap(
            ax.windowFrame(for: "shion.desk.composer.send", in: window),
            "Missing composer send button 'shion.desk.composer.send' in 780x720 window"
        )
        XCTAssertGreaterThan(sendRect.width, 20, "Composer send button width too small: \(sendRect)")
        XCTAssertGreaterThan(sendRect.height, 20, "Composer send button height too small: \(sendRect)")
        XCTAssertGreaterThanOrEqual(
            sendRect.minX,
            0,
            "Composer send button minX (\(sendRect.minX)) fell outside left edge of 780pt window"
        )
        XCTAssertLessThanOrEqual(
            sendRect.maxX,
            min(780.0, layoutWidth) + 0.5,
            "Composer send button maxX (\(sendRect.maxX)) overflowed right edge of 780pt window (contentLayoutRect.width=\(layoutWidth))"
        )
        XCTAssertGreaterThanOrEqual(sendRect.minY, 0)
        XCTAssertLessThanOrEqual(sendRect.maxY, window.frame.height)

        // 2. Short pill `[1] 计划.txt` must hug intrinsic text width (< 140pt) rather than stretching greedily to 210pt+
        let shortPill1Rect = try XCTUnwrap(
            ax.windowFrame(for: "shion.talk.source.A-NARROW.1", in: window),
            "Missing short citation pill 'shion.talk.source.A-NARROW.1'"
        )
        XCTAssertGreaterThan(shortPill1Rect.width, 40)
        XCTAssertLessThan(
            shortPill1Rect.width,
            140,
            "Short citation pill '计划.txt' must hug intrinsic width (< 140pt) instead of stretching greedily: \(shortPill1Rect)"
        )

        let shortPill7Rect = try XCTUnwrap(
            ax.windowFrame(for: "shion.talk.source.A-NARROW.7", in: window),
            "Missing short citation pill 'shion.talk.source.A-NARROW.7'"
        )
        XCTAssertLessThan(
            shortPill7Rect.width,
            140,
            "Short citation pill '备注.md' must hug intrinsic width (< 140pt): \(shortPill7Rect)"
        )

        // 3. Long pill `[3]` must be wider than short pill `[1]` yet capped cleanly within widestItem (300pt), and all 8 pills must wrap inside 780pt
        let longPill3Rect = try XCTUnwrap(
            ax.windowFrame(for: "shion.talk.source.A-NARROW.3", in: window),
            "Missing long citation pill 'shion.talk.source.A-NARROW.3'"
        )
        XCTAssertGreaterThan(longPill3Rect.width, shortPill1Rect.width + 60)
        XCTAssertLessThanOrEqual(longPill3Rect.width, 304)

        var pillMidYs: [CGFloat] = []
        for idx in 1...8 {
            let rect = try XCTUnwrap(ax.windowFrame(for: "shion.talk.source.A-NARROW.\(idx)", in: window))
            XCTAssertGreaterThanOrEqual(rect.minX, 0)
            XCTAssertLessThanOrEqual(
                rect.maxX,
                layoutWidth + 0.5,
                "Citation pill A-NARROW.\(idx) (\(rect)) overflowed 780pt window width (\(layoutWidth))"
            )
            pillMidYs.append(rect.midY)
        }
        if let topRowY = pillMidYs.max(), let bottomRowY = pillMidYs.min() {
            XCTAssertGreaterThan(
                topRowY - bottomRowY,
                20,
                "8 citation pills in a 780pt window must wrap across multiple rows instead of forcing one wide row"
            )
        }
    }

    // MARK: - Test 5: Inline Prose Citation Badge Click Anchors Popover to Badge Midline (Not Bottom Strip) & Escape Closes

    func testInlineProseCitationBadgeClickAnchorsPopoverMidlineToBadgeAndEscapeCloses() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let shelfFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shion-citation-inline-spot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shelfFolder) }

        let fileBytes = Data(Self.fixture09FileText.utf8)
        let t0 = Date(timeIntervalSince1970: 1_798_111_600)
        let t1 = Date(timeIntervalSince1970: 1_798_111_605)

        // Paragraph 1 near the top places `[^m1]` (`[1]`) ~21 CJK characters from the left margin so `[1]` sits near
        // the horizontal center of the prose column (~250pt right of the bottom strip's first pill), followed by 5
        // multi-line paragraphs pushing `AnswerCitationsStripView` >= 220pt lower while keeping both visible in 1080x760.
        let multiParagraphMarkdown = """
        第一部分核对结论确认本批次计划招募四十八人[^m1]，总体名额保持不变。

        第二部分梳理各实验分组的报名资格与初审材料清单，要求所有申请表在提交前完成院系签章与原始编号登记，避免重复录入或漏报。

        第三部分说明跨校区协调与场次排期安排，主会场与两个分会场均按同一时间窗口开放签到核验，现场同步保留纸质签到册备查。

        第四部分汇总设备调试与录音转写归档规范，每场研讨结束后由记录员在两小时内封存原始音频哈希并上传至受控资料库统一留档。

        第五部分明确候补递补顺位与弃权确认流程，若正选名单出现空缺则严格按初审复核编号依次递补，不再临时增设额外现场补录名额。

        第六部分规定最终公示与异议复核窗口，全部核对记录与原件摘录均须在周三截止前完成双人交叉复核并签字归档。
        """

        let sessionLines: [ShionProtocol.Line] = [
            .input(
                Input(
                    inputId: "Q-INLINE",
                    text: "请说明本批次招募规模与后续各阶段执行细则。",
                    files: [],
                    phase: .done,
                    at: t0
                )
            ),
            .answer(
                Answer(
                    answerId: "A-INLINE",
                    runId: "R-INLINE",
                    inputIds: ["Q-INLINE"],
                    modelId: "local",
                    blocks: [
                        .text(
                            TextBlock(
                                id: "T-INLINE-1",
                                text: multiParagraphMarkdown,
                                cites: [
                                    Cite(
                                        mark: "m1",
                                        fileId: Self.fixture09FileHash,
                                        name: "计划.txt",
                                        quote: "计划招募 ４８ 人。",
                                        found: true,
                                        page: 3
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

        let testServer = Citation09TestServer(
            sessionID: "S-INLINE-SPOT",
            title: "正文小标就近弹出与 Esc 收起",
            hasOlder: false,
            fileHash: Self.fixture09FileHash,
            fileBytes: fileBytes,
            initiallyFileAvailable: true,
            sessionLines: sessionLines
        )
        let fastTools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )
        let shion = Shion(
            keys: PairedCitationKeys(address: M2SampleFixtures.serverURL),
            shelf: Shelf(folder: shelfFolder),
            tools: fastTools
        ) { _ in
            testServer
        }
        defer { shion.stop() }

        shion.start()
        try await waitUntil(description: "Shion connects and loads S-INLINE-SPOT") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S-INLINE-SPOT" })
        }

        let talk = shion.talk("S-INLINE-SPOT")
        shion.show(talk, in: .main)
        try await waitUntil(description: "S-INLINE-SPOT loads Q-INLINE and A-INLINE") {
            talk.lines.count == 2
        }

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, host) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        try await waitUntil(description: "S-INLINE-SPOT mounts bottom citation pill shion.talk.source.A-INLINE.1") {
            let ax = self.collectAccessibilitySummary(rootWindow: window)
            return ax.screenFrame(for: "shion.talk.source.A-INLINE.1") != nil
                && ax.screenFrame(for: "shion.talk.copy.A-INLINE") != nil
        }

        // Allow `.onGeometryChange` on ConversationLineRow to settle `citationClick.origin`
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await WindowPicture.settle(0.2)

        let axBeforeClick = collectAccessibilitySummary(rootWindow: window)
        let stripPillWindowRect = try XCTUnwrap(
            axBeforeClick.windowFrame(for: "shion.talk.source.A-INLINE.1", in: window),
            "Missing bottom strip pill 'shion.talk.source.A-INLINE.1' in window"
        )
        let stripPillScreenRect = try XCTUnwrap(
            axBeforeClick.screenFrame(for: "shion.talk.source.A-INLINE.1"),
            "Missing bottom strip pill screen frame"
        )
        let upperProseMaxY: CGFloat = if let askedRect = axBeforeClick.windowFrame(for: "shion.talk.asked.Q-INLINE", in: window) {
            min(window.contentLayoutRect.maxY - 16, askedRect.minY - 40)
        } else {
            window.contentLayoutRect.maxY - 24
        }
        let proseSearchRectInWindow = NSRect(
            x: max(0, stripPillWindowRect.minX + 60),
            y: stripPillWindowRect.maxY + 180,
            width: max(120, window.frame.width - (stripPillWindowRect.minX + 80)),
            height: max(60, upperProseMaxY - (stripPillWindowRect.maxY + 180))
        )

        let badgeCandidateRects = try await findInlineCitationBadgeWindowRects(
            number: 1,
            badgeText: "[1]",
            in: window,
            proseSearchRectInWindow: proseSearchRectInWindow
        )
        var clickedBadgeRectInWindow = try XCTUnwrap(
            badgeCandidateRects.first,
            "Expected to locate inline '[1]' citation badge in paragraph 1 inside \(proseSearchRectInWindow)"
        )

        // Verify bottom AnswerCitationsStripView sits >= 220pt below paragraph 1's inline `[1]` badge
        XCTAssertGreaterThanOrEqual(
            clickedBadgeRectInWindow.minY - stripPillWindowRect.maxY,
            220,
            "Bottom citation strip (\(stripPillWindowRect)) must be >= 220pt lower than inline '[1]' badge (\(clickedBadgeRectInWindow))"
        )

        // Deliver a real mouse click at the center of the inline `[1]` badge so `NSApp.currentEvent` carries the mouse click
        try await sendRealMouseClick(
            at: NSPoint(x: clickedBadgeRectInWindow.midX, y: clickedBadgeRectInWindow.midY),
            in: window
        )

        if findOpenCitationPopoverWindow(answerID: "A-INLINE", number: 1, rootWindow: window) == nil {
            if badgeCandidateRects.count > 1 {
                let fallbackRect = badgeCandidateRects[1]
                clickedBadgeRectInWindow = fallbackRect
                try await sendRealMouseClick(
                    at: NSPoint(x: fallbackRect.midX, y: fallbackRect.midY),
                    in: window
                )
            } else {
                // Account for `attr.baselineOffset = 2.5` on superscript inline citation runs
                try await sendRealMouseClick(
                    at: NSPoint(x: clickedBadgeRectInWindow.midX, y: clickedBadgeRectInWindow.midY - 2.5),
                    in: window
                )
            }
        }

        // 1. Wait for the popover child window hosting `shion.talk.sourceDetail.A-INLINE.1` to appear
        try await waitUntil(description: "Inline citation popover child window appears for A-INLINE.1") {
            self.findOpenCitationPopoverWindow(answerID: "A-INLINE", number: 1, rootWindow: window) != nil
                && self.collectAccessibilitySummary(rootWindow: window)
                    .screenFrame(for: "shion.talk.sourceDetail.A-INLINE.1") != nil
        }

        let popoverWindow = try XCTUnwrap(
            findOpenCitationPopoverWindow(answerID: "A-INLINE", number: 1, rootWindow: window),
            "Expected visible child popover NSWindow for inline citation [1]"
        )
        let badgeScreenRect = window.convertToScreen(clickedBadgeRectInWindow)

        // 2. Popover horizontal midline must align with clicked inline badge (and NOT bottom strip pill ~250pt to the left),
        //    and popover must be vertically adjacent to the inline badge (NOT >= 220pt down at AnswerCitationsStripView)
        XCTAssertLessThanOrEqual(
            abs(popoverWindow.frame.midX - badgeScreenRect.midX),
            48,
            "Popover midX (\(popoverWindow.frame.midX)) must align with clicked inline badge midX (\(badgeScreenRect.midX)), not bottom strip pill midX (\(stripPillScreenRect.midX))"
        )
        let verticalDistanceToBadge = min(
            abs(popoverWindow.frame.maxY - badgeScreenRect.minY),
            abs(popoverWindow.frame.minY - badgeScreenRect.maxY)
        )
        XCTAssertLessThanOrEqual(
            verticalDistanceToBadge,
            60,
            "Popover frame (\(popoverWindow.frame)) must attach vertically adjacent to inline badge (\(badgeScreenRect)), not bottom citation strip (\(stripPillScreenRect))"
        )

        // 3. Send Escape (.keyDown keyCode: 53) and verify ClosesOnEscape dismisses the popover cleanly
        let keyTargetWindow = NSApp.keyWindow ?? popoverWindow
        let escTimestamp = ProcessInfo.processInfo.systemUptime
        let escDown = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: escTimestamp,
                windowNumber: keyTargetWindow.windowNumber,
                context: nil,
                characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false,
                keyCode: 53
            )
        )
        let escUp = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyUp,
                location: .zero,
                modifierFlags: [],
                timestamp: escTimestamp + 0.02,
                windowNumber: keyTargetWindow.windowNumber,
                context: nil,
                characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false,
                keyCode: 53
            )
        )
        NSApp.postEvent(escDown, atStart: false)
        NSApp.postEvent(escUp, atStart: false)
        try await WindowPicture.settle(0.25)

        try await waitUntil(description: "Escape key closes inline citation popover cleanly") {
            self.findOpenCitationPopoverWindow(answerID: "A-INLINE", number: 1, rootWindow: window) == nil
                && self.collectAccessibilitySummary(rootWindow: window)
                    .screenFrame(for: "shion.talk.sourceDetail.A-INLINE.1") == nil
        }
    }
}
#endif
