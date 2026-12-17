import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Top collapsible banner listing recent Tier-1 `SilentAuditEntry` items with 1-tap `Undo`.
public struct SilentUndoBanner: View {
    public let store: ShionStore
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage
    @State private var isExpanded: Bool = true
    @State private var pendingUndoIds: Set<String> = []

    public init(store: ShionStore) {
        self.store = store
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ args: CustomStringConvertible...) -> String {
        var output = ShionL10n.string(key, language: lang)
        for (idx, arg) in args.enumerated() {
            output = output.replacingOccurrences(of: "{\(idx)}", with: arg.description)
        }
        return output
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
                        Text(tr("inbox.silent_actions"))
                            .font(.subheadline.weight(.semibold))
                        if !store.undoableAudits.isEmpty {
                            Text(trf("inbox.undoable_count", store.undoableAudits.count))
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
                                        Label(tr("inbox.undo"), systemImage: "arrow.uturn.backward")
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .shionActionButton(size: .small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .disabled(pendingUndoIds.contains(entry.auditId))
                                } else {
                                    Text(tr("inbox.undone"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                        .fixedSize(horizontal: true, vertical: false)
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
            do {
                try await store.undoAudit(entry)
            } catch {
                store.recordClientError(error)
            }
        }
    }
}

/// Unified Inbox Cards feed view (used directly on iOS TabView and as split list/detail on macOS/iPadOS).
public struct InboxCardsView: View {
    public let store: ShionStore
    public var onNavigateToThreads: (@MainActor @Sendable () -> Void)?

    @Environment(\.shionLanguage) private var envLanguage
    @State private var selectedKindFilter: ShionCardKind?
    @State private var showResolvedHistory: Bool = false

    public init(store: ShionStore, onNavigateToThreads: (@MainActor @Sendable () -> Void)? = nil) {
        self.store = store
        self.onNavigateToThreads = onNavigateToThreads
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ args: CustomStringConvertible...) -> String {
        var output = ShionL10n.string(key, language: lang)
        for (idx, arg) in args.enumerated() {
            output = output.replacingOccurrences(of: "{\(idx)}", with: arg.description)
        }
        return output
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
                    ContentUnavailableView {
                        Label(
                            selectedKindFilter == nil ? tr("inbox.empty.clear_title") : tr("inbox.empty.no_match_title"),
                            systemImage: "checkmark.seal"
                        )
                    } description: {
                        Text(tr("inbox.empty.description"))
                    }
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
                        trf("inbox.recently_resolved", store.resolvedCards.count),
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
                                        Text(resolved.status.displayTitle(in: lang))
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
        .navigationTitle(ShionWorkspaceSection.inboxCards.title(in: lang))
    }

    private var kindFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: trf("inbox.filter_all", store.pendingCards.count),
                    isSelected: selectedKindFilter == nil
                ) {
                    selectedKindFilter = nil
                }
                ForEach(ShionCardKind.allCases, id: \.self) { kind in
                    let count = store.pendingCards.filter { $0.kind == kind }.count
                    filterPill(
                        title: trf("inbox.filter_kind", kind.displayTitle(in: lang), count),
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
                    .lineLimit(1)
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
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Compact list column for macOS/iPadOS 3-column `NavigationSplitView` when `Inbox Cards` is active.
public struct InboxCardsListColumnView: View {
    public let store: ShionStore
    @Binding public var selectedCardId: String?
    @Environment(\.shionLanguage) private var envLanguage

    public init(store: ShionStore, selectedCardId: Binding<String?>) {
        self.store = store
        self._selectedCardId = selectedCardId
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ args: CustomStringConvertible...) -> String {
        var output = ShionL10n.string(key, language: lang)
        for (idx, arg) in args.enumerated() {
            output = output.replacingOccurrences(of: "{\(idx)}", with: arg.description)
        }
        return output
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !store.recentAudits.isEmpty {
                SilentUndoBanner(store: store)
                    .padding(10)
            }

            List(selection: $selectedCardId) {
                Section(trf("inbox.pending_decisions", store.pendingCards.count)) {
                    if store.pendingCards.isEmpty {
                        Label(tr("inbox.empty.no_pending_short"), systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .selectionDisabled()
                    } else {
                        ForEach(store.pendingCards, id: \.cardId) { card in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Label(card.kind.displayTitle(in: lang), systemImage: card.kind.symbolName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(card.kind.badgeColor)
                                    Spacer()
                                    if let priority = card.priority, priority != .normal {
                                        Text(priority.displayTitle(in: lang))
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .tag(card.cardId)
                        }
                    }
                }

                if !store.resolvedCards.isEmpty {
                    Section(trf("inbox.recently_resolved", store.resolvedCards.count)) {
                        ForEach(Array(store.resolvedCards.prefix(8)), id: \.cardId) { resolved in
                            HStack(spacing: 8) {
                                Image(systemName: resolved.kind.symbolName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resolved.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(resolved.status.displayTitle(in: lang))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                            .selectionDisabled()
                        }
                    }
                }
            }
        }
        .navigationTitle(ShionWorkspaceSection.inboxCards.title(in: lang))
        .onAppear {
            syncSelectedCardIfNeeded()
        }
        .onChange(of: store.pendingCards.map(\.cardId)) { _, _ in
            syncSelectedCardIfNeeded()
        }
    }

    private func syncSelectedCardIfNeeded() {
        guard !store.pendingCards.isEmpty else {
            selectedCardId = nil
            return
        }
        if let current = selectedCardId,
           store.pendingCards.contains(where: { $0.cardId == current }) {
            return
        }
        selectedCardId = store.pendingCards.first?.cardId
    }
}

/// Rich polymorphic renderer for all four `ShionCardKind` variants (`microAsk`, `proposal`, `discussionInvite`, `extensionApproval`).
public struct ShionCardRendererView: View {
    public let card: ShionCard
    public let store: ShionStore
    public var onNavigateToThreads: (@MainActor @Sendable () -> Void)?

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage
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

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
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
                    .fixedSize(horizontal: true, vertical: false)
                domainBadgePill
                    .fixedSize(horizontal: true, vertical: false)
                priorityBadgePill
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                dueByLabel
                    .fixedSize(horizontal: true, vertical: false)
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
        Label(card.kind.displayTitle(in: lang), systemImage: card.kind.symbolName)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(card.kind.badgeColor.opacity(0.14), in: Capsule())
            .foregroundStyle(card.kind.badgeColor)
    }

    private var domainBadgePill: some View {
        Label(card.domain.displayTitle(in: lang), systemImage: card.domain.symbolName)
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
            Text(priority.displayTitle(in: lang))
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
                    Text(tr("card.why_now"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                    Text(whyNow)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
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
                Text(tr("card.supporting_evidence"))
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
                                            Text(tr("card.recommended"))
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    snoozeSmallButton
                        .fixedSize(horizontal: true, vertical: false)
                    expandToThreadSmallButton
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    expandToThreadSmallButton
                    snoozeSmallButton
                }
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
                        Text(tr("card.proposal.detail_header"))
                            .font(.caption.weight(.semibold))
                    }
                } else {
                    DisclosureGroup(tr("card.proposal.detail_header"), isExpanded: $isDetailExpanded) {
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
                    Label(tr("card.action.approve_proposal"), systemImage: "checkmark.circle.fill")
                }
                .shionActionButton(prominent: true)
                .disabled(isExecutingAction)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    expandToThreadSmallButton
                        .fixedSize(horizontal: true, vertical: false)
                    snoozeSmallButton
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    dismissDestructiveSmallButton
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        expandToThreadSmallButton
                            .fixedSize(horizontal: true, vertical: false)
                        snoozeSmallButton
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    HStack {
                        dismissDestructiveSmallButton
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: - 3. Discussion Invite Variant

    private var discussionInviteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            whyNowCallout
            evidenceChipsList

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    discussWithShionButton
                        .fixedSize(horizontal: true, vertical: false)
                    snoozeRegularButton
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    discussWithShionButton
                    snoozeRegularButton
                }
            }
        }
    }

    // MARK: - 4. Extension Approval Variant

    private var extensionApprovalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                let passed = card.extensionTestPassed ?? false
                Label(
                    passed ? tr("card.extension.tests_passed") : tr("card.extension.tests_unverified"),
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
                    Text(tr("card.extension.diff_header"))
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    enableExtensionButton
                        .fixedSize(horizontal: true, vertical: false)
                    rejectExtensionButton
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    discussChangesButton
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        enableExtensionButton
                            .fixedSize(horizontal: true, vertical: false)
                        rejectExtensionButton
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    discussChangesButton
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    // MARK: - Reusable Localized Action Buttons

    private var expandToThreadSmallButton: some View {
        Button {
            expandToThread()
        } label: {
            Label(tr("card.action.expand_to_thread"), systemImage: "bubble.left.and.bubble.right")
                .font(.caption)
                .lineLimit(1)
        }
        .shionActionButton(size: .small)
        .disabled(isExecutingAction)
    }

    private var snoozeSmallButton: some View {
        Button {
            snoozeOneHour()
        } label: {
            Label(tr("card.action.snooze_1h"), systemImage: "clock")
                .font(.caption)
                .lineLimit(1)
        }
        .shionActionButton(size: .small)
        .disabled(isExecutingAction)
    }

    private var snoozeRegularButton: some View {
        Button {
            snoozeOneHour()
        } label: {
            Label(tr("card.action.snooze_1h"), systemImage: "clock")
                .font(.subheadline)
                .lineLimit(1)
        }
        .shionActionButton()
        .disabled(isExecutingAction)
    }

    private var dismissDestructiveSmallButton: some View {
        Button(role: .destructive) {
            runAction {
                try await store.rejectCard(card)
            }
        } label: {
            Text(tr("card.action.dismiss"))
                .font(.caption)
                .lineLimit(1)
        }
        .shionActionButton(destructive: true, size: .small)
        .disabled(isExecutingAction)
    }

    private var discussWithShionButton: some View {
        Button {
            expandToThread()
        } label: {
            Label(tr("card.action.discuss_with_shion"), systemImage: "bubble.left.and.bubble.right.fill")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .shionActionButton(prominent: true)
        .disabled(isExecutingAction)
    }

    private var enableExtensionButton: some View {
        Button {
            runAction {
                try await store.approveCard(card)
            }
        } label: {
            Label(tr("card.action.enable_extension"), systemImage: "puzzlepiece.extension.fill")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .shionActionButton(prominent: true)
        .disabled(isExecutingAction || card.extensionTestPassed == false)
    }

    private var rejectExtensionButton: some View {
        Button(role: .destructive) {
            runAction {
                try await store.rejectCard(card)
            }
        } label: {
            Label(tr("card.action.reject"), systemImage: "xmark.circle")
                .font(.subheadline)
                .lineLimit(1)
        }
        .shionActionButton(destructive: true)
        .disabled(isExecutingAction)
    }

    private var discussChangesButton: some View {
        Button {
            expandToThread()
        } label: {
            Label(tr("card.action.discuss_changes"), systemImage: "bubble.left")
                .font(.caption)
                .lineLimit(1)
        }
        .shionActionButton(size: .small)
        .disabled(isExecutingAction)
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
            do {
                try await operation()
            } catch {
                store.recordClientError(error)
            }
        }
    }
}

/// Renders an `EvidenceCite` chip with optional 2-stage audio fine-listen timestamp badge.
public struct EvidenceCiteChipView: View {
    public let cite: EvidenceCite
    @Environment(\.shionLanguage) private var envLanguage

    public init(cite: EvidenceCite) {
        self.cite = cite
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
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
                let quoted = ShionL10n.string("evidence.quote", language: lang)
                    .replacingOccurrences(of: "{0}", with: snippet)
                Text(quoted)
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
    @Environment(\.shionLanguage) private var envLanguage

    public init(manifest: ExtensionPermissionManifest) {
        self.manifest = manifest
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ arg: String) -> String {
        ShionL10n.string(key, language: lang).replacingOccurrences(of: "{0}", with: arg)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("card.manifest.header"))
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
                label: manifest.writesExternalState ? tr("card.manifest.writes_external") : tr("card.manifest.read_only"),
                symbol: manifest.writesExternalState ? "exclamationmark.lock.fill" : "lock.shield.fill",
                tint: manifest.writesExternalState ? .orange : .green
            )

            if manifest.networkDomains.isEmpty {
                capabilityPill(label: tr("card.manifest.zero_network"), symbol: "network.slash", tint: .green)
            } else {
                ForEach(manifest.networkDomains, id: \.self) { domain in
                    capabilityPill(label: trf("card.manifest.net_domain", domain), symbol: "network", tint: .blue)
                }
            }

            if manifest.mcpTools.isEmpty {
                capabilityPill(label: tr("card.manifest.no_mcp"), symbol: "wrench.adjustable", tint: .secondary)
            } else {
                ForEach(manifest.mcpTools, id: \.self) { tool in
                    capabilityPill(label: trf("card.manifest.mcp_tool", tool), symbol: "wrench.and.screwdriver.fill", tint: .purple)
                }
            }

            ForEach(manifest.eventSubscriptions, id: \.self) { event in
                capabilityPill(label: trf("card.manifest.event_sub", event), symbol: "bolt.horizontal", tint: .indigo)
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
            .fixedSize(horizontal: true, vertical: false)
    }
}

#Preview {
    NavigationStack {
        InboxCardsView(store: ShionStore.previewStore())
    }
}
