import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Top collapsible banner listing recent Tier-1 `SilentAuditEntry` items with 1-tap `Undo`.
public struct SilentUndoBanner: View {
    public let store: ShionStore
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @State private var isExpanded: Bool = true
    @State private var pendingUndoIds: Set<String> = []

    public init(store: ShionStore) {
        self.store = store
    }

    public var body: some View {
        if !store.recentAudits.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.snappy) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(.blue)
                        Text("Silent Actions")
                            .font(.subheadline.weight(.semibold))
                        if !store.undoableAudits.isEmpty {
                            Text("\(store.undoableAudits.count) undoable")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.15), in: Capsule())
                                .foregroundStyle(.blue)
                        }
                        Spacer()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(store.recentAudits.prefix(5)), id: \.auditId) { entry in
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: entry.targetSystem.symbolName)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.summary)
                                        .font(.caption.weight(.medium))
                                        .strikethrough(entry.undoneAt != nil)
                                        .foregroundStyle(entry.undoneAt != nil ? .secondary : .primary)

                                    if let before = entry.beforeStateSummary, let after = entry.afterStateSummary {
                                        Text("\(before) → \(after)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 8)

                                if entry.undoAvailable && entry.undoneAt == nil {
                                    Button {
                                        triggerUndo(entry)
                                    } label: {
                                        Label("Undo", systemImage: "arrow.uturn.backward")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .shionActionButton(size: .small)
                                    .disabled(pendingUndoIds.contains(entry.auditId))
                                } else {
                                    Text("Undone")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                }
                            }
                            .padding(.vertical, isSnapshotRendering ? 2 : 4)
                        }
                    }
                }
            }
            .padding(isSnapshotRendering ? 10 : 12)
            .shionCardChrome(cornerRadius: 12)
        }
    }

    private func triggerUndo(_ entry: SilentAuditEntry) {
        pendingUndoIds.insert(entry.auditId)
        Task {
            defer { pendingUndoIds.remove(entry.auditId) }
            try? await store.undoAudit(entry)
        }
    }
}

/// Unified Inbox Cards feed view (used directly on iOS TabView and as split list/detail on macOS/iPadOS).
public struct InboxCardsView: View {
    public let store: ShionStore
    public var onNavigateToThreads: (@MainActor @Sendable () -> Void)?

    @State private var selectedKindFilter: ShionCardKind?
    @State private var showResolvedHistory: Bool = false

    public init(store: ShionStore, onNavigateToThreads: (@MainActor @Sendable () -> Void)? = nil) {
        self.store = store
        self.onNavigateToThreads = onNavigateToThreads
    }

    private var filteredPendingCards: [ShionCard] {
        guard let selectedKindFilter else { return store.pendingCards }
        return store.pendingCards.filter { $0.kind == selectedKindFilter }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SilentUndoBanner(store: store)

                kindFilterStrip

                if filteredPendingCards.isEmpty {
                    ContentUnavailableView(
                        selectedKindFilter == nil ? "Inbox Clear" : "No Matching Cards",
                        systemImage: "checkmark.seal",
                        description: Text("Shion handles routine triage silently and only surfaces cards when a decision is needed.")
                    )
                    .padding(.vertical, 36)
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(filteredPendingCards, id: \.cardId) { card in
                            ShionCardRendererView(
                                card: card,
                                store: store,
                                onNavigateToThreads: onNavigateToThreads
                            )
                        }
                    }
                }

