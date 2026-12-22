import SwiftUI
import ShionKit
import ShionProtocol

struct ConversationLog: View {
    let store: ShionStore
    let thread: ThreadSummary
    let quick: Bool
    var fork: ((String) -> Void)?
    #if os(macOS)
    var onContentHeight: (@MainActor (CGFloat) -> Void)?
    #endif
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State private var older = false
    @State private var expanded = Set<String>()
    @State private var correction: ShionConversationTurn?
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var turns: [ShionConversationTurn] { store.turns(for: thread.threadId, branchId: thread.activeBranchId) }
    private var previous: [ThreadSummary] { store.asides(of: thread).sorted { $0.updatedAt < $1.updatedAt } }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        let messages = turns
        let entries = Set(messages.flatMap { $0.orderedResponses.compactMap(\.entryId) })
        let groups = Dictionary(grouping: previous) { aside -> String in
            if let id = aside.returnTo?.entryId, entries.contains(id) { return id }
            return "root"
        }
        let visible = quick && !older ? Array(messages.suffix(1)) : messages
        let target = store.graphAnswerTarget
        let requested = !quick && target?.threadId == thread.threadId && target?.branchId == thread.activeBranchId
            ? target?.entryId : nil
        let jump = requested.flatMap { entry in
            visible.first(where: { $0.responsesByModel.values.contains { $0.entryId == entry } })?.turnId
        }
        return ConversationScrollArea(turns: visible, jump: jump, didJump: { store.graphAnswerTarget = nil }) {
            VStack(alignment: .leading, spacing: quick ? 12 : 25) {
                if quick && messages.count > 1 {
                    Button { older.toggle() } label: {
                        Label(tr(older ? "desk.hideEarlier" : "desk.revisit") + " · \(messages.count - 1)", systemImage: older ? "chevron.down" : "chevron.right")
                    }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary)
                }
                if !quick || older {
                    ObjectDiscussions(store: store, source: ContextSource(kind: .thread, sourceId: thread.threadId, branchId: thread.activeBranchId))
                    forAsides(groups["root"] ?? [])
                }
                ForEach(visible) { turn in
                    VStack(alignment: .leading, spacing: 10) {
                        ConversationAnswerView(store: store, thread: thread, turn: turn, quick: quick, fork: fork)
                        if !quick && turn.isComplete && store.relationReviewEnabled {
                            let ids = turn.contextReceipts.flatMap { $0.graphChangeIds ?? [] }
                            if !ids.isEmpty {
                                Button {
                                    store.graphRoot = .discussion(thread.threadId, thread.activeBranchId)
                                    store.reviewChangeIDs = ids
                                } label: {
                                    Label(ShionL10n.format("graph.change.answer", ids.count, language: lang),
                                          systemImage: "point.3.connected.trianglepath.dotted")
                                }
                                .font(.callout.weight(.medium)).buttonStyle(.plain).foregroundStyle(p.ink)
                                .accessibilityIdentifier("shion.answer.graphChanges")
                            }
                        }
                        HStack(alignment: .top, spacing: 8) {
                            ContextTrail(store: store, turn: turn)
                            if !quick, store.readingFile == nil,
                               let evidence = turn.contextReceipts.flatMap(\.items).first(where: {
                                   $0.reference.source.kind == .library && ($0.state == .sent || $0.state == .truncated)
                               }), store.libraryFiles.contains(where: { $0.fileId == evidence.reference.source.sourceId }) {
                                Button { store.readBesideConversation(evidence.reference.source.sourceId, location: thread.location) } label: {
                                    Image(systemName: "rectangle.split.2x1").font(.callout)
                                }.buttonStyle(.plain).foregroundStyle(p.ink)
                                    .accessibilityLabel(tr("desk.read")).help(tr("desk.read"))
                                    .accessibilityIdentifier("shion.answer.read")
                            }
                            if turn.id == messages.last?.id && turn.isComplete && !turn.contextReceipts.isEmpty &&
                                turn.userPrompt != nil && turn.orderedResponses.first?.entryId != nil && !store.isDemoPreview {
                                Button { correction = turn } label: {
                                    Label(tr("desk.correction"), systemImage: "arrow.left.arrow.right")
                                }.font(.caption).foregroundStyle(.secondary).fixedSize().buttonStyle(.plain)
                                    .accessibilityIdentifier("shion.answer.move")
                            }
                        }
                    }.id(turn.turnId)
                    if let id = turn.orderedResponses.first?.entryId { forAsides(groups[id] ?? []) }
                }
            }
            .padding(.horizontal, quick ? 16 : 24)
            .padding(.vertical, quick ? 10 : 24)
            .frame(maxWidth: 768, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            #if os(macOS)
            // Inside the vertical scroll view this is the document's natural
            // height, independent of the current floating window size.
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height in
                onContentHeight?(height)
            }
            #endif
        }
        .sheet(item: $correction) { turn in
            MoveQuestion(store: store, origin: thread, turn: turn, quick: quick)
        }
    }

    private func forAsides(_ asides: [ThreadSummary]) -> some View {
        ForEach(asides, id: \.threadId) { child in
            let open = expanded.contains(child.threadId)
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if open { expanded.remove(child.threadId) } else { expanded.insert(child.threadId) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right")
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2)
                        Text(tr("desk.aside")).fontWeight(.medium)
                        Text(child.title).lineLimit(1)
                    }.padding(.vertical, 4)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityIdentifier("shion.aside." + child.threadId)
                if open {
                    if let preview = child.activeBranch?.decision ?? child.activeBranch?.abstract, preview != child.title {
                        Text(preview).lineLimit(3).foregroundStyle(.secondary)
                    }
                    Button(tr("desk.asideContinue")) { store.navigate(to: child.location, quick: quick) }
                        .buttonStyle(.plain).foregroundStyle(p.ink)
                    ForEach(child.activeBindings.filter { $0.linkedBy != nil && $0.source.kind == .library }, id: \.source.sourceId) { binding in
                        Button(binding.label) { store.readBesideConversation(binding.source.sourceId, location: child.location) }
                    }
                }
            }.font(.callout).padding(.leading, 8)
        }
    }
}

