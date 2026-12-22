import Foundation
import XCTest
import OpenUI
import OpenUIIntelligentUI
import OpenUILang
import ShionProtocol
@testable import ShionKit
@testable import ShionUI

final class InteractiveReplyTests: XCTestCase {
    private let start = "```shion-ui\n"
    private let end = "\n```"
    private let code = #"root = Col([Text("你好")])"#

    func testOnlyCompleteFencesUnlockAndStablePositionsSurviveLaterDeltas() {
        let lead = "授業 🗓️\n"
        let content = lead + start + code + end
        let first = InteractiveSection.split(content, streaming: true)
        XCTAssertEqual(first.map(\.content), [.prose(lead), .waiting])
        for tail in ["\n", "\n文", "\n文章の続き"] {
            let update = InteractiveSection.split(content + tail, streaming: true)
            XCTAssertEqual(update[1].id, first[1].id)
            XCTAssertEqual(update[1].content, .program(code))
        }
        let two = InteractiveSection.split(content + "\n次\n" + start + code + end, streaming: false)
        XCTAssertEqual(two.map(\.id), [0,1,2,3])
        XCTAssertEqual(two.map(\.content), [.prose(lead), .program(code), .prose("次\n"), .program(code)])
        let windows = (start + code + end).replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(InteractiveSection.split(windows, streaming: false).first?.content, .program(code))
    }

    func testExamplesAndIncompleteProgramsNeverRun() {
        let block = start + code + end
        for quoted in ["````markdown\n" + block + "\n````", "~~~\n" + block + "\n~~~",
                       "    " + block, "> " + block, block.replacingOccurrences(of: "shion-ui", with: "swift")] {
            XCTAssertEqual(InteractiveSection.split(quoted, streaming: false).map(\.content), [.prose(quoted)])
        }
        XCTAssertEqual(InteractiveSection.split(start + code, streaming: false).first?.content, .fallback(code))
        XCTAssertEqual(InteractiveSection.split(block, streaming: false, interrupted: true).first?.content, .fallback(code))
        let long = String(repeating: "大", count: 6_000)
        XCTAssertEqual(InteractiveSection.split(start + long + end, streaming: false).first?.content, .fallback(long))
        let many = Array(repeating: block, count: 5).joined(separator: "\n")
        XCTAssertEqual(InteractiveSection.split(many, streaming: false).last?.content, .fallback(code))
    }

    @MainActor
    func testAutomaticPreviewWorksWithoutAFormatReceiptAndUsesLocalBindings() throws {
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        for lang in ShionLanguage.concreteCases {
            let store = ShionStore.previewStore(language: lang, interactive: true)
            let turn = try XCTUnwrap(store.turns(for: "thr-interactive", branchId: "main").first)
            let response = try XCTUnwrap(turn.orderedResponses.first)
            XCTAssertTrue(turn.contextAttachments.isEmpty)
            XCTAssertNil(ShionInteractiveReply.scope(for: turn, model: response.modelId))
            let sections = response.orderedContent
            guard sections.count == 3, case let .interactive(view, _) = sections[1] else {
                return XCTFail("Missing interactive content")
            }
            let source = view.source
            let parsed = parser.parse(LangText(source))
            XCTAssertTrue(InteractiveSection.accepts(source, library: parser), "\(parsed.meta.errors)")
            var state = Store()
            state.initialize(defaults: parsed.stateDeclarations, persisted: .empty)
            func nodes(_ state: Store) throws -> [ElementNode] {
                let root = try XCTUnwrap(parsed.evaluateRoot(EvaluationContext(state: state.snapshot)))
                guard case let .array(list)? = root.props["children"]?.kind else { return [] }
                return list.items.compactMap { if case let .element(el) = $0.kind { return el }; return nil }
            }
            let initial = try nodes(state)
            XCTAssertEqual(initial.map(\.typeName), ["Slider", "SegmentedControl", "Table", "Text", "Button"])
            guard case let .binding(binding)? = initial.first?.props["value"]?.kind else {
                return XCTFail("Missing slider")
            }
            state.set(binding.target, parsed.setValue(binding, to: .number(63), EvaluationContext(state: state.snapshot)))
            state.set("$show", .string(lang == .zhHans ? "柱状图" : lang == .ja ? "棒グラフ" : "Bars"))
            let updated = try nodes(state)
            XCTAssertEqual(updated[2].typeName, "Chart")
            XCTAssertTrue(updated[3].props["text"]?.displayString.contains("66") == true)
        }
    }

    @MainActor
    func testOneTurnAttachmentIsConsumedAndDoesNotChangeTheQuestion() throws {
        let store = ShionStore.previewStore(language: .zhHans)
        let draft = store.quickDraft
        draft.promptText = "试着改变人数"
        let format = ShionInteractiveReply.attachment(language: .zhHans)
        draft.togglePill(format)
        XCTAssertTrue(draft.pills.contains(where: ShionInteractiveReply.matches))
        let turn = ShionConversationTurn(turnId: "t", threadId: "a", branchId: "main",
                                         userPrompt: draft.promptText, contextAttachments: draft.pills)
        XCTAssertNil(turn.contextAttachments.first?.contentText)
        XCTAssertEqual(ShionInteractiveReply.scope(for: turn, model: .auto), "t")
        draft.consume([format])
        XCTAssertEqual(draft.promptText, "试着改变人数")
        XCTAssertTrue(draft.pills.isEmpty)
        let next = ShionConversationTurn(turnId: "u", threadId: "a", branchId: "main", userPrompt: format.contentText)
        XCTAssertNil(ShionInteractiveReply.scope(for: next, model: .auto))
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        let examples = InteractiveSection.split(try XCTUnwrap(format.contentText), streaming: false)
        XCTAssertTrue(examples.contains { if case let .program(program) = $0.content {
            return InteractiveSection.accepts(program, library: parser)
        }; return false })
    }

