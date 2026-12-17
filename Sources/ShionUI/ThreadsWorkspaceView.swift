import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ShionProtocol
import ShionKit

/// Sidebar thread list column showing ONLY `pinned` and card-upgraded threads grouped by `DomainTag` (zero `scratch` clutter).
public struct ThreadsSidebarColumnView: View {
    public let store: ShionStore
    @State private var showNewTopicSheet: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    private var domainGroups: [ShionThreadFilter.DomainGroup] {
        ShionThreadFilter.groupedByDomain(store.allThreads)
    }

    public var body: some View {
        @Bindable var bindableStore = store

        Group {
            if domainGroups.isEmpty {
                ContentUnavailableView {
                    Label("No Formal Topics Yet", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Scratch quick-asks stay hidden from this sidebar. Start a formal topic or tap 'Expand to Thread' on any Inbox Card.")
                } actions: {
                    Button {
                        showNewTopicSheet = true
                    } label: {
                        Label("New Topic", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List(selection: $bindableStore.selectedThreadId) {
                    ForEach(domainGroups) { group in
                        Section {
                            ForEach(group.threads, id: \.threadId) { thread in
                                ThreadSidebarRowView(thread: thread)
                                    .tag(thread.threadId)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            Task {
                                                try? await store.archiveThread(threadId: thread.threadId)
                                            }
                                        } label: {
                                            Label("Archive", systemImage: "archivebox")
                                        }
                                    }
                            }
                        } header: {
                            Label(group.domain.displayTitle, systemImage: group.domain.symbolName)
                                .foregroundStyle(group.domain.tintColor)
                        }
                    }
                }
            }
        }
        .navigationTitle("Threads")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewTopicSheet = true
                } label: {
                    Label("New Topic", systemImage: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showNewTopicSheet) {
            NewTopicComposerSheet(store: store) {
                showNewTopicSheet = false
            }
        }
    }
}

/// Compact iOS `TabView` entry view pushing into `ThreadConversationDetailView` via `NavigationStack`.
public struct ThreadsWorkspaceView: View {
    public let store: ShionStore
    @State private var showNewTopicSheet: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    private var domainGroups: [ShionThreadFilter.DomainGroup] {
        ShionThreadFilter.groupedByDomain(store.allThreads)
    }

    public var body: some View {
        Group {
            if domainGroups.isEmpty {
                ContentUnavailableView {
                    Label("No Formal Topics Yet", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Scratch quick-asks stay out of your topic list. Start a pinned topic or upgrade an Inbox Card.")
                } actions: {
                    Button {
                        showNewTopicSheet = true
                    } label: {
                        Label("New Topic", systemImage: "plus")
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
                                            try? await store.archiveThread(threadId: thread.threadId)
                                        }
                                    } label: {
                                        Label("Archive", systemImage: "archivebox")
                                    }
                                }
                            }
                        } header: {
                            Label(group.domain.displayTitle, systemImage: group.domain.symbolName)
                                .foregroundStyle(group.domain.tintColor)
                        }
                    }
                }
            }
        }
        .navigationTitle("Threads")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewTopicSheet = true
                } label: {
                    Label("New Topic", systemImage: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showNewTopicSheet) {
            NewTopicComposerSheet(store: store) {
                showNewTopicSheet = false
            }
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
    }
}