struct ReturnToDiscussion: View {
    let store: ShionStore
    let thread: ThreadSummary
    var quick = false
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        if let location = thread.returnTo, let parent = store.threads.first(where: { $0.threadId == location.threadId }) {
            HStack(spacing: 10) {
                Button { store.navigate(to: location, quick: quick) } label: {
                    Label(ShionL10n.format("desk.previous", parent.title, language: lang), systemImage: "arrow.uturn.left")
                        .lineLimit(1)
                }.accessibilityIdentifier("shion.aside.return")
                if let top = parent.returnTo, let previous = store.threads.first(where: { $0.threadId == top.threadId }) {
                    Button(previous.title) { store.navigate(to: top, quick: quick) }.lineLimit(1)
                }
                Spacer(minLength: 0)
            }.font(.callout).buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .padding(.horizontal, 22).padding(.vertical, 9)
        }
    }
}

private struct ConversationAnswerView: View {
    let store: ShionStore
    let thread: ThreadSummary
    let turn: ShionConversationTurn
    let quick: Bool
    let fork: ((String) -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shionLanguage) private var lang
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var responses: [ShionModelStreamResponse] { turn.orderedResponses }

    var body: some View {
        VStack(alignment: .leading, spacing: quick ? 14 : 22) {
            if let text = turn.userPrompt, !text.isEmpty || !turn.attachments.isEmpty || !turn.contextAttachments.isEmpty {
                HStack {
                    Spacer(minLength: 24)
                    VStack(alignment: .leading, spacing: 6) {
                        if !text.isEmpty { Text(verbatim: text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                        ForEach(turn.attachments, id: \.attachmentId) { item in Label(item.filename, systemImage: "paperclip").font(.caption) }
                        ForEach(turn.contextAttachments, id: \.pillId) { item in Label(item.label, systemImage: "quote.opening").font(.caption) }
                    }
                    .font(.system(size: quick ? 14 : 15)).lineSpacing(4)
                    .padding(.vertical, 10).padding(.horizontal, 15)
                    .background(p.bubble, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                                         bottomTrailingRadius: 5, topTrailingRadius: 16))
                }
            }
            if responses.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(ShionL10n.string("threads.awaiting_stream", language: lang)).foregroundStyle(.secondary)
                }
            } else if responses.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 305), spacing: 15, alignment: .top)], alignment: .leading, spacing: 15) {
                    ForEach(responses) { answer($0).padding(12).background(p.sidebar, in: RoundedRectangle(cornerRadius: 15)) }
                }
            } else if let one = responses.first { answer(one) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answer(_ response: ShionModelStreamResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !quick || responses.count > 1 {
                HStack(spacing: 7) {
                    ShionMark(size: 22)
                    Text("Shion").font(.system(size: 14, weight: .semibold))
                    let level = turn.contextReceipts.first { $0.modelId == response.modelId }?.thinkingLevel
                    let name = store.status(for: response.modelId)?.concise(lang) ?? response.modelId.shortLabel(in: lang)
                    Text(name + (level.map { " · " + ShionL10n.string("effort." + $0, language: lang) } ?? ""))
                        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                    if response.isStreaming { ProgressView().controlSize(.mini) }
                    Spacer()
                    if let entry = response.entryId, let fork {
                        Button { fork(entry) } label: { Image(systemName: "arrow.triangle.branch").font(.caption) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help(ShionL10n.string("threads.fork_button", language: lang))
                    }
                }
            }
            if response.isStreaming && response.text.isEmpty && response.uiBlocks.isEmpty && quick {
                ProgressView().controlSize(.small)
            }
            let tools = response.toolActivities.filter { $0.toolName != "shion_present" }
            if !tools.isEmpty { AnswerToolCalls(activities: tools) }
            let segments = response.orderedContent
            let scope = ShionInteractiveReply.scope(for: turn, model: response.modelId)
            ForEach(segments) { part in
                switch part {
                case .interactive(let view, let fallback):
                    let key = ShionInteractiveEdits.Key(
                        branch: ShionBranchKey(threadId: turn.threadId, branchId: turn.branchId),
                        turn: view.viewId, model: response.modelId, after: "", index: 0, program: view.source)
                    ReplySurface(store: store, thread: thread, key: key, source: view.source,
                                 quick: quick, fallback: fallback).id(key)
                case .markdown(let previous, let text):
                    if let scope {
                        InteractiveReplyView(store: store, thread: thread, scope: scope,
                            model: response.modelId, after: previous, text: text,
                            streaming: response.isStreaming && part.id == segments.last?.id,
                            interrupted: response.wasInterrupted, quick: quick)
                    } else {
                        ShionMarkdownView(text).font(.system(size: quick ? 14 : 15)).lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("shion.answer.prose." + (previous.isEmpty ? "first" : previous))
                    }
                case .block(let block):
                    if !AnswerOption.choices(block).isEmpty {
                        InteractiveAnswer(store: store, thread: thread, turn: turn, block: block, entry: response.entryId ?? "", quick: quick)
                    } else { ShionUIBlockView(block: block) }
                }
            }
            if let mcp = response.mcpAppUi { McpAppWebView(descriptor: mcp) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AnswerToolCalls: View {
    let activities: [ShionToolActivity]
    @Environment(\.shionLanguage) private var lang
    @State private var expanded: Bool

    init(activities: [ShionToolActivity], expanded: Bool = false) {
        self.activities = activities
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(activities) { activity in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: activity.isRunning ? "gearshape" : "checkmark.circle")
                            .frame(width: 16)
                        Text(verbatim: activity.toolName)
                            .font(.caption.monospaced())
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)
        } label: {
            Label(ShionL10n.string("desk.toolCalls", language: lang) + " · \(activities.count)",
                  systemImage: "wrench.and.screwdriver")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoveQuestion: View {
    let store: ShionStore
    let origin: ThreadSummary
    let turn: ShionConversationTurn
    let quick: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shionLanguage) private var lang
    @State private var busy = false
    @State private var failure: String?
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        NavigationStack {
            List {
                Text(turn.userPrompt ?? "").font(.body)
                Text(tr("desk.correctionNote")).font(.callout).foregroundStyle(.secondary)
                if busy { ProgressView() }
                if let failure { Text(failure).foregroundStyle(.red) }
                Button { move(nil) } label: { Label(tr("quickask.independent"), systemImage: "plus") }
                ForEach(store.threads.filter { $0.threadId != origin.threadId && !$0.threadId.hasPrefix("pending-") }, id: \.threadId) { chat in
                    Button { move(chat) } label: { Label(chat.title, systemImage: "bubble.left") }
                }
            }.disabled(busy)
            .navigationTitle(tr("desk.correction"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("threads.cancel")) { dismiss() }.disabled(busy) } }
        }
        #if os(macOS)
        .frame(minWidth: 430, minHeight: 420)
        #endif
    }

    private func move(_ target: ThreadSummary?) {
        guard let entry = turn.orderedResponses.first?.entryId, let text = turn.userPrompt else { return }
        busy = true
        Task {
            do {
                try await store.updateWorkspace(origin, action: .retract, expected: entry)
                let draft: ShionComposerDraft
                if quick {
                    store.resetScratchThread()
                    if let target { store.resumeQuickAsk(target.location) }
                    draft = store.quickDraft
                } else {
                    if let target { store.navigate(to: target.location) } else { store.beginDiscussion() }
                    draft = store.composerDraft(for: target)
                    if let target { draft.destination = .discussion(target.location) }
                }
                draft.promptText = [draft.promptText, text].filter { !$0.isEmpty }.joined(separator: "\n")
                if quick { store.requestQuickAskFocus() } else { store.composerFocusRequest &+= 1 }
                dismiss()
            } catch { failure = error.localizedDescription; busy = false }
        }
    }
}
