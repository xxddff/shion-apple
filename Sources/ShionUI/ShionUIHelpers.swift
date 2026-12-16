import Foundation
import SwiftUI
import ShionProtocol

/// Parsed line of a unified diff or markdown detail block for monospaced rendering in Extension Approval & Proposal cards.
public struct ShionUnifiedDiffLine: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case fileHeader
        case hunkHeader
        case addition
        case deletion
        case context
    }

    public let id: Int
    public let text: String
    public let kind: Kind

    public static func parse(_ rawText: String) -> [ShionUnifiedDiffLine] {
        let lines = rawText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return lines.enumerated().map { index, line in
            let kind: Kind
            if line.hasPrefix("+++") || line.hasPrefix("---") {
                kind = .fileHeader
            } else if line.hasPrefix("@@") {
                kind = .hunkHeader
            } else if line.hasPrefix("+") {
                kind = .addition
            } else if line.hasPrefix("-") {
                kind = .deletion
            } else {
                kind = .context
            }
            return ShionUnifiedDiffLine(id: index, text: line, kind: kind)
        }
    }

    public var foregroundColor: Color {
        switch kind {
        case .fileHeader: return .secondary
        case .hunkHeader: return .indigo
        case .addition: return .green
        case .deletion: return .red
        case .context: return .primary
        }
    }

    public var backgroundTint: Color {
        switch kind {
        case .addition: return Color.green.opacity(0.12)
        case .deletion: return Color.red.opacity(0.12)
        case .hunkHeader: return Color.indigo.opacity(0.10)
        case .fileHeader, .context: return .clear
        }
    }
}

/// Pure sidebar filtering and DomainTag grouping rules enforcing zero scratch-thread clutter.
public enum ShionThreadFilter {
    /// Returns only pinned threads and card-upgraded threads; excludes ephemeral scratch threads.
    public static func sidebarThreads(from threads: [ThreadSummary]) -> [ThreadSummary] {
        threads
            .filter { $0.mode == .pinned || $0.originCardId != nil }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public struct DomainGroup: Identifiable, Sendable, Equatable {
        public var id: DomainTag { domain }
        public let domain: DomainTag
        public let threads: [ThreadSummary]
    }

    /// Groups sidebar-eligible threads by DomainTag in canonical order, omitting empty groups.
    public static func groupedByDomain(_ threads: [ThreadSummary]) -> [DomainGroup] {
        let eligible = sidebarThreads(from: threads)
        return DomainTag.allCases.compactMap { domain in
            let matching = eligible.filter { $0.domain == domain }
            guard !matching.isEmpty else { return nil }
            return DomainGroup(domain: domain, threads: matching)
        }
    }

    /// Selects high-priority pending micro-ask cards suitable for the Quick Ask floating resolve strip.
    public static func highPriorityMicroAsks(from cards: [ShionCard]) -> [ShionCard] {
        cards.filter { card in
            guard card.status == .pending, card.kind == .microAsk else { return false }
            switch card.priority {
            case .high, .timeSensitive:
                return true
            case .normal, .none:
                return false
            }
        }
    }
}

/// Manages multi-model `compareModels` selection pills with a strict upper bound (up to 3 models side-by-side).
public enum ShionCompareModelSelection {
    public static let maxModels = 3

    public static func toggle(
        _ slot: ModelSlotId,
        in current: [ModelSlotId],
        maxCount: Int = maxModels
    ) -> [ModelSlotId] {
        guard slot != .auto, slot != .azureTriage else {
            return current
        }
        if let existingIndex = current.firstIndex(of: slot) {
            var copy = current
            copy.remove(at: existingIndex)
            return copy
        }
        guard current.count < maxCount else {
            return current
        }
        return current + [slot]
    }
}

/// Generic, public-safe sample fixtures for SwiftUI Previews and UI unit tests.
public enum ShionSampleFixtures {
    public static let sampleModels: [ModelSlotStatus] = [
        ModelSlotStatus(slotId: .auto, displayName: "Auto Router", provider: .openaiAcp, available: true),
        ModelSlotStatus(slotId: .gptCodex, displayName: "GPT Codex", provider: .openaiAcp, available: true),
        ModelSlotStatus(slotId: .gpt63Astra, displayName: "GPT-6.3 Astra", provider: .openaiAcp, available: true),
        ModelSlotStatus(slotId: .claudeOpus, displayName: "Claude Opus", provider: .anthropicAcp, available: true),
        ModelSlotStatus(slotId: .geminiNeon, displayName: "Gemini Neon", provider: .googleAcp, available: true)
    ]

