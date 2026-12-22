#if os(macOS)
import AppKit
import SwiftUI
import XCTest
import ShionProtocol
@testable import ShionKit
@testable import ShionUI

@MainActor
final class NativeWindowTests: XCTestCase {
    // Exercise AppKit controls that ImageRenderer cannot render, without
    // requesting accessibility or screen-capture access on the build host.
    private func testHost<V: View>(_ root: V, size: CGSize, name: String) async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root.environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans).environment(\.colorScheme, .light))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(firstEditor(host), "Missing native input in \(name)")
        XCTAssertGreaterThan(editor.enclosingScrollView?.frame.width ?? 0, 130)
        XCTAssertLessThanOrEqual(editor.enclosingScrollView?.frame.height ?? .infinity, 160)
        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"], !dir.isEmpty {
            let path = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: path.appendingPathComponent(name + ".png"))
        }
        // No real input devices or online connections required.
        window.makeFirstResponder(editor)
        editor.insertText("那第二种呢？", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.string.hasPrefix("那第二种呢？"))
    }

    private func firstEditor(_ root: NSView) -> NSTextView? {
        if let editor = root as? NSTextView, editor.isEditable, editor.enclosingScrollView != nil { return editor }
        for child in root.subviews {
            if let editor = firstEditor(child) { return editor }
        }
        return nil
    }

    private func windowCapture<V: View>(_ root: V, size: NSSize, name: String, scheme: ColorScheme = .light,
                                        inspect: (NSView) async throws -> Void) async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: root.environment(\.shionLanguage, .zhHans)
            .environment(\.shionLanguageOverride, .zhHans).environment(\.colorScheme, scheme))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(260))
        host.layoutSubtreeIfNeeded()
        try await inspect(host)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if name.hasPrefix("47-settings-") || name.hasPrefix("48-settings-") {
            checkAddressPanel(bitmap)
        }
        if name.hasPrefix("graph-chat-") {
            // A standalone capture must include the paper behind the text,
            // even when a viewer uses a dark canvas for transparent PNGs.
            let paper = try XCTUnwrap(bitmap.colorAt(x: 8, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(paper.alphaComponent, 0.95, name)
            if scheme == .dark { XCTAssertLessThan(paper.redComponent, 0.25, name) }
            else { XCTAssertGreaterThan(paper.redComponent, 0.85, name) }
        }
        if name.hasPrefix("collection-") {
            // Search and filters must remain at the top even with no rows. The
            // original bug rendered the upper third as a completely empty area.
            let cg = try XCTUnwrap(bitmap.cgImage)
            let h = Int(100 * CGFloat(cg.height) / size.height)
            let strip = try XCTUnwrap(cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: h)))
            var bytes = [UInt8](repeating: 255, count: cg.width * h)
            let darkPixels = bytes.withUnsafeMutableBytes { raw -> Int in
                guard let context = CGContext(data: raw.baseAddress, width: cg.width, height: h, bitsPerComponent: 8,
                                              bytesPerRow: cg.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
                context.draw(strip, in: CGRect(x: 0, y: 0, width: cg.width, height: h))
                return raw.filter { $0 < 150 }.count
            }
            XCTAssertGreaterThan(darkPixels, 100, "Missing top toolbar in " + name)
        }
        if let dir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"], !dir.isEmpty {
            let path = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: path.appendingPathComponent(name + ".png"))
        }
    }

    // SwiftUI's offscreen hosting view can expose an empty accessibility tree.
    // Check the rendered leading half of the grouped form, where the blue URL
    // appeared, and require visible text so a blank capture can't pass.
    private func checkAddressPanel(_ bitmap: NSBitmapImageRep) {
        let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
        var ink = 0, blue = 0
        for y in stride(from: h / 4, to: h * 3 / 4, by: 2) {
            for x in stride(from: w / 20, to: w / 2, by: 2) {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      pixel.alphaComponent > 0.8 else { continue }
                if max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.55 { ink += 1 }
                if pixel.blueComponent > 0.7 && pixel.blueComponent - pixel.redComponent > 0.45 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(ink, 100)
        XCTAssertLessThan(blue, 10, "A blue hyperlink is rendered in the settings label column")
    }

    func testConnectionSettingsSeparateThePromptFromTheSavedAddress() async throws {
        let address = "https://lab.invalid:8443"
        let config = ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: address)))
        for saved in [false, true] {
            let store = ShionStore(endpointConfig: saved ? config : nil, keychainStore: .inMemory())
            let name = saved ? "48-settings-saved" : "47-settings-empty"
            try await windowCapture(ConnectionSettingsView(store: store), size: CGSize(width: 540, height: 760),
                                    name: name) { _ in
                XCTAssertEqual(store.endpointConfig?.baseURL, saved ? config.baseURL : nil)
            }
        }
    }

    func testLibraryAndInsightsKeepTheirHeadersWithAndWithoutResults() async throws {
        let empty = ShionStore(keychainStore: .inMemory())
        let loaded = ShionStore.previewStore(language: .zhHans)
        let viewport = NSSize(width: 845, height: 696)
        for (index, store) in [empty, loaded, loaded].enumerated() {
            let query = index == 2 ? "No such item" : ""
            let label = ["empty", "loaded", "no-matches"][index]
            try await windowCapture(LibraryWorkspaceView(store: store, search: query), size: viewport,
                                    name: "collection-library-" + label) { _ in }
            try await windowCapture(InsightsWorkspaceView(store: store, search: query), size: viewport,
                                    name: "collection-insights-" + label) { _ in }
        }
    }

    func testProviderPickerUsesTheSelectedModelsEffortRange() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let draft = store.composerDraft(for: store.selectedThread)
        let opus = try XCTUnwrap(store.availableModels.first { $0.modelIdentifier == "claude-opus-5-5" })
        XCTAssertTrue(opus.matchesModelSearch("反重力 Opus", language: .zhHans))
        XCTAssertTrue(opus.matchesModelSearch("claude ACP", language: .en))
        XCTAssertFalse(opus.matchesModelSearch("gemini ACP", language: .ja))
        draft.chooseModel(opus.slotId)
        draft.setThinking("high", for: opus.slotId)
        XCTAssertEqual(store.status(for: draft.primaryModel)?.efforts, ["low", "medium", "high"])
        try await windowCapture(ModelChooser(store: store, draft: draft), size: CGSize(width: 384, height: 520),
                                name: "42-models") { _ in }
        let other = try XCTUnwrap(store.availableModels.first { $0.providerId == "google" })
        draft.compareSelection = [opus.slotId, other.slotId]
        draft.showCompareBar = true
        draft.setThinking("low", for: other.slotId)
        try await windowCapture(ModelChooser(store: store, draft: draft, comparison: true), size: CGSize(width: 384, height: 520),
                                name: "43-compare-models") { _ in }
    }

    func testObjectGraphFromPaperAndDiscussion() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let file = ShionObjectGraph.ID.file("file-pdf-1")
        let branch = ShionObjectGraph.ID.discussion("thr-study", "main")
        for (root, width) in [(file, CGFloat(815)), (branch, CGFloat(620))] {
            try await windowCapture(ObjectGraphView(store: store, root: root),
                                    size: CGSize(width: width, height: 630),
                                    name: "graph-\(Int(width))") { view in
                XCTAssertGreaterThan(view.bounds.height, 400)
                XCTAssertTrue(store.emittedEnvelopes.isEmpty)
            }
        }
    }

    private actor RelationDemo: ShionHTTPExecuting {
        let snapshot: Data
        let details: [String: Data]
        private(set) var reads = Set<String>()
        init(snapshot: GraphRelationSnapshot, details: [GraphRelationDetail]) throws {
            self.snapshot = try JSONEncoder().encode(snapshot)
            self.details = Dictionary(uniqueKeysWithValues: try details.map {
                ($0.record.relationId, try JSONEncoder().encode($0))
            })
        }

        init(snapshot: GraphRelationSnapshot, changes: [GraphChangeDetail]) throws {
            self.snapshot = try JSONEncoder().encode(snapshot)
            self.details = Dictionary(uniqueKeysWithValues: try changes.map {
                ($0.change.changeId, try JSONEncoder().encode($0))
            })
        }

        func execute(_ request: URLRequest, bodyData: Data?) async throws -> (Data, HTTPURLResponse) {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(bodyData)
            reads.insert(url.lastPathComponent)
            let data = url.lastPathComponent == "relations" ? snapshot : try XCTUnwrap(details[url.lastPathComponent])
            return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    func testRelationReviewWindows() async throws {
        struct Fixture: Decodable {
            let files: [LibraryFileItem]
            let snapshot: GraphRelationSnapshot
            let details: [GraphRelationDetail]
        }
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = tests.appendingPathComponent("ShionProtocolTests/Fixtures/graph-review.json")
        let sample = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let http = try RelationDemo(snapshot: sample.snapshot, details: sample.details)
        let store = ShionStore(endpointConfig: .init(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org"))),
                               keychainStore: .inMemory(), httpExecutor: http)
        let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                           modelCatalog: ModelCatalog(models: [], staleSources: []))
        store.applyBootstrap(.init(relationReview: true, welcome: welcome, threads: [], insights: [], libraryFiles: sample.files,
                                   audits: [], cards: [], watches: [], extensionPanels: []))
        let file = ShionObjectGraph.ID.file("lib_graph_november")
        store.graphRoot = file
        await store.reloadGraphRelations()
        try await windowCapture(ObjectGraphView(store: store, root: file),
                                size: CGSize(width: 780, height: 760), name: "graph-candidates") { _ in
            XCTAssertEqual(store.graphRelations?.records.filter { $0.state == .pending }.count, 3)
        }
        for row in sample.snapshot.records where row.line == 3 || row.line == 4 {
            let selection = GraphReviewSelection(recordID: row.relationId, fileID: row.fileId)
            try await windowCapture(GraphReviewDesk(store: store, selection: selection),
                                    size: CGSize(width: 535, height: 675), name: "graph-review-\(row.line)") { _ in
                let reads = await http.reads
                XCTAssertTrue(reads.contains(row.relationId))
            }
        }
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    func testChatGraphProposalWindows() async throws {
        struct Fixture: Decodable {
            let files: [LibraryFileItem]
            let threads: [ThreadSummary]
            let snapshot: GraphRelationSnapshot
            let details: [GraphChangeDetail]
        }
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = tests.appendingPathComponent("ShionProtocolTests/Fixtures/graph-maintenance.json")
        let sample = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let http = try RelationDemo(snapshot: sample.snapshot, changes: sample.details)
        let store = ShionStore(endpointConfig: .init(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org"))),
                               keychainStore: .inMemory(), httpExecutor: http)
        let welcome = ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 0,
                                           modelCatalog: ModelCatalog(models: [], staleSources: []))
        store.applyBootstrap(.init(relationReview: true, welcome: welcome, threads: sample.threads, insights: [],
                                   libraryFiles: sample.files, audits: [], cards: [], watches: [], extensionPanels: []))
        let first = try XCTUnwrap(sample.threads.first)
        let root = ShionObjectGraph.ID.discussion(first.threadId, first.activeBranchId)
        store.graphRoot = root
        await store.reloadGraphRelations()
        try await windowCapture(ObjectGraphView(store: store, root: root),
                                size: CGSize(width: 780, height: 760), name: "graph-chat-proposals") { _ in
            XCTAssertEqual(store.graphRelations?.maintenance?.changes.count, 4)
        }
        for item in sample.details {
            let change = item.change
            let selection = GraphReviewSelection(recordID: nil, fileID: nil, changeID: change.changeId)
            for scheme in [ColorScheme.light, .dark] {
                let suffix = scheme == .dark ? "-dark" : ""
                try await windowCapture(GraphReviewDesk(store: store, selection: selection),
                                        size: CGSize(width: 535, height: 506),
                                        name: "graph-chat-\(change.action.rawValue)" + suffix, scheme: scheme) { _ in
                    let reads = await http.reads
                    XCTAssertTrue(reads.contains(change.changeId))
                }
            }
        }
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }

    func testMultipleComponentsBetweenPublicParagraphs() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let thread = try XCTUnwrap(store.selectedThread)
        let key = ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId)
        let timeline = ShionUIBlock(blockId: "dates", kind: .timeline, title: "后测日期", anchorLabel: "结课", anchorTime: "4 月 8 日",
            timelineItems: [
                .init(itemId: "0", timestampLabel: "4 月 15 日", title: "一周后", subtitle: "第一场后测，记录出席情况。"),
                .init(itemId: "1", timestampLabel: "4 月 22 日", title: "两周后", subtitle: "第二场使用相同的教室。")
            ])
        let table = ShionUIBlock(blockId: "rooms", kind: .dataTable, title: "教室容量",
            dataTable: .init(columns: ["教室", "座位", "容纳 52 人"], rows: [["东馆 201","40","缺 12 座"], ["西馆 305","60","余 8 座"]]))
        let prose = ["两次后测相隔一周，分别安排在结课后第 7 天和第 14 天。",
                     "再看场地。52 名参加者需要同时入座，两间教室中只有一间够用。", "建议两次都订 **西馆 305**，还可以留出 8 个座位。"]
        let parts: [ThreadAnswerPart] = [.text(prose[0]), .block(timeline), .text(prose[1]), .block(table), .text(prose[2])]
        let now = ShionTimestamp.nowString()
        store.turnsByBranch[key] = ShionStore.buildTurnsFromHistoryEntries([
            ThreadHistoryEntry(entryId: "ask", role: .user, content: "4 月 8 日结课，帮我安排两次后测和教室。", createdAt: now),
            ThreadHistoryEntry(entryId: "answer", role: .assistant, content: prose.joined(separator: "\n\n"),
                answerParts: parts, modelId: ModelSlotId(rawValue: "pi/google/gemini-4-neon"), createdAt: now)
        ], threadId: thread.threadId, branchId: thread.activeBranchId)
        let answer = try XCTUnwrap(store.turnsByBranch[key]?.first?.orderedResponses.first)
        XCTAssertEqual(answer.orderedContent.map(\.id), ["text/", "block/dates", "text/dates", "block/rooms", "text/rooms"])
        try await windowCapture(ShionRootWorkspaceView(store: store), size: CGSize(width: 1050, height: 800),
                                name: "44-inline") { _ in }
        store.resumeQuickAsk(thread.location)
        try await windowCapture(QuickAskFloatingView(store: store).background(Color.white),
                                size: CGSize(width: 628, height: 530), name: "45-inline-quick") { _ in }
        store.composerDraft(for: thread).preview = AnswerSelection(entryId: "answer", blockId: table.blockId, itemId: "1")
        try await windowCapture(ShionRootWorkspaceView(store: store), size: CGSize(width: 1050, height: 842),
                                name: "46-inline-selected") { _ in }
    }

    func testInteractiveReplyInWorkspaceAndQuickAsk() async throws {
        let store = ShionStore.previewStore(language: .zhHans, interactive: true)
        let thread = try XCTUnwrap(store.selectedThread)
        let turn = try XCTUnwrap(store.turns(for: thread.threadId, branchId: thread.activeBranchId).first)
        let response = try XCTUnwrap(turn.orderedResponses.first)
        let parts = response.orderedContent
        guard parts.count == 3, case let .interactive(view, _) = parts[1] else { return XCTFail("No interactive surface") }
        let key = ShionInteractiveEdits.Key(
            branch: ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId),
            turn: view.viewId, model: response.modelId, after: "", index: 0, program: view.source)
        try await windowCapture(ShionRootWorkspaceView(store: store),
                                size: CGSize(width: 1050, height: 860), name: "49-openui-table") { _ in }
        store.interactiveEdits[key] = #"{"$n":63,"$show":"柱状图"}"#
        try await windowCapture(ShionRootWorkspaceView(store: store),
                                size: CGSize(width: 1050, height: 860), name: "50-openui-chart") { _ in }
        store.resumeQuickAsk(thread.location)
        try await windowCapture(QuickAskFloatingView(store: store).background(Color.white),
                                size: CGSize(width: 628, height: 594), name: "51-openui-quick") { _ in }
    }

    func testExpandedToolCallsUseOneLeadingColumn() async throws {
        let calls = [ShionToolActivity(id: "1", toolName: "shion_lookup_fact", isRunning: false),
                     ShionToolActivity(id: "2", toolName: "shion_search_memory_and_library", isRunning: false),
                     ShionToolActivity(id: "3", toolName: "shion_read_context", isRunning: true)]
        for width in [CGFloat(744), 232] {
            let view = AnswerToolCalls(activities: calls, expanded: true)
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
            try await windowCapture(view, size: CGSize(width: width, height: 148),
                                    name: "tools-\(Int(width))") { _ in }
        }
    }

    func testMainEditorDoesNotPaintHintUnderPinyin() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let root = ShionRootWorkspaceView(store: store)
        try await windowCapture(root, size: CGSize(width: 1040, height: 690), name: "41-main-pinyin") { host in
            let editor = try XCTUnwrap(self.firstEditor(host) as? MacMessageInput.Editor)
            host.window?.makeFirstResponder(editor)
            XCTAssertTrue(editor.showsHint)
            editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertFalse(editor.showsHint)
            XCTAssertEqual(editor.string, "a")
            XCTAssertTrue(store.emittedEnvelopes.isEmpty)
        }
    }

    func testAppKitWorkspaceAndFloatingEditor() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 1050, height: 735), name: "25-live-workspace")
        XCTAssertTrue(store.composerDraft(for: store.selectedThread).promptText.contains("那第二种呢"))
        store.readBesideConversation("file-pdf-1", location: store.selectedThread?.location)
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 1090, height: 735), name: "26-live-reader")
        store.endReading()
        store.sidebarOpen = false
        try await testHost(ShionRootWorkspaceView(store: store), size: CGSize(width: 825, height: 630), name: "28-live-collapsed")
        store.activeScratchThreadId = nil
        try await testHost(QuickAskFloatingView(store: store, onClosePanel: {}), size: CGSize(width: 628, height: 74), name: "27-live-quick")
        XCTAssertTrue(store.quickDraft.promptText.contains("那第二种呢"))
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }
}
#endif
