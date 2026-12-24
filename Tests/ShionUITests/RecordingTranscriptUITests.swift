#if os(macOS)
import AppKit
import AVFoundation
import Foundation
import ShionProtocol
import SwiftUI
import XCTest
@testable import ShionKit
import ShionMacSystem
@testable import ShionUI

// MARK: - Controllable Audio Pickup Test Double (package ShionMacSystem)

private final class PickupCloseBarrier: @unchecked Sendable {
    private let condition = NSCondition()
    private var armed = false
    private var released = false
    private var entered = 0

    var enteredCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return entered
    }

    func arm() {
        condition.lock()
        armed = true
        released = false
        entered = 0
        condition.unlock()
    }

    func waitIfArmed() {
        condition.lock()
        defer { condition.unlock() }
        guard armed else { return }
        entered += 1
        condition.broadcast()
        while !released {
            condition.wait()
        }
    }

    func release() {
        condition.lock()
        released = true
        armed = false
        condition.broadcast()
        condition.unlock()
    }
}

private final class LiveTonePickup: Pickup, @unchecked Sendable {
    private let lock = NSLock()
    private let refusal: (any Error)?
    private let closeBarrier: PickupCloseBarrier?
    private var feederTask: Task<Void, Never>?
    private var opened = false
    private var closed = false
    var isCurrent: Bool = true

    init(refusal: (any Error)? = nil, closeBarrier: PickupCloseBarrier? = nil) {
        self.refusal = refusal
        self.closeBarrier = closeBarrier
    }

    var isOpened: Bool {
        lock.withLock { opened }
    }

