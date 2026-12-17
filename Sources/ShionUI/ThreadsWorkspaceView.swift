import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
import ShionProtocol
import ShionKit

/// Sidebar thread list column showing ONLY `pinned` and card-upgraded threads grouped by `DomainTag` (zero `scratch` clutter).
public struct ThreadsSidebarColumnView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var envLanguage
    @State private var showNewTopicSheet: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private var domainGroups: [ShionThreadFilter.DomainGroup] {
        ShionThreadFilter.groupedByDomain(store.allThreads)
    }

    public var body: some View {
        @Bindable var bindableStore = store

        List(selection: $bindableStore.selectedThreadId) {
            if domainGroups.isEmpty {
                Section {
                    Label(tr("threads.empty.title"), systemImage: "pin.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
            } else {
                ForEach(domainGroups) { group in
                    Section {
                        ForEach(group.threads, id: \.threadId) { thread in
                            ThreadSidebarRowView(thread: thread)
                                .contentShape(Rectangle())
                                .tag(thread.threadId)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        Task {
                                            do {
                                                try await store.archiveThread(threadId: thread.threadId)
                                            } catch {
                                                store.recordClientError(error)
                                            }
                                        }
                                    } label: {
                                        Label(tr("threads.archive"), systemImage: "archivebox")
                                    }
                                }
                        }
                    } header: {
                        Label(group.domain.displayTitle(in: lang), systemImage: group.domain.symbolName)
                            .foregroundStyle(group.domain.tintColor)
                    }
                }
            }
        }
        .navigationTitle(ShionWorkspaceSection.threads.title(in: lang))
        .onAppear {
            syncSelectedThreadIfNeeded()
        }
        .onChange(of: store.sidebarThreads.map(\.threadId)) { _, _ in
            syncSelectedThreadIfNeeded()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewTopicSheet = true
                } label: {
                    Label(tr("threads.new_topic"), systemImage: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showNewTopicSheet) {
            NewTopicComposerSheet(store: store) {
                showNewTopicSheet = false
            }
            .environment(\.shionLanguage, lang)
            .environment(\.locale, lang.locale)
        }
    }

    private func syncSelectedThreadIfNeeded() {
        let eligible = store.sidebarThreads
        guard !eligible.isEmpty else { return }
        if let current = store.selectedThreadId,
           store.allThreads.contains(where: { $0.threadId == current }) {
            return
        }
        store.selectedThreadId = eligible.first?.threadId
    }
}

