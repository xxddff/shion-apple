import Foundation
import ShionProtocol

/// Generic, public-safe localized sample payloads (`en`, `zh-Hans`, `ja`) backing `ShionStore.previewStore(language:)`.
struct ShionLocalizedPreviewData: Sendable {
    let presenceStatusLine: String
    let sampleAudit: SilentAuditEntry
    let cards: [ShionCard]
    let formalThreads: [ThreadSummary]
    let multiModelTurn: ShionConversationTurn
    let scratchThread: ThreadSummary
    let scratchTurn: ShionConversationTurn
    let watches: [LongHorizonWatch]
    let referenceDocs: [ReferenceDocument]

    static func build(for language: ShionLanguage, now: String) -> ShionLocalizedPreviewData {
        switch language.resolved() {
        case .zhHans:
            return buildSimplifiedChinese(now: now)
        case .ja:
            return buildJapanese(now: now)
        case .en, .system:
            return buildEnglish(now: now)
        }
    }

    // MARK: - 1. English (`en`)

    private static func buildEnglish(now: String) -> ShionLocalizedPreviewData {
        let diffSnippet = "--- a/extensions/format-checker/index.ts\n+++ b/extensions/format-checker/index.ts\n@@ -1,2 +1,3 @@\n-export const strictCheck = false;\n+export function checkFormatting(text: string): FormatReport\n+  return validateBracketsAndLimits(text);"

        return ShionLocalizedPreviewData(
            presenceStatusLine: "5 model slots ready · Set-Diff & Durable Watches synced",
            sampleAudit: SilentAuditEntry(
                auditId: "aud-preview-1",
                targetSystem: .omnifocus,
                actionType: .inboxFiled,
                summary: "Filed 'Review statistical appendix' into Research Seminar project",
                targetItemId: "of-task-101",
                beforeStateSummary: "Project: Inbox",
                afterStateSummary: "Project: Research Seminar · #Shion",
                undoAvailable: true,
                createdAt: now
            ),
            cards: [
                ShionCard(
                    cardId: "card-micro-1",
                    kind: .microAsk,
                    domain: .academicAdmin,
                    priority: .high,
                    status: .pending,
                    title: "Assign Task Destination",
                    summary: "Choose target project for new Inbox item 'Submit spring registration form'.",
                    whyNow: "Captured 18s ago via OmniFocus Inbox sync.",
                    options: [
                        CardOption(optionId: "opt_admin", label: "Academic Admin", recommended: true, effectPreview: "Move to Academic Admin (#Shion)"),
                        CardOption(optionId: "opt_research", label: "Research Lab", effectPreview: "Move to Research Lab (#Shion)")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-prop-1",
                    kind: .proposal,
                    domain: .academicAdmin,
                    priority: .timeSensitive,
                    status: .pending,
                    title: "Missing Course Registration Deadline",
                    summary: "Set-Diff Reconciler found an upcoming registration deadline in the handbook absent from Calendar and OmniFocus.",
                    whyNow: "Window closes in 6 days; zero matching tasks detected.",
                    options: [
                        CardOption(optionId: "opt_add_both", label: "Create Task & Tentative Event", recommended: true, effectPreview: "Add #Shion task + Shion Sub-Calendar block")
                    ],
                    evidence: [
                        EvidenceCite(sourceType: .referenceShelf, label: "Graduate Handbook p.14", snippet: "Course registration period ends on the 22nd at 17:00.")
                    ],
                    dueBy: "2026-12-22T17:00:00Z",
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-disc-1",
                    kind: .discussionInvite,
                    domain: .research,
                    priority: .normal,
                    status: .pending,
                    title: "Seminar Methodology Trade-off",
                    summary: "Advisor raised an alternative mixed-effects model during today's seminar recording.",
                    evidence: [
                        EvidenceCite(sourceType: .audioRecording, label: "Seminar Recording", snippet: "Consider random-slope specification for longitudinal cohorts.", timestampRange: "18:10-19:05 (Astra Fine-Listen Verified)")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-ext-1",
                    kind: .extensionApproval,
                    domain: .tooling,
                    priority: .normal,
                    status: .pending,
                    title: "Enable Manuscript Format Checker",
                    summary: "Validates bracket width, punctuation consistency, and page limits against society guidelines.",
                    markdownDetail: diffSnippet,
                    extensionManifest: ExtensionPermissionManifest(
                        networkDomains: [],
                        mcpTools: ["shelf.readDocument"],
                        eventSubscriptions: ["shelf.indexed"],
                        writesExternalState: false
                    ),
                    extensionTestPassed: true,
                    createdAt: now
                )
            ],
            formalThreads: [
                ThreadSummary(
                    threadId: "thr-preview-1",
                    mode: .pinned,
                    title: "Longitudinal Model Specification",
                    domain: .research,
                    pinnedConsensusSummary: "Consensus: Adopt random-slope linear mixed model (LMM) for primary cohort analysis; verify AIC/BIC gain and run Bayesian hierarchical fork as sensitivity check.",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main (Random-Slope LMM)", headEntryId: "e-12"),
                        ThreadBranchInfo(branchId: "fork-bayes", label: "fork: Bayesian Hierarchical", headEntryId: "e-16", parentEntryId: "e-09"),
                        ThreadBranchInfo(branchId: "fork-gee", label: "fork: GEE Sensitivity", headEntryId: "e-18", parentEntryId: "e-09")
                    ],
                    updatedAt: "2026-12-16T09:28:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-2",
                    mode: .pinned,
                    title: "Spring Term Course & TA Schedule",
                    domain: .academicAdmin,
                    pinnedConsensusSummary: "Tuesday 13:00 slot reserved for Methodology II; zero conflict with seminar hours.",
                    originCardId: "card-prop-0",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-05")
                    ],
                    updatedAt: "2026-12-16T08:40:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-3",
                    mode: .pinned,
                    title: "Annual Travel Miles Transfer Window",
                    domain: .points,
                    pinnedConsensusSummary: "Hold conversion until +15% seasonal campaign opens; durable watch active.",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-04")
                    ],
                    updatedAt: "2026-12-15T19:15:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-4",
                    mode: .pinned,
                    title: "Camera-Ready LaTeX Build Pipeline",
                    domain: .tooling,
                    pinnedConsensusSummary: "Automated PDF/A font embedding and bibliography check verified.",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-03")
                    ],
                    updatedAt: "2026-12-15T16:10:00Z"
                )
            ],
            multiModelTurn: ShionConversationTurn(
                turnId: "turn-compare-1",
                threadId: "thr-preview-1",
                branchId: "main",
                userPrompt: "Compare random-slope LMM, Bayesian hierarchical shrinkage, and GEE robustness when 12% of Week-8 cohort observations are missing at random (MAR).",
                attachments: [
                    AttachmentRef(
                        attachmentId: "att-cohort-csv",
                        filename: "cohort_retention_summary.csv",
                        mimeType: "text/csv",
                        sizeBytes: 48_200,
                        sourceHint: .dragDrop
                    )
                ],
                requestedCompareModels: [.claudeOpus, .gptCodex, .geminiNeon],
                modelOrder: [.claudeOpus, .gptCodex, .geminiNeon],
                responsesByModel: [
                    .claudeOpus: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12a",
                        modelId: .claudeOpus,
                        text: "**Likelihood Unbiasedness under MAR**\nRandom-slope LMM via REML remains unbiased under MAR without explicit imputation weights. Partial pooling stabilizes individual trajectories for participants missing Week-8 follow-up.\n\n• **Recommendation**: Keep random-slope LMM as primary estimand; report intraclass correlation (ICC = 0.41).",
                        thinkingText: "Checking MAR likelihood factorization across random-intercept vs random-slope covariance matrices.",
                        toolActivities: [
                            ShionToolActivity(id: "ta-1", toolName: "zotero.search", summary: "Matched 3 mixed-effects methodology notes", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    ),
                    .gptCodex: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12b",
                        modelId: .gptCodex,
                        text: "**Power & ΔAIC Simulation (N = 48)**\nMonte Carlo check across 1,000 MAR cohorts shows random-slope LMM achieves **0.89 power** (`ΔAIC = -11.4` vs random-intercept).\n\n• **GEE Caveat**: Standard GEE assumes MCAR unless paired with inverse-probability weights (IPW), inflating small-sample SEs.",
                        thinkingText: "Evaluating small-sample Kenward-Roger degrees-of-freedom adjustment vs sandwich estimator variance.",
                        toolActivities: [
                            ShionToolActivity(id: "ta-2", toolName: "stats.power_check", summary: "Simulated power=0.89 at N=48, 12% MAR", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: false
                    ),
                    .geminiNeon: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12c",
                        modelId: .geminiNeon,
                        text: "**Manuscript Reporting Synthesis**\nSociety guidelines favor transparent sensitivity pairing:\n\n1. **Main Text**: REML random-slope LMM with Kenward-Roger CI.\n2. **Appendix (`/fork`)**: Weakly-informative LKJ(2) Bayesian hierarchical model confirming posterior slope stability.",
                        thinkingText: "Cross-referencing society statistical reporting anchors from Reference Shelf.",
                        toolActivities: [
                            ShionToolActivity(id: "ta-3", toolName: "shelf.anchor_lookup", summary: "Verified society statistical checklist", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    )
                ],
                isComplete: true,
                createdAt: "2026-12-16T09:27:00Z"
            ),
            scratchThread: ThreadSummary(
                threadId: "thr-scratch-preview",
                mode: .scratch,
                title: "Friday Registration & Calendar Conflict Check",
                domain: .academicAdmin,
                activeBranchId: "main",
                autoArchiveAt: "2026-12-16T21:25:00Z",
                updatedAt: "2026-12-16T09:25:00Z"
            ),
            scratchTurn: ShionConversationTurn(
                turnId: "turn-scratch-1",
                threadId: "thr-scratch-preview",
                branchId: "main",
                userPrompt: "Check what needs to be submitted before Friday's registration cutoff and verify my afternoon calendar has no conflicts.",
                requestedCompareModels: [],
                modelOrder: [.gpt63Astra],
                responsesByModel: [
                    .gpt63Astra: ShionModelStreamResponse(
                        turnId: "turn-scratch-1",
                        entryId: "e-scr-1",
                        modelId: .gpt63Astra,
                        text: "• **Required Form**: Graduate Handbook p.14 specifies online registration closes on the 22nd at **17:00**.\n• **Calendar Check**: Friday 14:00–16:30 is completely open across Primary and Shion Sub-Calendar — ready to block 30m for portal submission…",
                        toolActivities: [
                            ShionToolActivity(id: "ta-scr-1", toolName: "reconciler.quick_diff", summary: "Checked iCloud Calendar & Reference Shelf (0 conflicts)", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: true
                    )
                ],
                isComplete: false,
                createdAt: "2026-12-16T09:25:00Z"
            ),
            watches: [
                LongHorizonWatch(
                    watchId: "watch-preview-1",
                    domain: .research,
                    title: "Annual Conference Paper #204 Submission",
                    status: .watching,
                    stages: [
                        WatchStage(stageId: "submitted", label: "Submitted", status: .completed, completedAt: "2026-11-20T08:00:00Z"),
                        WatchStage(stageId: "under_review", label: "Under Review", status: .active, expectedDate: "2027-01-15"),
                        WatchStage(stageId: "camera_ready", label: "Camera Ready", status: .upcoming, expectedDate: "2027-02-10")
                    ],
                    wakeConditions: [
                        "Inbound email matching society review notification",
                        "Fallback deadline alarm on 2027-01-15"
                    ],
                    linkedOmnifocusTaskId: "of-watch-204",
                    nextFallbackCheckAt: "2027-01-15T09:00:00Z",
                    updatedAt: now
                ),
                LongHorizonWatch(
                    watchId: "watch-preview-2",
                    domain: .points,
                    title: "Quarterly Reward Tier & Bonus Settlement",
                    status: .actionNeeded,
                    stages: [
                        WatchStage(stageId: "qualifying", label: "Spend Verified", status: .completed, completedAt: "2026-12-01T09:00:00Z"),
                        WatchStage(stageId: "bonus_post", label: "Bonus Posting", status: .active, expectedDate: "2026-12-20"),
                        WatchStage(stageId: "transfer", label: "Mile Conversion", status: .upcoming, expectedDate: "2027-01-10")
                    ],
                    wakeConditions: [
                        "Monthly statement ledger update detected",
                        "Fallback check on 2026-12-21"
                    ],
                    linkedOmnifocusTaskId: "of-watch-309",
                    nextFallbackCheckAt: "2026-12-21T09:00:00Z",
                    updatedAt: "2026-12-16T08:30:00Z"
                )
            ],
            referenceDocs: [
                ReferenceDocument(
                    docId: "doc-preview-1",
                    title: "Graduate Academic Handbook (2026–2027)",
                    category: .universityHandbook,
                    validFrom: "2026-04-01",
                    validUntil: "2027-03-31",
                    extractedAnchorsCount: 24,
                    indexedAt: now
                ),
                ReferenceDocument(
                    docId: "doc-preview-2",
                    title: "Spring Term Course & Seminar Timetable",
                    category: .courseTimetable,
                    validFrom: "2027-01-05",
                    validUntil: "2027-05-30",
                    extractedAnchorsCount: 16,
                    indexedAt: "2026-12-14T11:00:00Z"
                ),
                ReferenceDocument(
                    docId: "doc-preview-3",
                    title: "Society Camera-Ready Formatting Guidelines",
                    category: .societyTemplate,
                    validFrom: "2026-10-01",
                    validUntil: "2027-03-01",
                    extractedAnchorsCount: 11,
                    indexedAt: "2026-12-10T15:30:00Z"
                )
            ]
        )
    }

    // MARK: - 2. Simplified Chinese (`zh-Hans`)

    private static func buildSimplifiedChinese(now: String) -> ShionLocalizedPreviewData {
        let diffSnippet = "--- a/extensions/format-checker/index.ts\n+++ b/extensions/format-checker/index.ts\n@@ -1,2 +1,3 @@\n-export const strictCheck = false;\n+export function checkFormatting(text: string): FormatReport\n+  return validateBracketsAndLimits(text);"

        return ShionLocalizedPreviewData(
            presenceStatusLine: "5 个模型槽位就绪 · 集合差与长周期守望已同步",
            sampleAudit: SilentAuditEntry(
                auditId: "aud-preview-1",
                targetSystem: .omnifocus,
                actionType: .inboxFiled,
                summary: "已将「复核统计附录推导」静默归档至「课题研讨会」项目",
                targetItemId: "of-task-101",
                beforeStateSummary: "项目：收件匣",
                afterStateSummary: "项目：课题研讨会 · #Shion",
                undoAvailable: true,
                createdAt: now
            ),
            cards: [
                ShionCard(
                    cardId: "card-micro-1",
                    kind: .microAsk,
                    domain: .academicAdmin,
                    priority: .high,
                    status: .pending,
                    title: "选择新任务的归属项目",
                    summary: "收件匣新增「提交春季学期选课确认单」，请选择目标项目。",
                    whyNow: "18 秒前通过 OmniFocus 收件匣同步捕获。",
                    options: [
                        CardOption(optionId: "opt_admin", label: "教务行政", recommended: true, effectPreview: "归入「教务行政」(#Shion)"),
                        CardOption(optionId: "opt_research", label: "学术研究", effectPreview: "归入「学术研究」(#Shion)")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-prop-1",
                    kind: .proposal,
                    domain: .academicAdmin,
                    priority: .timeSensitive,
                    status: .pending,
                    title: "发现遗漏的选课截止日期",
                    summary: "集合差对齐引擎在培养手册中检出即将截止的选课窗口，但主日历与 OmniFocus 均无对应安排。",
                    whyNow: "距离窗口关闭仅剩 6 天，尚未检索到匹配任务。",
                    options: [
                        CardOption(optionId: "opt_add_both", label: "创建任务与待定日程", recommended: true, effectPreview: "新建 #Shion 任务 + 写入 Shion 建议日历")
                    ],
                    evidence: [
                        EvidenceCite(sourceType: .referenceShelf, label: "研究生培养手册 第 14 页", snippet: "春季学期网上选课确认将于本月 22 日 17:00 截止。")
                    ],
                    dueBy: "2026-12-22T17:00:00Z",
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-disc-1",
                    kind: .discussionInvite,
                    domain: .research,
                    priority: .normal,
                    status: .pending,
                    title: "研讨会统计建模方案取舍",
                    summary: "今日组会录音中探讨了针对纵向队列的另一种混合效应模型设定。",
                    evidence: [
                        EvidenceCite(sourceType: .audioRecording, label: "组会研讨录音", snippet: "纵向追踪队列建议补充随机斜率设定对比。", timestampRange: "18:10-19:05（Astra 精听核验）")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-ext-1",
                    kind: .extensionApproval,
                    domain: .tooling,
                    priority: .normal,
                    status: .pending,
                    title: "启用文稿排版规范校验扩展",
                    summary: "依据学会投稿指南，自动校验全半角括号、标点一致性与页数上限。",
                    markdownDetail: diffSnippet,
                    extensionManifest: ExtensionPermissionManifest(
                        networkDomains: [],
                        mcpTools: ["shelf.readDocument"],
                        eventSubscriptions: ["shelf.indexed"],
                        writesExternalState: false
                    ),
                    extensionTestPassed: true,
                    createdAt: now
                )
            ],
            formalThreads: [
                ThreadSummary(
                    threadId: "thr-preview-1",
                    mode: .pinned,
                    title: "纵向队列混合效应模型设定",
                    domain: .research,
                    pinnedConsensusSummary: "阶段共识：主分析采用随机斜率线性混合模型（REML LMM），核验 AIC/BIC 增益，并通过 /fork 分支运行贝叶斯分层模型做稳健性检验。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main (随机斜率 LMM)", headEntryId: "e-12"),
                        ThreadBranchInfo(branchId: "fork-bayes", label: "fork: 贝叶斯分层模型", headEntryId: "e-16", parentEntryId: "e-09"),
                        ThreadBranchInfo(branchId: "fork-gee", label: "fork: GEE 稳健性检验", headEntryId: "e-18", parentEntryId: "e-09")
                    ],
                    updatedAt: "2026-12-16T09:28:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-2",
                    mode: .pinned,
                    title: "春季学期排课与助教时间核对",
                    domain: .academicAdmin,
                    pinnedConsensusSummary: "周二 13:00 时段已预留给方法论 II，与研讨会时段零冲突。",
                    originCardId: "card-prop-0",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-05")
                    ],
                    updatedAt: "2026-12-16T08:40:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-3",
                    mode: .pinned,
                    title: "年度航空里程加赠兑换窗口",
                    domain: .points,
                    pinnedConsensusSummary: "暂缓积分兑换直至 +15% 季度加赠活动开启；长周期守望已激活。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-04")
                    ],
                    updatedAt: "2026-12-15T19:15:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-4",
                    mode: .pinned,
                    title: "终稿 LaTeX 自动化编译流水线",
                    domain: .tooling,
                    pinnedConsensusSummary: "PDF/A 字体嵌入与参考文献格式自动化检查已全部通过。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-03")
                    ],
                    updatedAt: "2026-12-15T16:10:00Z"
                )
            ],
            multiModelTurn: ShionConversationTurn(
                turnId: "turn-compare-1",
                threadId: "thr-preview-1",
                branchId: "main",
                userPrompt: "当第 8 周队列随访存在 12% 随机缺失（MAR）时，并排对比随机斜率 LMM、贝叶斯分层收缩与 GEE 的估计稳健性。",
                attachments: [
                    AttachmentRef(
                        attachmentId: "att-cohort-csv",
                        filename: "cohort_retention_summary.csv",
                        mimeType: "text/csv",
                        sizeBytes: 48_200,
                        sourceHint: .dragDrop
                    )
                ],
                requestedCompareModels: [.claudeOpus, .gptCodex, .geminiNeon],
                modelOrder: [.claudeOpus, .gptCodex, .geminiNeon],
                responsesByModel: [
                    .claudeOpus: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12a",
                        modelId: .claudeOpus,
                        text: "**MAR 机制下的似然无偏性**\n基于 REML 的随机斜率 LMM 在 MAR 假设下无需额外插补权重即可保持无偏估计，部分池化能有效稳定缺失第 8 周随访个体的轨迹方差。\n\n• **建议**：主效应采用随机斜率 LMM，同时报告组内相关系数（ICC = 0.41）。",
                        thinkingText: "正在推导 MAR 条件下随机截距与随机斜率协方差矩阵的似然分解。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-1", toolName: "zotero.search", summary: "已匹配 3 篇混合效应模型方法学笔记", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    ),
                    .gptCodex: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12b",
                        modelId: .gptCodex,
                        text: "**统计功效与 ΔAIC 模拟 (N = 48)**\n1,000 组 MAR 队列蒙特卡洛模拟显示随机斜率 LMM 达到 **0.89 检验功效**（较随机截距 `ΔAIC = -11.4`）。\n\n• **GEE 风险提示**：标准 GEE 默认依赖 MCAR，若不配合逆概率加权（IPW）会放大中小样本标准误。",
                        thinkingText: "评估小样本 Kenward-Roger 自由度修正与三明治方差估计量的偏差。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-2", toolName: "stats.power_check", summary: "模拟检验功效 power=0.89 (N=48, 12% MAR)", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: false
                    ),
                    .geminiNeon: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12c",
                        modelId: .geminiNeon,
                        text: "**论文结果汇报建议**\n学会统计规范推荐主模型与敏感性分支成对呈现：\n\n1. **正文主模型**：REML 随机斜率 LMM（附 Kenward-Roger 置信区间）。\n2. **附录 (`/fork`)**：弱信息先验 LKJ(2) 贝叶斯分层模型，佐证后验斜率稳定性。",
                        thinkingText: "交叉比对参考资料架中的学会统计汇报核查清单。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-3", toolName: "shelf.anchor_lookup", summary: "已核验学会统计汇报规范清单", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    )
                ],
                isComplete: true,
                createdAt: "2026-12-16T09:27:00Z"
            ),
            scratchThread: ThreadSummary(
                threadId: "thr-scratch-preview",
                mode: .scratch,
                title: "周五选课截止与下午日程冲突核查",
                domain: .academicAdmin,
                activeBranchId: "main",
                autoArchiveAt: "2026-12-16T21:25:00Z",
                updatedAt: "2026-12-16T09:25:00Z"
            ),
            scratchTurn: ShionConversationTurn(
                turnId: "turn-scratch-1",
                threadId: "thr-scratch-preview",
                branchId: "main",
                userPrompt: "核查周五选课截止前需要提交的材料，并确认我周五下午的日历没有时间冲突。",
                requestedCompareModels: [],
                modelOrder: [.gpt63Astra],
                responsesByModel: [
                    .gpt63Astra: ShionModelStreamResponse(
                        turnId: "turn-scratch-1",
                        entryId: "e-scr-1",
                        modelId: .gpt63Astra,
                        text: "• **待交材料**：《研究生培养手册》第 14 页注明网上选课确认将于 22 日 **17:00** 截止。\n• **日历核验**：周五 14:00–16:30 主日历与 Shion 建议日历均无冲突，可预留 30 分钟完成提交…",
                        toolActivities: [
                            ShionToolActivity(id: "ta-scr-1", toolName: "reconciler.quick_diff", summary: "已核对 iCloud 日历与参考资料架（0 处冲突）", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: true
                    )
                ],
                isComplete: false,
                createdAt: "2026-12-16T09:25:00Z"
            ),
            watches: [
                LongHorizonWatch(
                    watchId: "watch-preview-1",
                    domain: .research,
                    title: "年度学术会议论文 #204 审稿追踪",
                    status: .watching,
                    stages: [
                        WatchStage(stageId: "submitted", label: "已投稿", status: .completed, completedAt: "2026-11-20T08:00:00Z"),
                        WatchStage(stageId: "under_review", label: "同行审稿中", status: .active, expectedDate: "2027-01-15"),
                        WatchStage(stageId: "camera_ready", label: "终稿提交", status: .upcoming, expectedDate: "2027-02-10")
                    ],
                    wakeConditions: [
                        "收到匹配学会审稿结果通知的收件触发",
                        "2027-01-15 兜底期限提醒闹钟"
                    ],
                    linkedOmnifocusTaskId: "of-watch-204",
                    nextFallbackCheckAt: "2027-01-15T09:00:00Z",
                    updatedAt: now
                ),
                LongHorizonWatch(
                    watchId: "watch-preview-2",
                    domain: .points,
                    title: "季度积分等级与加赠入账追踪",
                    status: .actionNeeded,
                    stages: [
                        WatchStage(stageId: "qualifying", label: "消费达标", status: .completed, completedAt: "2026-12-01T09:00:00Z"),
                        WatchStage(stageId: "bonus_post", label: "加赠入账", status: .active, expectedDate: "2026-12-20"),
                        WatchStage(stageId: "transfer", label: "里程兑换", status: .upcoming, expectedDate: "2027-01-10")
                    ],
                    wakeConditions: [
                        "检测到月度积分账单明细更新",
                        "2026-12-21 兜底期限复核"
                    ],
                    linkedOmnifocusTaskId: "of-watch-309",
                    nextFallbackCheckAt: "2026-12-21T09:00:00Z",
                    updatedAt: "2026-12-16T08:30:00Z"
                )
            ],
            referenceDocs: [
                ReferenceDocument(
                    docId: "doc-preview-1",
                    title: "研究生培养与教务手册 (2026–2027)",
                    category: .universityHandbook,
                    validFrom: "2026-04-01",
                    validUntil: "2027-03-31",
                    extractedAnchorsCount: 24,
                    indexedAt: now
                ),
                ReferenceDocument(
                    docId: "doc-preview-2",
                    title: "春季学期课程与研讨会时间表",
                    category: .courseTimetable,
                    validFrom: "2027-01-05",
                    validUntil: "2027-05-30",
                    extractedAnchorsCount: 16,
                    indexedAt: "2026-12-14T11:00:00Z"
                ),
                ReferenceDocument(
                    docId: "doc-preview-3",
                    title: "学术学会终稿排版格式规范",
                    category: .societyTemplate,
                    validFrom: "2026-10-01",
                    validUntil: "2027-03-01",
                    extractedAnchorsCount: 11,
                    indexedAt: "2026-12-10T15:30:00Z"
                )
            ]
        )
    }

    // MARK: - 3. Japanese (`ja`)

    private static func buildJapanese(now: String) -> ShionLocalizedPreviewData {
        let diffSnippet = "--- a/extensions/format-checker/index.ts\n+++ b/extensions/format-checker/index.ts\n@@ -1,2 +1,3 @@\n-export const strictCheck = false;\n+export function checkFormatting(text: string): FormatReport\n+  return validateBracketsAndLimits(text);"

        return ShionLocalizedPreviewData(
            presenceStatusLine: "5 モデルスロット待機完了 · 集合差分と長期ウォッチ同期済み",
            sampleAudit: SilentAuditEntry(
                auditId: "aud-preview-1",
                targetSystem: .omnifocus,
                actionType: .inboxFiled,
                summary: "「統計付録の検証」を「研究室ゼミ」プロジェクトへ自動仕分け",
                targetItemId: "of-task-101",
                beforeStateSummary: "プロジェクト: 受信箱",
                afterStateSummary: "プロジェクト: 研究室ゼミ · #Shion",
                undoAvailable: true,
                createdAt: now
            ),
            cards: [
                ShionCard(
                    cardId: "card-micro-1",
                    kind: .microAsk,
                    domain: .academicAdmin,
                    priority: .high,
                    status: .pending,
                    title: "新規タスクの振り分け先を選択",
                    summary: "受信箱の「春学期 履修登録確認票を提出」の保存先プロジェクトを選択してください。",
                    whyNow: "18秒前に OmniFocus 受信箱の同期で検出。",
                    options: [
                        CardOption(optionId: "opt_admin", label: "教務・学務", recommended: true, effectPreview: "「教務・学務」へ移動 (#Shion)"),
                        CardOption(optionId: "opt_research", label: "研究プロジェクト", effectPreview: "「研究プロジェクト」へ移動 (#Shion)")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-prop-1",
                    kind: .proposal,
                    domain: .academicAdmin,
                    priority: .timeSensitive,
                    status: .pending,
                    title: "未登録の履修登録締切を検出",
                    summary: "集合差分エンジンが履修便覧から締切日を検出しましたが、カレンダーと OmniFocus に予定がありません。",
                    whyNow: "締切まで残り6日・該当タスク未登録。",
                    options: [
                        CardOption(optionId: "opt_add_both", label: "タスクと仮予定を同時作成", recommended: true, effectPreview: "#Shion タスク追加 + 提案カレンダー登録")
                    ],
                    evidence: [
                        EvidenceCite(sourceType: .referenceShelf, label: "大学院履修便覧 p.14", snippet: "春学期のオンライン履修登録は22日 17:00に締め切られます。")
                    ],
                    dueBy: "2026-12-22T17:00:00Z",
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-disc-1",
                    kind: .discussionInvite,
                    domain: .research,
                    priority: .normal,
                    status: .pending,
                    title: "ゼミ録音からの統計モデル比較検討",
                    summary: "本日のゼミ録音にて、縦断コホートに対する代替の混合効果モデル案が提示されました。",
                    evidence: [
                        EvidenceCite(sourceType: .audioRecording, label: "ゼミ音声録音", snippet: "縦断データにはランダム傾きモデルの適用も検討すべき。", timestampRange: "18:10-19:05 (Astra 精聴検証済)")
                    ],
                    createdAt: now
                ),
                ShionCard(
                    cardId: "card-ext-1",
                    kind: .extensionApproval,
                    domain: .tooling,
                    priority: .normal,
                    status: .pending,
                    title: "原稿フォーマット検証拡張機能の有効化",
                    summary: "学会投稿規定に基づき、括弧の全角・半角、句読点の統一、ページ上限を自動検証します。",
                    markdownDetail: diffSnippet,
                    extensionManifest: ExtensionPermissionManifest(
                        networkDomains: [],
                        mcpTools: ["shelf.readDocument"],
                        eventSubscriptions: ["shelf.indexed"],
                        writesExternalState: false
                    ),
                    extensionTestPassed: true,
                    createdAt: now
                )
            ],
            formalThreads: [
                ThreadSummary(
                    threadId: "thr-preview-1",
                    mode: .pinned,
                    title: "縦断コホート混合効果モデルの定式化",
                    domain: .research,
                    pinnedConsensusSummary: "合意事項: 主解析にはランダム傾き線形混合モデル（REML LMM）を採用し、AIC/BIC 改善を確認の上、/fork ブランチでベイズ階層モデルによる感度分析を実施する。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main (ランダム傾き LMM)", headEntryId: "e-12"),
                        ThreadBranchInfo(branchId: "fork-bayes", label: "fork: ベイズ階層モデル", headEntryId: "e-16", parentEntryId: "e-09"),
                        ThreadBranchInfo(branchId: "fork-gee", label: "fork: GEE 感度分析", headEntryId: "e-18", parentEntryId: "e-09")
                    ],
                    updatedAt: "2026-12-16T09:28:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-2",
                    mode: .pinned,
                    title: "春学期 講義・TA スケジュール調整",
                    domain: .academicAdmin,
                    pinnedConsensusSummary: "火曜 13:00 枠を研究方法論 II に確保済み。ゼミ時間との重複なし。",
                    originCardId: "card-prop-0",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-05")
                    ],
                    updatedAt: "2026-12-16T08:40:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-3",
                    mode: .pinned,
                    title: "年次マイル増量交換キャンペーン戦略",
                    domain: .points,
                    pinnedConsensusSummary: "+15% 増量期間開始まで移行を保留。長期ウォッチ稼働中。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-04")
                    ],
                    updatedAt: "2026-12-15T19:15:00Z"
                ),
                ThreadSummary(
                    threadId: "thr-preview-4",
                    mode: .pinned,
                    title: "カメラレディ LaTeX 自動ビルド環境",
                    domain: .tooling,
                    pinnedConsensusSummary: "PDF/A フォント埋込および文献リスト自動検査の動作を確認済み。",
                    activeBranchId: "main",
                    branches: [
                        ThreadBranchInfo(branchId: "main", label: "main", headEntryId: "e-03")
                    ],
                    updatedAt: "2026-12-15T16:10:00Z"
                )
            ],
            multiModelTurn: ShionConversationTurn(
                turnId: "turn-compare-1",
                threadId: "thr-preview-1",
                branchId: "main",
                userPrompt: "第8週の追跡データに 12% のランダム欠測（MAR）がある場合、ランダム傾き LMM・ベイズ階層縮小推定・GEE の頑健性を並列比較せよ。",
                attachments: [
                    AttachmentRef(
                        attachmentId: "att-cohort-csv",
                        filename: "cohort_retention_summary.csv",
                        mimeType: "text/csv",
                        sizeBytes: 48_200,
                        sourceHint: .dragDrop
                    )
                ],
                requestedCompareModels: [.claudeOpus, .gptCodex, .geminiNeon],
                modelOrder: [.claudeOpus, .gptCodex, .geminiNeon],
                responsesByModel: [
                    .claudeOpus: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12a",
                        modelId: .claudeOpus,
                        text: "**MAR 下における尤度の不偏性**\nREML によるランダム傾き LMM は MAR 仮定のもとで明示的な補完重みなしに不偏性を維持し、部分プーリングが第8週欠測個体の軌跡を安定化させます。\n\n• **推奨**: 主推定量にランダム傾き LMM を採用し、級内相関係数（ICC = 0.41）を併記。",
                        thinkingText: "MAR 仮定下でのランダム切片 vs ランダム傾き共分散構造の尤度分解を検証中。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-1", toolName: "zotero.search", summary: "混合効果モデルの方法論ノート 3 件と照合", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    ),
                    .gptCodex: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12b",
                        modelId: .gptCodex,
                        text: "**検出力と ΔAIC シミュレーション (N = 48)**\n1,000 コホートのモンテカルロ検証でランダム傾き LMM は **検出力 0.89** を達成（ランダム切片比 `ΔAIC = -11.4`）。\n\n• **GEE の注意点**: 標準 GEE は MCAR を前提とするため、逆確率重み付け（IPW）なしでは小標本標準誤差が膨張します。",
                        thinkingText: "小標本 Kenward-Roger 自由度補正とサンドイッチ分散推定量のバイアスを比較中。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-2", toolName: "stats.power_check", summary: "検出力 power=0.89 を確認 (N=48, 12% MAR)", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: false
                    ),
                    .geminiNeon: ShionModelStreamResponse(
                        turnId: "turn-compare-1",
                        entryId: "e-12c",
                        modelId: .geminiNeon,
                        text: "**学会投稿向けの報告構成**\n学会ガイドラインは主解析と感度分析の透明な併記を推奨しています：\n\n1. **本文主解析**: REML ランダム傾き LMM（Kenward-Roger 信頼区間）。\n2. **付録 (`/fork`)**: 弱情報事前分布 LKJ(2) ベイズ階層モデルで事後傾きの安定性を確認。",
                        thinkingText: "参考資料棚の学会統計報告チェックリストと照合中。",
                        toolActivities: [
                            ShionToolActivity(id: "ta-3", toolName: "shelf.anchor_lookup", summary: "学会統計報告チェックリストを検証済", isRunning: false)
                        ],
                        recalledFactsCount: 4,
                        isStreaming: false
                    )
                ],
                isComplete: true,
                createdAt: "2026-12-16T09:27:00Z"
            ),
            scratchThread: ThreadSummary(
                threadId: "thr-scratch-preview",
                mode: .scratch,
                title: "金曜の履修締切と午後の予定重複チェック",
                domain: .academicAdmin,
                activeBranchId: "main",
                autoArchiveAt: "2026-12-16T21:25:00Z",
                updatedAt: "2026-12-16T09:25:00Z"
            ),
            scratchTurn: ShionConversationTurn(
                turnId: "turn-scratch-1",
                threadId: "thr-scratch-preview",
                branchId: "main",
                userPrompt: "金曜の履修締切までに提出すべき書類を確認し、午後のカレンダーに予定の重複がないか検証して。",
                requestedCompareModels: [],
                modelOrder: [.gpt63Astra],
                responsesByModel: [
                    .gpt63Astra: ShionModelStreamResponse(
                        turnId: "turn-scratch-1",
                        entryId: "e-scr-1",
                        modelId: .gpt63Astra,
                        text: "• **提出書類**: 『大学院履修便覧』p.14 により、オンライン履修登録は22日 **17:00** 締切です。\n• **予定照合**: 金曜 14:00–16:30 はメイン・提案カレンダーともに空き時間で、30分の提出枠を確保可能です…",
                        toolActivities: [
                            ShionToolActivity(id: "ta-scr-1", toolName: "reconciler.quick_diff", summary: "iCloud カレンダーと参考資料棚を照合済（重複 0 件）", isRunning: false)
                        ],
                        recalledFactsCount: 3,
                        isStreaming: true
                    )
                ],
                isComplete: false,
                createdAt: "2026-12-16T09:25:00Z"
            ),
            watches: [
                LongHorizonWatch(
                    watchId: "watch-preview-1",
                    domain: .research,
                    title: "年次学会論文 #204 査読トラッキング",
                    status: .watching,
                    stages: [
                        WatchStage(stageId: "submitted", label: "投稿完了", status: .completed, completedAt: "2026-11-20T08:00:00Z"),
                        WatchStage(stageId: "under_review", label: "査読中", status: .active, expectedDate: "2027-01-15"),
                        WatchStage(stageId: "camera_ready", label: "カメラレディ", status: .upcoming, expectedDate: "2027-02-10")
                    ],
                    wakeConditions: [
                        "学会からの査読結果通知メール着信トリガー",
                        "2027-01-15 期限フォールバックアラーム"
                    ],
                    linkedOmnifocusTaskId: "of-watch-204",
                    nextFallbackCheckAt: "2027-01-15T09:00:00Z",
                    updatedAt: now
                ),
                LongHorizonWatch(
                    watchId: "watch-preview-2",
                    domain: .points,
                    title: "四半期ポイントランク & ボーナス付与確認",
                    status: .actionNeeded,
                    stages: [
                        WatchStage(stageId: "qualifying", label: "利用達成", status: .completed, completedAt: "2026-12-01T09:00:00Z"),
                        WatchStage(stageId: "bonus_post", label: "ボーナス付与", status: .active, expectedDate: "2026-12-20"),
                        WatchStage(stageId: "transfer", label: "マイル交換", status: .upcoming, expectedDate: "2027-01-10")
                    ],
                    wakeConditions: [
                        "月次明細台帳の更新を検出",
                        "2026-12-21 期限フォールバック確認"
                    ],
                    linkedOmnifocusTaskId: "of-watch-309",
                    nextFallbackCheckAt: "2026-12-21T09:00:00Z",
                    updatedAt: "2026-12-16T08:30:00Z"
                )
            ],
            referenceDocs: [
                ReferenceDocument(
                    docId: "doc-preview-1",
                    title: "大学院履修・学務便覧 (2026–2027)",
                    category: .universityHandbook,
                    validFrom: "2026-04-01",
                    validUntil: "2027-03-31",
                    extractedAnchorsCount: 24,
                    indexedAt: now
                ),
                ReferenceDocument(
                    docId: "doc-preview-2",
                    title: "春学期 講義・ゼミ時間割",
                    category: .courseTimetable,
                    validFrom: "2027-01-05",
                    validUntil: "2027-05-30",
                    extractedAnchorsCount: 16,
                    indexedAt: "2026-12-14T11:00:00Z"
                ),
                ReferenceDocument(
                    docId: "doc-preview-3",
                    title: "年次学会 カメラレディ執筆規定",
                    category: .societyTemplate,
                    validFrom: "2026-10-01",
                    validUntil: "2027-03-01",
                    extractedAnchorsCount: 11,
                    indexedAt: "2026-12-10T15:30:00Z"
                )
            ]
        )
    }
}
