import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ShionProtocol
import ShionKit

public struct ThreadsSidebarColumnView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @State private var showNewTopicSheet = false
    public init(store: ShionStore) { self.store = store }

    public var body: some View {
        if isSnapshot {
            ShionScrollArea {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ShionThreadFilter.groupedByDomain(store.allThreads)) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Label(group.domain.displayTitle(in: lang), systemImage: group.domain.symbolName).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            ForEach(group.threads, id: \.threadId) { thread in
                                let sel = (thread.threadId == store.selectedThreadId)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(thread.title).font(.subheadline.weight(.semibold)).foregroundStyle(sel ? .white : .primary).lineLimit(1)
                                    if let s = thread.pinnedConsensusSummary, !s.isEmpty { Text(s).font(.caption2).foregroundStyle(sel ? .white.opacity(0.85) : .secondary).lineLimit(2) }
                                }
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(sel ? Color.accentColor : ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }.padding(10)
            }
        } else {
            liveSidebarList
        }
    }

    private var liveSidebarList: some View {
        @Bindable var bindableStore = store
        return List(selection: $bindableStore.selectedThreadId) {
            ForEach(ShionThreadFilter.groupedByDomain(store.allThreads)) { group in
                Section {
                    ForEach(group.threads, id: \.threadId) { thread in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(thread.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer(minLength: 4)
                                if let b = thread.branches, b.count > 1 { Label("\(b.count)", systemImage: "arrow.triangle.branch").font(.caption2).foregroundStyle(.secondary) }
                            }
                            if let s = thread.pinnedConsensusSummary, !s.isEmpty { Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        .padding(.vertical, 2).tag(thread.threadId)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { Task { try? await store.archiveThread(threadId: thread.threadId) } } label: {
                                Label(ShionL10n.string("threads.archive", language: lang), systemImage: "archivebox")
                            }
                        }
                    }
                } header: { Label(group.domain.displayTitle(in: lang), systemImage: group.domain.symbolName) }
            }
        }
        .navigationTitle(ShionL10n.string("threads.topics_header", language: lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showNewTopicSheet = true } label: { Label(ShionL10n.string("threads.new_topic", language: lang), systemImage: "square.and.pencil") }
            }
        }
        .sheet(isPresented: $showNewTopicSheet) { NewTopicComposerSheet(store: store) { showNewTopicSheet = false } }
    }
}

