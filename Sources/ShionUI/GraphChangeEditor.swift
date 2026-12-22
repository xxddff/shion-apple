import SwiftUI
import ShionKit
import ShionProtocol

extension GraphChange {
    var graphSymbol: String {
        switch action {
        case .createObject: "plus.circle"
        case .link: "link"
        case .merge: "arrow.triangle.merge"
        case .correct: "pencil.circle"
        }
    }

    func isRelated(to id: ShionObjectGraph.ID) -> Bool {
        switch id {
        case .file(let key): source.kind == .library && source.sourceId == key
        case .branch(let key): origin.threadId == key.threadId && origin.branchId == key.branchId
        default: false
        }
    }

    var transition: String { before.isEmpty ? after : before + "  ⇒  " + after }

    func dependencyHint(in changes: [GraphChange], language: ShionLanguage) -> String {
        let names = requires.compactMap { id in changes.first(where: { $0.changeId == id })?.after }
        guard names.count == requires.count else { return ShionL10n.string("graph.change.wait", language: language) }
        return ShionL10n.format("graph.change.depends", names.joined(separator: " / "), language: language)
    }
}

struct GraphChangeRow: View {
    let item: GraphChange
    let changes: [GraphChange]
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(ShionL10n.string("graph.change." + item.action.rawValue, language: lang), systemImage: item.graphSymbol)
                Spacer(minLength: 4)
                Text(ShionL10n.string("graph.change.state." + item.state.rawValue, language: lang))
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(verbatim: item.transition).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if !item.requires.isEmpty && item.state == .pending {
                Label(item.dependencyHint(in: changes, language: lang), systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityIdentifier("shion.change.row." + item.changeId)
    }
}

/// A change is reviewed by its server-assigned ID, never by the title of a
/// similarly named object. Mutations are explicit and use the inspected revision.
struct GraphChangeEditor: View {
    let store: ShionStore
    let changeID: String
    let isRoot: Bool
    @Environment(\.shionLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var detail: GraphChangeDetail?
    @State private var loaded: ShionRelationScope?
    @State private var busy = false
    @State private var issue: String?
    @State private var confirmation: GraphChangeDecision?

    private func tr(_ key: String) -> String { ShionL10n.string("graph.change." + key, language: lang) }

    var body: some View {
        Group {
            if let detail, loaded == store.relationScope {
                Form {
                    overview(detail)
                    evidence(detail)
                    if let issue { problem(issue) }
                    controls(detail.change)
                }.formStyle(.grouped)
            } else if let issue {
                problem(issue).padding()
            } else { ProgressView() }
        }
        .navigationTitle(tr("fromChat"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ShionL10n.string("context.done", language: lang)) { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .task(id: store.relationScope) { await load() }
        .confirmationDialog(confirmation == .withdraw ? tr("withdrawQuestion") : tr("mergeQuestion"),
                            isPresented: Binding(get: { confirmation != nil },
                                                 set: { if !$0 { confirmation = nil } }),
                            titleVisibility: .visible, presenting: confirmation) { action in
            if action == .withdraw {
                Button(tr("withdraw"), role: .destructive) { submit(.withdraw) }
            } else {
                Button(tr("accept.merge")) { submit(.approve) }
                    .accessibilityIdentifier("shion.change.confirmMerge")
            }
        } message: { _ in
            if let item = detail?.change { Text(verbatim: item.transition) }
        }
    }

    private func overview(_ detail: GraphChangeDetail) -> some View {
        let c = detail.change
        return Group {
            Section {
                Label(tr(c.action.rawValue), systemImage: c.graphSymbol)
                    .font(.callout.weight(.medium))
                if !c.before.isEmpty {
                    LabeledContent(tr(c.action == .merge ? "duplicate" : "before")) {
                        Text(verbatim: c.before).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(tr(c.action == .merge ? "keep" : "after")) {
                    Text(verbatim: c.after).fontWeight(.semibold)
                }
                if c.action == .merge { Text(tr("aliasHint")).font(.caption).foregroundStyle(.secondary) }
                if c.action == .createObject && c.affected > 0 {
                    Label(tr("sameName"), systemImage: "person.2").font(.caption)
                }
            } header: {
                Text(tr("state." + c.state.rawValue))
            }
            if c.affected > 0 {
                Section(ShionL10n.format("graph.change.impact", c.affected, language: lang)) {
                    ForEach(detail.impact.indices, id: \.self) { i in
                        Text(verbatim: detail.impact[i]).font(.callout)
                    }
                    if c.affected > detail.impact.count {
                        Text(tr("firstTwenty")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func evidence(_ item: GraphChangeDetail) -> some View {
        let c = item.change
        let isFile = c.source.kind == .library
        let title = isFile ? store.libraryFiles.first(where: { $0.fileId == c.source.sourceId })?.filename :
            store.threads.first(where: { $0.threadId == c.origin.threadId })?.title
        return Group {
            Section(tr("reason")) {
                Text(verbatim: item.reason)
                Text(verbatim: c.modelId).font(.caption).foregroundStyle(.secondary)
            }
            Section(tr(isFile ? "file" : "message")) {
                Text(verbatim: item.quote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shion.change.quote")
                Button {
                    open(c)
                } label: {
                    Label((title ?? tr("source")) + " · " + ShionL10n.format("graph.review.line", c.line, language: lang),
                          systemImage: "arrow.up.forward")
                }.buttonStyle(.borderless).disabled(busy)
            }
        }
    }

    @ViewBuilder private func controls(_ c: GraphChange) -> some View {
        Section {
            switch c.state {
            case .pending:
                if c.requires.isEmpty {
                    Button(tr("accept." + c.action.rawValue)) {
                        if c.action == .merge { confirmation = .approve } else { submit(.approve) }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("shion.change.approve")
                } else {
                    Label(c.dependencyHint(in: store.graphRelations?.maintenance?.changes ?? [], language: lang),
                          systemImage: "lock")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("shion.change.dependency")
                }
                Button(tr("dismiss")) { submit(.dismiss) }.accessibilityIdentifier("shion.change.dismiss")
            case .accepted:
                Button(tr("withdraw"), role: .destructive) { confirmation = .withdraw }
            case .dismissed:
                Button(tr("restore")) { submit(.restore) }
                    .accessibilityIdentifier("shion.change.restore")
            case .withdrawn, .stale:
                Text(tr(c.state == .stale ? "staleHint" : "closed")).foregroundStyle(.secondary)
            }
            if busy { ProgressView() }
        } footer: {
            if c.state == .pending { Text(tr("noSideEffects")) }
        }.disabled(busy)
    }

    private func problem(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(tr(key), systemImage: "exclamationmark.triangle")
            Button(ShionL10n.string("graph.review.reload", language: lang)) {
                Task { await load(refresh: true) }
            }.disabled(busy)
        }
    }

    private func load(refresh: Bool = false) async {
        let scope = store.relationScope
        detail = nil
        issue = nil
        if refresh { await store.reloadGraphRelations() }
        do {
            let item = try await store.inspectGraphChange(changeID)
            guard !Task.isCancelled, store.relationScope == scope else { return }
            if store.graphRelations?.maintenance?.changes.first(where: { $0.changeId == changeID }) != item.change {
                await store.reloadGraphRelations()
            }
            guard !Task.isCancelled, store.relationScope == scope,
                  store.graphRelations?.maintenance?.changes.contains(item.change) == true else {
                issue = "changed"
                return
            }
            loaded = scope
            detail = item
        } catch { if !Task.isCancelled { issue = "unavailable" } }
    }

    private func open(_ item: GraphChange) {
        guard loaded == store.relationScope, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let target = item.origin
            let opened: Bool
            if item.source.kind == .library {
                opened = store.openGraphObject(.file(item.source.sourceId))
            } else {
                await store.loadThreadHistoryIfNeeded(threadId: target.threadId, branchId: target.branchId)
                guard loaded == store.relationScope else { return }
                opened = store.openGraphObject(.discussion(target.threadId, target.branchId), entryId: item.answerId)
            }
            if opened { dismiss() } else { issue = "unavailable" }
        }
    }

    private func submit(_ action: GraphChangeDecision) {
        guard let item = detail, !busy, loaded == store.relationScope else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.decideGraphChange(item.change, action: action)
                dismiss()
            } catch ShionRESTError.httpStatus(409, let body) {
                issue = body.contains("withdraw_dependents_first") ? "dependents" : "changed"
                detail = nil
            } catch {
                issue = "unavailable"
                detail = nil
            }
        }
    }
}
