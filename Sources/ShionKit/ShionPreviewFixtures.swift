import Foundation
import ShionProtocol

private let previewAPI = ModelSlotId(rawValue: "pi/google/gemini-4-neon")
private let previewACP = ModelSlotId(rawValue: "pi/antigravity-acp-cli/gemini-4-neon")
private let previewOpus = ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5")
private let previewCodex = ModelSlotId(rawValue: "pi/openai-codex/gpt-6.3-astra")

extension ShionStore {
    /// Offline sample store for SwiftUI Previews, Simulator demo, and CI snapshots.
    public static func previewStore(language: ShionLanguage = .en, interactive: Bool = false) -> ShionStore {
        let now = "2026-12-19T09:30:00Z"
        let fixedDate = ShionTimestamp.date(from: now) ?? Date(timeIntervalSince1970: 1_797_672_600)
        let store = ShionStore(
            keychainStore: .inMemory(),
            clock: { fixedDate }
        )
        store.isDemoPreview = true
        let f = ShionPreviewFixtures.build(for: language.resolved(), now: now)
        store.applyBootstrap(f.bootstrap)
        if let p = try? ShionJSONValue.encodeModel(ServerPresencePayload(presence: .idle, statusLine: f.statusLine)) {
            store.apply(ServerEnvelope(v: shionProtocolVersion, cursor: "cur_preview_1", timestamp: now, type: .serverPresence, payload: p))
        }
        store.turnsByBranch[ShionBranchKey(threadId: "thr-preview-1", branchId: "main")] = [f.multiModelTurn]
        store.turnsByBranch[ShionBranchKey(threadId: "thr-scratch-1", branchId: "main")] = [f.scratchTurn]
        store.setContextPills(f.contextPills)
        store.installStudyPreview(language.resolved(), time: now)
        if interactive { store.installInteractivePreview(language.resolved(), time: now) }
        store.selectedThreadId = interactive ? "thr-interactive" : "thr-study"
        store.activeScratchThreadId = interactive ? "thr-interactive" : "thr-scratch-1"
        return store
    }
}

