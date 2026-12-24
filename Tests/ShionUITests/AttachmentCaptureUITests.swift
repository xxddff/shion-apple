#if os(macOS)
import AppKit
import Foundation
import ShionProtocol
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionMacSystem
@testable import ShionUI

@MainActor
private final class OpenedAttachmentsRecorder {
    var items: [(attached: Attached, url: URL)] = []
}

/// Custom `Server` test double for attachment UI tests that exposes both vision and non-vision models
/// and can pause file uploads mid-flight after accepting the first partial chunk so live `.sending`
/// progress and mid-upload withdrawal (`shion.talk.withdraw.<id>`) can be exercised deterministically.
private actor UploadGateFakeServer: Server {
    static let visionModelID = "anthropic/claude-sonnet-4-6"
    static let textOnlyModelID = "deepseek/deepseek-r1"

    private var heads: [String: SessionSummary] = [:]
    private var lines: [String: [ShionProtocol.Line]] = [:]
    private var uploadedFiles: [String: Data] = [:]
    private var askBodies: [Data] = []
    private var liveConnection: UploadGateFakeConnection?
    private var indexWatcher: (sub: String, n: Int)?
    private var sessionWatchers: [String: (session: String, n: Int)] = [:]

    private var holdUploads = true
    private var activeHoldGates: [UUID: AsyncStream<Void>.Continuation] = [:]
    private(set) var progressLog: [(file: String, from: Int, partBytes: Int, totalBytes: Int)] = []

    var isHoldingUpload: Bool {
        !activeHoldGates.isEmpty
    }

    var askBodiesCount: Int {
        askBodies.count
    }

    func setHoldUploads(_ shouldHold: Bool) {
        holdUploads = shouldHold
        if !shouldHold {
            releaseAllHeldUploads()
        }
    }

    func releaseAllHeldUploads() {
        let gates = Array(activeHoldGates.values)
        activeHoldGates.removeAll()
        for gate in gates {
            gate.yield()
            gate.finish()
        }
    }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        PairResponse(deviceId: "dev-attach-ui", deviceToken: "tok-attach-ui")
    }

    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        askBodies.append(body)
        guard let ask = try? Wire.decode(Ask.self, from: body), !ask.branchId.isEmpty else {
            throw .refused(status: 400, Problem(code: "invalid_request", params: [:]))
        }

        let titleSeed = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = ask.files?.first?.name ?? "附件讨论"
        let summary = SessionSummary(
            sessionId: session,
            title: heads[session]?.title ?? (titleSeed.isEmpty ? fallbackTitle : String(titleSeed.prefix(24))),
            activeBranchId: ask.branchId,
            origin: .user,
            modelId: ask.modelId,
            state: .idle,
            unread: false,
            needsAction: false,
            updatedAt: .now
        )
        heads[session] = summary

        let inputFiles: [InputFile]? = ask.files?.map { file in
            let storedBytes = uploadedFiles[file.id]?.count ?? 0
            return InputFile(
                id: file.id,
                name: file.name,
                mediaType: file.mediaType,
                size: storedBytes,
                unread: false
            )
        }
        let inputLine: ShionProtocol.Line = .input(
            Input(
                inputId: ask.inputId,
                text: ask.text,
                files: inputFiles,
                phase: .done,
                at: .now
            )
        )
        let answerLine: ShionProtocol.Line = .answer(
            Answer(
                answerId: "a-\(ask.inputId)",
                runId: "r-\(ask.inputId)",
                inputIds: [ask.inputId],
                modelId: ask.modelId,
                blocks: [.text(TextBlock(id: "t-\(ask.inputId)", text: "已收到附件与问题。"))],
                phase: .done,
                at: .now
            )
        )
        lines[session, default: []].append(inputLine)
        lines[session, default: []].append(answerLine)

        pushIndex(.summary(summary))
        pushSession(session, inputLine)
        pushSession(session, answerLine)

        return Accepted(
            sessionId: session,
            branchId: ask.branchId,
            inputId: ask.inputId,
            phase: .done,
            deduplicated: false
        )
    }

    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        StopResult(
            requestId: stop.requestId,
            target: stop.target,
            stopApplied: true,
            outcome: .cancelledBeforeStart
        )
    }

    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        throw .refused(status: 404, Problem(code: "retry_unavailable", params: [:]))
    }

    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary {
        guard var head = heads[session] else {
            throw .refused(status: 404, Problem(code: "unavailable", params: [:]))
        }
        head.unread = false
        heads[session] = head
        return head
    }

    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        progressLog.append((file: file, from: from, partBytes: part.count, totalBytes: size))

        var current = uploadedFiles[file] ?? Data()
        if part.isEmpty {
            return UploadState(received: current.count, complete: current.count == size)
        }

        if holdUploads {
            if from == 0, size > 1, current.isEmpty {
                let firstChunkCount = max(1, min(part.count, size / 2))
                current.append(part.prefix(firstChunkCount))
                uploadedFiles[file] = current
                return UploadState(received: current.count, complete: false)
            }

            let gateID = UUID()
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            activeHoldGates[gateID] = continuation
            for await _ in stream {
                break
            }
            activeHoldGates.removeValue(forKey: gateID)
            if Task.isCancelled {
                throw .unreachable(Problem(.connectionLost))
            }
        }

        if from == current.count {
            current.append(part)
            uploadedFiles[file] = current
        }
        return UploadState(received: current.count, complete: current.count == size)
    }

    func fetch(_ file: String, to place: URL) async throws(ServerError) {
        guard let data = uploadedFiles[file] else {
            throw .refused(status: 404, Problem(code: "file_missing", params: [:]))
        }
        do {
            try data.write(to: place)
        } catch {
            throw .unreachable(Problem(.disk))
        }
    }

    func connect() async throws(ServerError) -> any Connection {
        let connection = UploadGateFakeConnection(server: self)
        liveConnection = connection
        indexWatcher = nil
        sessionWatchers = [:]
        return connection
    }

    fileprivate func heard(_ raw: Data) {
        guard let frame = try? Wire.decode(ClientFrame.self, from: raw) else { return }
        switch frame {
        case .subscribeIndex(let ask):
            indexWatcher = (sub: ask.sub, n: 0)
            let models: [Model] = [
                Model(
                    id: Self.visionModelID,
                    name: "Claude Sonnet 4.6",
                    provider: "Anthropic",
                    account: "研究组",
                    billing: "subscription",
                    supportsImages: true,
                    efforts: ["low", "medium", "high"],
                    available: true
                ),
                Model(
                    id: Self.textOnlyModelID,
                    name: "DeepSeek R1",
                    provider: "DeepSeek",
                    account: "推理",
                    billing: "api",
                    supportsImages: false,
                    efforts: ["medium", "high"],
                    available: true
                )
            ]
            let bootstrap = Bootstrap(
                serverVersion: "0.2.0",
                models: models,
                sessions: Array(heads.values),
                pendingActionCount: 0
            )
            deliver(.snapshot(Snapshot(sub: ask.sub, n: 0, value: .index(bootstrap))))

        case .subscribeSession(let ask):
            guard let head = heads[ask.sessionId], let sessionLines = lines[ask.sessionId] else {
                deliver(.gone(Gone(sub: ask.sub, n: 0, reason: .unavailable)))
                return
            }
            sessionWatchers[ask.sub] = (session: ask.sessionId, n: 0)
            deliver(
                .snapshot(
                    Snapshot(
                        sub: ask.sub,
                        n: 0,
                        value: .session(SessionView(summary: head, lines: sessionLines, hasOlder: false))
                    )
                )
            )

        case .unsubscribe(let ask):
            sessionWatchers.removeValue(forKey: ask.sub)

        case .unknown:
            break
        }
    }

    private func pushIndex(_ item: PutItem) {
        guard var watcher = indexWatcher else { return }
        watcher.n += 1
        indexWatcher = watcher
        deliver(.put(Put(sub: watcher.sub, n: watcher.n, item: item)))
    }

    private func pushSession(_ session: String, _ line: ShionProtocol.Line) {
        let item: PutItem = switch line {
        case .input(let input): .input(input)
        case .answer(let answer): .answer(answer)
        case .unknown(let unknown): .unknown(unknown)
        }
        for (sub, entry) in sessionWatchers where entry.session == session {
            let nextN = entry.n + 1
            sessionWatchers[sub] = (session: session, n: nextN)
            deliver(.put(Put(sub: sub, n: nextN, item: item)))
        }
    }

    private func deliver(_ frame: ServerFrame) {
        if let encoded = try? Wire.encode(frame) {
            liveConnection?.deliver(encoded)
        }
    }
}