    public static let sampleAudits: [SilentAuditEntry] = [
        SilentAuditEntry(
            auditId: "audit-sample-1",
            targetSystem: .omnifocus,
            actionType: .inboxFiled,
            summary: "Filed 'Prepare seminar literature matrix' into Research > Weekly Seminar",
            targetItemId: "of-task-101",
            beforeStateSummary: "Inbox (unassigned)",
            afterStateSummary: "Project: Weekly Seminar · Tag: #Shion",
            undoAvailable: true,
            createdAt: "2026-12-16T09:12:00Z"
        ),
        SilentAuditEntry(
            auditId: "audit-sample-2",
            targetSystem: .icloudShionSubcalendar,
            actionType: .tentativeEventCreated,
            summary: "Added tentative 'Course Registration Window Opens' to Shion Suggested Calendar",
            targetItemId: "cal-evt-202",
            beforeStateSummary: "Not scheduled",
            afterStateSummary: "Shion Suggested Calendar · Apr 6, 09:00",
            undoAvailable: true,
            createdAt: "2026-12-16T08:45:00Z"
        )
    ]

    public static let sampleCards: [ShionCard] = [
        ShionCard(
            cardId: "card-micro-1",
            kind: .microAsk,
            domain: .research,
            priority: .high,
            status: .pending,
            title: "Assign new OmniFocus Inbox note to a project?",
            summary: "Detected unassigned item 'Check effect-size confidence intervals' in Inbox.",
            whyNow: "Captured 12 seconds ago via OmniFocus sync.",
            options: [
                CardOption(
                    optionId: "opt-paper",
                    label: "Journal Manuscript",
                    subtitle: "Active submission folder",
                    recommended: true,
                    effectPreview: "Move to Research > Journal Manuscript (#Shion)"
                ),
                CardOption(
                    optionId: "opt-seminar",
                    label: "Lab Seminar",
                    subtitle: "Weekly notes",
                    recommended: false,
                    effectPreview: "Move to Research > Lab Seminar (#Shion)"
                )
            ],
            createdAt: "2026-12-16T10:00:00Z"
        ),
        ShionCard(
            cardId: "card-proposal-1",
            kind: .proposal,
            domain: .academicAdmin,
            priority: .timeSensitive,
            status: .pending,
            title: "Missing Course Registration Deadline in Primary Calendar",
            summary: "Set-Diff Reconciler found an upcoming registration deadline in the Academic Handbook with no matching Calendar event or OmniFocus task.",
            whyNow: "Deadline window opens in 14 days; Academic Office reminder email arrived 5m ago.",
            options: [
                CardOption(
                    optionId: "opt-promote-both",
                    label: "Option A: Add Calendar Event & OmniFocus Task",
                    subtitle: "Recommended full coverage",
                    recommended: true,
                    effectPreview: "Promote event to Primary Calendar + create #Shion checklist task"
                ),
                CardOption(
                    optionId: "opt-task-only",
                    label: "Option B: OmniFocus Task Only",
                    subtitle: "Keep calendar unchanged",
                    recommended: false,
                    effectPreview: "Create #Shion task due 48h before deadline"
                )
            ],
            evidence: [
                EvidenceCite(
                    sourceType: .referenceShelf,
                    label: "Graduate Handbook p.18",
                    snippet: "Spring term course registration must be submitted via the portal by the 20th."
                ),
                EvidenceCite(
                    sourceType: .audioRecording,
                    label: "Advisor Meeting Clip",
                    snippet: "Remember to register for Research Methodology II this term.",
                    timestampRange: "14:22-15:08 (Astra Fine-Listen Verified)"
                )
            ],
            markdownDetail: """
            ### Set-Diff Comparison
            - **Required Action (R)**: Submit Spring Course Registration
            - **Calendar / OmniFocus (S)**: No matching entry found in next 30 days
            """,
            dueBy: "2026-12-30T08:00:00Z",
            createdAt: "2026-12-16T09:50:00Z"
        ),
        ShionCard(
            cardId: "card-discuss-1",
            kind: .discussionInvite,
            domain: .research,
            priority: .normal,
            status: .pending,
            title: "Experimental Baseline Trade-off from Lab Recording",
            summary: "Two alternative evaluation protocols were debated during today's seminar recording. Context and Zotero references are preloaded.",
            whyNow: "2-stage audio fine-listening identified an unresolved methodological fork.",
            evidence: [
                EvidenceCite(
                    sourceType: .audioRecording,
                    label: "Seminar Recording",
                    snippet: "Should we stratify by prior proficiency or run a within-subject crossover?",
                    timestampRange: "28:10-29:04 (Astra Fine-Listen Verified)"
                ),
                EvidenceCite(
                    sourceType: .zotero,
                    label: "Experimental Design Notes (2025)",
                    snippet: "Crossover designs reduce variance when sample size N < 40."
                )
            ],
            createdAt: "2026-12-16T09:30:00Z"
        ),
        ShionCard(
            cardId: "card-ext-1",
            kind: .extensionApproval,
            domain: .tooling,
            priority: .normal,
            status: .pending,
            title: "Enable 'Academic Format Checker' Extension",
            summary: "Validates full-width/half-width punctuation, bracket rules, and page limits on draft manuscripts.",
            whyNow: "Staged in isolated sandbox; all 12 deterministic unit tests passed.",
            markdownDetail: """
            --- /dev/null
            +++ extensions/format-checker/index.ts
            @@ -0,0 +1,9 @@
            +export function verifyManuscriptFormatting(text: string): FormatReport {
            +  const mixedBrackets = findMismatchedBrackets(text);
            +  const spacingIssues = checkCjkLatinSpacing(text);
            +  return { passed: mixedBrackets.length === 0 && spacingIssues.length === 0 };
            +}
            """,
            extensionManifest: ExtensionPermissionManifest(
                networkDomains: [],
                mcpTools: ["shelf.readDocument"],
                eventSubscriptions: ["attachment.uploaded"],
                writesExternalState: false
            ),
            extensionTestPassed: true,
            createdAt: "2026-12-16T09:00:00Z"
        )
    ]

