import Foundation
import ShionProtocol

extension ShionStore {
    /// Generic public-safe localized sample store (`https://shion.example.com`) for SwiftUI Previews, Simulator demo, and CI snapshots.
    public static func previewStore(language: ShionLanguage = .en) -> ShionStore {
        let now = "2026-12-19T09:30:00Z"
        let fixedDate = ShionTimestamp.date(from: now) ?? Date(timeIntervalSince1970: 1_797_672_600)
        let store = ShionStore(
            endpointConfig: ShionEndpointConfig(baseURL: URL(string: "https://shion.example.com")!, deviceBearerToken: "preview-session-token"),
            keychainStore: .inMemory(),
            clock: { fixedDate }
        )
        store.connectionState = .connected
        let f = ShionPreviewFixtures.build(for: language.resolved(), now: now)
        store.applyBootstrap(f.bootstrap)
        if let p = try? ShionJSONValue.encodeModel(ServerPresencePayload(presence: .idle, statusLine: f.statusLine)) {
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_preview_1", timestamp: now, type: .serverPresence, payload: p))
        }
        store.turnsByBranch[ShionBranchKey(threadId: "thr-preview-1", branchId: "main")] = [f.multiModelTurn]
        store.turnsByBranch[ShionBranchKey(threadId: "thr-scratch-1", branchId: "main")] = [f.scratchTurn]
        store.setContextPills(f.contextPills)
        store.selectedThreadId = "thr-preview-1"
        store.activeScratchThreadId = "thr-scratch-1"
        return store
    }
}

struct ShionPreviewFixtures: Sendable {
    let statusLine: String, bootstrap: BootstrapSnapshotResponse, multiModelTurn: ShionConversationTurn, scratchTurn: ShionConversationTurn, contextPills: [ContextAttachment]