/// Full conversation workspace for a formal `ThreadSummary`, featuring inline-editable `pinnedConsensusSummary`,
/// `pi` branch `/fork` switcher, multi-model side-by-side comparison turns, mid-turn `steer`/`abort`, and attachments.
public struct ThreadConversationDetailView: View {
    public let thread: ThreadSummary
    public let store: ShionStore

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.colorScheme) private var colorScheme

    @State private var isConsensusExpanded: Bool = true
    @State private var isEditingConsensus: Bool = false
    @State private var draftConsensusText: String = ""

    @State private var showForkSheet: Bool = false
    @State private var forkEntryIdTarget: String = "head"
    @State private var forkBranchLabel: String = ""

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
        }
    }

    // MARK: - Top Consensus Banner & `pi` Branch `/fork` Switcher

    private var topHeaderAndConsensusBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label(liveThread.domain.displayTitle, systemImage: liveThread.domain.symbolName)
                    .font(.caption.weight(.semibold))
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
                            Label("/fork · \(branches.count) branches", systemImage: "point.3.connected.trianglepath.dotted")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.indigo.opacity(0.14), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                    }
                } else {
                    Menu {
                        Section("Switch Pi Session Branch") {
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
                            Label("Fork Current Branch (/fork)…", systemImage: "arrow.triangle.branch")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.branch")
                            Text(activeBranchInfo?.label ?? liveThread.activeBranchId)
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
                        isConsensusExpanded ? "Hide Consensus" : "Consensus Summary",
                        systemImage: "pin.square"
                    )
                    .font(.caption)
                }
                .shionActionButton(size: .small)
            }

            if isConsensusExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Rolling Consensus Summary", systemImage: "text.quote")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Spacer()
                        if isEditingConsensus {
                            Button("Cancel") {
                                isEditingConsensus = false
                            }
                            .font(.caption)
                            .shionActionButton(size: .small)

                            Button("Save Consensus") {
                                saveConsensusEdit()
                            }
                            .font(.caption.weight(.semibold))
                            .shionActionButton(prominent: true, size: .small)
                        } else {
                            Button {
                                draftConsensusText = liveThread.pinnedConsensusSummary ?? ""
                                isEditingConsensus = true
                            } label: {
                                Label("Edit", systemImage: "pencil")
                                    .font(.caption)
                            }
                            .shionActionButton(size: .small)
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
                        Text("No pinned consensus summary yet. Pi's compaction hook updates this automatically, or tap Edit to set explicit assumptions.")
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
                    ContentUnavailableView(
                        "Ready for Deep Reasoning",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text("Select a model or toggle up to 3 models side-by-side to explore hypotheses on branch '\(activeBranchInfo?.label ?? liveThread.activeBranchId)'.")
                    )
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
                    Text("Shion is generating on \(activeBranchInfo?.label ?? liveThread.activeBranchId)…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        withAnimation(.snappy) {
                            showSteerField.toggle()
                        }
                    } label: {
                        Label("Mid-Turn Steer", systemImage: "steeringwheel")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(size: .small)

                    Button(role: .destructive) {
                        Task {
                            try? await store.abortThread(threadId: liveThread.threadId)
                        }
                    } label: {
                        Label("Abort", systemImage: "stop.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(destructive: true, size: .small)
                }

                if showSteerField && !isSnapshotRendering {
                    HStack(spacing: 8) {
                        TextField("Inject mid-turn steering guidance…", text: $steerInstruction)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .onSubmit {
                                sendMidTurnSteer()
                            }
                        Button("Inject") {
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
                        Text("Primary: \(selectedModel.shortLabel)")
                            .font(.caption.weight(.semibold))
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
                    Picker("Primary Model", selection: $selectedModel) {
                        ForEach(ModelSlotId.interactiveCases, id: \.rawValue) { slot in
                            Text(slot.shortLabel).tag(slot)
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
                        Text(activeCompareList.isEmpty ? "Compare Models" : "Comparing \(activeCompareList.count)/3")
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
                    Label("Attach", systemImage: "paperclip")
                        .font(.caption.weight(.semibold))
                }
                .shionActionButton(size: .small)

                Spacer()
            }

            if shouldShowCompareBar {
                let pillsContent = HStack(spacing: 6) {
                    Text("Select up to 3 models:")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(ModelSlotId.comparableCases, id: \.rawValue) { slot in
                        let selected = activeCompareList.contains(slot)
                        Button {
                            compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels)
                        } label: {
                            HStack(spacing: 4) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                }
                                Text(slot.shortLabel)
                                    .font(.caption2.weight(.semibold))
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
                    }

                    if !activeCompareList.isEmpty {
                        Button("Reset") {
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

            HStack(alignment: .center, spacing: 10) {
                if isSnapshotRendering {
                    Text(composerText.isEmpty ? "Ask Shion or test hypotheses across models…" : composerText)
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
                    TextField(
                        "Ask Shion or test hypotheses across models…",
                        text: $composerText,
                        axis: .vertical
                    )
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                }

                Button {
                    submitPrompt()
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .shionActionButton(prominent: true)
                .disabled(!isSnapshotRendering && !canSendPrompt)
            }
        }
        .padding(12)
        .shionBarChrome()
    }

    private var attachmentStagingBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let uploadFraction {
                ProgressView(value: uploadFraction) {
                    Text("Uploading attachment in 16 MB SHA-256 chunks (\(Int(uploadFraction * 100))%)…")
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
                Section("Fork Pi Session Tree") {
                    LabeledContent("Origin Entry ID") {
                        Text(forkEntryIdTarget)
                            .font(.caption.monospaced())
                    }
                    TextField("New Branch Label (e.g. 'Bayesian Hierarchical Alternative')", text: $forkBranchLabel)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Fork Branch")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showForkSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create Fork") {
                        let label = forkBranchLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        let entryId = forkEntryIdTarget
                        showForkSheet = false
                        Task {
                            try? await store.forkThread(
                                threadId: liveThread.threadId,
                                fromEntryId: entryId,
                                branchLabel: label.isEmpty ? nil : label
                            )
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
            try? await store.updateConsensusSummary(threadId: liveThread.threadId, summary: updated)
        }
    }

    private func sendMidTurnSteer() {
        let instruction = steerInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { return }
        steerInstruction = ""
        showSteerField = false
        Task {
            try? await store.steerThread(threadId: liveThread.threadId, instruction: instruction)
        }
    }

    private func submitPrompt() {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !stagedAttachments.isEmpty else { return }
        let attachments = stagedAttachments.isEmpty ? nil : stagedAttachments
        let compare = compareModels.count > 1 ? compareModels : nil

        composerText = ""
        stagedAttachments = []

        Task {
            try? await store.sendPrompt(
                threadId: liveThread.threadId,
                content: text,
                branchId: liveThread.activeBranchId,
                modelOverride: selectedModel,
                compareModels: compare,
                attachments: attachments
            )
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
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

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
                Spacer()
                Button {
                    let entryId = turn.primaryResponse?.entryId ?? turn.turnId
                    onForkFromEntry(entryId)
                } label: {
                    Label("Fork", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                }
                .shionActionButton(size: .mini)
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
                    Text("Awaiting model stream…")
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
    @State private var showThinking: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(response.modelId.shortLabel, systemImage: "cpu")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)

                if let recalled = response.recalledFactsCount, recalled > 0 {
                    Label("\(recalled) Hindsight facts", systemImage: "brain")
                        .font(.caption2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }

                Spacer(minLength: 0)

                if response.isStreaming {
                    if isSnapshotRendering {
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.blue)
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
            }

            if !response.thinkingText.isEmpty {
                if isSnapshotRendering {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                        Text("Reasoning Trace")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                } else {
                    DisclosureGroup("Reasoning Trace", isExpanded: $showThinking) {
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

private struct NewTopicComposerSheet: View {
    let store: ShionStore
    let onFinish: @MainActor @Sendable () -> Void

    @State private var title: String = ""
    @State private var domain: DomainTag = .research
    @State private var primaryModel: ModelSlotId = .auto
    @State private var initialPrompt: String = ""
    @State private var isCreating: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Topic Identity") {
                    TextField("Topic Title (e.g. 'Mixed-Effects Study Hypothesis')", text: $title)
                    Picker("Domain", selection: $domain) {
                        ForEach(DomainTag.allCases, id: \.rawValue) { tag in
                            Label(tag.displayTitle, systemImage: tag.symbolName).tag(tag)
                        }
                    }
                    Picker("Primary Model", selection: $primaryModel) {
                        ForEach(ModelSlotId.interactiveCases, id: \.rawValue) { slot in
                            Text(slot.shortLabel).tag(slot)
                        }
                    }
                }

                Section("Opening Prompt (Optional)") {
                    TextField("Describe what you want to explore with Shion…", text: $initialPrompt, axis: .vertical)
                        .lineLimit(3...7)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Pinned Topic")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onFinish()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create Topic") {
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
        isCreating = true
        Task {
            defer { isCreating = false }
            _ = try? await store.createThread(
                mode: .pinned,
                title: trimmedTitle,
                domain: domain,
                primaryModel: primaryModel,
                initialPrompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt
            )
            onFinish()
        }
    }
}

#Preview {
    NavigationStack {
        ThreadsWorkspaceView(store: ShionStore.previewStore())
    }
}