extension ShionStore {
    private func installStudyPreview(_ language: ShionLanguage, time: String) {
        func loc(_ zh: String, _ en: String, _ ja: String) -> String {
            switch language { case .zhHans: zh; case .ja: ja; default: en }
        }
        let source = ContextSource(kind: .library, sourceId: "file-pdf-1")
        let name = "Longitudinal_Methods.pdf"
        let first = loc("4 月 15 日","Apr 15","4月15日")
        let second = loc("4 月 22 日","Apr 22","4月22日")
        let items = [
            TimelineBlockItem(itemId: "0", timestampLabel: first, title: loc("一周","One week","1週間"),
                subtitle: loc("同学更容易到齐，但成绩可能受刚学完时的熟悉感影响。","Attendance may be better, but familiarity could affect results.","出席率は高くなりますが、直後の記憶が影響する可能性があります。")),
            TimelineBlockItem(itemId: "1", timestampLabel: second, title: loc("两周","Two weeks","2週間"),
                subtitle: loc("更能看出两周后记住了多少。建议同时记录这段时间的复习次数。","Check longer-term retention. Ask students how often they reviewed the material.","知識の定着を調べるため、期間中の復習回数も記録しましょう。"), badge: "recommended")
        ]
        let block = ShionUIBlock(blockId: "study-plan", kind: .timeline, title: loc("后测安排","Follow-up test","遅延テスト"),
            anchorLabel: loc("结课","Last class","最終授業"), anchorTime: loc("4 月 8 日","Apr 8","4月8日"), timelineItems: items)
        let branch = ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "a1",
            bindings: [ContextBinding(source: source, label: name, linkedBy: .user)],
            decision: loc("4 月 22 日做两周后测。", "Test after two weeks on April 22.", "4月22日に2週間後のテストを実施。"),
            selection: AnswerSelection(entryId: "a1", blockId: block.blockId, itemId: "1"), optionLabels: [first, second])
        let alternative = ThreadBranchInfo(branchId: "week", label: loc("一周方案", "One-week plan", "1週間案"),
            headEntryId: "root", bindings: [ContextBinding(source: source, label: name, pinnedBy: .user)])
        let summary = ThreadSummary(threadId: "thr-study", mode: .scratch, title: loc("后测间隔怎么定","Timing the follow-up test","遅延テストの間隔"),
            domain: .research, inWorkspace: true, primaryModel: previewAPI, activeBranchId: "main", branches: [branch, alternative], updatedAt: time)
        upsertThread(summary)
        let lead = loc("可以把后测放在结课后一周或两周。", "You can test one or two weeks after the last class.", "最終授業の1週間後と2週間後が候補です。")
        let conclusion = loc("如果重点是长期保持，**我会选 4 月 22 日。**", "For longer-term retention, **I’d choose April 22.**", "長期的な定着を調べるなら、**4月22日をおすすめします。**")
        let answer = ShionModelStreamResponse(turnId: "t1", entryId: "a1", modelId: previewAPI,
            text: lead + "\n\n" + conclusion, answerParts: [.text(lead), .block(block), .text(conclusion)], isStreaming: false)
        var turn = ShionConversationTurn(turnId: "t1", threadId: summary.threadId, branchId: "main",
            userPrompt: loc("4 月 8 日结课，后测放在哪天好？给我两个方案。","Class ends April 8. Give me two dates for a follow-up test.","4月8日に授業終了。遅延テストの日程を2つ提案して。"),
            modelOrder: [previewAPI], responsesByModel: [previewAPI: answer], isComplete: true, createdAt: time)
        let use = ContextUse(reference: ContextReference(source: source, level: .excerpt), label: name, origin: .user,
            lifetime: .turn, reason: "selected", state: .sent, chars: 112, resolvable: true)
        turn.contextReceipts = [ContextReceipt(turnId: "t1", modelId: previewAPI, provider: "google", model: "Gemini", items: [use], calls: 2)]
        turnsByBranch[ShionBranchKey(threadId: summary.threadId, branchId: "main")] = [turn]
    }
}

struct ShionPreviewFixtures: Sendable {
    let statusLine: String, bootstrap: BootstrapSnapshotResponse, multiModelTurn: ShionConversationTurn, scratchTurn: ShionConversationTurn, contextPills: [ContextAttachment]