    var isClosed: Bool {
        lock.withLock { closed }
    }

    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws {
        if let refusal {
            throw refusal
        }
        let startAwake = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        let task = Task.detached { [weak self] in
            let sampleRate = 48_000.0
            let chunkFrames = 960 // 20 ms contiguous chunks
            let chunkDuration = Double(chunkFrames) / sampleRate
            var cursor = startAwake
            var sampleOffset = 0

            while !Task.isCancelled {
                if self?.isClosed == true { break }
                let nowAwake = AVAudioTime.seconds(forHostTime: mach_absolute_time())
                while cursor + chunkDuration <= nowAwake && !Task.isCancelled {
                    let base = sampleOffset
                    let samples = (0..<chunkFrames).map { idx -> Float in
                        sinf(Float(base + idx) * (2.0 * Float.pi * 440.0 / Float(sampleRate))) * 0.45
                    }
                    sampleOffset += chunkFrames
                    hear(Heard(samples: samples, from: cursor, to: cursor + chunkDuration))
                    cursor += chunkDuration
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        lock.withLock {
            feederTask = task
            opened = true
            closed = false
        }
    }

    func close() {
        let runningTask: Task<Void, Never>? = lock.withLock {
            closed = true
            let task = feederTask
            feederTask = nil
            return task
        }
        runningTask?.cancel()
        closeBarrier?.waitIfArmed()
    }
}

private final class LiveToneStudio: @unchecked Sendable {
    private let lock = NSLock()
    private let closeBarrier: PickupCloseBarrier?
    private var pickupsBySource: [Recorder.Source: [LiveTonePickup]] = [:]
    private var refusalsBySource: [Recorder.Source: [any Error]] = [:]

    init(closeBarrier: PickupCloseBarrier? = nil) {
        self.closeBarrier = closeBarrier
    }

    func enqueueRefusal(_ error: any Error, for source: Recorder.Source) {
        lock.withLock {
            refusalsBySource[source, default: []].append(error)
        }
    }

    func make(_ source: Recorder.Source) -> any Pickup {
        lock.withLock {
            let refusal: (any Error)? = if !(refusalsBySource[source]?.isEmpty ?? true) {
                refusalsBySource[source]?.removeFirst()
            } else {
                nil
            }
            let pickup = LiveTonePickup(refusal: refusal, closeBarrier: closeBarrier)
            pickupsBySource[source, default: []].append(pickup)
            return pickup
        }
    }

    func openedCount(for source: Recorder.Source) -> Int {
        lock.withLock {
            pickupsBySource[source]?.filter(\.isOpened).count ?? 0
        }
    }
}

// MARK: - Paired Transcript & Live Session Server Test Double

private actor TranscriptFixtureFakeServer: Server {
    struct RecordedTranscriptQuery: Equatable, Sendable {
        let file: String
        let source: TranscriptSource
    }

    static let localModelID = "local"
    static let sonnetModelID = "anthropic/claude-sonnet-4-6"

    private var heads: [String: SessionSummary] = [:]
    private var lines: [String: [ShionProtocol.Line]] = [:]
    private var transcripts: [String: Transcript] = [:]
    private var queuedTranscriptErrors: [String: [ServerError]] = [:]
    private var uploadedFiles: [String: Data] = [:]
    private var liveConnection: TranscriptFixtureFakeConnection?
    private var indexWatcher: (sub: String, n: Int)?
    private var sessionWatchers: [String: (session: String, n: Int)] = [:]
    private(set) var transcriptRequests: [RecordedTranscriptQuery] = []
    private(set) var askBodies: [Data] = []

    func seedSession(_ view: SessionView) {
        heads[view.summary.sessionId] = view.summary
        lines[view.summary.sessionId] = view.lines
    }

    func seedTranscript(_ transcript: Transcript, for fileID: String) {
        transcripts[fileID] = transcript
    }

    func enqueueNextTranscriptError(_ error: ServerError, for fileID: String) {
        queuedTranscriptErrors[fileID, default: []].append(error)
    }

    func applyPut(session: String, item: PutItem) {
        switch item {
        case .summary(let summary):
            heads[session] = summary
            pushIndex(.summary(summary))

        case .input(let input):
            var current = lines[session] ?? []
            if let idx = current.firstIndex(where: {
                if case .input(let existing) = $0 { return existing.inputId == input.inputId }
                return false
            }) {
                current[idx] = .input(input)
            } else {
                current.append(.input(input))
            }
            lines[session] = current

        case .answer(let answer):
            var current = lines[session] ?? []
            if let idx = current.firstIndex(where: {
                if case .answer(let existing) = $0 { return existing.answerId == answer.answerId }
                return false
            }) {
                current[idx] = .answer(answer)
            } else {
                current.append(.answer(answer))
            }
            lines[session] = current
            if answer.phase == .done, var head = heads[session] {
                head.state = .idle
                head.activeRunId = nil
                heads[session] = head
                pushIndex(.summary(head))
            }

        case .unknown:
            break
        }

        for (sub, entry) in sessionWatchers where entry.session == session {
            let nextN = entry.n + 1
            sessionWatchers[sub] = (session: session, n: nextN)
            deliver(.put(Put(sub: sub, n: nextN, item: item)))
        }
    }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        PairResponse(deviceId: "dev-rec-ui", deviceToken: "tok-rec-ui")
    }

    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        askBodies.append(body)
        guard let ask = try? Wire.decode(Ask.self, from: body), !ask.branchId.isEmpty else {
            throw .refused(status: 400, Problem(code: "invalid_request", params: [:]))
        }
        let titleSeed = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = ask.files?.first?.name ?? "课堂录音"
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
            InputFile(
                id: file.id,
                name: file.name,
                mediaType: file.mediaType,
                size: uploadedFiles[file.id]?.count ?? 0,
                recording: file.recording,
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
                blocks: [.text(TextBlock(id: "t-\(ask.inputId)", text: "已记下：\(ask.text)"))],
                phase: .done,
                at: .now
            )
        )
        lines[session, default: []].append(inputLine)
        lines[session, default: []].append(answerLine)

        pushIndex(.summary(summary))
        for (sub, entry) in sessionWatchers where entry.session == session {
            let n1 = entry.n + 1
            let n2 = entry.n + 2
            sessionWatchers[sub] = (session: session, n: n2)
            deliver(.put(Put(sub: sub, n: n1, item: .input(Input(inputId: ask.inputId, text: ask.text, files: inputFiles, phase: .done, at: .now)))))
            deliver(.put(Put(sub: sub, n: n2, item: .answer(Answer(answerId: "a-\(ask.inputId)", runId: "r-\(ask.inputId)", inputIds: [ask.inputId], modelId: ask.modelId, blocks: [.text(TextBlock(id: "t-\(ask.inputId)", text: "已记下：\(ask.text)"))], phase: .done, at: .now)))))
        }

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
        var current = uploadedFiles[file] ?? Data()
        if !part.isEmpty, from == current.count {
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

    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript {
        transcriptRequests.append(RecordedTranscriptQuery(file: file, source: source))
        if var queued = queuedTranscriptErrors[file], !queued.isEmpty {
            let error = queued.removeFirst()
            queuedTranscriptErrors[file] = queued
            throw error
        }
        guard let found = transcripts[file] else {
            throw .refused(status: 404, Problem(code: "transcript_missing", params: [:]))
        }
        return found
    }

    func transcribe(
        _ file: String,
        _ request: ShionProtocol.TranscriptRequest
    ) async throws(ServerError) -> TranscriptStatus {
        if let found = transcripts[file] {
            return found.transcript
        }
        return TranscriptStatus(state: .queued)
    }

    func connect() async throws(ServerError) -> any Connection {
        let connection = TranscriptFixtureFakeConnection(server: self)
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
                    id: Self.localModelID,
                    name: "Local Whisper + LLM",
                    provider: "Local",
                    account: "本机",
                    billing: "local",
                    supportsImages: true,
                    efforts: ["medium", "high"],
                    available: true
                ),
                Model(
                    id: Self.sonnetModelID,
                    name: "Claude Sonnet 4.6",
                    provider: "Anthropic",
                    account: "研究组",
                    billing: "subscription",
                    supportsImages: true,
                    efforts: ["low", "medium", "high"],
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

    private func deliver(_ frame: ServerFrame) {
        if let encoded = try? Wire.encode(frame) {
            liveConnection?.deliver(encoded)
        }
    }
}

private final class TranscriptFixtureFakeConnection: Connection {
    private let server: TranscriptFixtureFakeServer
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

    init(server: TranscriptFixtureFakeServer) {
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

// MARK: - Recording & Timed Transcript @2x Real-Window UI Test Suite

@MainActor
final class RecordingTranscriptUITests: XCTestCase {
    private static var syntheticMouseEventCounter: Int = 1800

    // MARK: - Fixture Parsing & Real Window Helpers

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func parseSessionFixture(
        jsonlNamed filename: String,
        subscriptionSub: String = "s"
    ) throws -> (initialView: SessionView, puts: [PutItem]) {
        struct RawStep: Decodable {
            var step: String
            var frame: JSONValue?
        }

        let url = repositoryRootURL().appendingPathComponent("protocol/fixtures/\(filename)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing fixture \(url.path)")
        let rawText = try String(contentsOf: url, encoding: .utf8)

        var snapshotView: SessionView?
        var putItems: [PutItem] = []

        for rawLine in rawText.split(separator: "\n") {
            let step = try Wire.decode(RawStep.self, from: Data(rawLine.utf8))
            guard step.step == "receive", let rawFrame = step.frame else { continue }
            let serverFrame = try Wire.decode(ServerFrame.self, from: try Wire.encode(rawFrame))
            switch serverFrame {
            case .snapshot(let snap) where snap.sub == subscriptionSub:
                if case .session(let view) = snap.value {
                    snapshotView = view
                }
            case .put(let put) where put.sub == subscriptionSub:
                putItems.append(put.item)
            default:
                break
            }
        }

        let view = try XCTUnwrap(snapshotView, "Missing initial session snapshot in \(filename)")
        return (view, putItems)
    }

    private func loadTranscriptFixture(named filename: String) throws -> Transcript {
        let url = repositoryRootURL().appendingPathComponent("protocol/fixtures/\(filename)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing transcript fixture \(url.path)")
        let data = try Data(contentsOf: url)
        return try Wire.decode(Transcript.self, from: data)
    }

    private func makePairedShion(
        server: TranscriptFixtureFakeServer,
        shelfDir: URL
    ) -> Shion {
        Shion(
            keys: UITestMemoryKeys(Access(address: M2SampleFixtures.serverAURL, token: "tok-m3-rec-ui")),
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
    }

    private func makeMountedWindow<Content: View>(
        rootView: Content,
        size: NSSize = NSSize(width: 1080, height: 760),
        scheme: ColorScheme = .light
    ) async throws -> (window: NSWindow, host: NSHostingView<Content>) {
        WindowPicture.activateApp()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.animationBehavior = .none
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
        timeout: TimeInterval = 5.0,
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

    private func collectVisibleTexts(in window: NSWindow) -> [String] {
        guard let rootView = window.contentView?.superview ?? window.contentView else {
            return []
        }
        var texts: [String] = []
        var visited = Set<ObjectIdentifier>()

        func walkView(_ view: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor else { return }
            if let field = view as? NSTextField, !field.stringValue.isEmpty {
                texts.append(field.stringValue)
            }
            if let textView = view as? NSTextView, !textView.string.isEmpty {
                texts.append(textView.string)
            }
            if let button = view as? NSButton {
                if !button.title.isEmpty { texts.append(button.title) }
                if let label = button.accessibilityLabel(), !label.isEmpty { texts.append(label) }
            }
            for sub in view.subviews {
                walkView(sub)
            }
        }

        func walkAX(_ node: AnyObject) {
            let oid = ObjectIdentifier(node)
            guard visited.insert(oid).inserted else { return }

            if let proto = node as? any NSAccessibilityProtocol {
                let rawValue = proto.accessibilityValue()
                let valueText: String? = (rawValue as? String)
                    ?? (rawValue as? NSAttributedString)?.string
                for candidate in [
                    proto.accessibilityLabel(),
                    proto.accessibilityTitle(),
                    valueText,
                    proto.accessibilityHelp()
                ] {
                    if let s = candidate, !s.isEmpty {
                        texts.append(s)
                    }
                }
                for list in [
                    proto.accessibilityChildren(),
                    proto.accessibilityVisibleChildren(),
                    proto.accessibilityContents(),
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
                texts.append(contentsOf: legacy.texts)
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

        walkView(rootView)
        walkAX(window)
        walkAX(rootView)
        return texts
    }

    private func windowContainsText(_ substring: String, in window: NSWindow) -> Bool {
        collectVisibleTexts(in: window).contains { $0.contains(substring) }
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

    // MARK: - 1. RecordingInfo Sleep Coalescing & Empty-Source Fallback

    func testMakeRecordingInfoCoalescesDuplicateSleepOffsetsAndFallsBackWhenSourcesEmpty() {
        let startedAt = Date(timeIntervalSince1970: 1_766_534_400.123)
        let recording = Recording(
            id: "rec-coalesce",
            started: startedAt,
            sources: [.computer, .microphone],
            sleeps: [
                Recording.Sleep(at: -0.25, seconds: 0.7),    // clamps to atMs: 0,     ms: 700
                Recording.Sleep(at: 0.0001, seconds: 0.3),   // rounds to atMs: 0,     ms: 300  -> coalesces to 1000
                Recording.Sleep(at: 4.5, seconds: 1.2),      // rounds to atMs: 4500,  ms: 1200
                Recording.Sleep(at: 10.0004, seconds: 2.4),  // rounds to atMs: 10000, ms: 2400
                Recording.Sleep(at: 9.9998, seconds: 3.6),   // rounds to atMs: 10000, ms: 3600 -> coalesces to 6000
                Recording.Sleep(at: 15.0, seconds: 0.0001)   // positive sub-ms clamps to ms: 1
            ],
            seconds: 42.0
        )

        let info = recording.info
        XCTAssertEqual(
            ShionRecordingCoordinator.makeRecordingInfo(from: recording, soundFileSize: 128_000),
            info
        )
        XCTAssertEqual(info.startedAt, startedAt)
        XCTAssertEqual(info.sources, [.computer, .microphone])
        XCTAssertEqual(
            info.sleeps,
            [
                RecordingSleep(atMs: 0, ms: 1000),
                RecordingSleep(atMs: 4500, ms: 1200),
                RecordingSleep(atMs: 10000, ms: 6000),
                RecordingSleep(atMs: 15000, ms: 1)
            ]
        )
        if let sleeps = info.sleeps {
            XCTAssertTrue(
                zip(sleeps, sleeps.dropFirst()).allSatisfy { $0.atMs < $1.atMs },
                "Coalesced RecordingSleep entries must have strictly increasing atMs"
            )
        }

        // Empty sources falls back to [.microphone, .computer]; empty sleeps become nil
        let emptySourceRecording = Recording(
            id: "rec-fallback",
            started: startedAt,
            sources: [],
            sleeps: [],
            seconds: 15.0
        )
        let fallbackInfo = ShionRecordingCoordinator.makeRecordingInfo(
            from: emptySourceRecording,
            soundFileSize: 64_512
        )
        XCTAssertEqual(fallbackInfo, emptySourceRecording.info)
        XCTAssertEqual(fallbackInfo.sources, [.microphone, .computer])
        XCTAssertNil(fallbackInfo.sleeps)
    }

    // MARK: - 2. Fixture 12 Dual-Channel Recording Card, Partial Read, Wall-Clock Sleep Offset & @2x Capture

    func testFixture12DualChannelRecordingCardPartialReadWallClockSleepOffsetAnd2xCapture() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-fixture12-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (initialView12, puts12) = try parseSessionFixture(jsonlNamed: "12-recording.jsonl")
        let transcript12 = try loadTranscriptFixture(named: "12-recording.transcript.json")
        XCTAssertEqual(puts12.count, 3)
        XCTAssertEqual(transcript12.segments.count, 4)

        let server = TranscriptFixtureFakeServer()
        await server.seedSession(initialView12)
        await server.seedTranscript(transcript12, for: transcript12.fileId)

        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online with seeded S12 session") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S12" })
        }

        let talk = shion.talk("S12")
        shion.show(talk, in: .main)

        let utcTimeZone = TimeZone(secondsFromGMT: 0)!
        let pasteboardName = "org.shion.m3.fixture12.pasteboard.\(UUID().uuidString)"
        let isolatedBoard = NSPasteboard(name: NSPasteboard.Name(pasteboardName))
        isolatedBoard.clearContents()
        defer { isolatedBoard.releaseGlobally() }

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionTranscriptTimeZone, utcTimeZone)
            .environment(\.shionPasteboardName, pasteboardName)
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

        // Step 1: Snapshot (queued) -> shows filename, both channel tags ("电脑" & "麦克风"), and "排队转写中…"
        try await waitUntil(description: "Fixture 12 queued recording card mounted in real NSWindow") {
            self.windowFrame(for: "shion.talk.audioCard.Q.0", in: window) != nil
                && self.windowFrame(for: "shion.talk.file.Q.0", in: window) != nil
                && self.windowContainsText("第 3 回录音.m4a", in: window)
                && self.windowContainsText("电脑", in: window)
                && self.windowContainsText("麦克风", in: window)
                && self.windowContainsText("排队转写中…", in: window)
        }
        XCTAssertNil(
            windowFrame(for: "shion.talk.transcriptToggle.Q.0", in: window),
            "Queued recording without partial transcript must not show expand toggle yet"
        )

        // Step 2: Put 1 (running, durationMs: 186000 -> "03:06", untilMs: 40000 -> "正在转写（已到 00:40）…")
        await server.applyPut(session: "S12", item: puts12[0])
        try await waitUntil(description: "Put 1 updates live duration 03:06 and running progress 00:40") {
            self.windowContainsText("03:06", in: window)
                && self.windowContainsText("正在转写（已到 00:40）…", in: window)
        }

        // Step 3: Put 2 & Put 3 (done, untilMs: 186000, readUntilMs: 94000 -> "本次读到 01:34", "已转写", "查看转写稿")
        await server.applyPut(session: "S12", item: puts12[1])
        await server.applyPut(session: "S12", item: puts12[2])
        try await waitUntil(description: "Put 2 & 3 render partial read 01:34, Transcribed badge, and View Transcript toggle") {
            self.windowContainsText("本次读到 01:34", in: window)
                && self.windowContainsText("已转写", in: window)
                && self.windowContainsText("查看转写稿", in: window)
                && self.windowFrame(for: "shion.talk.transcriptToggle.Q.0", in: window) != nil
        }

        // Step 4: Click "查看转写稿" -> expands drawer, fetches source == nil, renders all 4 segments + UTC wall-clock "00:11:30"
        let clickedExpand = try await clickRealControl(
            identifiedBy: "shion.talk.transcriptToggle.Q.0",
            in: window
        )
        XCTAssertTrue(clickedExpand, "Expected clickable 'shion.talk.transcriptToggle.Q.0' button")

        try await waitUntil(description: "Transcript drawer renders all 4 segments, Copy Transcript header button, and sleep-shifted UTC wall-clock 00:11:30") {
            self.windowFrame(for: "shion.talk.transcriptDrawer.Q.0", in: window) != nil
                && self.windowFrame(for: "shion.talk.transcriptCopy.Q.0", in: window) != nil
                && self.windowContainsText("复制全文", in: window)
                && self.windowContainsText("这次要交一份报告。", in: window)
                && self.windowContainsText("什么时候截止？", in: window)
                && self.windowContainsText("下周三交报告。", in: window)
                && self.windowContainsText("知道了。", in: window)
                && self.windowContainsText("01:30–01:34", in: window)
                && self.windowContainsText("00:11:30", in: window)
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let generalChangeBefore = NSPasteboard.general.changeCount
        let clickedCopyTranscript = try await clickRealControl(
            identifiedBy: "shion.talk.transcriptCopy.Q.0",
            in: window
        )
        XCTAssertTrue(clickedCopyTranscript, "Expected clickable 'shion.talk.transcriptCopy.Q.0' button")
        try await waitUntil(description: "Copy Transcript button writes all segments to isolated NSPasteboard") {
            isolatedBoard.string(forType: .string)?.contains("下周三交报告。") == true
        }
        XCTAssertEqual(NSPasteboard.general.changeCount, generalChangeBefore)
        let copiedTranscript = try XCTUnwrap(isolatedBoard.string(forType: .string))
        XCTAssertTrue(copiedTranscript.contains("这次要交一份报告。"))
        XCTAssertTrue(copiedTranscript.contains("什么时候截止？"))
        XCTAssertTrue(copiedTranscript.contains("下周三交报告。"))
        XCTAssertTrue(copiedTranscript.contains("知道了。"))

        let requests = await server.transcriptRequests
        XCTAssertEqual(
            requests,
            [.init(file: transcript12.fileId, source: .both)],
            "Dual-channel recording must request transcript with source == .both"
        )

        if case .asked(let askedQ) = talk.lines.first?.content,
           let recInfo = askedQ.files.first?.recording {
            XCTAssertEqual(
                RecordingTranscriptSupport.formatWallClock(recInfo.clock(at: 90_000), timeZone: utcTimeZone),
                "00:11:30"
            )
        } else {
            XCTFail("Expected Q line with dual-channel RecordingInfo")
        }

        let drawerFrame = try XCTUnwrap(windowFrame(for: "shion.talk.transcriptDrawer.Q.0", in: window))
        let captured = try await WindowPicture.capture(window: window)
        try WindowPicture.savePNG(
            captured,
            named: "m3-fixture12-dual-channel-transcript-2x.png",
            expectedPointSize: window.frame.size,
            backingScaleFactor: window.backingScaleFactor
        )
        let drawerInk = try WindowPicture.countContrastingInkPixels(
            in: captured,
            window: window,
            rectInWindow: drawerFrame
        )
        XCTAssertGreaterThan(drawerInk, 120, "Expanded transcript drawer must render crisp segment glyphs at @2x")
    }

    // MARK: - 3. Fixture 13 Mixed Audio Card, Unread Badge & Mixed Transcript Drawer

    func testFixture13MixedAudioCardUnreadAndTranscriptDrawer() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-fixture13-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (initialView13, puts13) = try parseSessionFixture(jsonlNamed: "13-audio.jsonl")
        let transcript13 = try loadTranscriptFixture(named: "13-audio.transcript.json")
        XCTAssertEqual(puts13.count, 1)

        let server = TranscriptFixtureFakeServer()
        await server.seedSession(initialView13)
        await server.seedTranscript(transcript13, for: transcript13.fileId)

        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online with seeded S13 session") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S13" })
        }

        let talk = shion.talk("S13")
        shion.show(talk, in: .main)

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionTranscriptTimeZone, TimeZone(secondsFromGMT: 0)!)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        // Snapshot: running transcript without untilMs + unread: true
        try await waitUntil(description: "Fixture 13 initial running mixed audio card mounted") {
            self.windowFrame(for: "shion.talk.audioCard.Q.0", in: window) != nil
                && self.windowContainsText("语音备忘录.m4a", in: window)
                && self.windowContainsText("本次未读取", in: window)
                && self.windowContainsText("正在转写…", in: window)
        }

        // Put 1: done, durationMs: 17000 -> "00:17", unread: true -> "本次未读取", toggle -> "查看转写稿"
        await server.applyPut(session: "S13", item: puts13[0])
        try await waitUntil(description: "Fixture 13 settles with 00:17 duration, unread badge, and transcript toggle") {
            self.windowContainsText("00:17", in: window)
                && self.windowContainsText("本次未读取", in: window)
                && self.windowContainsText("已转写", in: window)
                && self.windowContainsText("查看转写稿", in: window)
                && self.windowFrame(for: "shion.talk.transcriptToggle.Q.0", in: window) != nil
        }

        let clickedToggle = try await clickRealControl(
            identifiedBy: "shion.talk.transcriptToggle.Q.0",
            in: window
        )
        XCTAssertTrue(clickedToggle, "Expected clickable 'shion.talk.transcriptToggle.Q.0' button")

        try await waitUntil(description: "Fixture 13 mixed transcript drawer renders segment") {
            self.windowFrame(for: "shion.talk.transcriptDrawer.Q.0", in: window) != nil
                && self.windowContainsText("要多带两份讲义。", in: window)
        }

        let requests = await server.transcriptRequests
        XCTAssertEqual(
            requests,
            [.init(file: transcript13.fileId, source: .mixed)],
            "Non-recording audio attachment must request transcript with source == .mixed"
        )
    }

    // MARK: - 4. Consent Banner, Non-Blocking Live Chat, Track Toggle, 2-Step Discard Cancel & Finish Into Draft

    func testRecordingConsentBannerNonBlockingChatLiveFinishIntoDraftAndDiscardConfirmation() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-live-record-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let recordingsDir = tempRoot.appending(path: "recordings")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.record.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = TranscriptFixtureFakeServer()
        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online for live recording flow") {
            shion.link == .online && !shion.models.isEmpty
        }

        let talk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        talk.draft.model = TranscriptFixtureFakeServer.sonnetModelID

        let studio = LiveToneStudio()
        let recorder = Recorder { studio.make($0) }
        let coordinator = ShionRecordingCoordinator(
            recorder: recorder,
            recordingsFolder: recordingsDir,
            defaults: defaults
        )
        defer {
            Task { @MainActor in
                _ = await recorder.stop()
            }
        }

        XCTAssertFalse(coordinator.hasAcknowledgedConsent)
        XCTAssertFalse(coordinator.isRecording)

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionRecordingCoordinator, coordinator)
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