/// View 1 — Unified Conversation & Quick Capture (`Textual` Markdown+LaTeX, 3-model parallel comparison,
/// TUS audio/file capture, Slot 2 Context Pills, and bottom Reversible Activity & Undo Strip).
public struct ThreadsWorkspaceView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot

    @State private var recordingDraft: ShionComposerDraft?
    @State private var showFileImporter = false
    @State private var showForkSheet = false
    @State private var showDiscussionPicker = false
    @State private var showNewDiscussion = false
    @State private var forkLabel = ""
    @State private var forkFromEntryId = "head"
    @State private var reviewingCard: ShionCard?
    @State private var audioRecorder = ShionAudioRecorder()

    public init(store: ShionStore) { self.store = store }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public var body: some View {
        let activeThread = store.selectedThread
        @Bindable var draft = store.composerDraft(for: activeThread)
        let branchId = activeThread?.activeBranchId ?? "main"
        let turns = activeThread.map { store.turns(for: $0.threadId, branchId: branchId) } ?? []
        let streaming = activeThread.map { store.isThreadStreaming($0.threadId, branchId: branchId) } ?? false

        VStack(spacing: 0) {
            if let thread = activeThread { threadHeaderBar(thread: thread, branchId: branchId); Divider() }
            else if !isSnapshot { discussionActions }
            if let card = store.pendingExtensionApprovalCards.first {
                HStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.purple)
                    Text(ShionL10n.format("card.approval_banner", card.title, language: lang)).font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Button(tr("card.review_permission")) { reviewingCard = card }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                .padding(.horizontal, 16).padding(.vertical, 8).background(Color.purple.opacity(0.10))
                Divider()
            }

            ConversationScrollArea(turns: turns) {
                VStack(alignment: .leading, spacing: 16) {
                    if let thread = activeThread {
                        DiscussionLinks(store: store, thread: thread, quick: false)
                        ObjectDiscussions(store: store, source: ContextSource(kind: .thread, sourceId: thread.threadId, branchId: branchId))
                    }
                    if let consensus = activeThread?.pinnedConsensusSummary, !consensus.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "pin.circle.fill").foregroundStyle(.indigo)
                            Text(consensus).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 10)
                    }
                    if turns.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(tr("threads.ready_title"), systemImage: "sparkles").font(.headline)
                            Text(ShionL10n.format("threads.ready_desc", branchId, language: lang)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 14)
                    } else {
                        ForEach(turns) { turn in
                            ConversationTurnCardView(turn: turn) { eid in forkFromEntryId = eid; showForkSheet = true }
                            ContextTrail(store: store, turn: turn)
                        }
                    }
                }
                .padding(16)
            }

            if streaming, let thread = activeThread {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    TextField(tr("threads.steer_placeholder"), text: $draft.steerText).textFieldStyle(.roundedBorder)
                    Button(tr("threads.inject")) {
                        let ins = draft.steerText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !ins.isEmpty else { return }; draft.steerText = ""
                        Task { do { try await store.steerThread(threadId: thread.threadId, instruction: ins) } catch { store.recordClientError(error) } }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button(tr("threads.abort"), role: .destructive) { Task { try? await store.abortThread(threadId: thread.threadId) } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }

            Divider()
            composerArea(activeThread: activeThread, branchId: branchId)

            if let latestAudit = store.undoableAudits.first ?? store.audits.first {
                Divider()
                ReversibleActivityStripView(audit: latestAudit, store: store)
            }
        }
        .navigationTitle(activeThread?.title ?? tr("workspace.section.conversation"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showDiscussionPicker) {
            NavigationStack {
                List(store.threads, id: \.threadId) { item in
                    Button {
                        store.navigate(to: item.location)
                        showDiscussionPicker = false
                    } label: {
                        Label(item.title, systemImage: item.threadId == store.selectedThreadId ? "checkmark" : "text.bubble")
                    }.accessibilityIdentifier("shion.discussion." + item.threadId)
                }
                .navigationTitle(tr("threads.topics_header"))
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button(tr("context.done")) { showDiscussionPicker = false }.accessibilityIdentifier("shion.discussions.done")
                } }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
            #endif
        }
        .sheet(isPresented: $showNewDiscussion) {
            NewTopicComposerSheet(store: store) { showNewDiscussion = false }
        }
        .onChange(of: store.endpointGeneration) { _, _ in
            audioRecorder.discard()
            recordingDraft = nil
        }
        .onDisappear { audioRecorder.pauseForReview() }
        .onChange(of: activeThread?.threadId) { _, _ in audioRecorder.pauseForReview() }
        .onChange(of: branchId) { _, _ in audioRecorder.pauseForReview() }
        .task(id: "\(activeThread?.threadId ?? "none")::\(branchId)") {
            guard !isSnapshot, let thread = activeThread else { return }
            await store.loadThreadHistoryIfNeeded(threadId: thread.threadId, branchId: branchId)
        }
        .modifier(ThreadsLiveFileModifiers(isSnapshot: isSnapshot, showFileImporter: $showFileImporter) { uploadFile($0, hint: .dragDrop) })
        .sheet(isPresented: $showForkSheet) {
            if let thread = activeThread {
                NavigationStack {
                    Form { TextField(tr("threads.fork_sheet.label_placeholder"), text: $forkLabel) }
                        .navigationTitle(tr("threads.fork_sheet.title"))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button(tr("threads.cancel")) { showForkSheet = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button(tr("threads.fork_sheet.create")) {
                                    let lbl = forkLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                                    showForkSheet = false; forkLabel = ""
                                    Task { try? await store.forkThread(threadId: thread.threadId, fromEntryId: forkFromEntryId, branchLabel: lbl.isEmpty ? nil : lbl) }
                                }
                            }
                        }
                }.frame(minWidth: 360, minHeight: 180)
            }
        }
        .sheet(item: Binding(get: { reviewingCard.map(CardBox.init) }, set: { reviewingCard = $0?.card })) { box in
            ExtensionCapabilityReviewSheet(card: box.card, store: store) { reviewingCard = nil }
        }
    }

    private var discussionActions: some View {
        HStack(spacing: 10) {
            Button { showDiscussionPicker = true } label: {
                Label(tr("threads.topics_header"), systemImage: "bubble.left.and.bubble.right")
            }.accessibilityIdentifier("shion.discussions.open")
            Button { showNewDiscussion = true } label: {
                Label(tr("threads.new_topic"), systemImage: "square.and.pencil")
            }.accessibilityIdentifier("shion.discussions.new")
        }.buttonStyle(.bordered).controlSize(.small)
        #if os(iOS)
        .labelStyle(.iconOnly)
        #endif
    }

    private func threadHeaderBar(thread: ThreadSummary, branchId: String) -> some View {
        let branches = store.branches(for: thread.threadId)
        return HStack(spacing: 10) {
            Label(thread.domain.displayTitle(in: lang), systemImage: thread.domain.symbolName).font(.caption.weight(.semibold)).foregroundStyle(thread.domain.tintColor)
            if isSnapshot {
                Label(ShionL10n.format("threads.fork_branch_count", branches.count, language: lang), systemImage: "arrow.triangle.branch")
                    .font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill()
            } else {
                Menu {
                    Section(tr("threads.switch_branch_section")) {
                        ForEach(branches, id: \.branchId) { b in
                            Button {
                                store.selectBranch(threadId: thread.threadId, branchId: b.branchId)
                                Task { await store.loadThreadHistoryIfNeeded(threadId: thread.threadId, branchId: b.branchId) }
                            } label: {
                                Label(b.label, systemImage: b.branchId == branchId ? "checkmark" : "arrow.triangle.branch")
                            }
                        }
                    }
                    Divider()
                    Button(tr("threads.fork_current_menu")) {
                        forkFromEntryId = branches.first(where: { $0.branchId == branchId })?.headEntryId ?? "head"
                        showForkSheet = true
                    }
                } label: {
                    Label(ShionL10n.format("threads.fork_branch_count", branches.count, language: lang), systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill()
                }
                .buttonStyle(.plain)
            }
            Spacer()
            #if os(iOS)
            if !isSnapshot { discussionActions }
            #endif
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func composerArea(activeThread: ThreadSummary?, branchId: String) -> some View {
        @Bindable var draft = store.composerDraft(for: activeThread)
        return VStack(alignment: .leading, spacing: 8) {
            RouteChoiceView(store: store, draft: draft)
            if draft.resolvingRoute { ProgressView().controlSize(.small) }
            ComposerContextPillBar(store: store, draft: draft)
            if draft.showCompareBar {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text(tr("threads.select_up_to_3")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(ModelSlotId.comparableCases, id: \.self) { slot in
                            let sel = draft.compareSelection.contains(slot)
                            Button { draft.compareSelection = ShionCompareModelSelection.toggle(slot, in: draft.compareSelection) } label: {
                                Text(slot.shortLabel(in: lang)).font(.caption2.weight(sel ? .bold : .regular)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill(isActive: sel)
                            }.buttonStyle(.plain)
                                .disabled(!sel && !store.models.isEmpty && !store.models.contains { $0.slotId == slot && $0.available })
                        }
                    }
                }
            }
            if !draft.stagedAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(draft.stagedAttachments, id: \.attachmentId) { att in
                            HStack(spacing: 4) {
                                Image(systemName: "paperclip").font(.caption2); Text(att.filename).font(.caption2).lineLimit(1)
                                Button { draft.stagedAttachments.removeAll { $0.attachmentId == att.attachmentId } } label: { Image(systemName: "xmark.circle.fill").font(.caption2) }.buttonStyle(.plain)
                            }.padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill()
                        }
                    }
                }
            }
            if audioRecorder.isRecording {
                RecordingControls(recorder: audioRecorder)
            }
            if draft.isUploading {
                ProgressView(value: draft.uploadFraction) { Text(ShionL10n.format("threads.uploading_tus", Int(draft.uploadFraction * 100), language: lang)).font(.caption2) }
            }
            HStack(spacing: 8) {
                ShionModelPicker(selection: $draft.primaryModel, models: store.models)
                ContextChooser(store: store, thread: activeThread, next: $draft.references)
                Button { draft.showCompareBar.toggle() } label: {
                    Label(draft.compareSelection.count > 1 ? ShionL10n.format("threads.comparing_count", draft.compareSelection.count, language: lang) : tr("threads.compare_models"), systemImage: "rectangle.split.3x1").font(.caption)
                }.buttonStyle(.bordered).controlSize(.small)
                Button { showFileImporter = true } label: { Label(tr("threads.attach"), systemImage: "paperclip").font(.caption) }
                    .buttonStyle(.bordered).controlSize(.small)
                Button { toggleAudio() } label: {
                    Label(audioRecorder.isRecording ? ShionL10n.format("threads.recording_live", audioRecorder.elapsedSeconds, language: lang) : tr("threads.record_audio"), systemImage: audioRecorder.isRecording ? "stop.circle.fill" : "mic.fill")
                        .font(.caption).foregroundStyle(audioRecorder.isRecording ? .red : .primary)
                }.buttonStyle(.bordered).controlSize(.small).disabled(audioRecorder.requestingAccess)
                Spacer()
            }
            #if os(iOS)
            .labelStyle(.iconOnly)
            #endif

            HStack(alignment: .bottom, spacing: 8) {
                ShionTextInput(tr("threads.composer_placeholder"), text: $draft.promptText, vertical: true, lineRange: 1...5) {
                    submit(activeThread: activeThread, branchId: branchId)
                }
                Button { submit(activeThread: activeThread, branchId: branchId) } label: { Label(tr("threads.send"), systemImage: "arrow.up.circle.fill") }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.isUploading || draft.resolvingRoute || draft.routeQuestion != nil ||
                              (draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.stagedAttachments.isEmpty))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func toggleAudio() {
        if audioRecorder.isRecording {
            if let url = audioRecorder.stopRecording() { uploadFile(url, hint: .voiceMemo, destination: recordingDraft) }
            recordingDraft = nil
        } else {
            let draft = store.composerDraft(for: store.selectedThread)
            Task {
                do {
                    try await audioRecorder.startRecording()
                    recordingDraft = draft
                } catch is CancellationError {} catch { store.recordClientError(error) }
            }
        }
    }

    private func uploadFile(_ url: URL, hint: AttachmentRefSourceHint, destination: ShionComposerDraft? = nil) {
        let draft = destination ?? store.composerDraft(for: store.selectedThread)
        let generation = store.endpointGeneration
        let accessed = url.startAccessingSecurityScopedResource()
        draft.beginUpload()
        Task {
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
                draft.finishUpload()
            }
            do {
                guard store.endpointGeneration == generation else { return }
                let ref = try await store.uploadAttachment(fileURL: url, sourceHint: hint) { progress in
                    Task { @MainActor in draft.uploadFraction = progress.fractionCompleted }
                }
                if hint == .voiceMemo { try? FileManager.default.removeItem(at: url) }
                guard store.endpointGeneration == generation else { return }
                draft.stagedAttachments.append(ref)
            } catch {
                if store.endpointGeneration == generation { store.recordClientError(error) }
            }
        }
    }
    private func submit(activeThread: ThreadSummary?, branchId: String) {
        let draft = store.composerDraft(for: activeThread)
        let generation = store.endpointGeneration
        let primaryModel = draft.primaryModel
        let content = draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines), atts = draft.stagedAttachments.isEmpty ? nil : draft.stagedAttachments
        guard !draft.isUploading, !draft.resolvingRoute, draft.routeQuestion == nil, !content.isEmpty || atts != nil else { return }
        let refs = draft.references
        let pills = draft.pills
        draft.promptText = ""; draft.stagedAttachments = []; draft.references = []
        let cmp = draft.compareSelection.count > 1 ? draft.compareSelection : nil
        Task {
            do {
                guard generation == store.endpointGeneration else { return }
                if let t = activeThread {
                    try await store.submitRoutedPrompt(content: content, origin: .discussion, current: t, primaryModel: primaryModel,
                        compareModels: cmp, attachments: atts, contextRefs: refs.isEmpty ? nil : refs)
                } else {
                    _ = try await store.createThread(mode: .pinned, title: String(content.prefix(42)), domain: .general,
                        primaryModel: primaryModel, initialPrompt: content, attachments: atts, contextAttachments: pills,
                        compareModels: cmp, contextRefs: refs.isEmpty ? nil : refs)
                    draft.consume(pills)
                }
            } catch {
                guard store.endpointGeneration == generation else { return }
                draft.restoreAfterFailure(content: content, attachments: atts ?? [], selected: refs)
                store.recordClientError(error)
            }
        }
    }
}