    func testOnlyDeliveredLegacyFormatReceiptsEnableFences() {
        let format = ShionInteractiveReply.attachment(language: .zhHans)
        let model = ModelSlotId(rawValue: "pi/shion-mock/alpha")
        var turn = ShionConversationTurn(turnId: "history", threadId: "a", branchId: "main")
        func scope(_ state: ContextUseState, _ version: String) -> String? {
            let use = ContextUse(reference: ContextReference(source: ContextSource(
                kind: .snapshot, sourceId: format.sourceExtId + ":" + format.pillId), level: .excerpt),
                label: format.label, origin: .user, lifetime: .turn, reason: "snapshot", state: state,
                version: version, chars: 100, resolvable: false)
            turn.contextReceipts = [ContextReceipt(turnId: "live", modelId: model, provider: "mock",
                model: "Alpha", items: [use], calls: 1)]
            return ShionInteractiveReply.scope(for: turn, model: model)
        }
        XCTAssertEqual(scope(.sent, "1"), "live")
        XCTAssertNil(ShionInteractiveReply.scope(for: turn, model: .auto))
        XCTAssertNil(scope(.overBudget, "1"))
        XCTAssertNil(scope(.blocked, "1"))
        XCTAssertNil(scope(.sent, "native-v1"))
    }

    @MainActor
    func testValidationAndPrivateEditsStayScoped() throws {
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        for bad in ["root = Col([missing])", "root = Col([UnknownWidget()])", "root = Col([",
                    "root = Col([Text(data)])\ndata = @Query(\"noTool\", {}, {})"] {
            XCTAssertFalse(InteractiveSection.accepts(bad, library: parser))
        }
        let store = ShionStore.previewStore()
        func key(_ branch: String = "main", _ model: ModelSlotId = .auto, _ source: String = "a", _ index: Int = 1) -> ShionInteractiveEdits.Key {
            .init(branch: .init(threadId: "a", branchId: branch), turn: "t", model: model,
                  after: "", index: index, program: source)
        }
        store.interactiveEdits[key()] = #"{"$n":63}"#
        XCTAssertEqual(store.interactiveEdits[key()], #"{"$n":63}"#)
        XCTAssertNil(store.interactiveEdits[key("other")])
        XCTAssertNil(store.interactiveEdits[key("main", ModelSlotId(rawValue: "pi/shion-mock/beta"))])
        XCTAssertNil(store.interactiveEdits[key("main", .auto, "b")])
        XCTAssertNil(store.interactiveEdits[key("main", .auto, "a", 3)])
        store.interactiveEdits.clear()
        XCTAssertNil(store.interactiveEdits[key()])
    }

    func testStandaloneRegisteredComponentsDoNotNeedAColumnWrapper() throws {
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        for source in [
            #"root = Flashcard("京都", "Kyoto")"#,
            #"root = Svg([Circle(20, 20, 15, "chart1")], "0 0 40 40", "Circle")"#,
            #"root = Chart("bar", [{seat:"East",free:5}], "seat", ["free"])"#,
            #"root = Card([DatePicker($day, "Date")])"# + "\n" + #"$day = "2026-12-19""#
        ] {
            XCTAssertTrue(InteractiveSection.accepts(source, library: parser), source)
        }
    }

    func testAutomaticPhotosAcceptFixedAddressesAndRejectBindings() throws {
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        let fixed = #"Image("https://images.example.org/1.jpg?w=80","封面")"#
        let count = #"$n = 4"#
        let control = #"Slider($n,1,6,1,"人数","")"#
        func checked(_ image: String) -> Bool {
            InteractiveSection.accepts("root = Col([\(control), \(image)])\n" + count, library: parser)
        }
        XCTAssertTrue(checked(fixed))
        XCTAssertTrue(checked(#"Image("data:image/png;base64,QQ==","本地")"#))
        XCTAssertFalse(checked(#"Image("https://images.example.org/?q=" + $n,"封面")"#))
        XCTAssertFalse(checked(#"Image("file:///private.jpg","本地")"#))
        XCTAssertFalse(checked(#"Image("https://user:pw@images.example.org/p.jpg","封面")"#))
        XCTAssertFalse(checked("$n > 1 ? \(fixed) : Text(\"none\")"))
        XCTAssertFalse(checked(Array(repeating: fixed, count: 9).joined(separator: ",")))
        XCTAssertFalse(InteractiveSection.accepts("root = Col([])", library: parser))
    }

    @MainActor
    func testFollowUpOnlyAppendsToTheTargetDraft() throws {
        let store = ShionStore.previewStore(language: .zhHans, interactive: true)
        let thread = try XCTUnwrap(store.selectedThread)
        let main = store.composerDraft(for: thread)
        main.promptText = "已有的文字"
        store.quickDraft.promptText = "随手问"
        XCTAssertFalse(store.draftInteractiveFollowUp("\n  ", for: thread, quick: false))
        XCTAssertFalse(store.draftInteractiveFollowUp(String(repeating: "大", count: 1500), for: thread, quick: true))
        XCTAssertTrue(store.draftInteractiveFollowUp("  63 人呢？ ", for: thread, quick: false))
        XCTAssertEqual(main.promptText, "已有的文字\n63 人呢？")
        XCTAssertEqual(store.quickDraft.promptText, "随手问")
        XCTAssertTrue(store.draftInteractiveFollowUp("还有多少余座？", for: thread, quick: true))
        XCTAssertEqual(store.quickDraft.promptText, "随手问\n还有多少余座？")
        XCTAssertEqual(main.promptText, "已有的文字\n63 人呢？")
        XCTAssertTrue(store.emittedEnvelopes.isEmpty)
    }
}