/// Compact iOS `TabView` entry view pushing into `ThreadConversationDetailView` via `NavigationStack`.
public struct ThreadsWorkspaceView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var envLanguage
    @State private var showNewTopicSheet: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private var domainGroups: [ShionThreadFilter.DomainGroup] {
        ShionThreadFilter.groupedByDomain(store.allThreads)
    }

    public var body: some View {
        Group {
            if domainGroups.isEmpty {
                ContentUnavailableView {
                    Label(tr("threads.empty.title"), systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text(tr("threads.empty.compact_desc"))
                } actions: {
                    Button {
                        showNewTopicSheet = true
                    } label: {
                        Label(tr("threads.new_topic"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    ForEach(domainGroups) { group in
                        Section {
                            ForEach(group.threads, id: \.threadId) { thread in
                                NavigationLink {
                                    ThreadConversationDetailView(thread: thread, store: store)
                                } label: {
                                    ThreadSidebarRowView(thread: thread)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        Task {
                                            do {
                                                try await store.archiveThread(threadId: thread.threadId)
                                            } catch {
                                                store.recordClientError(error)
                                            }
                                        }
                                    } label: {
                                        Label(tr("threads.archive"), systemImage: "archivebox")
                                    }
                                }
                            }
                        } header: {
                            Label(group.domain.displayTitle(in: lang), systemImage: group.domain.symbolName)
                                .foregroundStyle(group.domain.tintColor)
                        }
                    }
                }
            }
        }
        .navigationTitle(ShionWorkspaceSection.threads.title(in: lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewTopicSheet = true
                } label: {
                    Label(tr("threads.new_topic"), systemImage: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showNewTopicSheet) {
            NewTopicComposerSheet(store: store) {
                showNewTopicSheet = false
            }
            .environment(\.shionLanguage, lang)
            .environment(\.locale, lang.locale)
        }
    }
}

private struct ThreadSidebarRowView: View {
    let thread: ThreadSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if thread.originCardId != nil {
                    Image(systemName: "rectangle.stack.badge.play")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                } else {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(thread.domain.tintColor)
                }

                Text(thread.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer()

                if let branches = thread.branches, branches.count > 1 {
                    Label("\(branches.count)", systemImage: "arrow.triangle.branch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let consensus = thread.pinnedConsensusSummary, !consensus.isEmpty {
                Text(consensus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Full conversation workspace for a formal `ThreadSummary`, featuring inline-editable `pinnedConsensusSummary`,
/// `pi` branch `/fork` switcher, multi-model side-by-side comparison turns, mid-turn `steer`/`abort`, and attachments.
public struct ThreadConversationDetailView: View {
    public let thread: ThreadSummary
    public let store: ShionStore

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage
    @Environment(\.colorScheme) private var colorScheme

    @State private var isConsensusExpanded: Bool = true
    @State private var isEditingConsensus: Bool = false
    @State private var draftConsensusText: String = ""

    @State private var showForkSheet: Bool = false
    @State private var forkEntryIdTarget: String = "head"
    @State private var forkBranchLabel: String = ""

    @FocusState private var isComposerFocused: Bool
    @State private var composerText: String = ""
    @State private var selectedModel: ModelSlotId = .auto
    @State private var compareModels: [ModelSlotId] = []
    @State private var showCompareBar: Bool = false
    @State private var steerInstruction: String = ""
    @State private var showSteerField: Bool = false

    @State private var stagedAttachments: [AttachmentRef] = []
    @State private var showFileImporter: Bool = false
    @State private var uploadFraction: Double?
    @State private var attachmentError: String?

    public init(thread: ThreadSummary, store: ShionStore) {
        self.thread = thread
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

    private var liveThread: ThreadSummary {
        store.allThreads.first(where: { $0.threadId == thread.threadId }) ?? thread
    }

    private var branches: [ThreadBranchInfo] {
        store.branches(for: liveThread.threadId)
    }

    private var activeBranchInfo: ThreadBranchInfo? {
        branches.first(where: { $0.branchId == liveThread.activeBranchId }) ?? branches.first
    }

    private var activeTurns: [ShionConversationTurn] {
        store.turns(for: liveThread.threadId, branchId: liveThread.activeBranchId)
    }

    private var isStreaming: Bool {
        store.isThreadStreaming(liveThread.threadId, branchId: liveThread.activeBranchId)
    }

    private var effectiveCompareModels: [ModelSlotId] {
        if !compareModels.isEmpty {
            return compareModels
        }
        if isSnapshotRendering, let latestCompare = activeTurns.last?.requestedCompareModels, latestCompare.count > 1 {
            return latestCompare
        }
        return []
    }

    private var shouldShowCompareBar: Bool {
        showCompareBar || (isSnapshotRendering && !effectiveCompareModels.isEmpty)
    }

    public var body: some View {
        VStack(spacing: 0) {
            topHeaderAndConsensusBar

            Divider()

            conversationScrollBody

            Divider()

            composerSection
        }
        .navigationTitle(liveThread.title)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            handlePickedAttachmentFiles(result)
        }
        .sheet(isPresented: $showForkSheet) {
            forkBranchSheet
                .environment(\.shionLanguage, lang)
                .environment(\.locale, lang.locale)
        }
    }

    // MARK: - Top Consensus Banner & `pi` Branch `/fork` Switcher

    private var topHeaderAndConsensusBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label(liveThread.domain.displayTitle(in: lang), systemImage: liveThread.domain.symbolName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(liveThread.domain.tintColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(liveThread.domain.tintColor)

                // `pi` Branch Switcher & Fork Menu
                if isSnapshotRendering {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundStyle(.indigo)
                            Text(activeBranchInfo?.label ?? liveThread.activeBranchId)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(ShionTheme.cardSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(ShionTheme.subtleBorder, lineWidth: 1))

                        if branches.count > 1 {
                            Label(
                                trf("threads.fork_branch_count", branches.count),
                                systemImage: "point.3.connected.trianglepath.dotted"
                            )
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                            .foregroundStyle(.indigo)
                        }
                    }
                } else {
                    Menu {
                        Section(tr("threads.switch_branch_section")) {
                            ForEach(branches, id: \.branchId) { branch in
                                Button {
                                    store.selectBranch(threadId: liveThread.threadId, branchId: branch.branchId)
                                } label: {
                                    if branch.branchId == liveThread.activeBranchId {
                                        Label(branch.label, systemImage: "checkmark")
                                    } else {
                                        Text(branch.label)
                                    }
                                }
                            }
                        }

                        Divider()

                        Button {
                            forkEntryIdTarget = activeBranchInfo?.headEntryId ?? "head"
                            forkBranchLabel = ""
                            showForkSheet = true
                        } label: {
                            Label(tr("threads.fork_current_menu"), systemImage: "arrow.triangle.branch")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.branch")
                            Text(activeBranchInfo?.label ?? liveThread.activeBranchId)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(ShionTheme.cardSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    withAnimation(.snappy) {
                        isConsensusExpanded.toggle()
                    }
                } label: {
                    Label(
                        isConsensusExpanded ? tr("threads.hide_consensus") : tr("threads.show_consensus"),
                        systemImage: "pin.square"
                    )
                    .font(.caption)
                    .lineLimit(1)
                }
                .shionActionButton(size: .small)
                .fixedSize(horizontal: true, vertical: false)
            }

            if isConsensusExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(tr("threads.rolling_consensus"), systemImage: "text.quote")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Spacer()
                        if isEditingConsensus {
                            Button(tr("threads.cancel")) {
                                isEditingConsensus = false
                            }
                            .font(.caption)
                            .shionActionButton(size: .small)

                            Button(tr("threads.save_consensus")) {
                                saveConsensusEdit()
                            }
                            .font(.caption.weight(.semibold))
                            .shionActionButton(prominent: true, size: .small)
                        } else {
                            Button {
                                draftConsensusText = liveThread.pinnedConsensusSummary ?? ""
                                isEditingConsensus = true
                            } label: {
                                Label(tr("threads.edit"), systemImage: "pencil")
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .shionActionButton(size: .small)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }

                    if isEditingConsensus && !isSnapshotRendering {
                        TextEditor(text: $draftConsensusText)
                            .font(.caption)
                            .frame(minHeight: 64, maxHeight: 110)
                            .padding(6)
                            .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                    } else if let summary = liveThread.pinnedConsensusSummary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    } else {
                        Text(tr("threads.empty_consensus"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.indigo.opacity(0.22), lineWidth: 1)
                )
            }
        }
        .padding(12)
        .shionBarChrome()
    }

    // MARK: - Conversation Turns Stream

    @ViewBuilder
    private var conversationScrollBody: some View {
        if isSnapshotRendering {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(activeTurns) { turn in
                    ThreadTurnCardView(turn: turn) { entryId in
                        forkEntryIdTarget = entryId
                        forkBranchLabel = ""
                        showForkSheet = true
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        } else {
            ScrollView {
                if activeTurns.isEmpty {
                    ContentUnavailableView {
                        Label(tr("threads.ready_title"), systemImage: "sparkles.rectangle.stack")
                    } description: {
                        Text(trf("threads.ready_desc", activeBranchInfo?.label ?? liveThread.activeBranchId))
                    }
                    .padding(.vertical, 48)
                } else {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(activeTurns) { turn in
                            ThreadTurnCardView(turn: turn) { entryId in
                                forkEntryIdTarget = entryId
                                forkBranchLabel = ""
                                showForkSheet = true
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Composer with ModelSlotId, compareModels (up to 3), Steer/Abort & Attachments

    private var composerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isStreaming {
                HStack(spacing: 8) {
                    if isSnapshotRendering {
                        Image(systemName: "waveform")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(trf("threads.generating_on_branch", activeBranchInfo?.label ?? liveThread.activeBranchId))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        withAnimation(.snappy) {
                            showSteerField.toggle()
                        }
                    } label: {
                        Label(tr("threads.mid_turn_steer"), systemImage: "steeringwheel")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(size: .small)

                    Button(role: .destructive) {
                        Task {
                            do {
                                try await store.abortThread(threadId: liveThread.threadId)
                            } catch {
                                store.recordClientError(error)
                            }
                        }
                    } label: {
                        Label(tr("threads.abort"), systemImage: "stop.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(destructive: true, size: .small)
                }

                if showSteerField && !isSnapshotRendering {
                    HStack(spacing: 8) {
                        TextField(tr("threads.steer_placeholder"), text: $steerInstruction)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .onSubmit {
                                sendMidTurnSteer()
                            }
                        Button(tr("threads.inject")) {
                            sendMidTurnSteer()
                        }
                        .shionActionButton(prominent: true, size: .small)
                        .disabled(steerInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            if !stagedAttachments.isEmpty || uploadFraction != nil || attachmentError != nil {
                attachmentStagingBar
            }

            let activeCompareList = effectiveCompareModels

            HStack(spacing: 8) {
                if isSnapshotRendering {
                    HStack(spacing: 6) {
                        Image(systemName: "cpu")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(trf("threads.primary_model_badge", selectedModel.shortLabel(in: lang)))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(ShionTheme.subtleBorder, lineWidth: 1)
                    )
                } else {
                    Picker(tr("threads.primary_model_picker"), selection: $selectedModel) {
                        ForEach(ModelSlotId.interactiveCases, id: \.self) { slot in
                            Text(slot.shortLabel(in: lang)).tag(slot)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 165)
                }

                Button {
                    withAnimation(.snappy) {
                        showCompareBar.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.split.3x1")
                        Text(
                            activeCompareList.isEmpty
                                ? tr("threads.compare_models")
                                : trf("threads.comparing_count", activeCompareList.count)
                        )
                        .lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        !activeCompareList.isEmpty ? Color.indigo.opacity(0.20) : ShionTheme.cardSurface,
                        in: Capsule()
                    )
                    .foregroundStyle(!activeCompareList.isEmpty ? Color.indigo : Color.primary)
                }
                .buttonStyle(.plain)

                Button {
                    showFileImporter = true
                } label: {
                    Label(tr("threads.attach"), systemImage: "paperclip")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .shionActionButton(size: .small)

                Spacer()
            }

            if shouldShowCompareBar {
                let pillsContent = HStack(spacing: 6) {
                    Text(tr("threads.select_up_to_3"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    ForEach(ModelSlotId.comparableCases, id: \.self) { slot in
                        let selected = activeCompareList.contains(slot)
                        Button {
                            compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels)
                        } label: {
                            HStack(spacing: 4) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                }
                                Text(slot.shortLabel(in: lang))
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                selected ? Color.indigo.opacity(0.22) : ShionTheme.cardSurface,
                                in: Capsule()
                            )
                            .foregroundStyle(selected ? Color.indigo : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    if !activeCompareList.isEmpty {
                        Button(tr("threads.reset")) {
                            compareModels.removeAll()
                        }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }

                if isSnapshotRendering {
                    pillsContent
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        pillsContent
                    }
                }
            }

            if !isSnapshotRendering && store.requiresLiveConnection && store.connectionState != .connected {
                HStack(spacing: 8) {
                    Image(systemName: store.isConfigured ? "wifi.exclamationmark" : "gear.badge.questionmark")
                        .foregroundStyle(.orange)
                    Text(tr(store.isConfigured ? "threads.offline_banner" : "threads.unconfigured_banner"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    if store.isConfigured && store.connectionState == .disconnected {
                        Button(tr("workspace.reconnect")) {
                            Task {
                                await store.connect()
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .shionActionButton(prominent: true, size: .mini)
                    }
                    Button(tr("workspace.toolbar.settings")) {
                        store.requestOpenSettings()
                    }
                    .font(.caption2.weight(.semibold))
                    .shionActionButton(prominent: !store.isConfigured, size: .mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(alignment: .center, spacing: 10) {
                if isSnapshotRendering {
                    Text(composerText.isEmpty ? tr("threads.composer_placeholder") : composerText)
                        .font(.callout)
                        .foregroundStyle(composerText.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            ShionTheme.elevatedCardFill(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(ShionTheme.elevatedCardBorder(for: colorScheme), lineWidth: 1)
                        )
                } else {
                    composerInputTextField
                }

                Button {
                    submitPrompt()
                } label: {
                    Label(tr("threads.send"), systemImage: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .shionActionButton(prominent: true)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!isSnapshotRendering && !canSendPrompt)
            }
        }
        .padding(12)
        .shionBarChrome()
    }

    private var composerInputTextField: some View {
        let baseField = TextField(
            tr("threads.composer_placeholder"),
            text: $composerText,
            axis: .vertical
        )
        .lineLimit(1...6)
        .textFieldStyle(.roundedBorder)
        .focused($isComposerFocused)
        .submitLabel(.send)
        .onSubmit {
            if canSendPrompt {
                submitPrompt()
            }
        }

        #if os(macOS)
        return baseField.onKeyPress(.return, phases: .down) { keyPress in
            if let client = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
               client.hasMarkedText() {
                return .ignored
            }
            if keyPress.modifiers.contains(.shift) || keyPress.modifiers.contains(.option) {
                return .ignored
            }
            if canSendPrompt {
                submitPrompt()
            }
            return .handled
        }
        #else
        return baseField
        #endif
    }

    private var attachmentStagingBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let uploadFraction {
                ProgressView(value: uploadFraction) {
                    Text(trf("threads.uploading_chunks", Int(uploadFraction * 100)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let attachmentError {
                Text(attachmentError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
            if !stagedAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(stagedAttachments, id: \.attachmentId) { ref in
                            HStack(spacing: 5) {
                                Image(systemName: "doc.fill")
                                    .font(.caption2)
                                Text(ref.filename)
                                    .font(.caption2.weight(.medium))
                                Button {
                                    stagedAttachments.removeAll(where: { $0.attachmentId == ref.attachmentId })
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(ShionTheme.cardSurface, in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var forkBranchSheet: some View {
        NavigationStack {
            Form {
                Section(tr("threads.fork_sheet.section")) {
                    LabeledContent(tr("threads.fork_sheet.origin_entry")) {
                        Text(forkEntryIdTarget)
                            .font(.caption.monospaced())
                    }
                    TextField(tr("threads.fork_sheet.label_placeholder"), text: $forkBranchLabel)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("threads.fork_sheet.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("threads.cancel")) {
                        showForkSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("threads.fork_sheet.create")) {
                        let label = forkBranchLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        let entryId = forkEntryIdTarget
                        showForkSheet = false
                        Task {
                            do {
                                try await store.forkThread(
                                    threadId: liveThread.threadId,
                                    fromEntryId: entryId,
                                    branchLabel: label.isEmpty ? nil : label
                                )
                            } catch {
                                store.recordClientError(error)
                            }
                        }
                    }
                }
            }
        }
        .frame(minWidth: 380, minHeight: 240)
    }

    // MARK: - Actions

    private var canSendPrompt: Bool {
        let hasText = !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (hasText || !stagedAttachments.isEmpty) && uploadFraction == nil
    }

    private func saveConsensusEdit() {
        let updated = draftConsensusText.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingConsensus = false
        Task {
            do {
                try await store.updateConsensusSummary(threadId: liveThread.threadId, summary: updated)
            } catch {
                store.recordClientError(error)
            }
        }
    }

    private func sendMidTurnSteer() {
        let instruction = steerInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { return }
        steerInstruction = ""
        showSteerField = false
        Task {
            do {
                try await store.steerThread(threadId: liveThread.threadId, instruction: instruction)
            } catch {
                if steerInstruction.isEmpty {
                    steerInstruction = instruction
                    showSteerField = true
                }
                store.recordClientError(error)
            }
        }
    }

    private func submitPrompt() {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !stagedAttachments.isEmpty else { return }
        let attachmentsSnapshot = stagedAttachments
        let attachments = attachmentsSnapshot.isEmpty ? nil : attachmentsSnapshot
        let compare = compareModels.count > 1 ? compareModels : nil

        composerText = ""
        stagedAttachments = []

        Task {
            do {
                try await store.sendPrompt(
                    threadId: liveThread.threadId,
                    content: text,
                    branchId: liveThread.activeBranchId,
                    modelOverride: selectedModel,
                    compareModels: compare,
                    attachments: attachments
                )
            } catch {
                if composerText.isEmpty {
                    composerText = text
                }
                if stagedAttachments.isEmpty && !attachmentsSnapshot.isEmpty {
                    stagedAttachments = attachmentsSnapshot
                }
                store.recordClientError(error)
            }
        }
    }

    private func handlePickedAttachmentFiles(_ result: Result<[URL], any Error>) {
        attachmentError = nil
        switch result {
        case .failure(let error):
            attachmentError = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            Task {
                for url in urls {
                    let didAccess = url.startAccessingSecurityScopedResource()
                    defer {
                        if didAccess { url.stopAccessingSecurityScopedResource() }
                    }
                    do {
                        uploadFraction = 0.0
                        let uploaded = try await store.uploadAttachment(
                            fileURL: url,
                            sourceHint: .dragDrop
                        ) { progress in
                            Task { @MainActor in
                                uploadFraction = progress.fractionCompleted
                            }
                        }
                        stagedAttachments.append(uploaded)
                        uploadFraction = nil
                    } catch {
                        uploadFraction = nil
                        attachmentError = error.localizedDescription
                    }
                }
            }
        }
    }
}

private struct ThreadTurnCardView: View {
    let turn: ShionConversationTurn
    let onForkFromEntry: @MainActor @Sendable (String) -> Void

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionSnapshotLayoutMode) private var snapshotLayoutMode
    @Environment(\.shionLanguage) private var envLanguage
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private var shouldStackColumnsVertically: Bool {
        if snapshotLayoutMode == .compactIOS {
            return true
        }
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    if let prompt = turn.userPrompt, !prompt.isEmpty {
                        Text(prompt)
                            .font(.callout.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !turn.attachments.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(turn.attachments, id: \.attachmentId) { att in
                                Label(att.filename, systemImage: "paperclip")
                                    .font(.caption2)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(ShionTheme.cardSurface, in: Capsule())
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                Button {
                    let entryId = turn.primaryResponse?.entryId ?? turn.turnId
                    onForkFromEntry(entryId)
                } label: {
                    Label(ShionL10n.string("threads.fork_button", language: lang), systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .shionActionButton(size: .mini)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
            )

            if turn.isMultiModelComparison && turn.orderedResponses.count > 1 {
                if shouldStackColumnsVertically {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(turn.orderedResponses) { response in
                            ThreadModelResponseColumn(response: response)
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(turn.orderedResponses) { response in
                            ThreadModelResponseColumn(response: response)
                        }
                    }
                }
            } else if let response = turn.primaryResponse {
                ThreadModelResponseColumn(response: response)
            } else if !turn.isComplete {
                HStack(spacing: 8) {
                    if isSnapshotRendering {
                        Image(systemName: "ellipsis.bubble")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(ShionL10n.string("threads.awaiting_stream", language: lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
        }
    }
}

private struct ThreadModelResponseColumn: View {
    let response: ShionModelStreamResponse
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage
    @State private var showThinking: Bool = false

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(response.modelId.shortLabel(in: lang), systemImage: "cpu")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)
                    .lineLimit(1)

                if let recalled = response.recalledFactsCount, recalled > 0 {
                    let recalledLabel = ShionL10n.string("threads.hindsight_facts", language: lang)
                        .replacingOccurrences(of: "{0}", with: "\(recalled)")
                    Label(recalledLabel, systemImage: "brain")
                        .font(.caption2)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }

                Spacer(minLength: 0)

                if response.isStreaming {
                    if isSnapshotRendering {
                        Text(ShionL10n.string("threads.live_badge", language: lang))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.blue)
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
            }

            if !response.thinkingText.isEmpty {
                let traceHeader = ShionL10n.string("threads.reasoning_trace", language: lang)
                if isSnapshotRendering {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                        Text(traceHeader)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                } else {
                    DisclosureGroup(traceHeader, isExpanded: $showThinking) {
                        Text(response.thinkingText)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(ShionTheme.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }

            if !response.toolActivities.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(response.toolActivities) { tool in
                        HStack(spacing: 6) {
                            Image(systemName: tool.isRunning ? "gearshape.2.fill" : "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(tool.isRunning ? .blue : .green)
                            Text(tool.summary ?? tool.toolName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }

            ShionTheme.inlineMarkdownText(response.text.isEmpty && response.isStreaming ? "…" : response.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .shionCardChrome(cornerRadius: 12)
    }
}

public struct NewTopicComposerSheet: View {
    public let store: ShionStore
    public let onFinish: @MainActor @Sendable () -> Void

    @Environment(\.shionLanguage) private var envLanguage
    @State private var title: String = ""
    @State private var domain: DomainTag = .research
    @State private var primaryModel: ModelSlotId = .auto
    @State private var initialPrompt: String = ""
    @State private var isCreating: Bool = false
    @State private var creationError: String?

    public init(store: ShionStore, onFinish: @escaping @MainActor @Sendable () -> Void) {
        self.store = store
        self.onFinish = onFinish
    }

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(tr("threads.new_sheet.identity_section")) {
                    TextField(tr("threads.new_sheet.title_placeholder"), text: $title)
                    Picker(tr("threads.new_sheet.domain"), selection: $domain) {
                        ForEach(DomainTag.allCases, id: \.self) { tag in
                            Label(tag.displayTitle(in: lang), systemImage: tag.symbolName).tag(tag)
                        }
                    }
                    Picker(tr("threads.primary_model_picker"), selection: $primaryModel) {
                        ForEach(ModelSlotId.interactiveCases, id: \.self) { slot in
                            Text(slot.shortLabel(in: lang)).tag(slot)
                        }
                    }
                }

                Section(tr("threads.new_sheet.opening_section")) {
                    TextField(tr("threads.new_sheet.opening_placeholder"), text: $initialPrompt, axis: .vertical)
                        .lineLimit(3...7)
                }

                if let creationError {
                    Section {
                        Label(creationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("threads.new_sheet.nav_title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("threads.cancel")) {
                        onFinish()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("threads.new_sheet.create")) {
                        createPinnedTopic()
                    }
                    .disabled(isCreating || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 420, minHeight: 320)
    }

    private func createPinnedTopic() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let trimmedPrompt = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        creationError = nil
        isCreating = true
        Task {
            defer { isCreating = false }
            do {
                _ = try await store.createThread(
                    mode: .pinned,
                    title: trimmedTitle,
                    domain: domain,
                    primaryModel: primaryModel,
                    initialPrompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt
                )
                onFinish()
            } catch {
                creationError = store.recordClientError(error)
            }
        }
    }
}

#Preview {
    NavigationStack {
        ThreadsWorkspaceView(store: ShionStore.previewStore())
    }
}