private struct CardBox: Identifiable { let card: ShionCard; var id: String { card.cardId } }

private struct ThreadsLiveFileModifiers: ViewModifier {
    let isSnapshot: Bool
    @Binding var showFileImporter: Bool
    let onUpload: (URL) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if isSnapshot {
            content
        } else {
            content
                .dropDestination(for: URL.self) { urls, _ in guard let u = urls.first else { return false }; onUpload(u); return true }
                .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { if case .success(let u) = $0 { onUpload(u) } }
        }
    }
}

public struct ConversationTurnCardView: View {
    public let turn: ShionConversationTurn
    public var onForkFromEntry: (@MainActor (String) -> Void)?
    @Environment(\.shionLanguage) private var lang

    public init(turn: ShionConversationTurn, onForkFromEntry: (@MainActor (String) -> Void)? = nil) {
        self.turn = turn; self.onForkFromEntry = onForkFromEntry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let prompt = turn.userPrompt, !prompt.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(prompt).font(.body.weight(.medium))
                    if !turn.contextAttachments.isEmpty || !turn.attachments.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(turn.contextAttachments, id: \.pillId) { Label($0.label, systemImage: $0.iconSymbol ?? "eye").font(.caption2).padding(.horizontal, 7).padding(.vertical, 2).shionGlassPill(isActive: true) }
                            ForEach(turn.attachments, id: \.attachmentId) { Label($0.filename, systemImage: "paperclip").font(.caption2).padding(.horizontal, 7).padding(.vertical, 2).shionGlassPill() }
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }

            let responses = turn.orderedResponses
            if responses.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(ShionL10n.string("threads.awaiting_stream", language: lang)).font(.caption).foregroundStyle(.secondary) }.padding(12)
            } else if responses.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 248), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(responses) { responseColumn($0) }
                }
            } else if let single = responses.first {
                responseColumn(single)
            }
        }
    }

    private func responseColumn(_ resp: ShionModelStreamResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(resp.modelId.shortLabel(in: lang)).font(.caption.weight(.bold)).foregroundStyle(Color.accentColor)
                if let f = resp.recalledFactsCount, f > 0 { Text(ShionL10n.format("threads.hindsight_facts", f, language: lang)).font(.caption2).foregroundStyle(.secondary) }
                if resp.isStreaming { Text(ShionL10n.string("threads.live_badge", language: lang)).font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(Color.green.opacity(0.2), in: Capsule()).foregroundStyle(.green) }
                Spacer()
                if let eid = resp.entryId, let onForkFromEntry {
                    Button { onForkFromEntry(eid) } label: { Label(ShionL10n.string("threads.fork_button", language: lang), systemImage: "arrow.triangle.branch").font(.caption2) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            ForEach(resp.toolActivities) { act in
                HStack(spacing: 5) {
                    Image(systemName: act.isRunning ? "gearshape.2.fill" : "checkmark.circle.fill").font(.caption2).foregroundStyle(act.isRunning ? .orange : .teal)
                    Text("\(act.toolName)\(act.summary.map { " · \($0)" } ?? "")").font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if !resp.text.isEmpty { ShionMarkdownView(resp.text) }
            ForEach(resp.uiBlocks, id: \.blockId) { ShionUIBlockView(block: $0) }
            if let mcp = resp.mcpAppUi { McpAppWebView(descriptor: mcp) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .topLeading).shionCardChrome(cornerRadius: 12)
    }
}

public struct ReversibleActivityStripView: View {
    public let audit: SilentAuditEntry, store: ShionStore
    @Environment(\.shionLanguage) private var lang
    public init(audit: SilentAuditEntry, store: ShionStore) { self.audit = audit; self.store = store }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.teal)
            Text(ShionL10n.format("audit.strip_prefix", audit.targetSystem.displayTitle(in: lang), audit.summary, language: lang))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if audit.undoAvailable && audit.undoneAt == nil {
                Button(ShionL10n.string("audit.undo", language: lang)) {
                    Task { do { try await store.undoAudit(audit) } catch { store.recordClientError(error) } }
                }.buttonStyle(.bordered).controlSize(.mini)
            } else {
                Text(ShionL10n.string("audit.undone", language: lang)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }
}

public struct ExtensionCapabilityReviewSheet: View {
    public let card: ShionCard, store: ShionStore, onDismiss: @MainActor () -> Void
    @Environment(\.shionLanguage) private var lang
    public init(card: ShionCard, store: ShionStore, onDismiss: @escaping @MainActor () -> Void) { self.card = card; self.store = store; self.onDismiss = onDismiss }

    public var body: some View {
        NavigationStack {
            ShionScrollArea {
                VStack(alignment: .leading, spacing: 12) {
                    Text(card.title).font(.headline)
                    Text(card.summary).font(.subheadline).foregroundStyle(.secondary)
                    if let m = card.extensionManifest {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ShionL10n.string("card.manifest.header", language: lang)).font(.caption.weight(.bold))
                            Text(m.writesExternalState ? ShionL10n.string("card.manifest.writes_external", language: lang) : ShionL10n.string("card.manifest.read_only", language: lang)).font(.caption)
                            if !m.mcpTools.isEmpty { Text("MCP: \(m.mcpTools.joined(separator: ", "))").font(.caption.monospaced()) }
                        }.padding(10).shionCardChrome(cornerRadius: 10)
                    }
                    if let diff = card.markdownDetail, !diff.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(ShionUnifiedDiffLine.parse(diff)) { line in
                                Text(line.text).font(.caption2.monospaced()).foregroundStyle(line.kind == .addition ? .green : (line.kind == .deletion ? .red : .primary))
                            }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(ShionTheme.codeBlockBackground, in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(20)
            }
            .navigationTitle(ShionL10n.string("card.kind.extension_approval", language: lang))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ShionL10n.string("card.action.reject", language: lang), role: .destructive) {
                        Task { try? await store.resolveCard(CardResolvePayload(cardId: card.cardId, piUiRequestId: card.piUiRequestId, resolution: .reject)); onDismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ShionL10n.string("card.action.enable_extension", language: lang)) {
                        Task { try? await store.resolveCard(CardResolvePayload(cardId: card.cardId, piUiRequestId: card.piUiRequestId, resolution: .approve)); onDismiss() }
                    }
                }
            }
        }.frame(minWidth: 460, minHeight: 320)
    }
}

public struct NewTopicComposerSheet: View {
    public let store: ShionStore, onFinish: @MainActor () -> Void
    @Environment(\.shionLanguage) private var lang
    @State private var title = ""
    @State private var domain: DomainTag = .research
    @State private var openingPrompt = ""
    public init(store: ShionStore, onFinish: @escaping @MainActor () -> Void) { self.store = store; self.onFinish = onFinish }

    public var body: some View {
        NavigationStack {
            Form {
                TextField(ShionL10n.string("threads.new_sheet.title_placeholder", language: lang), text: $title)
                Picker(ShionL10n.string("threads.new_sheet.domain", language: lang), selection: $domain) {
                    ForEach(DomainTag.allCases, id: \.self) { Text($0.displayTitle(in: lang)).tag($0) }
                }
                TextField(ShionL10n.string("threads.new_sheet.opening_placeholder", language: lang), text: $openingPrompt, axis: .vertical).lineLimit(3...6)
            }
            .navigationTitle(ShionL10n.string("threads.new_sheet.nav_title", language: lang))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ShionL10n.string("threads.cancel", language: lang)) { onFinish() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ShionL10n.string("threads.new_sheet.create", language: lang)) {
                        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p = openingPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        onFinish()
                        Task { do { _ = try await store.createThread(mode: .pinned, title: t.isEmpty ? nil : t, domain: domain, initialPrompt: p.isEmpty ? nil : p, skipRecall: true) } catch { store.recordClientError(error) } }
                    }
                }
            }
        }.frame(minWidth: 420, minHeight: 260)
    }
}
