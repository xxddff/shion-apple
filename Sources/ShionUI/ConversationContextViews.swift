import SwiftUI
import ShionKit
import ShionProtocol

/// Keep the request local until a target has been chosen.
struct RouteChoiceView: View {
    let store: ShionStore
    let draft: ShionComposerDraft
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        if let question = draft.routeQuestion {
            VStack(alignment: .leading, spacing: 6) {
                Text(ShionL10n.string("context.clarify", language: lang)).font(.headline)
                Text(question.content).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                ForEach(question.choices, id: \.threadId) { choice in
                    if let thread = store.threads.first(where: { $0.threadId == choice.threadId }) {
                        Button { choose(choice) } label: {
                            let labels = thread.branches?.first { $0.branchId == choice.branchId }?.optionLabels ?? []
                            let option = ordinal(question.content).flatMap { labels.indices.contains($0) ? labels[$0] : nil }
                            HStack {
                                Image(systemName: "bubble.left.and.bubble.right")
                                VStack(alignment: .leading) {
                                    Text(option ?? thread.title).lineLimit(2).fontWeight(.medium)
                                    if option != nil { Text(thread.title).lineLimit(1).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.padding(.vertical, 4)
                        }
                    }
                }
                HStack {
                    Button(ShionL10n.string("context.new", language: lang)) { choose(nil) }
                    Button(ShionL10n.string("context.edit_question", language: lang)) { draft.editPendingQuestion() }
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            .disabled(draft.resolvingRoute)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 12)
        }
    }

    private func ordinal(_ text: String) -> Int? {
        let q = text.lowercased().replacingOccurrences(of: " ", with: "")
        let labels = ["first", "second", "third", "fourth", "fifth"]
        for (i, n) in "一二三四五六七八九".enumerated() {
            if q.contains("第" + String(n)) || q.contains("第" + String(i + 1)) || q.contains(String(n) + "つ目") ||
                q.contains(String(i + 1) + "番目") || (labels.indices.contains(i) && q.contains(labels[i])) { return i }
        }
        return nil
    }

    private func choose(_ location: ThreadLocation?) {
        Task {
            do { try await store.confirmRoute(location, in: draft) }
            catch { store.recordClientError(error) }
        }
    }
}

struct DiscussionLinks: View {
    let store: ShionStore
    let thread: ThreadSummary
    let quick: Bool
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        let asides = store.asides(of: thread)
        if let target = thread.returnTo, let parent = store.threads.first(where: { $0.threadId == target.threadId }) {
            Button { store.navigate(to: target, quick: quick) } label: {
                Label(ShionL10n.format("context.return", parent.title, language: lang), systemImage: "arrow.uturn.left")
                    .font(.callout).lineLimit(1)
            }.buttonStyle(.plain)
        }
        if !asides.isEmpty {
            DisclosureGroup(ShionL10n.format("context.asides", asides.count, language: lang)) {
                ForEach(asides, id: \.threadId) { child in
                    Button { store.navigate(to: child.location, quick: quick) } label: {
                        Label(child.title, systemImage: "arrow.turn.down.right").lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                }
            }.font(.callout)
        }
    }
}

struct ObjectDiscussions: View {
    let store: ShionStore
    let source: ContextSource
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        let links = store.linkedDiscussions(for: source)
        if !links.isEmpty {
            DisclosureGroup(ShionL10n.string("context.related", language: lang)) {
                ForEach(links.indices, id: \.self) { i in
                    let link = links[i]
                    if let thread = store.threads.first(where: { $0.threadId == link.threadId }) {
                        let branch = thread.branches?.first { $0.branchId == link.branchId }
                        Button {
                            if source.kind == .library { store.readBesideConversation(source.sourceId, location: link) }
                            else { store.navigate(to: link) }
                        } label: {
                            Label(thread.title + " · " + (branch?.label ?? link.branchId), systemImage: "text.bubble")
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }
            }.font(.callout)
        }
    }
}

private struct BindingActions: View {
    let store: ShionStore
    let location: ThreadLocation
    let source: ContextSource
    let canPin: Bool
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        let current = store.bindings(threadId: location.threadId, branchId: location.branchId).first { $0.source == source }
        if current?.blocked == true {
            operation(.unblock, "eye")
        } else {
            if canPin || current?.pinnedBy != nil {
                operation(current?.pinnedBy != nil ? .unpin : .pin, current?.pinnedBy != nil ? "pin.slash" : "pin")
            }
            if canPin || current?.linkedBy != nil {
                operation(current?.linkedBy != nil ? .unlink : .link, "link")
            }
            operation(.block, "eye.slash")
        }
    }

    private func operation(_ action: ContextChangeAction, _ icon: String) -> some View {
        Button {
            Task {
                do {
                    try await store.changeContext(threadId: location.threadId, branchId: location.branchId, source: source, action: action)
                } catch { store.recordClientError(error) }
            }
        } label: {
            Label(ShionL10n.string("context.action." + action.rawValue, language: lang), systemImage: icon)
        }
    }
}

private struct SourceRow: Identifiable {
    let source: ContextSource
    let label: String
    var id: String { [source.kind.rawValue, source.sourceId, source.branchId ?? ""].joined(separator: "/") }
    var symbol: String {
        switch source.kind {
        case .library: "doc.text"
        case .insight: "lightbulb"
        case .thread: "text.bubble"
        case .memory: "brain"
        case .snapshot: "macwindow"
        }
    }
}

struct ContextChooser: View {
    let store: ShionStore
    let thread: ThreadSummary?
    @Binding var next: [ContextReference]
    var adding: Bool = false
    var compact: Bool = false
    @State private var section = 0
    @State private var detail: SourceRow?
    @Environment(\.shionLanguage) private var lang
    @State private var showing = false
    @State private var search = ""
    @State private var matches: [ContextPreview] = []
    @State private var personal: [PersonalFact] = []
    @State private var isSearching = false
    @State private var showMemory = false

    private var sources: [SourceRow] {
        let chats = store.threads.filter { $0.threadId != thread?.threadId && !$0.threadId.hasPrefix("pending-") }.map {
            SourceRow(source: ContextSource(kind: .thread, sourceId: $0.threadId, branchId: $0.activeBranchId), label: $0.title)
        }
        let files = store.libraryFiles.map { SourceRow(source: ContextSource(kind: .library, sourceId: $0.fileId), label: $0.filename) }
        let ideas = store.insights.map { SourceRow(source: ContextSource(kind: .insight, sourceId: $0.insightId), label: $0.title) }
        let facts = personal.compactMap { fact -> SourceRow? in
            guard fact.effective != nil else { return nil }
            return SourceRow(source: ContextSource(kind: .memory, sourceId: fact.factId), label: fact.subject)
        }
        let rows = chats + facts + files + ideas
        return rows.filter { item in
            !matches.contains(where: { $0.reference.source == item.source }) &&
                (search.isEmpty || item.label.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        if store.supportsRouting {
            Button { showing = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: adding ? "plus" : "square.stack.3d.up")
                    #if os(macOS)
                    if !compact { Text(tr(adding ? "desk.reference" : "desk.sources")).font(.system(size: 13)) }
                    #endif
                    if !next.isEmpty { Text("\(next.count)").monospacedDigit() }
                }
            }
            .buttonStyle(WorkspaceButtonStyle())
            .accessibilityLabel(tr(adding ? "desk.reference" : "context.manage"))
            .accessibilityIdentifier(adding ? "shion.context.add" : "shion.context.manage")
            .sheet(isPresented: $showing) {
                NavigationStack {
                    List {
                        Button { showMemory = true } label: {
                            Label(tr("memory.title"), systemImage: "brain")
                        }.accessibilityIdentifier("shion.memory.open")
                        if let current = thread, search.isEmpty {
                            Picker(tr("desk.sources"), selection: $section) {
                                Text(tr("desk.next")).tag(0)
                                Text(tr("desk.linked")).tag(1)
                                Text(tr("desk.blocked")).tag(2)
                            }.pickerStyle(.segmented).labelsHidden()
                            Text(tr("desk.released")).font(.caption).foregroundStyle(.secondary)
                            if section == 0, let last = store.turns(for: current.threadId, branchId: current.activeBranchId).last {
                                ContextTrail(store: store, turn: last)
                            }
                        }
                        if isSearching { ProgressView().controlSize(.small) }
                        if !matches.isEmpty {
                            Section(tr("context.matches")) {
                                ForEach(matches.indices, id: \.self) { i in
                                    let item = matches[i]
                                    let ref = item.reference
                                    VStack(alignment: .leading, spacing: 4) {
                                        let binding = thread?.activeBindings.first { $0.source == ref.source }
                                        row(SourceRow(source: ref.source, label: item.label), binding: binding)
                                        Text(item.body).lineLimit(3).font(.caption).foregroundStyle(.secondary)
                                        if let entryId = ref.entryId, binding?.blocked != true {
                                            Button(tr("context.use_excerpt")) {
                                                next.removeAll { $0.source == ref.source }
                                                next.append(ContextReference(source: ref.source, level: .excerpt, entryId: entryId))
                                            }.disabled(next.count >= 12)
                                        }
                                    }
                                }
                            }
                        }
                        if thread != nil, !managed.isEmpty {
                            Section(tr("context.managed")) {
                                ForEach(managed.indices, id: \.self) { i in
                                    let item = managed[i]
                                    row(SourceRow(source: item.source, label: item.label), binding: item)
                                }
                            }
                        }
                        Section(tr("context.add")) {
                            ForEach(sources.filter { candidate in
                                (section == 0 || !search.isEmpty) && !managed.contains(where: { $0.source == candidate.source }) &&
                                    thread?.activeBindings.contains(where: { $0.source == candidate.source && $0.blocked == true }) != true
                            }) { item in row(item, binding: thread?.activeBindings.first { $0.source == item.source }) }
                        }
                    }
                    .navigationTitle(tr("context.manage"))
                    .sheet(item: $detail) { source in
                        SourceDetail(store: store, thread: thread, label: source.label, source: source.source, next: $next)
                    }
                    .sheet(isPresented: $showMemory) { PersonalMemoryView(store: store, selectedSource: nil) }
                    .searchable(text: $search, prompt: Text(tr("context.search_all")))
                    .task(id: showMemory) {
                        guard !showMemory, store.requiresLiveConnection, let client = store.makeRESTClient() else { return }
                        do {
                            let latest = try await client.facts()
                            if !Task.isCancelled { personal = latest }
                        } catch { if !Task.isCancelled { store.recordClientError(error) } }
                    }
                    .task(id: search) {
                        matches = []
                        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
                        isSearching = false
                        guard term.count >= 2, let rest = store.makeRESTClient(), store.requiresLiveConnection else { return }
                        do {
                            try await Task.sleep(for: .milliseconds(350))
                            isSearching = true
                            defer { if !Task.isCancelled { isSearching = false } }
                            let results = try await rest.discover(query: String(term.prefix(512)), current: thread?.location)
                            if !Task.isCancelled { matches = results }
                        } catch { if !Task.isCancelled { store.recordClientError(error) } }
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(tr("context.done")) { showing = false }.accessibilityIdentifier("shion.context.done")
                        }
                    }
                }
                #if os(macOS)
                .frame(minWidth: 420, minHeight: 420)
                #endif
            }
        }
    }

    private var managed: [ContextBinding] {
        (thread?.activeBindings ?? []).filter { binding in
            if !search.isEmpty { return binding.label.localizedCaseInsensitiveContains(search) }
            switch section {
            case 1: return binding.linkedBy != nil
            case 2: return binding.blocked == true
            default: return binding.pinnedBy != nil || next.contains { $0.source == binding.source }
            }
        }
    }

    @ViewBuilder private func row(_ item: SourceRow, binding: ContextBinding?) -> some View {
        let selected = next.contains { $0.source == item.source }
        let allowed = binding?.blocked != true
        HStack {
            VStack(alignment: .leading) {
                Button { detail = item } label: {
                    Label(item.label, systemImage: item.symbol).lineLimit(2)
                }.buttonStyle(.plain).disabled(!allowed)
                if let binding {
                    HStack {
                        if binding.blocked == true { Text(tr("context.state.blocked")) }
                        if binding.pinnedBy != nil { Text(tr("context.lifetime.pinned")) }
                        if binding.linkedBy != nil { Text(tr("context.linked")) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            Menu {
                if selected {
                    Button(tr("context.remove_next")) { next.removeAll { $0.source == item.source } }
                } else if allowed {
                    Button(tr("context.use_once")) {
                        next.append(ContextReference(source: item.source, level: item.source.kind == .thread ? .summary : .excerpt))
                    }.disabled(next.count >= 12)
                    if item.source.kind == .thread {
                        Button(tr("context.use_overview")) {
                            next.append(ContextReference(source: item.source, level: .overview))
                        }.disabled(next.count >= 12)
                    }
                }
                if let thread {
                    BindingActions(store: store, location: thread.location, source: item.source, canPin: item.source.kind != .snapshot)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel(item.label)
        }
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }
}

struct ContextTrail: View {
    let store: ShionStore
    let turn: ShionConversationTurn
    @Environment(\.shionLanguage) private var lang
    @State private var preview: ContextPreview?
    @State private var memorySource: ContextSource?
    @State private var versionChanged = false

    var body: some View {
        if !turn.contextReceipts.isEmpty {
            let count = turn.contextReceipts.reduce(0) { $0 + $1.items.count }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(turn.contextReceipts, id: \.modelId) { receipt in
                        Text(receipt.provider + " · " + receipt.model).font(.caption.monospaced())
                        if let input = receipt.inputTokens, let read = receipt.cacheReadTokens {
                            Text(ShionL10n.format("context.usage", input, read, language: lang)).foregroundStyle(.secondary)
                        }
                        if receipt.recallUnavailable == true {
                            Label(tr("context.recall_unavailable"), systemImage: "exclamationmark.triangle")
                        }
                        if let subjects = receipt.savedSubjects, !subjects.isEmpty {
                            Text(ShionL10n.format("memory.saved", subjects.joined(separator: " · "), language: lang))
                        }
                        ForEach(receipt.items.indices, id: \.self) { i in
                            detail(receipt.items[i])
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } label: {
                let sent = turn.contextReceipts.flatMap(\.items).filter { $0.state == .sent || $0.state == .truncated }
                HStack(spacing: 5) {
                    Image(systemName: sent.isEmpty ? "clock.arrow.circlepath" : "doc.text")
                    Text(sent.first?.label ?? tr("desk.used")).lineLimit(1)
                    if count > 1 { Text("· " + String(count)) }
                }.foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
            }.font(.caption)
            .sheet(isPresented: Binding(get: { memorySource != nil }, set: { if !$0 { memorySource = nil } })) {
                PersonalMemoryView(store: store, selectedSource: memorySource)
            }
            .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
                if let preview {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if versionChanged {
                                    Label(tr("context.changed"), systemImage: "clock.arrow.circlepath")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(verbatim: preview.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding()
                        }
                        .navigationTitle(preview.label)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(tr("context.done")) { self.preview = nil }
                            }
                        }
                    }
                    #if os(macOS)
                    .frame(minWidth: 420, minHeight: 320)
                    #endif
                }
            }
        }
    }

    private func detail(_ item: ContextUse) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.label).fontWeight(.medium).lineLimit(2)
                Text([tr("context.reason." + item.reason), tr("context.lifetime." + item.lifetime.rawValue),
                      tr("context.state." + item.state.rawValue)].joined(separator: " · ")).foregroundStyle(.secondary)
                let level = item.reference.level ?? .summary
                Text(ShionL10n.format("context.range", tr("context.level." + level.rawValue), item.chars, language: lang))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if item.reference.source.kind == .memory {
                    Button(tr("memory.title")) { memorySource = item.reference.source }
                }
                if item.resolvable == true && item.state != .blocked {
                    Button(tr("context.preview")) {
                        guard let rest = store.makeRESTClient() else { return }
                        let location = ThreadLocation(threadId: turn.threadId, branchId: turn.branchId)
                        Task {
                            do {
                                let current = try await rest.readContext(in: location, reference: item.reference)
                                versionChanged = current.version != item.version
                                preview = current
                            } catch { store.recordClientError(error) }
                        }
                    }
                }
                if item.reference.source.kind == .library && item.state != .blocked {
                    Button(tr("desk.read")) { store.readBesideConversation(item.reference.source.sourceId) }
                }
                if !(item.reference.source.kind == .thread && item.reference.source.sourceId == turn.threadId) {
                    BindingActions(store: store, location: ThreadLocation(threadId: turn.threadId, branchId: turn.branchId),
                                   source: item.reference.source, canPin: item.resolvable == true)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel(item.label)
        }
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }
}

private struct SourceDetail: View {
    let store: ShionStore
    let thread: ThreadSummary?
    let label: String
    let source: ContextSource
    @Binding var next: [ContextReference]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shionLanguage) private var lang
    @State private var level: ContextReferenceLevel = .summary
    @State private var reference: ContextReference?
    @State private var content = ""
    @State private var entries: [ThreadHistoryEntry] = []
    @State private var index = 0
    @State private var loading = false
    @State private var failure: String?
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(label).font(.headline).lineLimit(2)
                if source.kind == .thread {
                    Picker(tr("desk.details"), selection: $level) {
                        ForEach(ContextReferenceLevel.allCases, id: \.self) { value in
                            Text(tr("context.level." + value.rawValue)).tag(value)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if loading { ProgressView() }
                if let failure { Text(failure).foregroundStyle(.secondary) }
                if level == .excerpt && !entries.isEmpty {
                    HStack {
                        Button { index -= 1 } label: { Image(systemName: "chevron.left") }.disabled(index == 0)
                        Spacer()
                        Text("\(index+1) / \(entries.count)").monospacedDigit()
                        Spacer()
                        Button { index += 1 } label: { Image(systemName: "chevron.right") }.disabled(index >= entries.count - 1)
                    }
                }
                ScrollView {
                    Text(verbatim: level == .excerpt && entries.indices.contains(index) ? entries[index].content : content)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    if let thread {
                        Menu(tr("desk.tools")) { BindingActions(store: store, location: thread.location, source: source, canPin: true) }
                    }
                    Spacer()
                    Button(tr("context.use_once")) {
                        let chosen = level == .excerpt && entries.indices.contains(index)
                            ? ContextReference(source: source, level: .excerpt, entryId: entries[index].entryId)
                            : reference ?? ContextReference(source: source, level: source.kind == .thread ? level : .excerpt)
                        next.removeAll { $0.source == source }
                        next.append(chosen)
                        dismiss()
                    }.buttonStyle(.borderedProminent)
                    .disabled(loading || failure != nil || (next.count >= 12 && !next.contains { $0.source == source }))
                }
            }.padding(20)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("context.done")) { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 360)
        #endif
        .task(id: level) {
            loading = true; failure = nil; reference = nil; entries = []; index = 0; content = ""
            defer { if !Task.isCancelled { loading = false } }
            guard let client = store.makeRESTClient(), !store.isDemoPreview else { content = label; return }
            do {
                if source.kind == .thread && level != .summary {
                    let result = try await client.fetchThreadEntries(threadId: source.sourceId, branchId: source.branchId)
                    try Task.checkCancellation()
                    if level == .excerpt {
                        entries = result.entries
                        index = max(0, entries.count - 1)
                    } else { content = result.entries.suffix(8).map { String($0.content.prefix(145)) }.joined(separator: "\n\n") }
                } else if let thread {
                    let item = try await client.readContext(in: thread.location, reference: ContextReference(
                        source: source, level: source.kind == .thread ? .summary : .excerpt))
                    try Task.checkCancellation()
                    content = item.body; reference = item.reference
                } else {
                    content = store.threads.first(where: { $0.threadId == source.sourceId })?.activeBranch?.abstract ??
                        store.libraryFiles.first(where: { $0.fileId == source.sourceId })?.summary ?? label
                }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
