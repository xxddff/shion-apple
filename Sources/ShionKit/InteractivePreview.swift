import Foundation
import ShionProtocol

extension ShionStore {
    /// A completely offline replay through the regular history decoder and
    /// conversation view. It requires neither device credentials nor a model.
    func installInteractivePreview(_ language: ShionLanguage, time: String) {
        func loc(_ zh: String, _ en: String, _ ja: String) -> String {
            switch language { case .zhHans: zh; case .ja: ja; default: en }
        }
        let model = ModelSlotId(rawValue: "pi/google/gemini-4-neon")
        let format = ShionInteractiveReply.attachment(language: language)
        let id = "thr-interactive"
        let branch = ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "i1")
        upsertThread(ThreadSummary(threadId: id, mode: .scratch,
            title: loc("教室和讲义", "Rooms and handouts", "教室と配布資料"), domain: .research,
            inWorkspace: true, primaryModel: model, activeBranchId: "main", branches: [branch], updatedAt: time))
        let receipt = ContextReceipt(turnId: "turn-preview-interactive", modelId: model, provider: "google",
            model: "Gemini", items: [
                ContextUse(reference: ContextReference(source: ContextSource(
                    kind: .snapshot, sourceId: format.sourceExtId + ":" + format.pillId), level: .excerpt),
                    label: format.label, origin: .user, lifetime: .turn, reason: "snapshot", state: .sent,
                    version: format.snapshotId, chars: format.contentText?.count ?? 0, resolvable: false)
            ], calls: 1)
        let question = loc("预计 55 人，教室够坐吗？人数还会变，讲义多印 3 份。",
                           "We expect 55 people. Which room will fit if that changes? Print 3 extra handouts.",
                           "55人の予定です。人数が変わっても入れる教室は？ 資料は予備を3部。")
        let lead = loc("东馆 40 座，西馆 60 座。负数表示还缺的座位。",
                       "East seats 40 and West seats 60. Negative values show the shortfall.",
                       "東館は40席、西館は60席。負の数は不足分です。")
        let tail = loc("超过 60 人时，要换更大的教室。", "For more than 60, find a larger room.", "60人を超える場合は、より広い教室が必要です。")
        let table = loc("表格", "Table", "表"), chart = loc("柱状图", "Bars", "棒グラフ")
        let east = loc("东馆", "East", "東館"), west = loc("西馆", "West", "西館")
        let spare = loc("余座", "Free seats", "空席")
        let source = """
        root = Col([count, mode, view, printPlan, ask])
        $n = 55
        $show = "\(table)"
        count = Slider($n, 20, 70, 1, "\(loc("到场人数", "Attendance", "参加人数"))", "")
        mode = SegmentedControl($show, ["\(table)", "\(chart)"])
        view = $show == "\(table)" ? seats : bars
        seats = Table(["\(loc("教室", "Room", "教室"))", "\(spare)"], [["\(east)", 40 - $n], ["\(west)", 60 - $n]])
        bars = Chart("bar", [{room: "\(east)", "\(spare)": 40 - $n}, {room: "\(west)", "\(spare)": 60 - $n}], "room", ["\(spare)"], null, false, 148)
        printPlan = Text("\(loc("讲义共 ", "Handouts: ", "資料 "))" + ($n + 3) + "\(loc(" 份", "", " 部"))")
        ask = Button("\(loc("按这个人数追问", "Ask about this group", "この人数で質問"))", @ToAssistant("\(loc("如果到场人数是 ", "For a group of ", "参加者が "))" + $n + "\(loc(" 人，怎么安排座位？", ", how should we arrange the seats?", " 人なら、どの席順がいいですか？"))"), "outline")
        """
        let fallback = loc("55 人到场时，东馆缺 15 座，西馆余 5 座，讲义共 58 份。",
                           "At 55 people, East is 15 seats short and West has 5 free. Print 58 handouts.",
                           "55人の場合、東館は15席不足、西館は5席余り、資料は58部です。")
        let view = ShionInteractiveView(viewId: "rooms-1", version: 1, source: source)
        let answer = [lead, fallback, tail].joined(separator: "\n\n")
        turnsByBranch[ShionBranchKey(threadId: id, branchId: "main")] = Self.buildTurnsFromHistoryEntries([
            ThreadHistoryEntry(entryId: "i0", role: .user, content: question, createdAt: time),
            ThreadHistoryEntry(entryId: "i1", role: .assistant, content: answer,
                contextReceipts: [receipt], answerParts: [.text(lead), .text(fallback, openui: view), .text(tail)],
                modelId: model, createdAt: time)
        ], threadId: id, branchId: "main")
    }
}
