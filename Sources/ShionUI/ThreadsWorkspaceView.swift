import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

public struct ThreadsWorkspaceView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var snapshot
    @Environment(\.colorScheme) private var scheme
    @State private var dictation = ShionDictation()
    @State private var review: ShionCard?
    @State private var editor: EditorMode?
    @State private var editText = ""
    @State private var steering = false
    @State private var showAudits = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var availableWidth: CGFloat = 375
    #endif
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var thread: ThreadSummary? { store.selectedThread }
    private var branch: String { thread?.activeBranchId ?? "main" }
    private var draft: ShionComposerDraft { store.composerDraft(for: thread) }
    private var identity: String { (thread?.threadId ?? "") + "/" + branch }
    private var turns: [ShionConversationTurn] { thread.map { store.turns(for: $0.threadId, branchId: $0.activeBranchId) } ?? [] }
    private var streaming: Bool { turns.contains { !$0.isComplete } }
    private var reading: Bool { store.readingFile != nil }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public init(store: ShionStore) { self.store = store }

    private enum EditorMode: Identifiable {
        case title, decision, fork(String)
        var id: String {
            switch self {
            case .title: return "desk.rename"
            case .decision: return "desk.editDecision"
            case .fork: return "threads.fork_sheet.title"
            }
        }
    }

    public var body: some View {
        Group {
            if let file = store.readingFile {
                #if os(macOS)
                if snapshot {
                    HStack(spacing: 0) {
                        ReadingColumn(store: store, file: file).frame(maxWidth: .infinity)
                        Divider(); conversation.frame(maxWidth: .infinity)
                    }
                } else {
                    HSplitView {
                        ReadingColumn(store: store, file: file).frame(minWidth: 315, idealWidth: 545)
                        conversation.frame(minWidth: 405, idealWidth: 510)
                    }
                }
                #else
                GeometryReader { area in
                    if area.size.width >= 730 {
                        HStack(spacing: 0) {
                            ReadingColumn(store: store, file: file).frame(width: area.size.width * 0.47)
                            Divider(); conversation
                        }
                    } else {
                        VStack(spacing: 0) {
                            ReadingColumn(store: store, file: file, compact: true)
                                .frame(height: min(230, max(98, area.size.height * 0.32)))
                            Divider()
                            conversation
                        }
                    }
                }
                #endif
            } else { conversation }
        }
        .background(p.paper)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { availableWidth = width }
        }
        .toolbar { mobileHeader }
        #endif
        .task(id: identity) {
            guard !snapshot, let thread else { return }
            await store.loadThreadHistoryIfNeeded(threadId: thread.threadId, branchId: branch)
        }
        .onChange(of: identity) { _, _ in
            dictation.stop(); steering = false; editor = nil
        }
        .onDisappear { dictation.stop() }
        .sheet(item: $editor) { mode in
            if let thread { editSheet(mode, thread: thread) }
        }
        .sheet(item: Binding(get: { review.map(CardBox.init) }, set: { review = $0?.card })) { box in
            ExtensionCapabilityReviewSheet(card: box.card, store: store) { review = nil }
        }
        .sheet(isPresented: $showAudits) {
            NavigationStack {
                List(store.undoableAudits, id: \.auditId) { audit in ReversibleActivityStripView(audit: audit, store: store) }
                    .toolbar { Button(tr("context.done")) { showAudits = false } }
            }
            #if os(macOS)
            .frame(width: 520, height: 380)
            #endif
        }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            header
            Divider().opacity(0.65)
            #endif
            if let card = store.pendingExtensionApprovalCards.first {
                HStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension.fill")
                    Text(ShionL10n.format("card.approval_banner", card.title, language: lang)).font(.caption).lineLimit(1)
                    Spacer()
                    Button(tr("card.review_permission")) { review = card }
                }.padding(10).background(p.tint)
            }
            if let thread {
                ReturnToDiscussion(store: store, thread: thread)
                if let decision = thread.activeBranch?.decision, !decision.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "bookmark.fill")
                        Text(tr("desk.resolved")).fontWeight(.semibold)
                        Text(decision).lineLimit(3)
                        Spacer()
                        Button(tr("threads.edit")) { editText = decision; editor = .decision }.buttonStyle(.plain)
                    }
                    .font(.callout).padding(11).foregroundStyle(p.ink)
                    .background(p.tint, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: 720).padding(.horizontal, 22).padding(.top, 12)
                }
            }
            if let thread, !turns.isEmpty || !store.asides(of: thread).isEmpty {
                ConversationLog(store: store, thread: thread, quick: false, fork: { entry in
                    editText = ""; editor = .fork(entry)
                }).id(identity)
            } else {
                VStack(spacing: 13) {
                    ShionMark(size: 37)
                    Text(tr("desk.welcome")).font(.system(size: 22, weight: .semibold))
                    Text(tr(store.composingNewDiscussion ? "desk.blank" : "desk.empty"))
                        .foregroundStyle(.secondary).font(.body).multilineTextAlignment(.center)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if streaming, let thread { steeringRow(thread) }
            MessageComposer(store: store, thread: thread, draft: draft, dictation: dictation)
                .id(ObjectIdentifier(draft)).frame(maxWidth: 720)
                .padding(.horizontal, 20).padding(.bottom, 19).padding(.top, 9)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if os(iOS)
    @ToolbarContentBuilder private var mobileHeader: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button { store.sidebarSearchRequest &+= 1 } label: { Label(tr("desk.search"), systemImage: "magnifyingglass") }
                .accessibilityIdentifier("shion.discussions.open")
            Button { store.beginDiscussion() } label: { Label(tr("desk.new"), systemImage: "square.and.pencil") }
                .accessibilityIdentifier("shion.new")
        }
        ToolbarItem(placement: .principal) {
            if let thread {
                Menu { discussionActions(thread) } label: {
                    HStack(spacing: 4) {
                        Text(thread.title).lineLimit(1).truncationMode(.tail)
                            .font(.system(size: 16, weight: .semibold)).minimumScaleFactor(0.90)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }.foregroundStyle(.primary).frame(width: mobileTitleWidth).clipped()
                }.menuIndicator(.hidden).accessibilityLabel(thread.title + " · " + tr("desk.actions"))
                    .accessibilityIdentifier("shion.discussion.title")
            } else { Text(tr("desk.new")).font(.headline).lineLimit(1).frame(maxWidth: mobileTitleWidth) }
        }
        if widthClass != .compact {
            ToolbarItem(placement: .topBarTrailing) { mobileContext }
        }
    }

    private var mobileTitleWidth: CGFloat {
        // Leave separate hit regions for the two system button groups.
        let margin: CGFloat = widthClass == .compact ? 264 : 378
        return min(280, max(58, availableWidth - margin))
    }

    private var mobileContext: some View {
        @Bindable var draft = draft
        return ContextChooser(store: store, thread: thread, next: $draft.references, compact: true)
    }
    #else
    private var header: some View {
        @Bindable var draft = draft
        return HStack(spacing: 7) {
            if !reading && !store.sidebarOpen {
                Color.clear.frame(width: 64, height: 1)
                DeskIcon(tr("desk.navigation"), "sidebar.left") { store.sidebarOpen = true }
            }
            Text(thread?.title ?? tr("desk.new")).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .help(thread?.title ?? tr("desk.new"))
            if snapshot && thread != nil { Image(systemName: "ellipsis").foregroundStyle(.secondary) }
            else if let thread {
                Menu { discussionActions(thread) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 28) }
                    .deskMenu().accessibilityLabel(tr("desk.actions"))
            }
            Spacer(minLength: 0)
            if reading || !store.sidebarOpen {
                DeskIcon(tr("quickask.title"), "bolt") { store.quickPanelHandler?() }.foregroundStyle(p.ink)
                    .accessibilityIdentifier("shion.quick.open")
            }
            ContextChooser(store: store, thread: thread, next: $draft.references, compact: reading)
                .foregroundStyle(.secondary)
        }.padding(.horizontal, 17).frame(minHeight: 55)
    }

    #endif

    @ViewBuilder private func discussionActions(_ thread: ThreadSummary) -> some View {
        if thread.activeBranch != nil, !thread.threadId.hasPrefix("pending-") {
            Button { store.graphRoot = .discussion(thread.threadId, thread.activeBranchId) } label: {
                Label(tr("graph.title"), systemImage: "point.3.connected.trianglepath.dotted")
            }.accessibilityIdentifier("shion.graph.discussion")
        }
        Button(tr("desk.rename")) { editText = thread.title; editor = .title }
        Button(tr(thread.mode == .pinned ? "desk.unpin" : "desk.pin")) {
            perform { try await store.pinThread(threadId: thread.threadId, pinned: thread.mode != .pinned) }
        }
        Button(tr(thread.activeBranch?.decision == nil ? "desk.decision" : "desk.editDecision")) {
            editText = thread.activeBranch?.decision ?? ""
            editor = .decision
        }
        if let consensus = thread.pinnedConsensusSummary, !consensus.isEmpty {
            Button(tr("threads.rolling_consensus")) { editText = String(consensus.prefix(480)); editor = .decision }
        }
        if !store.undoableAudits.isEmpty {
            Button(tr("desk.tools")) { showAudits = true }
        }
        if !thread.activeBindings.isEmpty {
            Section(tr("desk.files")) {
                ForEach(thread.activeBindings.filter { $0.source.kind == .library && $0.blocked != true }, id: \.source.sourceId) { link in
                    Button(link.label) { store.readBesideConversation(link.source.sourceId) }
                }
            }
        }
        Section(tr("threads.switch_branch_section")) {
            ForEach(store.branches(for: thread.threadId), id: \.branchId) { item in
                Button {
                    store.selectBranch(threadId: thread.threadId, branchId: item.branchId)
                } label: {
                    Label(item.label, systemImage: item.branchId == branch ? "checkmark" : "arrow.triangle.branch")
                }
            }
            Button(tr("threads.fork_current_menu")) { editText = ""; editor = .fork(thread.activeBranch?.headEntryId ?? "head") }
        }
        Divider()
        Button(tr("threads.archive"), role: .destructive) {
            perform { try await store.archiveThread(threadId: thread.threadId) }
        }
    }

    @ViewBuilder private func steeringRow(_ thread: ThreadSummary) -> some View {
        @Bindable var draft = draft
        HStack {
            if steering {
                TextField(tr("threads.steer_placeholder"), text: $draft.steerText).textFieldStyle(.roundedBorder)
                Button(tr("threads.inject")) {
                    let text = draft.steerText
                    perform { try await store.steerThread(threadId: thread.threadId, instruction: text); draft.steerText = ""; steering = false }
                }.disabled(draft.steerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button(tr(steering ? "threads.cancel" : "threads.mid_turn_steer")) { steering.toggle() }
        }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary).frame(maxWidth: 720).padding(.horizontal, 22)
    }

    private func editSheet(_ mode: EditorMode, thread: ThreadSummary) -> some View {
        NavigationStack {
            Form {
                TextField(mode.id == "threads.fork_sheet.title" ? tr("threads.fork_sheet.label_placeholder") : tr(mode.id),
                          text: $editText, axis: .vertical).lineLimit(1...7)
                if case .decision = mode, thread.activeBranch?.decision != nil {
                    Button(tr("desk.removeDecision"), role: .destructive) {
                        perform { try await store.updateWorkspace(thread, action: .clearDecision); editor = nil }
                    }
                }
            }.formStyle(.grouped).navigationTitle(tr(mode.id))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("threads.cancel")) { editor = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("memory.save")) {
                        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
                        perform {
                            switch mode {
                            case .title: try await store.updateWorkspace(thread, action: .rename, text: text)
                            case .decision: try await store.updateWorkspace(thread, action: .decide, text: text)
                            case .fork(let id): try await store.forkThread(threadId: thread.threadId, fromEntryId: id, branchLabel: text.isEmpty ? nil : text)
                            }
                            editor = nil
                        }
                    }
                    .disabled(mode.id != "threads.fork_sheet.title" && editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editText.count > (mode.id == "desk.rename" ? 120 : 480))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 230)
        #endif
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        Task { do { try await action() } catch { store.recordClientError(error) } }
    }
}

private struct CardBox: Identifiable { let card: ShionCard; var id: String { card.cardId } }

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
