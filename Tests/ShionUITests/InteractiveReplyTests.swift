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
        let long = String(repeating: "大", count: 6_000)
        XCTAssertEqual(InteractiveSection.split(start + long + end, streaming: false).first?.content, .fallback(long))
        let many = Array(repeating: block, count: 5).joined(separator: "\n")
        XCTAssertEqual(InteractiveSection.split(many, streaming: false).last?.content, .fallback(code))
    }

    @MainActor
    func testPreviewRestoresTheFormatFromItsReceiptAndUsesLocalBindings() throws {
        let parser = try OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))
        for lang in ShionLanguage.concreteCases {
            let store = ShionStore.previewStore(language: lang, interactive: true)
            let turn = try XCTUnwrap(store.turns(for: "thr-interactive", branchId: "main").first)
            let response = try XCTUnwrap(turn.orderedResponses.first)
            XCTAssertTrue(turn.contextAttachments.isEmpty)
            XCTAssertEqual(ShionInteractiveReply.scope(for: turn, model: response.modelId), "turn-preview-interactive")
            XCTAssertNil(ShionInteractiveReply.scope(for: turn, model: .auto))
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
}