                if !store.resolvedCards.isEmpty {
                    DisclosureGroup(
                        "Recently Resolved (\(store.resolvedCards.count))",
                        isExpanded: $showResolvedHistory
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(store.resolvedCards.prefix(10)), id: \.cardId) { resolved in
                                HStack(spacing: 10) {
                                    Image(systemName: resolved.kind.symbolName)
                                        .foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(resolved.title)
                                            .font(.subheadline)
                                        Text(resolved.status.rawValue.replacingOccurrences(of: "_", with: " ").capitalized)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                }
            }
            .padding(16)
        }
        .navigationTitle("Inbox Cards")
    }

    private var kindFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "All (\(store.pendingCards.count))", isSelected: selectedKindFilter == nil) {
                    selectedKindFilter = nil
                }
                ForEach(ShionCardKind.allCases, id: \.rawValue) { kind in
                    let count = store.pendingCards.filter { $0.kind == kind }.count
                    filterPill(
                        title: "\(kind.displayTitle) (\(count))",
                        symbol: kind.symbolName,
                        isSelected: selectedKindFilter == kind
                    ) {
                        selectedKindFilter = (selectedKindFilter == kind) ? nil : kind
                    }
                }
            }
        }
    }

    private func filterPill(
        title: String,
        symbol: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : ShionTheme.cardSurface,
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

/// Compact list column for macOS/iPadOS 3-column `NavigationSplitView` when `Inbox Cards` is active.
public struct InboxCardsListColumnView: View {
    public let store: ShionStore
    @Binding public var selectedCardId: String?

    public init(store: ShionStore, selectedCardId: Binding<String?>) {
        self.store = store
        self._selectedCardId = selectedCardId
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !store.recentAudits.isEmpty {
                SilentUndoBanner(store: store)
                    .padding(10)
            }

            if store.pendingCards.isEmpty {
                ContentUnavailableView(
                    "Inbox Clear",
                    systemImage: "checkmark.seal",
                    description: Text("No pending cards awaiting your decision.")
                )
            } else {
                List(selection: $selectedCardId) {
                    Section("Pending Decisions (\(store.pendingCards.count))") {
                        ForEach(store.pendingCards, id: \.cardId) { card in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Label(card.kind.displayTitle, systemImage: card.kind.symbolName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(card.kind.badgeColor)
                                    Spacer()
                                    if let priority = card.priority, priority != .normal {
                                        Text(priority.displayTitle)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(priority.badgeColor)
                                    }
                                }
                                Text(card.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                Text(card.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 4)
                            .tag(card.cardId)
                        }
                    }
                }
            }
        }
        .navigationTitle("Inbox Cards")
    }
}

/// Rich polymorphic renderer for all four `ShionCardKind` variants (`microAsk`, `proposal`, `discussionInvite`, `extensionApproval`).
public struct ShionCardRendererView: View {
    public let card: ShionCard
    public let store: ShionStore
    public var onNavigateToThreads: (@MainActor @Sendable () -> Void)?

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @State private var isDetailExpanded: Bool = false
    @State private var isExecutingAction: Bool = false

    public init(
        card: ShionCard,
        store: ShionStore,
        onNavigateToThreads: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.card = card
        self.store = store
        self.onNavigateToThreads = onNavigateToThreads
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: isSnapshotRendering ? 11 : 14) {
            headerBadges

            VStack(alignment: .leading, spacing: 5) {
                Text(card.title)
                    .font(.headline)
                Text(card.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch card.kind {
            case .microAsk:
                microAskSection
            case .proposal:
                proposalSection
            case .discussionInvite:
                discussionInviteSection
            case .extensionApproval:
                extensionApprovalSection
            }
        }
        .padding(isSnapshotRendering ? 13 : 16)
        .shionCardChrome(cornerRadius: 14)
    }

    // MARK: - Shared Header & Evidence Chips

    private var headerBadges: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                kindBadgePill
                domainBadgePill
                priorityBadgePill
                Spacer(minLength: 4)
                dueByLabel
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    kindBadgePill
                    domainBadgePill
                    Spacer(minLength: 0)
                }
                if (card.priority != nil && card.priority != .normal) || card.dueBy != nil {
                    HStack(spacing: 8) {
                        priorityBadgePill
                        Spacer(minLength: 0)
                        dueByLabel
                    }
                }
            }
        }
    }

    private var kindBadgePill: some View {
        Label(card.kind.displayTitle, systemImage: card.kind.symbolName)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(card.kind.badgeColor.opacity(0.14), in: Capsule())
            .foregroundStyle(card.kind.badgeColor)
    }

    private var domainBadgePill: some View {
        Label(card.domain.displayTitle, systemImage: card.domain.symbolName)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(card.domain.tintColor.opacity(0.12), in: Capsule())
            .foregroundStyle(card.domain.tintColor)
    }

    @ViewBuilder
    private var priorityBadgePill: some View {
        if let priority = card.priority, priority != .normal {
            Text(priority.displayTitle)
                .font(.caption2.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(priority.badgeColor.opacity(0.15), in: Capsule())
                .foregroundStyle(priority.badgeColor)
        }
    }

    @ViewBuilder
    private var dueByLabel: some View {
        if let dueBy = card.dueBy {
            Label(String(dueBy.prefix(10)), systemImage: "calendar.badge.clock")
                .font(.caption2)
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var whyNowCallout: some View {
        if let whyNow = card.whyNow, !whyNow.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bolt.badge.clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Why Now")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                    Text(whyNow)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private var evidenceChipsList: some View {
        if let evidence = card.evidence, !evidence.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Supporting Evidence")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(Array(evidence.enumerated()), id: \.offset) { _, cite in
                    EvidenceCiteChipView(cite: cite)
                }
            }
        }
    }

    // MARK: - 1. Micro-Ask Variant

    private var microAskSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            whyNowCallout

            if let options = card.options, !options.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(options, id: \.optionId) { option in
                        Button {
                            runAction {
                                try await store.selectCardOption(card: card, optionId: option.optionId)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: option.recommended == true ? "star.circle.fill" : "hand.tap")
                                    .foregroundStyle(option.recommended == true ? Color.accentColor : Color.secondary)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(option.label)
                                            .font(.subheadline.weight(.semibold))
                                        if option.recommended == true {
                                            Text("Recommended")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    if let effectPreview = option.effectPreview, !effectPreview.isEmpty {
                                        Text(effectPreview)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else if let subtitle = option.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                option.recommended == true
                                    ? Color.accentColor.opacity(0.10)
                                    : ShionTheme.cardSurface,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isExecutingAction)
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    snoozeOneHour()
                } label: {
                    Label("Snooze 1h", systemImage: "clock")
                        .font(.caption)
                        .lineLimit(1)
                }
                .shionActionButton(size: .small)
                .disabled(isExecutingAction)

                Button {
                    expandToThread()
                } label: {
                    Label("Expand to Thread", systemImage: "bubble.left.and.bubble.right")
                        .font(.caption)
                        .lineLimit(1)
                }
                .shionActionButton(size: .small)
                .disabled(isExecutingAction)
            }
        }
    }

    // MARK: - 2. Proposal Variant

    private var proposalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            whyNowCallout
            evidenceChipsList

            if let markdownDetail = card.markdownDetail, !markdownDetail.isEmpty {
                if isSnapshotRendering {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text("Pre-Researched Detail & Breakdown")
                            .font(.caption.weight(.semibold))
                    }
                } else {
                    DisclosureGroup("Pre-Researched Detail & Breakdown", isExpanded: $isDetailExpanded) {
                        Text(markdownDetail)
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(ShionTheme.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8))
                            .textSelection(.enabled)
                            .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                }
            }

            if let options = card.options, !options.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(options, id: \.optionId) { option in
                        Button {
                            runAction {
                                try await store.selectCardOption(card: card, optionId: option.optionId)
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: option.recommended == true ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(option.recommended == true ? Color.accentColor : Color.secondary)
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.label)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if let subtitle = option.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let effectPreview = option.effectPreview, !effectPreview.isEmpty {
                                        Label(effectPreview, systemImage: "wand.and.stars")
                                            .font(.caption2)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Spacer()
                            }
                            .padding(11)
                            .background(
                                option.recommended == true
                                    ? Color.accentColor.opacity(0.11)
                                    : ShionTheme.cardSurface,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isExecutingAction)
                    }
                }
            } else {
                Button {
                    runAction {
                        try await store.approveCard(card)
                    }
                } label: {
                    Label("Approve Proposal", systemImage: "checkmark.circle.fill")
                }
                .shionActionButton(prominent: true)
                .disabled(isExecutingAction)
            }

            HStack(spacing: 8) {
                Button {
                    expandToThread()
                } label: {
                    Label("Expand to Thread", systemImage: "bubble.left.and.bubble.right")
                        .font(.caption)
                        .lineLimit(1)
                }
                .shionActionButton(size: .small)
                .disabled(isExecutingAction)

                Button {
                    snoozeOneHour()
                } label: {
                    Label("Snooze 1h", systemImage: "clock")
                        .font(.caption)
                        .lineLimit(1)
                }
                .shionActionButton(size: .small)
                .disabled(isExecutingAction)

                Spacer(minLength: 4)

                Button(role: .destructive) {
                    runAction {
                        try await store.rejectCard(card)
                    }
                } label: {
                    Text("Dismiss")
                        .font(.caption)
                        .lineLimit(1)
                }
                .shionActionButton(destructive: true, size: .small)
                .disabled(isExecutingAction)
            }
        }
    }

    // MARK: - 3. Discussion Invite Variant

    private var discussionInviteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            whyNowCallout
            evidenceChipsList

            HStack(spacing: 12) {
                Button {
                    expandToThread()
                } label: {
                    Label("Discuss with Shion", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .shionActionButton(prominent: true)
                .disabled(isExecutingAction)

                Button {
                    snoozeOneHour()
                } label: {
                    Label("Snooze 1h", systemImage: "clock")
                        .font(.subheadline)
                }
                .shionActionButton()
                .disabled(isExecutingAction)
            }
        }
    }

    // MARK: - 4. Extension Approval Variant

    private var extensionApprovalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                let passed = card.extensionTestPassed ?? false
                Label(
                    passed ? "Sandbox Unit Tests Passed" : "Sandbox Tests Not Verified",
                    systemImage: passed ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
                )
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background((passed ? Color.green : Color.red).opacity(0.15), in: Capsule())
                .foregroundStyle(passed ? Color.green : Color.red)

                Spacer()
            }

            if let manifest = card.extensionManifest {
                ExtensionManifestPillsView(manifest: manifest)
            }

            if let diffText = card.markdownDetail, !diffText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Staged Extension Code Diff")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Group {
                        if isSnapshotRendering {
                            diffLinesStack(diffText)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                diffLinesStack(diffText)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    diffLinesStack(diffText)
                                }
                            }
                        }
                    }
                    .background(ShionTheme.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(ShionTheme.subtleBorder, lineWidth: 1)
                    )
                }
            }

            HStack(spacing: 12) {
                Button {
                    runAction {
                        try await store.approveCard(card)
                    }
                } label: {
                    Label("Enable Extension", systemImage: "puzzlepiece.extension.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .shionActionButton(prominent: true)
                .disabled(isExecutingAction || card.extensionTestPassed == false)

                Button(role: .destructive) {
                    runAction {
                        try await store.rejectCard(card)
                    }
                } label: {
                    Label("Reject", systemImage: "xmark.circle")
                        .font(.subheadline)
                }
                .shionActionButton(destructive: true)
                .disabled(isExecutingAction)

                Spacer()

                Button {
                    expandToThread()
                } label: {
                    Label("Discuss Changes", systemImage: "bubble.left")
                        .font(.caption)
                }
                .shionActionButton(size: .small)
                .disabled(isExecutingAction)
            }
        }
    }

    private func diffLinesStack(_ diffText: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(ShionUnifiedDiffLine.parse(diffText)) { line in
                Text(line.text.isEmpty ? " " : line.text)
                    .font(.caption.monospaced())
                    .foregroundStyle(line.foregroundColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1)
                    .background(line.backgroundTint)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Action Dispatch

    private func expandToThread() {
        runAction {
            try await store.upgradeCardToThread(card)
            onNavigateToThreads?()
        }
    }

    private func snoozeOneHour() {
        runAction {
            try await store.snoozeCard(card, until: Date().addingTimeInterval(3600))
        }
    }

    private func runAction(_ operation: @escaping @MainActor @Sendable () async throws -> Void) {
        isExecutingAction = true
        Task {
            defer { isExecutingAction = false }
            try? await operation()
        }
    }
}

/// Renders an `EvidenceCite` chip with optional 2-stage audio fine-listen timestamp badge.
public struct EvidenceCiteChipView: View {
    public let cite: EvidenceCite

    public init(cite: EvidenceCite) {
        self.cite = cite
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: cite.sourceType.symbolName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(cite.label)
                    .font(.caption.weight(.semibold))

                if let timestampRange = cite.timestampRange, !timestampRange.isEmpty {
                    Label(timestampRange, systemImage: "waveform.badge.magnifyingglass")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.15), in: Capsule())
                        .foregroundStyle(.teal)
                }
                Spacer(minLength: 0)
            }

            if let snippet = cite.snippet, !snippet.isEmpty {
                Text("“\(snippet)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
        .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Displays capability & sandbox isolation pills for `ExtensionPermissionManifest`.
public struct ExtensionManifestPillsView: View {
    public let manifest: ExtensionPermissionManifest
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering

    public init(manifest: ExtensionPermissionManifest) {
        self.manifest = manifest
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Permission Manifest")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if isSnapshotRendering {
                pillsRow
            } else {
                ViewThatFits(in: .horizontal) {
                    pillsRow
                    ScrollView(.horizontal, showsIndicators: false) {
                        pillsRow
                    }
                }
            }
        }
    }

    private var pillsRow: some View {
        HStack(spacing: 6) {
            capabilityPill(
                label: manifest.writesExternalState ? "Writes External State" : "Read-Only",
                symbol: manifest.writesExternalState ? "exclamationmark.lock.fill" : "lock.shield.fill",
                tint: manifest.writesExternalState ? .orange : .green
            )

            if manifest.networkDomains.isEmpty {
                capabilityPill(label: "Zero Network", symbol: "network.slash", tint: .green)
            } else {
                ForEach(manifest.networkDomains, id: \.self) { domain in
                    capabilityPill(label: "Net: \(domain)", symbol: "network", tint: .blue)
                }
            }

            if manifest.mcpTools.isEmpty {
                capabilityPill(label: "No MCP Tools", symbol: "wrench.adjustable", tint: .secondary)
            } else {
                ForEach(manifest.mcpTools, id: \.self) { tool in
                    capabilityPill(label: "MCP: \(tool)", symbol: "wrench.and.screwdriver.fill", tint: .purple)
                }
            }

            ForEach(manifest.eventSubscriptions, id: \.self) { event in
                capabilityPill(label: "Event: \(event)", symbol: "bolt.horizontal", tint: .indigo)
            }
        }
    }

    private func capabilityPill(label: String, symbol: String, tint: Color) -> some View {
        Label(label, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}

#Preview {
    NavigationStack {
        InboxCardsView(store: ShionStore.previewStore())
    }
}