        // 1) First requestStartRecording() shows P198 one-time consent reminder without starting audio hardware yet
        coordinator.requestStartRecording()
        XCTAssertTrue(coordinator.showConsentPrompt)
        XCTAssertFalse(coordinator.isRecording)

        try await waitUntil(description: "One-time recording consent banner mounts in NSWindow") {
            self.windowFrame(for: "shion.record.banner", in: window) != nil
                && self.windowFrame(for: "shion.record.consent.confirm", in: window) != nil
                && self.windowFrame(for: "shion.record.consent.cancel", in: window) != nil
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let consentCapture = try await WindowPicture.capture(window: window)
        try WindowPicture.savePNG(
            consentCapture,
            named: "m3-recording-consent-banner-2x.png",
            expectedPointSize: window.frame.size,
            backingScaleFactor: window.backingScaleFactor
        )

        // 2) Clicking shion.record.consent.confirm persists consent and starts recording both tracks
        let clickedConsentConfirm = try await clickRealControl(
            identifiedBy: "shion.record.consent.confirm",
            in: window
        )
        XCTAssertTrue(clickedConsentConfirm, "Expected clickable 'shion.record.consent.confirm' button")

        try await waitUntil(description: "Recorder starts both tracks and encodes >= 1s of live audio") {
            coordinator.isRecording
                && coordinator.hasAcknowledgedConsent
                && recorder.tracks[.microphone]?.isOn == true
                && recorder.tracks[.computer]?.isOn == true
                && recorder.seconds >= 1
        }
        XCTAssertTrue(defaults.bool(forKey: "org.shion.reborn.recordingConsentAcknowledged"))

        // 3) Verify non-blocking chat (P198 "录的时候也能问"): composer editor & send button remain visible and editable below banner
        try await waitUntil(description: "Active recording controls and composer controls coexist without blocking") {
            self.windowFrame(for: "shion.record.banner", in: window) != nil
                && self.windowFrame(for: "shion.record.finish", in: window) != nil
                && self.windowFrame(for: "shion.record.discard", in: window) != nil
                && self.windowFrame(for: "shion.desk.composer.send", in: window) != nil
        }

        let bannerRect = try XCTUnwrap(windowFrame(for: "shion.record.banner", in: window))
        let sendRect = try XCTUnwrap(windowFrame(for: "shion.desk.composer.send", in: window))
        XCTAssertGreaterThanOrEqual(
            bannerRect.minY,
            sendRect.maxY - 2,
            "shion.desk.composer.send (\(sendRect)) must remain positioned below shion.record.banner (\(bannerRect))"
        )

        try replaceEditorText("边录边记：请先留存本节讨论主题", in: window, rootView: host)
        try await WindowPicture.settle(0.1)
        XCTAssertEqual(talk.draft.text, "边录边记：请先留存本节讨论主题")
        XCTAssertTrue(coordinator.isRecording)

        // Send a live message while recording and verify recording continues uninterrupted, then type follow-up note
        let clickedSendWhileRecording = try await clickRealControl(
            identifiedBy: "shion.desk.composer.send",
            in: window
        )
        XCTAssertTrue(clickedSendWhileRecording, "Expected clickable 'shion.desk.composer.send' while recording")
        try await waitUntil(description: "Live chat turn completes while recording continues uninterrupted") {
            talk.lines.count == 2 && coordinator.isRecording
        }
        try replaceEditorText("整理刚才这段课堂录音的要点", in: window, rootView: host)
        try await WindowPicture.settle(0.1)
        XCTAssertEqual(talk.draft.text, "整理刚才这段课堂录音的要点")

        // 4) Test 2-step discard cancellation: shion.record.discard -> shion.record.discard.cancel keeps recording alive
        let clickedDiscard = try await clickRealControl(
            identifiedBy: "shion.record.discard",
            in: window
        )
        XCTAssertTrue(clickedDiscard, "Expected clickable 'shion.record.discard' button")
        try await waitUntil(description: "2-step discard confirmation prompt mounts") {
            coordinator.showDiscardConfirmation
                && self.windowFrame(for: "shion.record.discard.confirm", in: window) != nil
                && self.windowFrame(for: "shion.record.discard.cancel", in: window) != nil
        }

        let clickedCancelDiscard = try await clickRealControl(
            identifiedBy: "shion.record.discard.cancel",
            in: window
        )
        XCTAssertTrue(clickedCancelDiscard, "Expected clickable 'shion.record.discard.cancel' button")
        try await waitUntil(description: "Cancelling discard keeps active recording alive") {
            !coordinator.showDiscardConfirmation && coordinator.isRecording
        }

        // 5) Test independent track toggle: turning off computer sound leaves microphone recording
        let clickedToggleComputer = try await clickRealControl(
            identifiedBy: "shion.record.toggle.computer",
            in: window
        )
        XCTAssertTrue(clickedToggleComputer, "Expected clickable 'shion.record.toggle.computer' button")
        try await waitUntil(description: "Computer track turns off while microphone stays active") {
            coordinator.isRecording
                && recorder.tracks[.computer]?.isOn == false
                && recorder.tracks[.microphone]?.isOn == true
        }

        // 6) Click shion.record.finish -> stops recorder, attaches .m4a with RecordingInfo into talk.draft.files, cleans up staging .m4a
        let clickedFinish = try await clickRealControl(
            identifiedBy: "shion.record.finish",
            in: window
        )
        XCTAssertTrue(clickedFinish, "Expected clickable 'shion.record.finish' button")

        try await waitUntil(description: "Finishing recording attaches .m4a into talk.draft.files and cleans staging folder") {
            !coordinator.isRecording && talk.draft.files.count == 1
        }

        let attachedRecording = try XCTUnwrap(talk.draft.files.first)
        XCTAssertTrue(attachedRecording.name.hasSuffix(".m4a"), "Expected .m4a filename, got \(attachedRecording.name)")
        XCTAssertEqual(attachedRecording.mediaType, "audio/mp4")
        XCTAssertGreaterThan(attachedRecording.size, 512)
        let recordingMeta = try XCTUnwrap(attachedRecording.recording, "Attached recording must carry RecordingInfo")
        XCTAssertEqual(Set(recordingMeta.sources), [.microphone, .computer])
        XCTAssertNotNil(shion.local(attachedRecording), "Depot must store attached .m4a bytes")
        XCTAssertTrue(
            Recording.all(in: recordingsDir).isEmpty,
            "Staging recordingsFolder must be cleaned up once attached to talk.draft.files"
        )
    }