    static func build(for lang: ShionLanguage, now: String) -> ShionPreviewFixtures {
        func tr(_ en: String, _ zh: String, _ ja: String) -> String { lang == .zhHans ? zh : (lang == .ja ? ja : en) }

        let notebook = LoadedExtensionCapability(
            extId: "demo-methods", displayName: tr("Methods notebook", "研究笔记", "研究ノート"),
            version: "1.0", status: .active, statusBadge: tr("Example", "示例", "サンプル"),
            iconSymbol: "book.closed.fill", hasPanel: true, commands: []
        )
        let timeline = ShionUIBlock(blockId: "methods-reading", kind: .timeline,
            title: tr("Evidence to check", "待核对的证据", "確認する根拠"), timelineItems: [
                TimelineBlockItem(itemId: "tl-1", timestampLabel: "p.12",
                    title: tr("Mixed-effects assumptions", "混合效应模型的前提", "混合効果モデルの前提"),
                    subtitle: tr("Check the degrees of freedom correction", "核对自由度修正", "自由度補正を確認"),
                    iconSymbol: "doc.text.magnifyingglass"),
                TimelineBlockItem(itemId: "tl-2", timestampLabel: "14:22",
                    title: tr("Seminar notes on missing data", "研讨会中的缺失数据处理", "ゼミでの欠測値の扱い"),
                    iconSymbol: "waveform")
            ])
        let panel = ExtensionPanelStatePayload(extId: notebook.extId, title: notebook.displayName,
            subtitle: tr("Sample excerpts from a paper and a voice memo", "论文与语音备忘的示例摘录", "論文と音声メモからの抜粋例"),
            statusBadge: notebook.statusBadge, uiBlocks: [timeline], updatedAt: now)

        let insights: [InsightItem] = [
            InsightItem(
                insightId: "ins-gap-1", kind: .problemGap, domain: .research, status: .active, pinned: true,
                title: tr("Collider Bias Risk in Week-8 Attrition Conditioning", "第 8 周随访流失条件化导致的对撞偏倚风险", "第8週脱落条件付けによるコライダーバイアス懸念"),
                summary: tr("Seminar audio (14:22) and Methodology PDF (p.12) assume MAR without post-treatment workload shock adjustment.", "组会录音 (14:22) 与方法学文献 (第 12 页) 默认 MAR 假设，未控制期中负荷冲击。", "ゼミ録音 (14:22) と方法論 PDF (p.12) が負荷ショック未調整のまま MAR を仮定。"),
                markdownDetail: "Conditioning on $R_{i,8}=1$ under workload shock $W_{i,8}$ violates MAR:\n\n$$E[Y_{i,8} \\mid T_i, R_{i,8}=1] \\neq E[Y_{i,8}(t)]$$",
                evidence: [
                    EvidenceCite(sourceType: .audioRecording, label: tr("Seminar Audio 14:22", "组会录音 14:22", "ゼミ録音 14:22"), snippet: "Week-8 dropouts spiked after midterm lab.", fileId: "file-audio-1", seekSeconds: 862, timestampRange: "14:22-15:05"),
                    EvidenceCite(sourceType: .vpsLibrary, label: "Longitudinal_Methods.pdf p.12", snippet: "Assumption 3.2 conditional independence.", fileId: "file-pdf-1", pageNumber: 12)
                ],
                createdAt: now, updatedAt: now
            ),
            InsightItem(
                insightId: "ins-idea-1", kind: .researchIdea, domain: .research, status: .exploring, pinned: false,
                title: tr("LKJ(2) Prior Sensitivity Fork for Small-Sample Slopes", "小样本随机斜率相关矩阵 LKJ(2) 先验敏感性分支", "小標本ランダム傾きに対する LKJ(2) 事前分布感度分析"),
                summary: tr("Pair REML estimates with weakly-informative LKJ(2) Bayesian posterior for N=48.", "将 REML 与弱信息 LKJ(2) 贝叶斯分层后验成对汇报 (N=48)。", "N=48 で REML と LKJ(2) ベイズ事後分布を併記。"),
                evidence: [EvidenceCite(sourceType: .vpsLibrary, label: "Longitudinal_Methods.pdf p.18", fileId: "file-pdf-1", pageNumber: 18)],
                createdAt: now, updatedAt: "2026-12-19T09:10:00Z"
            ),
            InsightItem(
                insightId: "ins-wf-1", kind: .workflowSuggestion, domain: .tooling, status: .active, pinned: true,
                title: tr("Automate Weekly Cohort CSV & MAR Audit Pipeline", "自动化每周队列 CSV 表头归一化与缺失率核查", "週次コホート CSV 正規化・欠損監査の自己拡張化"),
                summary: tr("Apply the same field names to each weekly export before comparing missing values.",
                            "先统一每周导出表的字段，再对比缺失率。", "週次ファイルの列名をそろえてから欠測率を比較します。"),
                sourceExtId: notebook.extId,
                evidence: [EvidenceCite(sourceType: .vpsLibrary, label: "Cohort.xlsx", fileId: "file-xlsx-1")],
                uiBlocks: [timeline], suggestedExtensionName: "cohort-csv-normalizer",
                suggestedExtensionCode: "export const normalizeCohort = (rows: string[][]) => validateMar(rows);",
                createdAt: now, updatedAt: "2026-12-19T09:20:00Z"
            )
        ]

        let files: [LibraryFileItem] = [
            LibraryFileItem(fileId: "file-pdf-1", filename: "Longitudinal_Methods.pdf", relativePath: "research/Longitudinal_Methods.pdf", mimeType: "application/pdf", sizeBytes: 2_480_000, etag: "\"etag-pdf-101\"", mediaKind: .pdf, indexStatus: .indexed, pageCount: 28, summary: tr("REML random-slope LMMs, Kenward-Roger (p.12), and LKJ priors (p.18).", "涵盖 REML 随机斜率 LMM、Kenward-Roger 修正（第 12 页）与 LKJ 先验。", "REML LMM、Kenward-Roger 補正 (p.12)、LKJ 事前分布 (p.18) の主要文献。"), transcriptMarkdown: tr("4.1   Delayed recall\nClass ends on Apr 8. Choose a Wednesday with the same class and time slot.\nApr 15   ·   One week after class\nApr 22   ·   Two weeks after class\nKeep time limits and question difficulty comparable. Ask about any additional revision after the test.", "4.1　延迟后测的设计\n最后一次课在 4 月 8 日。请在同一班级、同一时段完成一次后测。\n4 月 15 日　·　结课一周后\n4 月 22 日　·　结课两周后\n测量条件\n使用不同题目，保持题型和难度相近。作答后询问课外复习次数。", "4.1　遅延テストの設計\n最終授業は4月8日。同じクラスと時間帯で一度だけテストをします。\n4月15日　·　授業の1週間後\n4月22日　·　授業の2週間後\n問題の難易度と制限時間を揃え、テスト後に復習の回数を記録します。"), extractedInsightsCount: 2, omnifocusTasksCount: 1, downloadPath: "/api/v1/library/files/file-pdf-1/content", createdAt: now, updatedAt: now),
            LibraryFileItem(fileId: "file-audio-1", filename: "Weekly_Lab_Seminar_2026_12.m4a", relativePath: "recordings/Weekly_Lab_Seminar_2026_12.m4a", mimeType: "audio/mp4", sizeBytes: 38_400_000, etag: "\"etag-audio-202\"", mediaKind: .audio, indexStatus: .indexed, durationSeconds: 2640, summary: tr("2-stage distillation: 1 methodology gap (14:22) + 2 OmniFocus #Shion tasks.", "二阶段精听：1 项方法学漏洞 (14:22) + 2 项待办直达 OmniFocus #Shion。", "2段階精聴: ギャップ1件 (14:22) + OmniFocus #Shion タスク2件。"), transcriptMarkdown: "**[14:22]**: Check if Week-8 dropouts spiked after midterm workload shock $W_{i,8}$.", extractedInsightsCount: 1, omnifocusTasksCount: 2, downloadPath: "/api/v1/library/files/file-audio-1/content", createdAt: now, updatedAt: "2026-12-19T09:15:00Z"),
            LibraryFileItem(fileId: "file-xlsx-1", filename: "cohort_retention.xlsx", relativePath: "datasets/cohort_retention.xlsx", mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", sizeBytes: 184_320, etag: "\"etag-xlsx-303\"", mediaKind: .office, indexStatus: .indexed, summary: tr("48-participant longitudinal retention sheet (12% attrition at Week 8).", "48 名受试者纵向留存表（第 8 周缺失 12%）。", "48名の縦断コホート継続表（第8週欠損12%）。"), downloadPath: "/api/v1/library/files/file-xlsx-1/content", createdAt: now, updatedAt: "2026-12-19T08:45:00Z")
        ]

        let threads: [ThreadSummary] = [
            ThreadSummary(threadId: "thr-preview-1", mode: .pinned, title: tr("Longitudinal Random-Slope & MAR Sensitivity", "纵向队列随机斜率与 MAR 敏感性推演", "縦断ランダム傾きモデルと MAR 感度推論"), domain: .research, pinnedConsensusSummary: tr("Primary REML random-slope LMM + /fork Bayesian LKJ(2) & IPW check.", "主模型采用 REML 随机斜率 LMM + /fork 贝叶斯 LKJ(2) 与 IPW 核验。", "主解析 REML LMM + /fork LKJ(2) ベイズ & IPW 検証。"), activeBranchId: "main", branches: [ThreadBranchInfo(branchId: "main", label: "main (REML + IPW)", headEntryId: "e-12"), ThreadBranchInfo(branchId: "fork-lkj", label: "fork: Bayesian LKJ(2)", headEntryId: "e-16", parentEntryId: "e-09")], updatedAt: now),
            ThreadSummary(threadId: "thr-scratch-1", mode: .scratch, title: tr("Quick Check: Friday Portal Cutoff", "速问：周五系统截止与日历核对", "クイック確認: 金曜締切と予定照合"), domain: .academicAdmin, activeBranchId: "main", autoArchiveAt: "2026-12-19T21:30:00Z", updatedAt: "2026-12-19T09:25:00Z")
        ]

        let audit = SilentAuditEntry(auditId: "aud-preview-1", targetSystem: .omnifocus, actionType: .lectureHomeworkExtracted, summary: tr("Routed 2 seminar action items to OmniFocus #Shion", "已将组会提炼的 2 项待办直达 OmniFocus #Shion", "ゼミ抽出タスク2件を OmniFocus #Shion へ直行登録"), targetItemId: "of-task-204", undoAvailable: true, createdAt: now)
        let watches = [LongHorizonWatch(watchId: "watch-paper-204", domain: .research, title: tr("Journal Paper #204 Peer Review", "期刊论文 #204 审稿守望", "論文 #204 査読ウォッチ"), status: .watching, stages: [WatchStage(stageId: "s1", label: "Submitted", status: .completed), WatchStage(stageId: "s2", label: "Review", status: .active)], wakeConditions: ["Decision email"], updatedAt: now)]
        let levels = ["low", "medium", "high"]
        let catalog = ModelCatalog(models: [
            ModelSlotStatus(slotId: .auto, displayName: "Auto", available: true, providerId: "auto",
                            modelIdentifier: "auto", thinkingLevels: levels, defaultThinking: "medium"),
            ModelSlotStatus(slotId: previewAPI, displayName: "Gemini Neon", available: true, providerId: "google",
                            modelIdentifier: "gemini-4-neon", thinkingLevels: levels + ["xhigh"], defaultThinking: "medium"),
            ModelSlotStatus(slotId: previewOpus, displayName: "Claude Opus 5.5", available: true, providerId: "antigravity-acp-cli",
                            modelIdentifier: "claude-opus-5-5", thinkingLevels: levels, defaultThinking: "medium"),
            ModelSlotStatus(slotId: ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-sonnet-5-5"), displayName: "Claude Sonnet 5.5",
                            available: true, providerId: "antigravity-acp-cli", modelIdentifier: "claude-sonnet-5-5",
                            thinkingLevels: levels, defaultThinking: "medium"),
            ModelSlotStatus(slotId: previewACP, displayName: "Gemini Neon", available: true, providerId: "antigravity-acp-cli",
                            modelIdentifier: "gemini-4-neon", thinkingLevels: levels + ["xhigh"], defaultThinking: "medium"),
            ModelSlotStatus(slotId: previewCodex, displayName: "GPT-6.3 Astra", available: true, providerId: "openai-codex",
                            modelIdentifier: "gpt-6.3-astra", thinkingLevels: levels, defaultThinking: "medium")
        ], staleSources: [])

        let kvBlock = ShionUIBlock(blockId: "blk-kv", kind: .keyValueGrid, title: "Monte Carlo Check (N=48)", keyValues: [KeyValueBlockItem(key: "REML + IPW Power", value: "0.89 (ΔAIC -11.4)", monospaced: true), KeyValueBlockItem(key: "LKJ(2) R-hat", value: "1.002", monospaced: true)])
        let opusText = "Adjusting $\\mathbf{y}_i = \\mathbf{X}_i\\boldsymbol{\\beta} + \\mathbf{Z}_i\\mathbf{b}_i + \\boldsymbol{\\varepsilon}_i$ for $W_{i,8}$ restores conditional MAR."
        var multiTurn = ShionConversationTurn(
            turnId: "turn-compare-1", threadId: "thr-preview-1", branchId: "main",
            userPrompt: tr("Compare REML random-slope LMM, Bayesian LKJ(2), and IPW-GEE under Week-8 workload attrition.", "对比第 8 周负荷冲击流失下的 REML 随机斜率 LMM、贝叶斯 LKJ(2) 与 IPW-GEE。", "第8週負荷脱落下の REML LMM、ベイズ LKJ(2)、IPW-GEE を比較せよ。"),
            requestedCompareModels: [previewOpus, previewCodex, previewACP], modelOrder: [previewOpus, previewCodex, previewACP],
            responsesByModel: [
                previewOpus: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12a", modelId: previewOpus, text: opusText, recalledFactsCount: 4, answerParts: [.text(opusText), .block(kvBlock)], isStreaming: false),
                previewCodex: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12b", modelId: previewCodex, text: "| Model | Bias | Power |\n|---|---|---|\n| REML + $W_{i,8}$ | `0.004` | **0.89** |", recalledFactsCount: 3, isStreaming: false),
                previewACP: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12c", modelId: previewACP, text: "Pair Kenward-Roger REML in main text with `/fork` $\\Sigma_b \\sim \\text{LKJ}(2)$ appendix.", recalledFactsCount: 4, isStreaming: false)
            ],
            isComplete: true, createdAt: now
        )
        let scratchTurn = ShionConversationTurn(turnId: "turn-scr-1", threadId: "thr-scratch-1", branchId: "main", userPrompt: tr("Check Friday afternoon before 17:00 cutoff.", "确认周五 17:00 截止前日历无冲突。", "金曜 17:00 締切前の予定を確認。"), modelOrder: [previewCodex], responsesByModel: [previewCodex: ShionModelStreamResponse(turnId: "turn-scr-1", entryId: "e-scr-1", modelId: previewCodex, text: tr("Friday **14:00–16:30** is open; task tracked in **OmniFocus `#Shion`**.", "周五 **14:00–16:30** 空闲，待办已入 **OmniFocus `#Shion`**。", "金曜 **14:00〜16:30** 空き、タスクは **OmniFocus `#Shion`** 登録済。"), recalledFactsCount: 2, isStreaming: false)], isComplete: true, createdAt: now)
        if let file = files.first {
            let source = ContextSource(kind: .library, sourceId: file.fileId)
            let use = ContextUse(reference: ContextReference(source: source, level: .excerpt), label: file.filename,
                                 origin: .user, lifetime: .turn, reason: "selected", state: .sent, chars: 326, resolvable: true)
            multiTurn.contextReceipts = [ContextReceipt(turnId: multiTurn.turnId, modelId: previewCodex,
                provider: "openai-codex", model: "gpt-6.3-astra", items: [use], calls: 1, inputTokens: 6200, cacheReadTokens: 5100)]
        }
        let pills = [
            ContextAttachment(sourceExtId: notebook.extId, pillId: "paper",
                label: "Longitudinal_Methods.pdf · p.12", iconSymbol: "doc", untrusted: true, contentText: "Kenward-Roger p.12"),
            ContextAttachment(sourceExtId: notebook.extId, pillId: "notes",
                label: tr("Methods note", "方法笔记", "方法メモ"), iconSymbol: "note.text", untrusted: true, contentText: "REML vs LKJ(2)")
        ]
        return ShionPreviewFixtures(statusLine: tr("Offline preview", "离线演示", "オフラインプレビュー"), bootstrap: BootstrapSnapshotResponse(welcome: ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 1, recentUndoableCount: 1, insightCount: insights.count, libraryFileCount: files.count, modelCatalog: catalog, extensions: [notebook]), threads: threads, insights: insights, libraryFiles: files, audits: [audit], cards: [], watches: watches, extensionPanels: [panel]), multiModelTurn: multiTurn, scratchTurn: scratchTurn, contextPills: pills)
    }
}