    static func build(for lang: ShionLanguage, now: String) -> ShionPreviewFixtures {
        func tr(_ en: String, _ zh: String, _ ja: String) -> String { lang == .zhHans ? zh : (lang == .ja ? ja : en) }

        let skysightExt = LoadedExtensionCapability(
            extId: "skysight", displayName: "Skysight", version: "1.2.0", status: .active,
            statusBadge: tr("10m Window Active", "10分钟窗口采集中", "10分ウィンドウ稼働中"), iconSymbol: "eye.circle.fill",
            macSidecarBundleId: "org.shion.mac.skysight-agent", hasPanel: true, efficacyScore: 0.94,
            commands: [
                ExtensionCommandDescriptor(commandId: "flush_summary", label: tr("Distill Window Now", "立即提炼当前窗口", "今すぐ集約"), iconSymbol: "sparkles"),
                ExtensionCommandDescriptor(commandId: "pause_1h", label: tr("Pause 1h", "暂停采集 1 小时", "1時間停止"), iconSymbol: "pause.circle")
            ]
        )
        let timeline = ShionUIBlock(blockId: "blk-sky-tl", kind: .timeline, title: tr("6-Hour Activity Timeline", "近 6 小时视觉与科研轨迹", "直近6時間の研究履歴"), timelineItems: [
            TimelineBlockItem(itemId: "tl-1", timestampLabel: "09:10", durationLabel: "20m", title: tr("Mixed-Effects LaTeX Derivation", "Zotero 与 TeXShop 混合效应推导", "Zotero & TeXShop 混合効果導出"), subtitle: tr("Checked Kenward-Roger DF on p.12", "核对第 12 页 Kenward-Roger 自由度修正", "p.12 Kenward-Roger 補正を照合"), iconSymbol: "doc.text.magnifyingglass", badge: "Research"),
            TimelineBlockItem(itemId: "tl-2", timestampLabel: "08:30", durationLabel: "35m", title: tr("Repeated CSV Cohort Cleaning", "重复清洗队列缺失表 -> 生成工作流建议", "CSV 反復整形 -> 自動化提案生成"), iconSymbol: "tablecells", badge: "Pattern")
        ])
        let metrics = ShionUIBlock(blockId: "blk-sky-m", kind: .metricStrip, title: tr("Focus & Automation Telemetry", "专注与自扩展指标", "集中・自動化指標"), metrics: [
            MetricBlockItem(label: tr("Deep Focus", "深度专注", "深い集中"), value: "3h 40m", delta: "+24%", trend: .up),
            MetricBlockItem(label: tr("OmniFocus Routed", "已入 OmniFocus", "OmniFocus 直行"), value: "5", delta: "0 backlog", trend: .neutral)
        ])
        let panel = ExtensionPanelStatePayload(extId: "skysight", title: tr("Skysight Activity & Workflow Radar", "Skysight 视觉轨迹与工作流雷达", "Skysight アクティビティレーダー"), subtitle: tr("Zero raw screenshots uploaded · Local VLM 10m/6h digest", "零原始截图上传 · 本机 10m/6h 结构化摘要", "生スクショ送信ゼロ · 構造化要約"), statusBadge: skysightExt.statusBadge, uiBlocks: [metrics, timeline], updatedAt: now)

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
                summary: tr("Skysight observed 3 manual Excel -> Python cleanup passes. Promote to a zero-network Pi self-extension.", "Skysight 观察到连续 3 次手动清洗相同字段，可一键生成沙箱自扩展。", "Skysight が3回の反復整形を検出。ゼロ通信の自己拡張へ昇格可能。"),
                sourceExtId: "skysight",
                evidence: [EvidenceCite(sourceType: .skysight, label: "Skysight 08:30", fileId: "file-xlsx-1")],
                uiBlocks: [timeline], suggestedExtensionName: "cohort-csv-normalizer",
                suggestedExtensionCode: "export const normalizeCohort = (rows: string[][]) => validateMar(rows);",
                createdAt: now, updatedAt: "2026-12-19T09:20:00Z"
            )
        ]

        let files: [LibraryFileItem] = [
            LibraryFileItem(fileId: "file-pdf-1", filename: "Longitudinal_Methods.pdf", relativePath: "research/Longitudinal_Methods.pdf", mimeType: "application/pdf", sizeBytes: 2_480_000, etag: "\"etag-pdf-101\"", mediaKind: .pdf, indexStatus: .indexed, pageCount: 28, summary: tr("REML random-slope LMMs, Kenward-Roger (p.12), and LKJ priors (p.18).", "涵盖 REML 随机斜率 LMM、Kenward-Roger 修正（第 12 页）与 LKJ 先验。", "REML LMM、Kenward-Roger 補正 (p.12)、LKJ 事前分布 (p.18) の主要文献。"), extractedInsightsCount: 2, omnifocusTasksCount: 1, downloadPath: "/api/v1/library/files/file-pdf-1/content", createdAt: now, updatedAt: now),
            LibraryFileItem(fileId: "file-audio-1", filename: "Weekly_Lab_Seminar_2026_12.m4a", relativePath: "recordings/Weekly_Lab_Seminar_2026_12.m4a", mimeType: "audio/mp4", sizeBytes: 38_400_000, etag: "\"etag-audio-202\"", mediaKind: .audio, indexStatus: .indexed, durationSeconds: 2640, summary: tr("2-stage distillation: 1 methodology gap (14:22) + 2 OmniFocus #Shion tasks.", "二阶段精听：1 项方法学漏洞 (14:22) + 2 项待办直达 OmniFocus #Shion。", "2段階精聴: ギャップ1件 (14:22) + OmniFocus #Shion タスク2件。"), transcriptMarkdown: "**[14:22]**: Check if Week-8 dropouts spiked after midterm workload shock $W_{i,8}$.", extractedInsightsCount: 1, omnifocusTasksCount: 2, downloadPath: "/api/v1/library/files/file-audio-1/content", createdAt: now, updatedAt: "2026-12-19T09:15:00Z"),
            LibraryFileItem(fileId: "file-xlsx-1", filename: "cohort_retention.xlsx", relativePath: "datasets/cohort_retention.xlsx", mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", sizeBytes: 184_320, etag: "\"etag-xlsx-303\"", mediaKind: .office, indexStatus: .indexed, summary: tr("48-participant longitudinal retention sheet (12% attrition at Week 8).", "48 名受试者纵向留存表（第 8 周缺失 12%）。", "48名の縦断コホート継続表（第8週欠損12%）。"), downloadPath: "/api/v1/library/files/file-xlsx-1/content", createdAt: now, updatedAt: "2026-12-19T08:45:00Z")
        ]

        let threads: [ThreadSummary] = [
            ThreadSummary(threadId: "thr-preview-1", mode: .pinned, title: tr("Longitudinal Random-Slope & MAR Sensitivity", "纵向队列随机斜率与 MAR 敏感性推演", "縦断ランダム傾きモデルと MAR 感度推論"), domain: .research, pinnedConsensusSummary: tr("Primary REML random-slope LMM + /fork Bayesian LKJ(2) & IPW check.", "主模型采用 REML 随机斜率 LMM + /fork 贝叶斯 LKJ(2) 与 IPW 核验。", "主解析 REML LMM + /fork LKJ(2) ベイズ & IPW 検証。"), activeBranchId: "main", branches: [ThreadBranchInfo(branchId: "main", label: "main (REML + IPW)", headEntryId: "e-12"), ThreadBranchInfo(branchId: "fork-lkj", label: "fork: Bayesian LKJ(2)", headEntryId: "e-16", parentEntryId: "e-09")], updatedAt: now),
            ThreadSummary(threadId: "thr-scratch-1", mode: .scratch, title: tr("Quick Check: Friday Portal Cutoff", "速问：周五系统截止与日历核对", "クイック確認: 金曜締切と予定照合"), domain: .academicAdmin, activeBranchId: "main", autoArchiveAt: "2026-12-19T21:30:00Z", updatedAt: "2026-12-19T09:25:00Z")
        ]

        let audit = SilentAuditEntry(auditId: "aud-preview-1", targetSystem: .omnifocus, actionType: .lectureHomeworkExtracted, summary: tr("Routed 2 seminar action items to OmniFocus #Shion", "已将组会提炼的 2 项待办直达 OmniFocus #Shion", "ゼミ抽出タスク2件を OmniFocus #Shion へ直行登録"), targetItemId: "of-task-204", undoAvailable: true, createdAt: now)
        let watches = [LongHorizonWatch(watchId: "watch-paper-204", domain: .research, title: tr("Journal Paper #204 Peer Review", "期刊论文 #204 审稿守望", "論文 #204 査読ウォッチ"), status: .watching, stages: [WatchStage(stageId: "s1", label: "Submitted", status: .completed), WatchStage(stageId: "s2", label: "Review", status: .active)], wakeConditions: ["Decision email"], updatedAt: now)]
        let models = [ModelSlotStatus(slotId: .auto, displayName: "Shion Auto", provider: .openaiCodex, available: true), ModelSlotStatus(slotId: .claudeOpus, displayName: "Claude Opus", provider: .anthropicAcp, available: true), ModelSlotStatus(slotId: .gptCodex, displayName: "GPT Codex", provider: .openaiCodex, available: true), ModelSlotStatus(slotId: .geminiNeon, displayName: "Gemini Neon", provider: .googleAcp, available: true), ModelSlotStatus(slotId: .gpt63Astra, displayName: "GPT-6.3 Astra", provider: .openaiCodex, available: true)]

        let kvBlock = ShionUIBlock(blockId: "blk-kv", kind: .keyValueGrid, title: "Monte Carlo Check (N=48)", keyValues: [KeyValueBlockItem(key: "REML + IPW Power", value: "0.89 (ΔAIC -11.4)", monospaced: true), KeyValueBlockItem(key: "LKJ(2) R-hat", value: "1.002", monospaced: true)])
        var multiTurn = ShionConversationTurn(
            turnId: "turn-compare-1", threadId: "thr-preview-1", branchId: "main",
            userPrompt: tr("Compare REML random-slope LMM, Bayesian LKJ(2), and IPW-GEE under Week-8 workload attrition.", "对比第 8 周负荷冲击流失下的 REML 随机斜率 LMM、贝叶斯 LKJ(2) 与 IPW-GEE。", "第8週負荷脱落下の REML LMM、ベイズ LKJ(2)、IPW-GEE を比較せよ。"),
            requestedCompareModels: [.claudeOpus, .gptCodex, .geminiNeon], modelOrder: [.claudeOpus, .gptCodex, .geminiNeon],
            responsesByModel: [
                .claudeOpus: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12a", modelId: .claudeOpus, text: "Adjusting $\\mathbf{y}_i = \\mathbf{X}_i\\boldsymbol{\\beta} + \\mathbf{Z}_i\\mathbf{b}_i + \\boldsymbol{\\varepsilon}_i$ for $W_{i,8}$ restores conditional MAR.", recalledFactsCount: 4, uiBlocks: [kvBlock], isStreaming: false),
                .gptCodex: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12b", modelId: .gptCodex, text: "| Model | Bias | Power |\n|---|---|---|\n| REML + $W_{i,8}$ | `0.004` | **0.89** |", recalledFactsCount: 3, isStreaming: false),
                .geminiNeon: ShionModelStreamResponse(turnId: "turn-compare-1", entryId: "e-12c", modelId: .geminiNeon, text: "Pair Kenward-Roger REML in main text with `/fork` $\\Sigma_b \\sim \\text{LKJ}(2)$ appendix.", recalledFactsCount: 4, isStreaming: false)
            ],
            isComplete: true, createdAt: now
        )
        let scratchTurn = ShionConversationTurn(turnId: "turn-scr-1", threadId: "thr-scratch-1", branchId: "main", userPrompt: tr("Check Friday afternoon before 17:00 cutoff.", "确认周五 17:00 截止前日历无冲突。", "金曜 17:00 締切前の予定を確認。"), modelOrder: [.gpt63Astra], responsesByModel: [.gpt63Astra: ShionModelStreamResponse(turnId: "turn-scr-1", entryId: "e-scr-1", modelId: .gpt63Astra, text: tr("Friday **14:00–16:30** is open; task tracked in **OmniFocus `#Shion`**.", "周五 **14:00–16:30** 空闲，待办已入 **OmniFocus `#Shion`**。", "金曜 **14:00〜16:30** 空き、タスクは **OmniFocus `#Shion`** 登録済。"), recalledFactsCount: 2, isStreaming: false)], isComplete: true, createdAt: now)
        if let file = files.first {
            let source = ContextSource(kind: .library, sourceId: file.fileId)
            let use = ContextUse(reference: ContextReference(source: source, level: .excerpt), label: file.filename,
                                 origin: .user, lifetime: .turn, reason: "selected", state: .sent, chars: 326, resolvable: true)
            multiTurn.contextReceipts = [ContextReceipt(turnId: multiTurn.turnId, modelId: .gptCodex,
                provider: "openai-codex", model: "gpt-6.3-astra", items: [use], calls: 1, inputTokens: 6200, cacheReadTokens: 5100)]
        }
        let pills = [
            ContextAttachment(sourceExtId: "skysight", pillId: "pill-win", label: "Zotero · Longitudinal_Methods.pdf", iconSymbol: "macwindow", snapshotId: "snap-01", untrusted: true, contentText: "Kenward-Roger p.12", sourceAppBundleId: "org.zotero.zotero"),
            ContextAttachment(sourceExtId: "skysight", pillId: "pill-sky", label: "Skysight 10m Digest", iconSymbol: "eye", snapshotId: "snap-02", untrusted: false, contentText: "REML vs LKJ(2)")
        ]
        return ShionPreviewFixtures(statusLine: tr("OmniFocus Zero-Backlog · Skysight Ready", "OmniFocus 零积压直连 · Skysight 就绪", "OmniFocus 直結 · Skysight 稼働中"), bootstrap: BootstrapSnapshotResponse(welcome: ServerWelcomePayload(presence: .idle, pendingCardCount: 0, activeWatchCount: 1, recentUndoableCount: 1, insightCount: insights.count, libraryFileCount: files.count, contextRouting: true, models: models, extensions: [skysightExt]), threads: threads, insights: insights, libraryFiles: files, audits: [audit], cards: [], watches: watches, extensionPanels: [panel]), multiModelTurn: multiTurn, scratchTurn: scratchTurn, contextPills: pills)
    }
}