    // MARK: - 5. Permission Settings Action & Crash Recovery of Non-Zero Interrupted Recording

    func testPermissionProblemOpensSystemSettingsAndCrashRecoveryRestoresNonZeroRecording() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-recovery-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let poseDir = tempRoot.appending(path: "pose-recordings")
        let seedDir = tempRoot.appending(path: "seed-recordings")
        let recoveryDir = tempRoot.appending(path: "recovery-recordings")
        for dir in [shelfDir, poseDir, seedDir, recoveryDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.recovery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = TranscriptFixtureFakeServer()
        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online for permission & recovery test") {
            shion.link == .online
        }

        let talk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talk, in: .main)

        // Part A: Recorder.posing with RecorderProblem.computerDenied in RecordingControlPopoverView
        let posingRecorder = Recorder.posing(
            seconds: 24,
            tracks: [
                .microphone: Recorder.Track(isOn: true, silent: 0, problem: nil),
                .computer: Recorder.Track(
                    isOn: false,
                    silent: 0,
                    problem: Problem(code: RecorderProblem.computerDenied.rawValue, params: [:])
                )
            ],
            levels: [.microphone: 0.62, .computer: 0.0]
        )
        var openedSettingsURLs: [URL] = []
        let posingCoordinator = ShionRecordingCoordinator(
            recorder: posingRecorder,
            recordingsFolder: poseDir,
            defaults: defaults,
            openSystemSettings: { url in
                openedSettingsURLs.append(url)
            }
        )

        let popoverView = RecordingControlPopoverView(
            coordinator: posingCoordinator,
            talk: talk
        )
        .environment(\.shionLanguage, .zhHans)
        .environment(\.shionLanguageOverride, .zhHans)
        .environment(\.locale, ShionLanguage.zhHans.locale)
        .environment(\.colorScheme, .light)

        let (popoverWindow, _) = try await makeMountedWindow(
            rootView: popoverView,
            size: NSSize(width: 420, height: 360),
            scheme: .light
        )
        defer {
            popoverWindow.orderOut(nil)
            popoverWindow.close()
        }

        try await waitUntil(description: "RecordingControlPopoverView mounts with Open System Settings button") {
            self.windowFrame(for: "shion.record.popover", in: popoverWindow) != nil
                && self.windowFrame(for: "shion.record.openSettings", in: popoverWindow) != nil
        }

        let clickedOpenSettings = try await clickRealControl(
            identifiedBy: "shion.record.openSettings",
            in: popoverWindow
        )
        XCTAssertTrue(clickedOpenSettings, "Expected clickable 'shion.record.openSettings' button")
        XCTAssertEqual(openedSettingsURLs.count, 1)
        XCTAssertTrue(
            openedSettingsURLs.first?.absoluteString.contains("Privacy_AudioCapture") == true,
            "Expected Privacy_AudioCapture settings URL, got \(openedSettingsURLs)"
        )

        // Part B: Crash recovery restores real non-zero interrupted .m4a (seconds == nil) and purges 0-byte empty .m4a stub
        let seedStudio = LiveToneStudio()
        let seedRecorder = Recorder { seedStudio.make($0) }
        await seedRecorder.start([.microphone, .computer], in: seedDir)
        try await waitUntil(description: "Seed recorder writes >= 1s of playable .m4a") {
            seedRecorder.seconds >= 1
        }
        let stoppedSeedB = await seedRecorder.stop()
        let seedDone = try XCTUnwrap(stoppedSeedB)
        let seedM4A = seedDone.sound(in: seedDir)

        let interruptedID = "interrupted-crash-1"
        let interruptedStarted = Date(timeIntervalSince1970: 1_766_534_400)
        try FileManager.default.copyItem(
            at: seedM4A,
            to: recoveryDir.appending(path: "\(interruptedID).m4a")
        )
        let interruptedMeta = Recording(
            id: interruptedID,
            started: interruptedStarted,
            sources: [.microphone, .computer],
            sleeps: [Recording.Sleep(at: 0.5, seconds: 120)],
            seconds: nil
        )
        try interruptedMeta.save(in: recoveryDir)

        let emptyStubID = "empty-zero-stub"
        try Data().write(to: recoveryDir.appending(path: "\(emptyStubID).m4a"), options: .atomic)
        let emptyStubMeta = Recording(
            id: emptyStubID,
            started: interruptedStarted.addingTimeInterval(5),
            sources: [.microphone],
            sleeps: [],
            seconds: nil
        )
        try emptyStubMeta.save(in: recoveryDir)

        let recoveryCoordinator = ShionRecordingCoordinator(
            recorder: Recorder { LiveToneStudio().make($0) },
            recordingsFolder: recoveryDir,
            defaults: defaults
        )

        let workspaceView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionRecordingCoordinator, recoveryCoordinator)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (workspaceWindow, _) = try await makeMountedWindow(
            rootView: workspaceView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            workspaceWindow.orderOut(nil)
            workspaceWindow.close()
        }

        await recoveryCoordinator.recoverUnfinished()

        // 0-byte empty stub must be cleaned up, while real interrupted recording is restored with measured duration
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: recoveryDir.appending(path: "\(emptyStubID).m4a").path),
            "0-byte empty .m4a stub must be purged during recoverUnfinished()"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: recoveryDir.appending(path: "\(emptyStubID).json").path),
            "0-byte empty .json stub must be purged during recoverUnfinished()"
        )
        XCTAssertEqual(recoveryCoordinator.recoveredRecordings.map(\.id), [interruptedID])
        XCTAssertGreaterThan(recoveryCoordinator.recoveredRecordings.first?.seconds ?? 0, 0.5)

        try await waitUntil(description: "Recovered recording banner mounts in workspace window") {
            self.windowFrame(for: "shion.record.banner", in: workspaceWindow) != nil
                && self.windowFrame(for: "shion.record.recovered.attach", in: workspaceWindow) != nil
                && self.windowFrame(for: "shion.record.recovered.discard", in: workspaceWindow) != nil
                && self.windowContainsText("找回上次未保存的录音", in: workspaceWindow)
        }

        let clickedAttachRecovered = try await clickRealControl(
            identifiedBy: "shion.record.recovered.attach",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedAttachRecovered, "Expected clickable 'shion.record.recovered.attach' button")

        try await waitUntil(description: "Clicking recovered attach moves restored recording into talk.draft.files") {
            talk.draft.files.count == 1 && recoveryCoordinator.recoveredRecordings.isEmpty
        }

        let restoredAttachment = try XCTUnwrap(talk.draft.files.first)
        XCTAssertTrue(restoredAttachment.name.hasSuffix(".m4a"))
        XCTAssertGreaterThan(restoredAttachment.size, 512)
        XCTAssertEqual(
            restoredAttachment.recording?.sleeps,
            [RecordingSleep(atMs: 500, ms: 120_000)]
        )
        XCTAssertTrue(Recording.all(in: recoveryDir).isEmpty)
    }

    // MARK: - 6. Regression: Transiently Unreadable Duration Recording Is Preserved & Recovered Once Readable

    func testRecoverUnfinishedPreservesUnreadableDurationFileAndRecoversOnceReadable() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-unreadable-recovery-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let seedDir = tempRoot.appending(path: "seed-recordings")
        let recordingsDir = tempRoot.appending(path: "recordings")
        for dir in [shelfDir, seedDir, recordingsDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.unreadable.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = TranscriptFixtureFakeServer()
        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online for unreadable duration recovery test") {
            shion.link == .online
        }

        let talk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talk, in: .main)

        // 1) Write an 8192-byte non-audio placeholder <id>.m4a + <id>.json (seconds: nil)
        let targetID = "transient-unreadable-8192"
        let startedAt = Date(timeIntervalSince1970: 1_766_534_400)
        let targetM4A = recordingsDir.appending(path: "\(targetID).m4a")
        let targetJSON = recordingsDir.appending(path: "\(targetID).json")
        let placeholderBytes = Data((0..<8192).map { UInt8(($0 * 31 + 17) & 0xFF) })
        try placeholderBytes.write(to: targetM4A, options: .atomic)
        let placeholderMeta = Recording(
            id: targetID,
            started: startedAt,
            sources: [.microphone, .computer],
            sleeps: [Recording.Sleep(at: 0.5, seconds: 30)],
            seconds: nil
        )
        try placeholderMeta.save(in: recordingsDir)

        let coordinator = ShionRecordingCoordinator(
            recorder: Recorder { LiveToneStudio().make($0) },
            recordingsFolder: recordingsDir,
            defaults: defaults
        )

        let bannerView = RecordingWorkspaceBannerView(coordinator: coordinator, talk: talk)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)
        let (bannerWindow, _) = try await makeMountedWindow(
            rootView: bannerView,
            size: NSSize(width: 640, height: 180),
            scheme: .light
        )
        defer {
            bannerWindow.orderOut(nil)
            bannerWindow.close()
        }

        // 2) First recoverUnfinished(): must NOT delete 8192-byte recording when duration cannot be read yet
        await coordinator.recoverUnfinished()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: targetM4A.path),
            "8192-byte recording with unreadable duration must NOT be deleted"
        )
        XCTAssertEqual(
            try targetM4A.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            8192
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: targetJSON.path),
            "Metadata .json for unreadable-duration recording must NOT be deleted"
        )
        XCTAssertEqual(coordinator.recoveredRecordings.map(\.id), [targetID])
        XCTAssertNil(coordinator.recoveredRecordings.first?.seconds)

        try await waitUntil(description: "Recovered banner formats nil seconds as --:-- instead of 00:00") {
            self.windowContainsText("--:--", in: bannerWindow)
                && !self.windowContainsText("00:00", in: bannerWindow)
        }

        // 3) Replace <id>.m4a with a valid recorded .m4a and call recoverUnfinished() again
        let seedStudio = LiveToneStudio()
        let seedRecorder = Recorder { seedStudio.make($0) }
        await seedRecorder.start([.microphone, .computer], in: seedDir)
        try await waitUntil(description: "Seed recorder writes >= 1s of playable .m4a") {
            seedRecorder.seconds >= 1
        }
        let stoppedSeedReadable = await seedRecorder.stop()
        let seedDone = try XCTUnwrap(stoppedSeedReadable)
        try FileManager.default.removeItem(at: targetM4A)
        try FileManager.default.copyItem(at: seedDone.sound(in: seedDir), to: targetM4A)

        await coordinator.recoverUnfinished()

        let recovered = try XCTUnwrap(
            coordinator.recoveredRecordings.first(where: { $0.id == targetID })
        )
        XCTAssertGreaterThan(recovered.seconds ?? 0, 0.5)

        try await waitUntil(description: "Recovered banner updates duration in-place once readable") {
            !self.windowContainsText("--:--", in: bannerWindow)
        }

        // 4) Attach recovered recording into talk.draft.files and verify staging cleanup
        await coordinator.attachRecovered(recovered, into: talk, language: .zhHans)

        XCTAssertTrue(coordinator.recoveredRecordings.isEmpty)
        XCTAssertEqual(talk.draft.files.count, 1)
        let attached = try XCTUnwrap(talk.draft.files.first)
        XCTAssertEqual(attached.recording, placeholderMeta.info)
        XCTAssertNotNil(shion.local(attached))
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetM4A.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetJSON.path))
    }

    // MARK: - 7. Regression: Switching Discussion During recorder.stop() Persists Draft Across Reopen & Relaunch

    func testFinishIntoTalkSwitchingDiscussionDuringRecorderStopPersistsDraftAcrossReopenAndRelaunch() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-switch-during-stop-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let recordingsDir = tempRoot.appending(path: "recordings")
        for dir in [shelfDir, recordingsDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.switchstop.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = TranscriptFixtureFakeServer()
        await server.seedSession(
            SessionView(
                summary: SessionSummary(
                    sessionId: "talk-a",
                    title: "讨论甲",
                    activeBranchId: "branch-a",
                    origin: .user,
                    modelId: TranscriptFixtureFakeServer.sonnetModelID,
                    state: .idle,
                    unread: false,
                    needsAction: false,
                    updatedAt: Date(timeIntervalSince1970: 1_766_534_400)
                ),
                lines: [],
                hasOlder: false
            )
        )
        await server.seedSession(
            SessionView(
                summary: SessionSummary(
                    sessionId: "talk-b",
                    title: "讨论乙",
                    activeBranchId: "branch-b",
                    origin: .user,
                    modelId: TranscriptFixtureFakeServer.sonnetModelID,
                    state: .idle,
                    unread: false,
                    needsAction: false,
                    updatedAt: Date(timeIntervalSince1970: 1_766_534_500)
                ),
                lines: [],
                hasOlder: false
            )
        )

        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        var shionStopped = false
        defer {
            if !shionStopped {
                shion.stop()
            }
        }
        shion.start()

        try await waitUntil(description: "Paired Shion online with seeded talk-a and talk-b") {
            shion.link == .online
                && shion.talks.contains(where: { $0.id == "talk-a" })
                && shion.talks.contains(where: { $0.id == "talk-b" })
        }

        let talkA = shion.talk("talk-a")
        shion.show(talkA, in: .main)
        XCTAssertTrue(shion.shown(in: .main) === talkA)

        let closeBarrier = PickupCloseBarrier()
        defer { closeBarrier.release() }
        let studio = LiveToneStudio(closeBarrier: closeBarrier)
        let recorder = Recorder { studio.make($0) }
        let coordinator = ShionRecordingCoordinator(
            recorder: recorder,
            recordingsFolder: recordingsDir,
            defaults: defaults
        )
        coordinator.hasAcknowledgedConsent = true

        await coordinator.startRecordingNow()
        try await waitUntil(description: "Recorder encodes >= 1s of live audio before stopping") {
            coordinator.isRecording && recorder.seconds >= 1
        }

        // Gate Pickup.close() inside recorder.stop() and start finishIntoTalk(talkA)
        closeBarrier.arm()
        let finishTask = Task { @MainActor in
            await coordinator.finishIntoTalk(talkA, language: .zhHans)
        }

        // Verify talkA.attaching == 1 BEFORE recorder.stop() completes!
        try await waitUntil(description: "finishIntoTalk enters talkA.preparing before recorder.stop() finishes") {
            talkA.attaching == 1 && closeBarrier.enteredCount >= 1 && coordinator.isRecording
        }
        XCTAssertEqual(talkA.attaching, 1)
        XCTAssertTrue(coordinator.isRecording)

        // Switch main discussion to talk-b while recorder.stop() is still suspended
        let talkB = shion.talk("talk-b")
        shion.show(talkB, in: .main)
        XCTAssertTrue(shion.shown(in: .main) === talkB)
        XCTAssertEqual(talkA.attaching, 1)

        // Release gate and wait for finishIntoTalk(talkA) to finish attaching & resting talkA
        closeBarrier.release()
        await finishTask.value

        XCTAssertEqual(talkA.attaching, 0)
        XCTAssertFalse(coordinator.isRecording)
        XCTAssertTrue(shion.talk("talk-b").draft.files.isEmpty)

        // Re-opening talk-a by ID must load the persisted draft from Shelf (fresh Talk instance after rest!)
        let reopenedA = shion.talk("talk-a")
        XCTAssertFalse(
            reopenedA === talkA,
            "talkA must have been rested and evicted after preparing exited while talk-b was shown"
        )
        XCTAssertEqual(reopenedA.draft.files.count, 1)
        let reopenedFile = try XCTUnwrap(reopenedA.draft.files.first)
        XCTAssertNotNil(reopenedFile.recording)
        XCTAssertNotNil(shion.local(reopenedFile))

        // Flush & stop Shion, then launch a brand-new Shion instance on the same shelfDir
        shion.flush()
        shion.stop()
        shionStopped = true

        let freshShion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { freshShion.stop() }
        freshShion.start()

        let relaunchedA = freshShion.talk("talk-a")
        XCTAssertFalse(relaunchedA === reopenedA)
        XCTAssertEqual(relaunchedA.draft.files.count, 1)
        let relaunchedFile = try XCTUnwrap(relaunchedA.draft.files.first)
        XCTAssertEqual(relaunchedFile.id, reopenedFile.id)
        XCTAssertEqual(relaunchedFile.recording, reopenedFile.recording)
        XCTAssertNotNil(freshShion.local(relaunchedFile))

        // Staging recordingsFolder must no longer contain the attached .m4a or .json
        XCTAssertTrue(Recording.all(in: recordingsDir).isEmpty)
        XCTAssertTrue(
            ((try? FileManager.default.contentsOfDirectory(atPath: recordingsDir.path)) ?? []).isEmpty,
            "Staging recordingsFolder must be completely cleaned up after persisted attach"
        )
    }

    // MARK: - 8. Regression: Rapid Double-Toggle Before Status Update Keeps >= 1 Channel On & Reconciles Permission Denial

    func testRapidDoubleToggleBeforeTracksUpdateKeepsOneChannelOnAndReconcilesPermissionDenial() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-double-toggle-\(UUID().uuidString)")
        let recordingsDir = tempRoot.appending(path: "recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.doubletoggle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let closeBarrier = PickupCloseBarrier()
        defer { closeBarrier.release() }
        let studio = LiveToneStudio(closeBarrier: closeBarrier)
        let recorder = Recorder { studio.make($0) }
        let coordinator = ShionRecordingCoordinator(
            recorder: recorder,
            recordingsFolder: recordingsDir,
            defaults: defaults
        )
        defer {
            closeBarrier.release()
            Task { @MainActor in
                _ = await recorder.stop()
            }
        }
        coordinator.hasAcknowledgedConsent = true

        // 1) Start with [.microphone, .computer]
        await coordinator.startRecordingNow()
        try await waitUntil(description: "Recorder starts with both microphone and computer tracks active") {
            coordinator.isRecording
                && recorder.tracks[.microphone]?.isOn == true
                && recorder.tracks[.computer]?.isOn == true
        }
        XCTAssertEqual(coordinator.desiredActiveSources, [.microphone, .computer])
        XCTAssertEqual(coordinator.preferredSources, [.microphone, .computer])

        // 2) Delay recorder status updates during turn(.microphone, on: false) via closeBarrier,
        //    then call toggleSource(.microphone) and immediately toggleSource(.computer) before tracks update!
        closeBarrier.arm()
        let toggleMicTask = Task { @MainActor in
            await coordinator.toggleSource(.microphone)
        }
        try await waitUntil(description: "toggleSource(.microphone) updates desiredActiveSources synchronously and pauses in close()") {
            !coordinator.isSourceActive(.microphone) && closeBarrier.enteredCount >= 1
        }
        // recorder.tracks has NOT updated yet — both tracks still report isOn == true
        XCTAssertEqual(recorder.tracks[.microphone]?.isOn, true)
        XCTAssertEqual(recorder.tracks[.computer]?.isOn, true)

        // Immediately toggle .computer before status updates arrive: must be rejected so >= 1 channel stays on!
        await coordinator.toggleSource(.computer)
        XCTAssertEqual(coordinator.desiredActiveSources, [.computer])
        XCTAssertEqual(coordinator.preferredSources, [.computer])
        XCTAssertEqual(coordinator.preferredSources.count, 1)
        XCTAssertFalse(coordinator.isSourceActive(.microphone))
        XCTAssertTrue(coordinator.isSourceActive(.computer))

        closeBarrier.release()
        await toggleMicTask.value

        try await waitUntil(description: "Recorder tracks settle with microphone off and computer still on") {
            recorder.tracks[.microphone]?.isOn == false
                && recorder.tracks[.computer]?.isOn == true
        }
        XCTAssertEqual(coordinator.desiredActiveSources, [.computer])
        XCTAssertEqual(coordinator.preferredSources, [.computer])

        // 3) Permission-denied channel disable must reconcile desiredActiveSources back to [.computer]
        studio.enqueueRefusal(RecorderProblem.microphoneDenied, for: .microphone)
        await coordinator.toggleSource(.microphone)

        try await waitUntil(description: "OS permission denial turns microphone off and reconciles desiredActiveSources") {
            recorder.tracks[.microphone]?.isOn == false
                && recorder.tracks[.microphone]?.problem?.code == RecorderProblem.microphoneDenied.rawValue
                && coordinator.desiredActiveSources == [.computer]
        }
        XCTAssertFalse(coordinator.isSourceActive(.microphone))
        XCTAssertTrue(coordinator.isSourceActive(.computer))

        // Because .microphone was disabled by permission denial, attempting to turn off .computer must still be rejected!
        await coordinator.toggleSource(.computer)
        XCTAssertEqual(coordinator.desiredActiveSources, [.computer])
        XCTAssertEqual(recorder.tracks[.computer]?.isOn, true)

        _ = await recorder.stop()
    }

    // MARK: - 9. Regression: Transcript Refresh Failure Keeps Existing Segments Visible Alongside Error & Retry Action

    func testTranscriptRefreshFailureKeepsExistingSegmentsVisibleAlongsideErrorAndRetrySucceeds() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-transcript-refresh-retry-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let (initialView12, puts12) = try parseSessionFixture(jsonlNamed: "12-recording.jsonl")
        let transcript12 = try loadTranscriptFixture(named: "12-recording.transcript.json")
        XCTAssertEqual(puts12.count, 3)
        XCTAssertEqual(transcript12.segments.count, 4)

        let partialRound1Transcript = Transcript(
            fileId: transcript12.fileId,
            transcript: TranscriptStatus(state: .running, untilMs: 40_000),
            segments: [transcript12.segments[0]]
        )
        let refreshFailureProblem = Problem(.connectionLost)
        let expectedErrorText = refreshFailureProblem.localizedDescription(in: .zhHans)

        let server = TranscriptFixtureFakeServer()
        await server.seedSession(initialView12)
        await server.seedTranscript(partialRound1Transcript, for: transcript12.fileId)

        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online with seeded S12 session") {
            shion.link == .online && shion.talks.contains(where: { $0.id == "S12" })
        }

        let talk = shion.talk("S12")
        shion.show(talk, in: .main)

        let rootView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionTranscriptTimeZone, TimeZone(secondsFromGMT: 0)!)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (window, _) = try await makeMountedWindow(
            rootView: rootView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            window.orderOut(nil)
            window.close()
        }

        // Round 1: Put 1 advances untilMs to 40_000 -> expand drawer and load 1 partial segment
        await server.applyPut(session: "S12", item: puts12[0])
        try await waitUntil(description: "Transcript toggle button appears once running untilMs reaches 40s") {
            self.windowFrame(for: "shion.talk.transcriptToggle.Q.0", in: window) != nil
        }

        let clickedExpand = try await clickRealControl(
            identifiedBy: "shion.talk.transcriptToggle.Q.0",
            in: window
        )
        XCTAssertTrue(clickedExpand, "Expected clickable 'shion.talk.transcriptToggle.Q.0' button")

        try await waitUntil(description: "Round 1 renders first partial segment without error") {
            self.windowFrame(for: "shion.talk.transcriptDrawer.Q.0", in: window) != nil
                && self.windowContainsText("这次要交一份报告。", in: window)
                && self.windowFrame(for: "shion.talk.transcriptRetry.Q.0", in: window) == nil
        }
        XCTAssertFalse(windowContainsText("下周三交报告。", in: window))

        // Round 2: Seed full transcript behind 1 queued error, then advance untilMs to 186_000 (Put 2)
        await server.seedTranscript(transcript12, for: transcript12.fileId)
        await server.enqueueNextTranscriptError(.unreachable(refreshFailureProblem), for: transcript12.fileId)
        await server.applyPut(session: "S12", item: puts12[1])

        // Both the Round-1 segment AND the inline refresh failure + retry button must be visible simultaneously!
        try await waitUntil(description: "Round 2 failure keeps Round-1 segment visible AND renders inline error + retry button") {
            self.windowContainsText("这次要交一份报告。", in: window)
                && self.windowContainsText(expectedErrorText, in: window)
                && self.windowFrame(for: "shion.talk.transcriptProblem.Q.0", in: window) != nil
                && self.windowFrame(for: "shion.talk.transcriptRetry.Q.0", in: window) != nil
        }
        XCTAssertFalse(windowContainsText("下周三交报告。", in: window))

        // Round 3: Clicking retry fetches the full 4-segment transcript and clears the error row
        let clickedRetry = try await clickRealControl(
            identifiedBy: "shion.talk.transcriptRetry.Q.0",
            in: window
        )
        XCTAssertTrue(clickedRetry, "Expected clickable 'shion.talk.transcriptRetry.Q.0' button")

        try await waitUntil(description: "Round 3 retry loads all 4 segments and clears inline error + retry button") {
            self.windowContainsText("这次要交一份报告。", in: window)
                && self.windowContainsText("什么时候截止？", in: window)
                && self.windowContainsText("下周三交报告。", in: window)
                && self.windowContainsText("知道了。", in: window)
                && self.windowFrame(for: "shion.talk.transcriptProblem.Q.0", in: window) == nil
                && self.windowFrame(for: "shion.talk.transcriptRetry.Q.0", in: window) == nil
        }

        let requests = await server.transcriptRequests
        XCTAssertEqual(requests.count, 3)
    }

    // MARK: - 10. Regression: Draft Recording Chip Remove Requires Confirmation in Composer & QuickAsk While Regular File Detaches Immediately

    func testDraftRecordingChipRemoveRequiresConfirmationInComposerAndQuickAsk() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-draft-chip-confirm-\(UUID().uuidString)")
        let shelfDir = tempRoot.appending(path: "shelf")
        let sampleAudioURL = tempRoot.appending(path: "sample-rec.m4a")
        try FileManager.default.createDirectory(at: shelfDir, withIntermediateDirectories: true)
        try Data((0..<2048).map { UInt8(($0 * 13 + 7) & 0xFF) }).write(to: sampleAudioURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let server = TranscriptFixtureFakeServer()
        let shion = makePairedShion(server: server, shelfDir: shelfDir)
        defer { shion.stop() }
        shion.start()

        try await waitUntil(description: "Paired Shion online for draft recording chip discard confirmation test") {
            shion.link == .online && !shion.models.isEmpty
        }

        // Part A: Main Workspace ComposerView
        let talk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        shion.show(talk, in: .main)

        let startedAt = Date(timeIntervalSince1970: 1_766_534_400)
        let recInfo = RecordingInfo(startedAt: startedAt, sources: [.microphone, .computer])
        let recProblem = await talk.attach(sampleAudioURL, name: "课堂录音.m4a", recording: recInfo)
        XCTAssertNil(recProblem)
        let noteProblem = await talk.attach(Data("参考提纲".utf8), name: "参考提纲.txt", mediaType: "text/plain")
        XCTAssertNil(noteProblem)
        XCTAssertEqual(talk.draft.files.count, 2)
        XCTAssertNotNil(talk.draft.files[0].recording)
        XCTAssertNil(talk.draft.files[1].recording)

        let workspaceView = ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (workspaceWindow, _) = try await makeMountedWindow(
            rootView: workspaceView,
            size: NSSize(width: 1080, height: 760),
            scheme: .light
        )
        defer {
            workspaceWindow.orderOut(nil)
            workspaceWindow.close()
        }

        try await waitUntil(description: "Composer mounts both recording chip and regular file chip") {
            self.windowFrame(for: "shion.desk.composer.removeAttachment.0", in: workspaceWindow) != nil
                && self.windowFrame(for: "shion.desk.composer.removeAttachment.1", in: workspaceWindow) != nil
        }

        // 1) Clicking ✕ on regular file (recording == nil) immediately detaches in 1 click without confirmation
        let clickedRemoveRegular = try await clickRealControl(
            identifiedBy: "shion.desk.composer.removeAttachment.1",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedRemoveRegular)
        try await waitUntil(description: "Regular file detaches immediately on single click") {
            talk.draft.files.count == 1
        }
        XCTAssertNil(windowFrame(for: "shion.desk.composer.discardRecording", in: workspaceWindow))

        // 2) Clicking ✕ once on draft recording (recording != nil) asks confirmation instead of deleting
        let clickedRemoveRecordingOnce = try await clickRealControl(
            identifiedBy: "shion.desk.composer.removeAttachment.0",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedRemoveRecordingOnce)
        try await waitUntil(description: "Composer shows inline recording discard confirmation instead of deleting") {
            self.windowFrame(for: "shion.desk.composer.discardRecording", in: workspaceWindow) != nil
                && self.windowFrame(for: "shion.desk.composer.discardRecording.cancel", in: workspaceWindow) != nil
                && self.windowFrame(for: "shion.desk.composer.discardRecording.confirm", in: workspaceWindow) != nil
                && self.windowContainsText("确定丢弃这段录音吗？丢弃后无法找回。", in: workspaceWindow)
        }
        XCTAssertEqual(talk.draft.files.count, 1, "Draft recording must NOT be deleted before confirmation")

        // 3) Clicking cancel keeps the recording attachment intact
        let clickedCancelComposerDiscard = try await clickRealControl(
            identifiedBy: "shion.desk.composer.discardRecording.cancel",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedCancelComposerDiscard)
        try await waitUntil(description: "Cancelling discard hides confirmation and preserves draft recording") {
            self.windowFrame(for: "shion.desk.composer.discardRecording", in: workspaceWindow) == nil
        }
        XCTAssertEqual(talk.draft.files.count, 1)

        // 4) Clicking ✕ again and then confirming removes the draft recording
        let clickedRemoveRecordingAgain = try await clickRealControl(
            identifiedBy: "shion.desk.composer.removeAttachment.0",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedRemoveRecordingAgain)
        try await waitUntil(description: "Composer discard confirmation reappears") {
            self.windowFrame(for: "shion.desk.composer.discardRecording.confirm", in: workspaceWindow) != nil
        }
        let clickedConfirmComposerDiscard = try await clickRealControl(
            identifiedBy: "shion.desk.composer.discardRecording.confirm",
            in: workspaceWindow
        )
        XCTAssertTrue(clickedConfirmComposerDiscard)
        try await waitUntil(description: "Confirming discard removes draft recording from talk.draft.files") {
            talk.draft.files.isEmpty
                && self.windowFrame(for: "shion.desk.composer.discardRecording", in: workspaceWindow) == nil
        }

        // Part B: QuickAskFloatingBarView (⌥Space floating panel content)
        let quickState = QuickAskState()
        let quickTalk = shion.quickTalk()
        shion.show(quickTalk, in: .quick)
        let quickAttachProblem = await quickTalk.attach(
            sampleAudioURL,
            name: "速问录音.m4a",
            recording: RecordingInfo(startedAt: startedAt, sources: [.microphone])
        )
        XCTAssertNil(quickAttachProblem)
        XCTAssertEqual(quickTalk.draft.files.count, 1)

        let quickView = QuickAskFloatingBarView(shion: shion, state: quickState)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)

        let (quickWindow, _) = try await makeMountedWindow(
            rootView: quickView,
            size: NSSize(width: 628, height: 220),
            scheme: .light
        )
        defer {
            quickWindow.orderOut(nil)
            quickWindow.close()
        }

        try await waitUntil(description: "QuickAsk bar mounts draft recording chip") {
            self.windowFrame(for: "shion.quick.removeAttachment.0", in: quickWindow) != nil
        }

        let clickedQuickRemoveOnce = try await clickRealControl(
            identifiedBy: "shion.quick.removeAttachment.0",
            in: quickWindow
        )
        XCTAssertTrue(clickedQuickRemoveOnce)
        try await waitUntil(description: "QuickAsk shows inline recording discard confirmation instead of deleting") {
            self.windowFrame(for: "shion.quick.discardRecording", in: quickWindow) != nil
                && self.windowFrame(for: "shion.quick.discardRecording.cancel", in: quickWindow) != nil
                && self.windowFrame(for: "shion.quick.discardRecording.confirm", in: quickWindow) != nil
                && self.windowContainsText("确定丢弃这段录音吗？丢弃后无法找回。", in: quickWindow)
        }
        XCTAssertEqual(quickTalk.draft.files.count, 1, "QuickAsk draft recording must NOT be deleted on first click")

        let clickedQuickCancel = try await clickRealControl(
            identifiedBy: "shion.quick.discardRecording.cancel",
            in: quickWindow
        )
        XCTAssertTrue(clickedQuickCancel)
        try await waitUntil(description: "Cancelling QuickAsk discard keeps recording in quickTalk.draft.files") {
            self.windowFrame(for: "shion.quick.discardRecording", in: quickWindow) == nil
        }
        XCTAssertEqual(quickTalk.draft.files.count, 1)

        let clickedQuickRemoveAgain = try await clickRealControl(
            identifiedBy: "shion.quick.removeAttachment.0",
            in: quickWindow
        )
        XCTAssertTrue(clickedQuickRemoveAgain)
        try await waitUntil(description: "QuickAsk discard confirm button reappears") {
            self.windowFrame(for: "shion.quick.discardRecording.confirm", in: quickWindow) != nil
        }
        let clickedQuickConfirm = try await clickRealControl(
            identifiedBy: "shion.quick.discardRecording.confirm",
            in: quickWindow
        )
        XCTAssertTrue(clickedQuickConfirm)
        try await waitUntil(description: "Confirming QuickAsk discard removes draft recording") {
            quickTalk.draft.files.isEmpty
                && self.windowFrame(for: "shion.quick.discardRecording", in: quickWindow) == nil
        }
    }

    // MARK: - 11. Regression: Track.silent >= 15 ("没有声音") Hint in Workspace Banner & Menu Bar Popover

    func testSilentChannelHintRendersAtFifteenSecondsInWorkspaceBannerAndMenuBarPopover() async throws {
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        ShionLocaleManager.shared.selectedLanguage = .zhHans
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "shion-m3-silent-hint-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "org.shion.reborn.m3.silenthint.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let posingRecorder = Recorder.posing(
            seconds: 22,
            tracks: [
                .microphone: Recorder.Track(isOn: true, silent: 15, problem: nil),
                .computer: Recorder.Track(isOn: true, silent: 14, problem: nil)
            ],
            levels: [.microphone: 0.0, .computer: 0.35]
        )
        let coordinator = ShionRecordingCoordinator(
            recorder: posingRecorder,
            recordingsFolder: tempRoot,
            defaults: defaults
        )

        XCTAssertEqual(coordinator.silentSeconds(for: .microphone), 15)
        XCTAssertTrue(coordinator.isSourceSilent(.microphone))
        XCTAssertEqual(coordinator.silentSeconds(for: .computer), 14)
        XCTAssertFalse(coordinator.isSourceSilent(.computer))

        let bannerView = RecordingWorkspaceBannerView(coordinator: coordinator)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)
        let (bannerWindow, _) = try await makeMountedWindow(
            rootView: bannerView,
            size: NSSize(width: 720, height: 180),
            scheme: .light
        )
        defer {
            bannerWindow.orderOut(nil)
            bannerWindow.close()
        }

        try await waitUntil(description: "Workspace recording banner shows 没有声音 on >=15s silent microphone only") {
            self.windowFrame(for: "shion.record.toggle.microphone.noSound", in: bannerWindow) != nil
                && self.windowFrame(for: "shion.record.toggle.computer.noSound", in: bannerWindow) == nil
                && self.windowContainsText("没有声音", in: bannerWindow)
        }

        let popoverView = RecordingControlPopoverView(coordinator: coordinator)
            .environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans)
            .environment(\.locale, ShionLanguage.zhHans.locale)
            .environment(\.colorScheme, .light)
        let (popoverWindow, _) = try await makeMountedWindow(
            rootView: popoverView,
            size: NSSize(width: 420, height: 320),
            scheme: .light
        )
        defer {
            popoverWindow.orderOut(nil)
            popoverWindow.close()
        }

        try await waitUntil(description: "Menubar recording popover shows 没有声音 on >=15s silent microphone only") {
            self.windowFrame(for: "shion.record.toggle.microphone.noSound", in: popoverWindow) != nil
                && self.windowFrame(for: "shion.record.toggle.computer.noSound", in: popoverWindow) == nil
                && self.windowContainsText("没有声音", in: popoverWindow)
        }
    }
}
#endif