    public static let sampleThreads: [ThreadSummary] = [
        ThreadSummary(
            threadId: "thread-research-1",
            mode: .pinned,
            title: "Crossover vs Stratified Study Design",
            domain: .research,
            pinnedConsensusSummary: "Consensus: Prefer 2-period crossover design with 1-week washout to maximize statistical power at N=32.",
            originCardId: "card-discuss-0",
            activeBranchId: "branch-main",
            branches: [
                ThreadBranchInfo(branchId: "branch-main", label: "Main (Crossover)", headEntryId: "entry-14"),
                ThreadBranchInfo(branchId: "branch-alt", label: "Fork: Stratified Cohort", headEntryId: "entry-19", parentEntryId: "entry-08")
            ],
            updatedAt: "2026-12-16T10:15:00Z"
        ),
        ThreadSummary(
            threadId: "thread-points-1",
            mode: .pinned,
            title: "Annual Airline Mile Conversion Strategy",
            domain: .points,
            pinnedConsensusSummary: "Hold transfer until +15% bonus campaign window; set watch alert for March.",
            activeBranchId: "branch-main",
            branches: [
                ThreadBranchInfo(branchId: "branch-main", label: "Main", headEntryId: "entry-06")
            ],
            updatedAt: "2026-12-15T18:20:00Z"
        ),
        ThreadSummary(
            threadId: "thread-scratch-hidden",
            mode: .scratch,
            title: "Quick LaTeX table syntax check",
            domain: .general,
            activeBranchId: "branch-main",
            autoArchiveAt: "2026-12-16T22:00:00Z",
            updatedAt: "2026-12-16T10:05:00Z"
        )
    ]

    public static let sampleWatches: [LongHorizonWatch] = [
        LongHorizonWatch(
            watchId: "watch-journal-1",
            domain: .research,
            title: "Society Conference Paper #204 Review Saga",
            status: .watching,
            stages: [
                WatchStage(stageId: "submitted", label: "Submitted", status: .completed, completedAt: "2026-11-10T14:00:00Z"),
                WatchStage(stageId: "under_review", label: "Under Review", status: .active, expectedDate: "2027-01-15"),
                WatchStage(stageId: "decision", label: "Decision Received", status: .upcoming, expectedDate: "2027-01-20"),
                WatchStage(stageId: "camera_ready", label: "Camera-Ready & Registration", status: .upcoming, expectedDate: "2027-02-10")
            ],
            wakeConditions: [
                "Email from *@conference-society.example.org matching 'Decision' or 'Paper #204'",
                "Fallback deadline check on 2027-01-21T09:00:00Z"
            ],
            linkedOmnifocusTaskId: "of-watch-204",
            lastCheckedAt: "2026-12-16T08:00:00Z",
            nextFallbackCheckAt: "2027-01-21T09:00:00Z",
            updatedAt: "2026-12-16T08:00:00Z"
        )
    ]

    public static let sampleReferenceShelf: [ReferenceDocument] = [
        ReferenceDocument(
            docId: "doc-handbook-2026",
            title: "Graduate School Academic Handbook",
            category: .universityHandbook,
            validFrom: "2026-04-01",
            validUntil: "2027-03-31",
            extractedAnchorsCount: 24,
            indexedAt: "2026-12-01T12:00:00Z"
        ),
        ReferenceDocument(
            docId: "doc-society-guidelines",
            title: "Annual Conference Formatting Guidelines",
            category: .societyTemplate,
            validFrom: "2026-10-01",
            validUntil: "2027-03-01",
            extractedAnchorsCount: 11,
            indexedAt: "2026-12-05T15:30:00Z"
        )
    ]
}