private final class UploadGateFakeConnection: Connection {
    private let server: UploadGateFakeServer
    private let stream: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation
    private let reader: StreamReader

    actor StreamReader {
        var iterator: AsyncStream<Data>.Iterator
        init(_ stream: AsyncStream<Data>) { iterator = stream.makeAsyncIterator() }
        func next() async -> Data? {
            var it = iterator
            let value = await it.next(isolation: self)
            iterator = it
            return value
        }
    }

    init(server: UploadGateFakeServer) {
        self.server = server
        (stream, continuation) = AsyncStream.makeStream()
        reader = StreamReader(stream)
    }

    func deliver(_ data: Data) { continuation.yield(data) }
    func send(_ message: Data) async throws(ServerError) { await server.heard(message) }
    func receive() async throws(ServerError) -> Data {
        guard let next = await reader.next() else {
            throw .unreachable(Problem(.connectionLost))
        }
        return next
    }
    func ping() async throws(ServerError) {}
    func close() { continuation.finish() }
}

@MainActor
final class AttachmentCaptureUITests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 900

    // MARK: - Window Mounting, Geometry Inspection & Real Click Helpers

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

    private func makeTinyPNGData(width: Int = 16, height: Int = 16) throws -> Data {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor(srgbRed: 0.64, green: 0.28, blue: 0.16, alpha: 1.0).setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            NSColor(srgbRed: 0.98, green: 0.95, blue: 0.90, alpha: 1.0).setFill()
            NSRect(x: 4, y: 4, width: max(1, width - 8), height: max(1, height - 8)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    // MARK: - 1. Replay 08-attachments.jsonl: Dual Same-Hash Cards, Pure-File Row & Unread Subtitle Timing

    func testReplay08AttachmentsSameHashDualCardsPureFileRowAndUnreadTimingInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("protocol/fixtures/08-attachments.jsonl")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixtureURL.path),
            "Missing protocol/fixtures/08-attachments.jsonl"
        )
        let fixtureJSONL = try String(contentsOf: fixtureURL, encoding: .utf8)

        // Direct subtitle timing assertions across phases & all 3 supported languages (zhHans, en, ja)
        let sampleHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let unreadFile48 = Attached(
            hash: sampleHash,
            name: "讲义 03.txt",
            mediaType: "text/plain",
            size: 48,
            unread: true
        )
        let readFile2KB = Attached(
            hash: sampleHash,
            name: "提纲.md",
            mediaType: "text/markdown",
            size: 2048,
            unread: false
        )

        for lang in ShionLanguage.concreteCases {
            let sendingSub = ConversationLineRow.attachmentSubtitle(
                for: unreadFile48,
                phase: .sending,
                sentBytes: 12,
                language: lang
            )
            XCTAssertEqual(sendingSub, "12 B / 48 B", "Unexpected .sending subtitle in \(lang)")
            XCTAssertFalse(sendingSub.contains("本次未读取"))
            XCTAssertFalse(sendingSub.contains("Saved"))
            XCTAssertFalse(sendingSub.contains("已保存"))
            XCTAssertFalse(sendingSub.contains("保存済み"))

            let zeroSendingSub = ConversationLineRow.attachmentSubtitle(
                for: unreadFile48,
                phase: .sending,
                sentBytes: 0,
                language: lang
            )
            XCTAssertEqual(zeroSendingSub, "0 B / 48 B")
        }

        let queuedZh = ConversationLineRow.attachmentSubtitle(
            for: unreadFile48,
            phase: .queued,
            sentBytes: nil,
            language: .zhHans
        )
        XCTAssertEqual(queuedZh, "48 B · 已保存")
        XCTAssertFalse(queuedZh.contains("本次未读取"))

        let queuedEn = ConversationLineRow.attachmentSubtitle(
            for: unreadFile48,
            phase: .queued,
            sentBytes: nil,
            language: .en
        )
        XCTAssertEqual(queuedEn, "48 B · Saved")
        XCTAssertFalse(queuedEn.contains("not read"))

        let queuedJa = ConversationLineRow.attachmentSubtitle(
            for: unreadFile48,
            phase: .queued,
            sentBytes: nil,
            language: .ja
        )
        XCTAssertEqual(queuedJa, "48 B · 保存済み")
        XCTAssertFalse(queuedJa.contains("未読取"))

        for settledPhase: Phase in [.running, .done, .stopped, .failed, .unknown] {
            XCTAssertEqual(
                ConversationLineRow.attachmentSubtitle(
                    for: unreadFile48,
                    phase: settledPhase,
                    sentBytes: nil,
                    language: .zhHans
                ),
                "48 B · 已保存，本次未读取"
            )
            XCTAssertEqual(
                ConversationLineRow.attachmentSubtitle(
                    for: unreadFile48,
                    phase: settledPhase,
                    sentBytes: nil,
                    language: .en
                ),
                "48 B · Saved · not read this turn"
            )
            XCTAssertEqual(
                ConversationLineRow.attachmentSubtitle(
                    for: unreadFile48,
                    phase: settledPhase,
                    sentBytes: nil,
                    language: .ja
                ),
                "48 B · 保存済み・今回は未読取"
            )
        }

        XCTAssertEqual(
            ConversationLineRow.attachmentSubtitle(
                for: readFile2KB,
                phase: .done,
                sentBytes: nil,
                language: .zhHans
            ),
            "2 KB"
        )

        // Mount replayed 08-attachments.jsonl ConversationView in real Light & Dark NSWindows
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let shion = try Shion.replay(fixtureJSONL, address: M2SampleFixtures.serverURL)
            defer { shion.stop() }

            let talk = try XCTUnwrap(shion.shown(in: .main), "Expected active .main talk after replaying 08-attachments.jsonl")
            XCTAssertEqual(talk.lines.map(\.id), ["Q1", "Q2", "A2"])
            if case .asked(let q1Asked) = talk.lines[0].content {
                XCTAssertEqual(q1Asked.text, "")
                XCTAssertEqual(q1Asked.files.count, 2)
                XCTAssertEqual(q1Asked.files[0].hash, sampleHash)
                XCTAssertEqual(q1Asked.files[1].hash, sampleHash)
                XCTAssertEqual(q1Asked.files.map(\.name), ["讲义 03.txt", "同一份原件.txt"])
            } else {
                XCTFail("Expected Q1 to be an .asked line")
            }

            let rootView = ConversationView(shion: shion, talk: talk, deskStyle: .flatEditorialPaper)
                .environment(\.shionLanguage, .zhHans)
                .environment(\.shionLanguageOverride, .zhHans)
                .environment(\.locale, ShionLanguage.zhHans.locale)
                .environment(\.colorScheme, scheme)

            let (window, host) = try await makeMountedWindow(
                rootView: rootView,
                size: NSSize(width: 960, height: 700),
                scheme: scheme
            )
            defer {
                window.orderOut(nil)
                window.close()
            }

            try await waitUntil(description: "Dual same-hash attachment cards mounted in \(scheme)") {
                self.windowFrame(for: "shion.talk.file.Q1.0", in: window) != nil
                    && self.windowFrame(for: "shion.talk.file.Q1.1", in: window) != nil
                    && self.windowFrame(for: "shion.talk.asked.Q1", in: window) != nil
                    && self.windowFrame(for: "shion.talk.asked.Q2", in: window) != nil
            }
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let frame0 = try XCTUnwrap(windowFrame(for: "shion.talk.file.Q1.0", in: window))
            let frame1 = try XCTUnwrap(windowFrame(for: "shion.talk.file.Q1.1", in: window))
            XCTAssertNotEqual(frame0, frame1, "Same-hash attachment cards Q1.0 and Q1.1 must occupy distinct frames")
            XCTAssertGreaterThan(frame0.width, 80)
            XCTAssertGreaterThan(frame0.height, 28)
            XCTAssertGreaterThan(frame1.width, 80)
            XCTAssertGreaterThan(frame1.height, 28)

            let overlap = frame0.intersection(frame1)
            XCTAssertTrue(
                overlap.isNull || overlap.width <= 1.0 || overlap.height <= 1.0,
                "Q1.0 (\(frame0)) and Q1.1 (\(frame1)) must not overlap"
            )

            // Pure-attachment Q1 must omit any empty text bubble above its files, so its height is strictly smaller than mixed Q2
            let q1RowFrame = try XCTUnwrap(windowFrame(for: "shion.talk.asked.Q1", in: window))
            let q1FilesFrame = try XCTUnwrap(windowFrame(for: "shion.talk.askedFiles.Q1", in: window))
            let q2RowFrame = try XCTUnwrap(windowFrame(for: "shion.talk.asked.Q2", in: window))
            XCTAssertLessThan(
                q1RowFrame.height,
                q2RowFrame.height - 16,
                "Pure-attachment Q1 (\(q1RowFrame.height)pt) must be strictly shorter than mixed text+file Q2 (\(q2RowFrame.height)pt)"
            )
            XCTAssertLessThanOrEqual(
                abs(q1RowFrame.height - q1FilesFrame.height),
                4.0,
                "Pure-attachment Q1 row height must equal its attachment stack height with zero empty text bubble"
            )

            // WindowServer @2x capture & contrasting ink verification on both same-hash cards
            let captured = try await WindowPicture.capture(window: window)
            if window.backingScaleFactor >= 2.0 {
                XCTAssertGreaterThanOrEqual(captured.width, Int((window.frame.width * 2.0).rounded()) - 8)
            }
            let inkPixels0 = try WindowPicture.countContrastingInkPixels(
                in: captured,
                window: window,
                rectInWindow: frame0
            )
            let inkPixels1 = try WindowPicture.countContrastingInkPixels(
                in: captured,
                window: window,
                rectInWindow: frame1
            )
            XCTAssertGreaterThan(inkPixels0, 40, "Card Q1.0 must render visible glyphs/icon ink in \(scheme)")
            XCTAssertGreaterThan(inkPixels1, 40, "Card Q1.1 must render visible glyphs/icon ink in \(scheme)")
        }
    }

    // MARK: - 2. Real-Window Draft Attachments, Vision Hint, Preview Action & Mid-Upload Cancel

    func testComposerDraftAttachmentsVisionHintOpenPreviewAndMidUploadCancelInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-ui-attachments-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let inputsDir = tempRoot.appending(path: "inputs")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inputsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let server = UploadGateFakeServer()
        let keys = UITestMemoryKeys(
            Access(address: M2SampleFixtures.serverAURL, token: "tok-attach-live")
        )
        let shion = Shion(
            keys: keys,
            shelf: Shelf(folder: shelfDir),
            tools: Tools(
                sleep: { wait in
                    if wait >= .seconds(20) {
                        try? await Task.sleep(for: .seconds(3600))
                    } else {
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
            )
        ) { _ in
            server
        }
        defer {
            Task { await server.releaseAllHeldUploads() }
            shion.stop()
        }
        shion.start()

        try await waitUntil(description: "Paired Shion online with 2 catalog models") {
            shion.link == .online && shion.models.count == 2
        }

        let talk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        talk.draft.model = UploadGateFakeServer.visionModelID

        let openRecorder = OpenedAttachmentsRecorder()
        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionOpenAttachmentAction) { attached, url in
                openRecorder.items.append((attached, url))
            }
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

        // Write a real 16x16 PNG image and a UTF-8 .txt note, then attach both to talk
        let pngURL = inputsDir.appending(path: "示意图.png")
        let pngData = try makeTinyPNGData(width: 16, height: 16)
        try pngData.write(to: pngURL, options: .atomic)

        let txtURL = inputsDir.appending(path: "实验记录.txt")
        let txtContent = "第一行实验观察记录：核对分块上传进度与中途撤回归还草稿。\n第二行补充说明。"
        try Data(txtContent.utf8).write(to: txtURL, options: .atomic)

        let pngAttachProblem = await talk.attach(pngURL)
        let txtAttachProblem = await talk.attach(txtURL)
        XCTAssertNil(pngAttachProblem)
        XCTAssertNil(txtAttachProblem)
        XCTAssertEqual(talk.draft.files.count, 2)
        XCTAssertNotNil(shion.local(talk.draft.files[0]), "Depot must hold local copy of attached PNG")
        XCTAssertNotNil(shion.local(talk.draft.files[1]), "Depot must hold local copy of attached TXT")

        try await waitUntil(description: "Draft attachment pills 0 and 1 mount in NSWindow") {
            guard let f0 = self.windowFrame(for: "shion.desk.composer.attachment.0", in: window),
                  let f1 = self.windowFrame(for: "shion.desk.composer.attachment.1", in: window) else {
                return false
            }
            return f0.width > 36 && f0.height > 18 && f1.width > 36 && f1.height > 18
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(
            windowFrame(for: "shion.desk.composer.visionHint", in: window),
            "Vision-capable model must not display non-vision notice"
        )

        // Click draft attachment 0 -> invokes shionOpenAttachmentAction with readable .png file URL
        let clickedDraftPreview = try await clickRealControl(
            identifiedBy: "shion.desk.composer.attachment.0",
            in: window
        )
        XCTAssertTrue(clickedDraftPreview, "Expected clickable 'shion.desk.composer.attachment.0' control")
        try await waitUntil(description: "shionOpenAttachmentAction receives PNG preview URL") {
            openRecorder.items.count == 1
        }
        let openedPNG = try XCTUnwrap(openRecorder.items.first)
        XCTAssertEqual(openedPNG.attached.name, "示意图.png")
        XCTAssertEqual(openedPNG.url.pathExtension.lowercased(), "png")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: openedPNG.url.path))
        let openedPNGBytes = try Data(contentsOf: openedPNG.url)
        XCTAssertTrue(openedPNGBytes.starts(with: [0x89, 0x50, 0x4E, 0x47]))

        // Switch to supportsImages == false model -> visionHint appears; switch back -> visionHint disappears
        talk.draft.model = UploadGateFakeServer.textOnlyModelID
        try await waitUntil(description: "Non-vision model hint 'shion.desk.composer.visionHint' appears") {
            if let rect = self.windowFrame(for: "shion.desk.composer.visionHint", in: window) {
                return rect.width > 80 && rect.height > 12
            }
            return false
        }

        talk.draft.model = UploadGateFakeServer.visionModelID
        try await waitUntil(description: "Vision model removes 'shion.desk.composer.visionHint'") {
            self.windowFrame(for: "shion.desk.composer.visionHint", in: window) == nil
        }

        // Remove attachment 0 while draft.text is empty -> only index 0 is removed, .txt attachment remains
        XCTAssertEqual(talk.draft.text, "")
        let clickedRemove0 = try await clickRealControl(
            identifiedBy: "shion.desk.composer.removeAttachment.0",
            in: window
        )
        XCTAssertTrue(clickedRemove0, "Expected clickable 'shion.desk.composer.removeAttachment.0' button")
        try await waitUntil(description: "Removing index 0 leaves .txt attachment in pure-file draft") {
            talk.draft.files.count == 1
        }
        XCTAssertEqual(talk.draft.files.map(\.name), ["实验记录.txt"])
        XCTAssertEqual(talk.draft.text, "")

        // Send pure-file draft while server holds upload after first partial chunk -> click mid-upload cancel!
        let remainingHash = talk.draft.files[0].hash
        talk.send()

        try await waitUntil(description: "In-flight upload enters .sending row and holds after first chunk") {
            guard talk.lines.count == 1,
                  case .asked(let asked) = talk.lines[0].content,
                  asked.phase == .sending else {
                return false
            }
            let sentSoFar = talk.sent[remainingHash] ?? 0
            let holding = await server.isHoldingUpload
            return sentSoFar > 0 && holding
        }

        let sendingLineID = try XCTUnwrap(talk.lines.first?.id)
        let withdrawID = "shion.talk.withdraw.\(sendingLineID)"
        try await waitUntil(description: "Mid-upload withdraw button '\(withdrawID)' mounts in NSWindow") {
            if let rect = self.windowFrame(for: withdrawID, in: window) {
                return rect.width > 12 && rect.height > 10
            }
            return false
        }

        let clickedWithdraw = try await clickRealControl(identifiedBy: withdrawID, in: window)
        XCTAssertTrue(clickedWithdraw, "Failed to click mid-upload withdraw button '\(withdrawID)'")

        try await waitUntil(description: "Mid-upload withdraw removes .sending row and restores attachment to talk.draft") {
            talk.lines.isEmpty && talk.draft.files.count == 1
        }
        XCTAssertEqual(talk.draft.files.map(\.name), ["实验记录.txt"])
        XCTAssertTrue(talk.sent.isEmpty)
        let askCountAfterCancel = await server.askBodiesCount
        XCTAssertEqual(askCountAfterCancel, 0, "Withdrawing mid-upload must never deliver Ask to server")

        // Release upload gate, send to completion, and click the sent attachment card in ConversationView
        await server.setHoldUploads(false)
        talk.send()
        try await waitUntil(description: "Resent attachment completes upload and receives answer") {
            talk.lines.count == 2
        }
        let sentLineID = try XCTUnwrap(talk.lines.first?.id)
        let sentCardID = "shion.talk.file.\(sentLineID).0"
        try await waitUntil(description: "Sent attachment card '\(sentCardID)' mounts in ConversationView") {
            self.windowFrame(for: sentCardID, in: window) != nil
        }
        let clickedSentCard = try await clickRealControl(identifiedBy: sentCardID, in: window)
        XCTAssertTrue(clickedSentCard, "Expected clickable sent attachment card '\(sentCardID)'")
        try await waitUntil(description: "Clicking sent attachment card opens .txt copy") {
            openRecorder.items.count == 2
        }
        XCTAssertEqual(openRecorder.items[1].attached.name, "实验记录.txt")
        XCTAssertEqual(try String(contentsOf: openRecorder.items[1].url, encoding: .utf8), txtContent)
    }

    // MARK: - 3. QuickAsk Window-Capture Panel Suspension & Taken Naming / Attaching

    func testQuickAskWindowCapturePanelSuspensionAndTakenNaming() async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-quickask-capture-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let inputsDir = tempRoot.appending(path: "inputs")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inputsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let server = UITestFakeServer(tokenPrefix: "quick-cap")
        let shion = M2SampleFixtures.makeMultiServerShion(
            servers: [M2SampleFixtures.serverAURL: server],
            keys: UITestMemoryKeys(Access(address: M2SampleFixtures.serverAURL, token: "quick-cap-1")),
            shelfFolder: shelfDir
        )
        defer { shion.stop() }
        shion.start()
        try await waitUntil(description: "QuickAsk test Shion online") {
            shion.link == .online
        }

        let controller = QuickAskPanelController(shion: shion)
        controller.setAppearanceOverride(.light)
        defer { controller.hidePanel() }

        controller.showPanel()
        try await WindowPicture.settle(0.25)

        XCTAssertEqual(controller.panel?.isVisible, true)
        let quickTalk = try XCTUnwrap(shion.shown(in: .quick), "showPanel() must bind a talk in .quick")

        // 1) Normal return from withSuspendedPanelForWindowCapture hides panel temporarily while preserving .quick talk
        var sawHiddenDuringNormalCapture = false
        var sawPreservedTalkDuringNormalCapture = false
        let normalOutcome: String = await controller.withSuspendedPanelForWindowCapture {
            sawHiddenDuringNormalCapture = (controller.panel?.isVisible == false)
            sawPreservedTalkDuringNormalCapture = (shion.shown(in: .quick) === quickTalk)
            return "window-picked"
        }
        XCTAssertEqual(normalOutcome, "window-picked")
        XCTAssertTrue(sawHiddenDuringNormalCapture, "Panel must be hidden during SCContentSharingPicker session")
        XCTAssertTrue(sawPreservedTalkDuringNormalCapture, "shion.shown(in: .quick) must stay bound while suspended")
        XCTAssertEqual(controller.panel?.isVisible, true, "Panel visibility must be restored after normal capture")
        XCTAssertTrue(shion.shown(in: .quick) === quickTalk)

        // 2) Throwing TakeError inside withSuspendedPanelForWindowCapture also restores panel visibility
        var sawHiddenBeforeThrow = false
        do {
            _ = try await controller.withSuspendedPanelForWindowCapture { () async throws -> Taken in
                sawHiddenBeforeThrow = (controller.panel?.isVisible == false)
                XCTAssertTrue(shion.shown(in: .quick) === quickTalk)
                throw TakeError(.windowFailed)
            }
            XCTFail("Expected TakeError(.windowFailed) to propagate")
        } catch let error as TakeError {
            XCTAssertEqual(error, TakeError(.windowFailed))
        }
        XCTAssertTrue(sawHiddenBeforeThrow)
        XCTAssertEqual(controller.panel?.isVisible, true, "Panel visibility must be restored after throwing TakeError")
        XCTAssertTrue(shion.shown(in: .quick) === quickTalk)

        // 3) Verify AttachmentSupport.suggestedFileName and AttachmentSupport.attachTaken for .window image, .page text, and .files
        let pngData = try makeTinyPNGData(width: 12, height: 12)
        let windowTaken = Taken(content: .image(pngData), app: "Safari", title: "春季文献提纲")
        for lang in ShionLanguage.concreteCases {
            let suggested = AttachmentSupport.suggestedFileName(for: windowTaken, language: lang)
            XCTAssertFalse(suggested.isEmpty)
            XCTAssertTrue(suggested.lowercased().hasSuffix(".png"), "Window image name '\(suggested)' must end in .png")
        }
        let winProblem = await AttachmentSupport.attachTaken(windowTaken, to: quickTalk, language: .zhHans)
        XCTAssertNil(winProblem)
        XCTAssertEqual(quickTalk.draft.files.count, 1)
        XCTAssertEqual(quickTalk.draft.files[0].mediaType, "image/png")
        XCTAssertEqual(quickTalk.draft.files[0].size, pngData.count)

        let pageURL = try XCTUnwrap(URL(string: "https://example.org/seminar/notes"))
        let pageTaken = Taken(
            content: .page("第一段网页正文：核对春季研讨日程与参考文献。"),
            app: "Safari",
            title: "山田の来信",
            address: pageURL
        )
        let expectedPageData = try XCTUnwrap(pageTaken.data)
        let expectedPageString = String(decoding: expectedPageData, as: UTF8.self)
        XCTAssertTrue(expectedPageString.contains("山田の来信"))
        XCTAssertTrue(expectedPageString.contains("https://example.org/seminar/notes"))
        XCTAssertTrue(expectedPageString.contains("第一段网页正文：核对春季研讨日程与参考文献。"))

        let pageSuggestedName = AttachmentSupport.suggestedFileName(for: pageTaken, language: .zhHans)
        XCTAssertTrue(pageSuggestedName.lowercased().hasSuffix(".txt"), "Web page name '\(pageSuggestedName)' must end in .txt")
        let pageProblem = await AttachmentSupport.attachTaken(pageTaken, to: quickTalk, language: .zhHans)
        XCTAssertNil(pageProblem)
        XCTAssertEqual(quickTalk.draft.files.count, 2)
        let storedPageURL = try XCTUnwrap(shion.local(quickTalk.draft.files[1]))
        XCTAssertEqual(try Data(contentsOf: storedPageURL), expectedPageData)

        let fileURL1 = inputsDir.appending(path: "参考文献A.md")
        let fileURL2 = inputsDir.appending(path: "数据表B.csv")
        try Data("# 文献 A\n".utf8).write(to: fileURL1, options: .atomic)
        try Data("col1,col2\n1,2\n".utf8).write(to: fileURL2, options: .atomic)

        let filesTaken = Taken(content: .files([fileURL1, fileURL2]))
        let filesProblem = await AttachmentSupport.attachTaken(filesTaken, to: quickTalk, language: .zhHans)
        XCTAssertNil(filesProblem)
        XCTAssertEqual(quickTalk.draft.files.count, 4)
        XCTAssertTrue(quickTalk.draft.files.map(\.name).contains("参考文献A.md"))
        XCTAssertTrue(quickTalk.draft.files.map(\.name).contains("数据表B.csv"))

        // Also verify receiveExternalCapture brings up QuickAsk and attaches selection text cleanly
        controller.hidePanel()
        XCTAssertEqual(controller.panel?.isVisible, false)
        controller.receiveExternalCapture(Taken(content: .selection("从服务菜单送来的选中句子"), app: "Preview"))
        try await waitUntil(description: "receiveExternalCapture shows QuickAsk and finishes attaching selection") {
            guard controller.panel?.isVisible == true,
                  let active = shion.shown(in: .quick) else {
                return false
            }
            return !AttachmentStage.shared.isPreparing(active)
                && active.draft.files.contains(where: { $0.name == "Preview.txt" })
        }
    }

    // MARK: - 4. Out-of-Order Drop Ordering, Pending Send/Return/Steer Lock & Cross-Talk Isolation

    func testOutOfOrderDroppedFilesPendingSendSteerLockAndTalkSwitchIsolationInRealWindow() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-drop-order-isolation-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let inputsDir = tempRoot.appending(path: "inputs")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inputsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let urlA = inputsDir.appending(path: "A-第一份.txt")
        let urlB = inputsDir.appending(path: "B-中间有效.txt")
        let urlC = inputsDir.appending(path: "C-最后一份.txt")
        try Data("内容 A\n".utf8).write(to: urlA, options: .atomic)
        try Data("内容 B\n".utf8).write(to: urlB, options: .atomic)
        try Data("内容 C\n".utf8).write(to: urlC, options: .atomic)

        // Part A: Direct unit check — callbacks delivered out-of-order (3, 1=failed nil, 2, 0) keep original [0, 2, 3] order
        var directCallbacks: [Int: @Sendable (URL?) -> Void] = [:]
        let orderedTask = Task { @MainActor in
            await AttachmentSupport.collectOrderedDroppedFileURLs(count: 4) { index, report in
                directCallbacks[index] = report
            }
        }
        try await waitUntil(description: "All 4 drop loaders registered") {
            directCallbacks.count == 4
        }
        directCallbacks[3]?(urlC)
        directCallbacks[1]?(nil) // middle item failed -> must not reorder A, B, C around it
        directCallbacks[2]?(urlB)
        directCallbacks[0]?(urlA)
        let orderedURLs = await orderedTask.value
        XCTAssertEqual(
            orderedURLs.map(\.lastPathComponent),
            ["A-第一份.txt", "B-中间有效.txt", "C-最后一份.txt"],
            "Dropped file URLs must preserve original provider order even when callbacks complete C -> fail -> B -> A"
        )

        // Part B: Real NSWindow pending lock (before talk.attaching > 0) + Steer lock + Talk switch isolation
        let server = UploadGateFakeServer()
        await server.setHoldUploads(false)
        let shion = Shion(
            keys: UITestMemoryKeys(Access(address: M2SampleFixtures.serverAURL, token: "tok-drop-order")),
            shelf: Shelf(folder: shelfDir),
            tools: Tools(
                sleep: { wait in
                    if wait >= .seconds(20) {
                        try? await Task.sleep(for: .seconds(3600))
                    } else {
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
            )
        ) { _ in
            server
        }
        defer { shion.stop() }
        shion.start()
        try await waitUntil(description: "Online for drop & capture isolation test") {
            shion.link == .online && shion.models.count == 2
        }

        let talkA = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talkA, in: .main)
        talkA.draft.model = UploadGateFakeServer.visionModelID
        talkA.draft.text = "请按第一份、第二份、最后一份对比这三份记录。"

        // Create a second independent discussion talkB
        talkA.send()
        try await waitUntil(description: "talkA establishes first turn so a second new talk can be created") {
            talkA.lines.count == 2
        }
        let talkB = shion.newTalk(in: .main)
        talkB.draft.model = UploadGateFakeServer.visionModelID
        talkB.draft.text = "另一段讨论里不受影响的提问。"
        shion.show(talkA, in: .main)
        talkA.draft.text = "等拖入和网页取景落定后再发。"

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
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

        let stage = AttachmentStage.shared

        // 1) User cancellation during ThisMac capture (`take` returning `nil`) locks send while waiting, then unlocks with zero error
        var cancelCaptureGate: CheckedContinuation<Taken?, Never>?
        stage.capture(
            into: talkA,
            language: .zhHans,
            take: {
                await withCheckedContinuation { cont in
                    cancelCaptureGate = cont
                }
            }
        )
        XCTAssertTrue(
            stage.isPreparing(talkA),
            "isPreparing(talkA) must flip to true synchronously when capture is accepted via Task.immediate + talk.preparing"
        )
        XCTAssertEqual(talkA.attaching, 1)
        try await waitUntil(description: "Preparing indicator mounts while waiting on window/page picker") {
            cancelCaptureGate != nil && self.windowFrame(for: "shion.desk.composer.attaching", in: window) != nil
        }

        // Attempt to click Send and press Return while picker is open -> must NOT send talkA.draft.text!
        let askCountBeforeLockedAttempt = await server.askBodiesCount
        _ = try await clickRealControl(identifiedBy: "shion.desk.composer.send", in: window)
        let returnDown = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        )
        if let returnDown {
            window.sendEvent(returnDown)
        }
        try await WindowPicture.settle(0.12)
        let askCountDuringLock = await server.askBodiesCount
        XCTAssertEqual(
            askCountDuringLock,
            askCountBeforeLockedAttempt,
            "Neither Send button nor Return key may send draft text while capture/drop is still pending"
        )
        XCTAssertEqual(talkA.draft.text, "等拖入和网页取景落定后再发。")

        cancelCaptureGate?.resume(returning: nil)
        try await waitUntil(description: "User-cancelled capture unlocks preparing state without error") {
            !stage.isPreparing(talkA)
        }
        XCTAssertNil(stage.problem(for: talkA))

        // 1b) Steer mode (talkA.stopTarget != nil): while an earlier upload/turn is active so stopTarget != nil,
        // starting a new drop/capture hides & locks Steer and blocks Return steering until preparation settles.
        await server.setHoldUploads(true)
        let bgAttachment = inputsDir.appending(path: "后台上传占位.txt")
        try Data("用于让 talkA 进入 stopTarget != nil 的在途内容。\n".utf8).write(to: bgAttachment, options: .atomic)
        _ = await talkA.attach(bgAttachment)
        talkA.draft.text = "第一句在途消息"
        talkA.send()
        try await waitUntil(description: "talkA enters active stopTarget != nil state") {
            talkA.stopTarget != nil
        }

        talkA.draft.text = "插话也必须等拖入落定"
        try await waitUntil(description: "Steer control appears when draft has text and no attachment is preparing") {
            self.windowFrame(for: "shion.desk.composer.steer", in: window) != nil
        }

        var steerCaptureGate: CheckedContinuation<Taken?, Never>?
        stage.capture(
            into: talkA,
            language: .zhHans,
            take: {
                await withCheckedContinuation { cont in
                    steerCaptureGate = cont
                }
            }
        )
        XCTAssertEqual(talkA.attaching, 1)
        try await waitUntil(description: "Pending preparation immediately hides/locks Steer control") {
            steerCaptureGate != nil && self.windowFrame(for: "shion.desk.composer.steer", in: window) == nil
        }
        if let returnDown {
            window.sendEvent(returnDown)
        }
        try await WindowPicture.settle(0.1)
        XCTAssertEqual(
            talkA.draft.text,
            "插话也必须等拖入落定",
            "Return key must not steer while attachment preparation is pending"
        )
        steerCaptureGate?.resume(returning: nil)
        try await waitUntil(description: "Steer control returns once attachment preparation settles") {
            !stage.isPreparing(talkA) && self.windowFrame(for: "shion.desk.composer.steer", in: window) != nil
        }

        if let activeStopID = talkA.stopTarget {
            talkA.stop(activeStopID)
        }
        await server.setHoldUploads(false)
        try await waitUntil(description: "Stopped in-flight turn returns to draft") {
            talkA.stopTarget == nil
        }
        talkA.draft.files.removeAll()
        talkA.draft.text = "等拖入和网页取景落定后再发。"

        // 2) Accept a 4-item drop on talkA AND start a slow failing webpage capture on talkA, THEN switch to talkB!
        var dropCallbacks: [Int: @Sendable (URL?) -> Void] = [:]
        let acceptedDrop = stage.acceptDroppedLoaders(count: 4, into: talkA) { index, report in
            dropCallbacks[index] = report
        }
        XCTAssertTrue(acceptedDrop)
        XCTAssertEqual(dropCallbacks.count, 4, "Drop loaders must start synchronously inside onDrop")
        XCTAssertTrue(stage.isPreparing(talkA), "Accepted drop must mark talkA preparing synchronously before callbacks arrive")
        XCTAssertEqual(talkA.attaching, 1)

        var failCaptureGate: CheckedContinuation<Void, Never>?
        stage.capture(
            into: talkA,
            language: .zhHans,
            take: { () async throws(TakeError) -> Taken? in
                await withCheckedContinuation { cont in
                    failCaptureGate = cont
                }
                throw TakeError(.browserSilent, ["app": "Safari", "error": "-1712"])
            }
        )
        try await waitUntil(description: "Failing capture gate reached on talkA") {
            failCaptureGate != nil
        }

        // Switch active workspace view to talkB BEFORE talkA's drop or capture settles!
        shion.show(talkB, in: .main)
        host.layoutSubtreeIfNeeded()
        try await WindowPicture.settle(0.15)
        XCTAssertFalse(stage.isPreparing(talkB), "talkB must not inherit talkA's preparing lock")
        XCTAssertNil(stage.problem(for: talkB))
        XCTAssertNil(windowFrame(for: "shion.desk.composer.attaching", in: window))
        XCTAssertNil(windowFrame(for: "shion.desk.composer.attachProblem", in: window))

        // Resolve talkA's drop out-of-order (C -> nil -> B -> A) and throw Safari TakeError on talkA while viewing talkB!
        dropCallbacks[3]?(urlC)
        dropCallbacks[1]?(nil)
        dropCallbacks[2]?(urlB)
        dropCallbacks[0]?(urlA)
        failCaptureGate?.resume()

        try await waitUntil(description: "talkA finishes out-of-order drop & failing capture in background") {
            !stage.isPreparing(talkA) && talkA.draft.files.count == 3 && stage.problem(for: talkA) != nil
        }

        // Verify talkB remained 100% isolated (zero leaked files, zero error banner on talkB's screen!)
        host.layoutSubtreeIfNeeded()
        try await WindowPicture.settle(0.1)
        XCTAssertTrue(talkB.draft.files.isEmpty, "Late drop completion for talkA must never attach files to talkB")
        XCTAssertNil(stage.problem(for: talkB), "Late capture error for talkA must never appear on talkB")
        XCTAssertNil(
            windowFrame(for: "shion.desk.composer.attachProblem", in: window),
            "talkB screen must not show talkA's attachment error banner"
        )

        // Verify talkA received [A, B, C] in exact original order, and switching back to talkA shows its files + error banner
        XCTAssertEqual(
            talkA.draft.files.map(\.name),
            ["A-第一份.txt", "B-中间有效.txt", "C-最后一份.txt"],
            "talkA must attach dropped files in exact original provider order despite C -> nil -> B -> A callback arrival"
        )
        shion.show(talkA, in: .main)
        try await waitUntil(description: "Switching back to talkA reveals its 3 ordered chips and scoped error notice") {
            self.windowFrame(for: "shion.desk.composer.attachment.0", in: window) != nil
                && self.windowFrame(for: "shion.desk.composer.attachment.2", in: window) != nil
                && self.windowFrame(for: "shion.desk.composer.attachProblem", in: window) != nil
        }
    }

    // MARK: - 5. Weak Talk Identity & ObjectIdentifier ABA Reuse Safety After Shion.rest

    func testAttachmentStageWeakTalkDeallocationAndABARecycledIdentifierSafety() throws {
        let shion = try Shion.replay()
        defer { shion.stop() }

        let firstID = "s-weak-talk-a"
        let secondID = "s-weak-talk-b"

        let stage = AttachmentStage()
        let staleProblem = TakeError(.browserSilent, ["app": "Safari", "error": "-1712"]).problem
        weak var weakReleasedTalk: Talk?

        // Create and show firstID in a nested scope, record an error on it, then switch .main to secondID
        // so Shion.rest releases the first Talk instance once the scope exits.
        do {
            let transientTalk = shion.talk(firstID)
            shion.show(transientTalk, in: .main)
            weakReleasedTalk = transientTalk
            stage.setProblem(staleProblem, for: transientTalk)
            XCTAssertEqual(stage.problem(for: transientTalk), staleProblem)
            XCTAssertEqual(stage.rawEntryCountForTesting(), 1)

            let replacementTalk = shion.talk(secondID)
            shion.show(replacementTalk, in: .main)
        }

        XCTAssertNil(
            weakReleasedTalk,
            "AttachmentStage must hold Talk weakly so discussions released by Shion.rest deallocate immediately"
        )

        // Repeatedly materialize and rest idle Talk instances (exercising real heap address reuse across allocations)
        // and verify no subsequent Talk ever inherits the deallocated discussion's Problem or preparing lock.
        for round in 0..<24 {
            let targetID = (round % 2 == 0) ? firstID : secondID
            let otherID = (round % 2 == 0) ? secondID : firstID
            let freshlyLoaded = shion.talk(targetID)
            XCTAssertNil(
                stage.problem(for: freshlyLoaded),
                "Freshly materialized Talk (round \(round)) must never inherit a released Talk's attachment Problem"
            )
            XCTAssertFalse(
                stage.isPreparing(freshlyLoaded),
                "Freshly materialized Talk (round \(round)) must never inherit a released Talk's preparing lock"
            )
            shion.show(shion.talk(otherID), in: .main)
        }

        // Trigger a mutation/sweep on a live Talk and confirm dead entries were purged.
        let activeTalk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        stage.setProblem(nil, for: activeTalk)
        XCTAssertEqual(
            stage.rawEntryCountForTesting(),
            0,
            "Dead weak-Talk entries must be swept rather than accumulating in AttachmentStage"
        )

        // Deterministically simulate exact ObjectIdentifier ABA collision (a dead entry whose weak talk == nil
        // sitting under the exact ObjectIdentifier of activeTalk) and prove every lookup evicts it cleanly.
        stage.simulateStaleDeallocatedEntryForTesting(
            matching: activeTalk,
            problem: staleProblem
        )
        XCTAssertEqual(stage.rawEntryCountForTesting(), 1)
        XCTAssertNil(
            stage.problem(for: activeTalk),
            "Recycled ObjectIdentifier collision must not return a dead Talk's Problem"
        )
        XCTAssertEqual(
            stage.rawEntryCountForTesting(),
            0,
            "Detecting a stale ObjectIdentifier entry must immediately evict it"
        )
    }

    // MARK: - 6. Re-Entering by shion.talk(id) While Waiting, After Background Completion, and Across Relaunch

    func testDroppedFilesSurviveTalkSwitchByIDWaitingCompletionAndRelaunch() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "shion-drop-reopen-by-id-\(UUID().uuidString)")
        let inputsDir = tempDir.appending(path: "inputs")
        let shelfDir = tempDir.appending(path: "shelf")
        try FileManager.default.createDirectory(at: inputsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let urlA = inputsDir.appending(path: "A-第一份.txt")
        let urlB = inputsDir.appending(path: "B-中间有效.txt")
        let urlC = inputsDir.appending(path: "C-最后一份.txt")
        try Data("第一份内容\n".utf8).write(to: urlA, options: .atomic)
        try Data("第二份内容\n".utf8).write(to: urlB, options: .atomic)
        try Data("第三份内容\n".utf8).write(to: urlC, options: .atomic)

        let server = UploadGateFakeServer()
        await server.setHoldUploads(false)
        let keys = UITestMemoryKeys(Access(address: M2SampleFixtures.serverAURL, token: "tok-reopen-id"))
        let fastTools = Tools(
            sleep: { wait in
                if wait >= .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        )

        let shion = Shion(
            keys: keys,
            shelf: Shelf(folder: shelfDir),
            tools: fastTools
        ) { _ in
            server
        }
        shion.start()
        var shionStopped = false
        defer {
            if !shionStopped {
                shion.stop()
            }
        }
        try await waitUntil(description: "Online for reopen-by-ID drop test") {
            shion.link == .online && shion.models.count == 2
        }

        // Seed two distinct persisted discussions on the server (firstID and secondID) without keeping strong Talk vars
        let firstID: String
        let secondID: String
        do {
            let first = shion.shown(in: .main) ?? shion.newTalk(in: .main)
            shion.show(first, in: .main)
            first.draft.model = UploadGateFakeServer.visionModelID
            first.draft.text = "建立讨论甲"
            first.send()
            try await waitUntil(description: "first discussion turn settled") {
                first.lines.count == 2
            }
            firstID = first.id

            let second = shion.newTalk(in: .main)
            shion.show(second, in: .main)
            second.draft.model = UploadGateFakeServer.visionModelID
            second.draft.text = "建立讨论乙"
            second.send()
            try await waitUntil(description: "second discussion turn settled") {
                second.lines.count == 2
            }
            secondID = second.id
        }

        let stage = AttachmentStage()

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1040, height: 720),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        // Case 1: Switch away to secondID and re-enter firstID via shion.talk(firstID) WHILE STILL WAITING on drop callbacks
        var earlyCallbacks: [Int: @Sendable (URL?) -> Void] = [:]
        do {
            let first = shion.talk(firstID)
            shion.show(first, in: .main)
            first.draft.text = "等待中途切回核对"
            XCTAssertTrue(
                stage.acceptDroppedLoaders(count: 2, into: first) { index, report in
                    earlyCallbacks[index] = report
                }
            )
            XCTAssertEqual(first.attaching, 1)
            shion.show(shion.talk(secondID), in: .main)
        }

        do {
            let reopenedWhileWaiting = shion.talk(firstID)
            shion.show(reopenedWhileWaiting, in: .main)
            XCTAssertEqual(
                reopenedWhileWaiting.attaching,
                1,
                "Re-opening by shion.talk(firstID) while drop is pending must return the live preparing Talk"
            )
            XCTAssertTrue(stage.isPreparing(reopenedWhileWaiting))
            earlyCallbacks[1]?(urlB)
            earlyCallbacks[0]?(urlA)
            try await waitUntil(description: "Early-reopened discussion finishes ordered drop") {
                reopenedWhileWaiting.attaching == 0 && reopenedWhileWaiting.draft.files.count == 2
            }
            XCTAssertEqual(
                reopenedWhileWaiting.draft.files.map(\.name),
                ["A-第一份.txt", "B-中间有效.txt"]
            )
            reopenedWhileWaiting.draft.files.removeAll()
        }

        // Case 2: Start 4-item drop on firstID, immediately switch to secondID while retaining `oldFirst`
        // (simulating SwiftUI views that have not deallocated yet); finish callbacks out-of-order while viewing secondID,
        // wait for `onSettled` (`Shion.rest` saves `notes/<firstID>.json` and evicts `oldFirst` from `open[]`),
        // and verify re-opening via `shion.talk(firstID)` returns a fresh `Talk !== oldFirst` with all 3 ordered files!
        var lateCallbacks: [Int: @Sendable (URL?) -> Void] = [:]
        var lateDropSettled = false
        let oldFirst = shion.talk(firstID)
        do {
            defer { withExtendedLifetime(oldFirst) {} }
            shion.show(oldFirst, in: .main)
            oldFirst.draft.text = "后台收齐后按编号重新打开"
            XCTAssertTrue(
                stage.acceptDroppedLoaders(
                    count: 4,
                    into: oldFirst,
                    onSettled: {
                        lateDropSettled = true
                    }
                ) { index, report in
                    lateCallbacks[index] = report
                }
            )
            XCTAssertEqual(oldFirst.attaching, 1)
            shion.show(shion.talk(secondID), in: .main)

            lateCallbacks[3]?(urlC)
            lateCallbacks[1]?(nil)
            lateCallbacks[2]?(urlB)
            lateCallbacks[0]?(urlA)

            try await waitUntil(description: "Background drop completes and invokes onSettled") {
                lateDropSettled && oldFirst.attaching == 0
            }
            XCTAssertTrue(shion.talk(secondID).draft.files.isEmpty)

            let reopenedAfterRest = shion.talk(firstID)
            XCTAssertTrue(
                reopenedAfterRest !== oldFirst,
                "Shion.rest must evict unwatched Talk from open[] after preparing completes even while an outer view still retains oldFirst"
            )
            shion.show(reopenedAfterRest, in: .main)
            XCTAssertEqual(
                reopenedAfterRest.draft.files.map(\.name),
                ["A-第一份.txt", "B-中间有效.txt", "C-最后一份.txt"],
                "Re-opening by shion.talk(firstID) after background drop + Shion.rest must preserve all 3 ordered files"
            )
            XCTAssertEqual(reopenedAfterRest.draft.text, "后台收齐后按编号重新打开")
            try await waitUntil(description: "Real NSWindow mounts all 3 restored attachment chips on re-entry by ID") {
                self.windowFrame(for: "shion.desk.composer.attachment.0", in: window) != nil
                    && self.windowFrame(for: "shion.desk.composer.attachment.1", in: window) != nil
                    && self.windowFrame(for: "shion.desk.composer.attachment.2", in: window) != nil
            }
        }

        // Case 3: Quit & relaunch Shion on the same Shelf folder -> re-opening by firstID preserves the 3 files & local copies
        shion.stop()
        shionStopped = true

        let relaunchedShion = Shion(
            keys: keys,
            shelf: Shelf(folder: shelfDir),
            tools: fastTools
        ) { _ in
            server
        }
        defer { relaunchedShion.stop() }
        relaunchedShion.start()
        let restoredAfterRelaunch = relaunchedShion.talk(firstID)
        XCTAssertEqual(
            restoredAfterRelaunch.draft.files.map(\.name),
            ["A-第一份.txt", "B-中间有效.txt", "C-最后一份.txt"],
            "Relaunching Shion must restore all 3 background-attached files from Shelf"
        )
        for attached in restoredAfterRelaunch.draft.files {
            XCTAssertNotNil(
                relaunchedShion.local(attached),
                "Local depot copy for '\(attached.name)' must survive quit & relaunch"
            )
        }
    }
}
#endif
