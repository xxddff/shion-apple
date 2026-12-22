import SwiftUI
import ShionKit
import ShionProtocol

struct GraphReviewSelection: Identifiable {
    let recordID: String?
    let fileID: String?
    var changeID: String? = nil
    var focusIDs: [String]? = nil
    var id: String { changeID ?? recordID ?? "list" }
}

private extension GraphRelation {
    func isOriginal(in snapshot: GraphRelationSnapshot?) -> Bool {
        guard state == .accepted, let view = snapshot?.maintenance else { return false }
        return !view.arcs.contains(where: { $0.claimId == relationId })
    }

    var summary: String { subject + "  →  " + predicate + "  →  " + object }
    var stateKey: String {
        if state == .pending && kind == .proposal { return "graph.review.proposal" }
        if state == .accepted && correction != nil { return "graph.review.corrected" }
        return "graph.review." + state.rawValue
    }
    var symbol: String {
        switch state {
        case .pending: kind == .proposal ? "text.bubble" : "circle.dotted"
        case .accepted: correction == nil ? "checkmark.seal" : "pencil.circle"
        case .noted: "bookmark"
        case .past, .planned: "clock"
        case .withdrawn, .dismissed: "minus.circle"
        }
    }
}

/// Keep tentative statements beside their file, outside the graph's adjacency list.
struct GraphReviewTray: View {
    let store: ShionStore
    let focus: ShionObjectGraph.ID
    let open: (GraphReviewSelection) -> Void
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(scheme) }
    private func tr(_ key: String) -> String { ShionL10n.string("graph.review." + key, language: lang) }
    private var fileID: String? { if case .file(let id) = focus { return id }; return nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = store.relationError {
                Label(ShionL10n.string(error, language: lang), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let snapshot = store.graphRelations {
                let pending = snapshot.records.filter { $0.state == .pending }
                let nearby = pending.filter { $0.fileId == fileID }
                let changes = snapshot.maintenance?.changes ?? []
                let requests = changes.filter { $0.state == .pending }
                if !snapshot.records.isEmpty || !changes.isEmpty {
                    Button { open(GraphReviewSelection(recordID: nil, fileID: fileID)) } label: {
                        HStack(spacing: 8) {
                            Label(tr("desk"), systemImage: "checklist")
                            Spacer()
                            Text(ShionL10n.format("graph.review.total", pending.count + requests.count, language: lang))
                            Image(systemName: "chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(palette.ink).font(.callout.weight(.medium))
                        .accessibilityIdentifier("shion.graph.reviewDesk")
                }
                ForEach(requests.filter { $0.isRelated(to: focus) }.sorted { $0.line < $1.line }.prefix(4), id: \.changeId) { item in
                    Button { open(GraphReviewSelection(recordID: nil, fileID: nil, changeID: item.changeId)) } label: {
                        GraphChangeRow(item: item, changes: changes)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.paper, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                }
                ForEach(nearby.prefix(3), id: \.relationId) { record in
                    Button { open(GraphReviewSelection(recordID: record.relationId, fileID: record.fileId)) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Label(ShionL10n.string(record.stateKey, language: lang), systemImage: record.symbol)
                                Spacer()
                                Text(ShionL10n.format("graph.review.line", record.line, language: lang))
                            }.font(.caption.weight(.medium)).foregroundStyle(palette.ink)
                            Text(verbatim: record.summary).font(.callout.weight(.medium))
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.paper, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                    }.buttonStyle(.plain).accessibilityIdentifier("shion.graph.candidate." + record.relationId)
                }
                if !nearby.isEmpty { Text(tr("pendingHint")).font(.caption).foregroundStyle(.secondary) }
                if snapshot.processing?.isEmpty == false {
                    HStack { ProgressView().controlSize(.small); Text(tr("processing")).font(.caption) }
                }
                if let fileID, snapshot.failed?.contains(fileID) == true {
                    Label(tr("extractionFailed"), systemImage: "exclamationmark.triangle").font(.caption)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 12)
    }
}

struct GraphReviewDesk: View {
    let store: ShionStore
    let selection: GraphReviewSelection
    @Environment(\.shionLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var filter = 0

    private func tr(_ key: String) -> String { ShionL10n.string("graph.review." + key, language: lang) }
    private var focusedChanges: [GraphChange]? {
        guard let ids = selection.focusIDs, !ids.isEmpty, let all = store.graphRelations?.maintenance?.changes else { return nil }
        let scope = Set(ids)
        let items = all.filter { scope.contains($0.changeId) }
        return items.count == scope.count ? items : nil
    }

    @ViewBuilder private var emptyState: some View {
        if filter == 0, let items = focusedChanges {
            let accepted = items.filter { $0.state == .accepted }.count
            VStack(alignment: .leading, spacing: 10) {
                Label(tr("finished"), systemImage: "checkmark.circle").font(.headline)
                    .accessibilityIdentifier("shion.review.empty")
                Text(ShionL10n.format("graph.review.outcome", accepted, items.count - accepted, language: lang))
                    .foregroundStyle(.secondary)
                Button(tr("showGraph")) { dismiss() }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("shion.review.graph")
            }.padding(.vertical, 8)
        } else {
            Text(tr("empty")).foregroundStyle(.secondary).accessibilityIdentifier("shion.review.empty")
        }
    }
    private var rows: [GraphRelation] {
        guard selection.focusIDs == nil else { return [] }
        let records = store.graphRelations?.records ?? []
        let effective = store.graphRelations?.maintenance.map { Set($0.arcs.compactMap(\.claimId)) }
        return records.filter { item in
            let active = item.state == .accepted && (effective?.contains(item.relationId) ?? true)
            switch filter {
            case 0: return item.state == .pending
            case 1: return active
            default: return item.state != .pending && !active
            }
        }.sorted { ($0.fileId == selection.fileID) && ($1.fileId != selection.fileID) }
    }

    private var changes: [GraphChange] {
        let all = store.graphRelations?.maintenance?.changes ?? []
        return all.filter { change in
            if let ids = selection.focusIDs, !ids.contains(change.changeId) { return false }
            switch filter {
            case 0: return change.state == .pending
            case 1: return change.state == .accepted
            default: return change.state != .pending && change.state != .accepted
            }
        }.sorted {
            if selection.focusIDs != nil || $0.createdAt == $1.createdAt { return $0.line < $1.line }
            return $0.createdAt > $1.createdAt
        }
    }

    var body: some View {
        NavigationStack {
            if let id = selection.changeID {
                GraphChangeEditor(store: store, changeID: id, isRoot: true)
            } else if let id = selection.recordID {
                GraphReviewEditor(store: store, recordID: id, isRoot: true)
            } else {
                VStack(spacing: 8) {
                    Picker(tr("desk"), selection: $filter) {
                        Text(tr("pending")).tag(0)
                        Text(tr("accepted")).tag(1)
                        Text(tr("history")).tag(2)
                    }.pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(.horizontal)
                        #if os(macOS)
                        .padding(.top, 12)
                        #endif
                    List {
                        if rows.isEmpty && changes.isEmpty { emptyState }
                        if !changes.isEmpty {
                            Section(ShionL10n.string("graph.change.fromChat", language: lang)) {
                                ForEach(changes, id: \.changeId) { change in
                                    NavigationLink(value: "change/" + change.changeId) {
                                        GraphChangeRow(item: change, changes: store.graphRelations?.maintenance?.changes ?? [])
                                            #if os(macOS)
                                            .padding(.vertical, 7)
                                            #endif
                                    }
                                    .accessibilityIdentifier("shion.change.open." + change.action.rawValue)
                                }
                            }
                        }
                        ForEach(rows, id: \.relationId) { row in
                            NavigationLink(value: row.relationId) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(ShionL10n.string(row.isOriginal(in: store.graphRelations) ? "graph.change.original" : row.stateKey,
                                                           language: lang), systemImage: row.symbol)
                                        .font(.caption).foregroundStyle(.secondary)
                                    let current = store.graphRelations?.maintenance?.redirectedClaim(row)
                                    Text(verbatim: current?.summary ?? row.summary).font(.headline)
                                    if current != nil {
                                        Text(tr("originalClaim") + " · " + row.summary).font(.callout).foregroundStyle(.secondary)
                                    }
                                    if let filename = store.libraryFiles.first(where: { $0.fileId == row.fileId })?.filename {
                                        Text(filename + " · " + ShionL10n.format("graph.review.line", row.line, language: lang))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical, 4)
                            }
                            .accessibilityIdentifier("shion.review.file." + row.fileId + "." + String(row.line))
                        }
                    }
                }
                .navigationTitle(tr("desk"))
                .navigationDestination(for: String.self) { id in
                    if id.hasPrefix("change/") {
                        GraphChangeEditor(store: store, changeID: String(id.dropFirst(7)), isRoot: false)
                    } else {
                        GraphReviewEditor(store: store, recordID: id, isRoot: false)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(ShionL10n.string("context.done", language: lang)) { dismiss() }
                            .accessibilityIdentifier("shion.review.close")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 534, idealWidth: 580, minHeight: 506, idealHeight: 610)
        #endif
    }
}

private struct GraphReviewEditor: View {
    let store: ShionStore
    let recordID: String
    let isRoot: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shionLanguage) private var lang
    @State private var detail: GraphRelationDetail?
    @State private var draft: ShionRelationDraft?
    @State private var issue: String?
    @State private var busy = false
    @State private var confirmWithdrawal = false
    @State private var inspecting = false
    @State private var inspectedScope: ShionRelationScope?

    private func tr(_ key: String) -> String { ShionL10n.string("graph.review." + key, language: lang) }

    var body: some View {
        Group {
            if inspecting { ProgressView() }
            else if let detail, let binding = Binding($draft), inspectedScope == store.relationScope {
                Form {
                    source(detail)
                    if let issue { issueRow(issue) }
                    actions(detail.record, binding)
                    if !detail.changes.isEmpty { history(detail) }
                }.formStyle(.grouped)
            } else { issueRow(issue ?? "unavailable").padding() }
        }
        .navigationTitle(tr("review"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ShionL10n.string("context.done", language: lang)) { dismiss() }.disabled(busy)
                        .accessibilityIdentifier("shion.review.detailClose")
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .task(id: store.relationScope) { await load() }
        .confirmationDialog(tr("withdrawPrompt"), isPresented: $confirmWithdrawal, titleVisibility: .visible) {
            Button(tr("withdraw"), role: .destructive) { simple(.withdraw) }
        } message: { Text(tr("withdrawHint")) }
    }

    private func issueRow(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(tr(key), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(tr("reload")) { Task { await load(refresh: true) } }.disabled(inspecting || busy)
        }
    }

    private func source(_ detail: GraphRelationDetail) -> some View {
        let row = detail.record
        return Section {
            Label(ShionL10n.string(row.isOriginal(in: store.graphRelations) ? "graph.change.original" : row.stateKey,
                                   language: lang), systemImage: row.symbol).font(.caption.weight(.medium))
            if let current = store.graphRelations?.maintenance?.redirectedClaim(row) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("currentClaim")).font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: current.summary).font(.headline).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("shion.review.currentClaim")
                }
                ForEach(current.changes, id: \.changeId) { change in
                    NavigationLink {
                        GraphChangeEditor(store: store, changeID: change.changeId, isRoot: false)
                    } label: {
                        Label(ShionL10n.string("graph.change." + change.action.rawValue, language: lang)
                              + " · " + change.transition, systemImage: change.graphSymbol)
                    }.accessibilityIdentifier("shion.review.related." + change.action.rawValue)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("originalClaim")).font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: row.summary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(verbatim: row.summary).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            if let correction = row.correction {
                Label(tr("ownerEdit"), systemImage: "pencil.circle").font(.caption.bold())
                Text(verbatim: correction)
            }
            if let date = row.effectiveOn {
                Text(tr("since") + " · " + date).font(.caption)
            }
            if let until = row.endsBefore { Text(tr("until") + " · " + until).font(.caption) }
            if let file = store.libraryFiles.first(where: { $0.fileId == row.fileId }) {
                Button {
                    if store.openGraphObject(.file(file.fileId)) { dismiss() }
                } label: {
                    Label(file.filename + " · " + ShionL10n.format("graph.review.line", row.line, language: lang),
                          systemImage: "doc.text")
                }.buttonStyle(.borderless)
            }
            Text(verbatim: detail.quote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shion.graph.quote")
        } header: { Text(tr("evidence")) }
    }

    @ViewBuilder private func actions(_ record: GraphRelation, _ binding: Binding<ShionRelationDraft>) -> some View {
        let current = binding.wrappedValue
        let pending = record.state == .pending
        let live = (record.state == .accepted || record.state == .planned) && record.endsBefore == nil &&
            !record.isOriginal(in: store.graphRelations)
        if pending && record.kind == .proposal && !current.editing {
            Section {
                Text(tr("proposalHint"))
                Button(tr("keepProposal")) { simple(.note) }.buttonStyle(.borderedProminent)
                Button(tr("correctProposal")) { binding.wrappedValue.editing = true }
                Button(tr("ignore")) { simple(.dismiss) }.buttonStyle(.borderless)
            }.disabled(busy)
        } else if pending || live {
            if pending || current.editing {
                ReviewFields(store: store, draft: binding)
                Section {
                    if let key = current.validationKey {
                        Text(ShionL10n.string(key, language: lang)).font(.caption).foregroundStyle(.secondary)
                    }
                    Button(record.kind == .proposal ? tr("saveProposal") : current.editing ? tr("saveEdit") : tr("confirm")) {
                        if let update = current.update { save(update) }
                    }.buttonStyle(.borderedProminent)
                        .disabled(current.update == nil || busy || issue == "conflict" || issue == "unavailable")
                        .accessibilityIdentifier("shion.graph.confirm")
                }
            }
            Section {
                if current.editing {
                    Button(tr("cancelEdit")) {
                        if let snapshot = store.graphRelations {
                            draft = ShionRelationDraft(record: record, snapshot: snapshot)
                        }
                    }
                } else {
                    Button(tr("correct")) { binding.wrappedValue.editing = true }
                        .accessibilityIdentifier("shion.graph.correct")
                }
                if pending { Button(tr("ignore")) { simple(.dismiss) } }
                else { Button(tr("withdraw"), role: .destructive) { confirmWithdrawal = true } }
            }.disabled(busy)
        } else if record.state == .noted || record.state == .dismissed {
            Section { Button(tr("restore")) { simple(.restore) } }.disabled(busy)
        } else {
            Section { Text(tr("historicalHint")).foregroundStyle(.secondary) }
        }
        if busy { ProgressView() }
    }

    private func history(_ detail: GraphRelationDetail) -> some View {
        Section(tr("history")) {
            ForEach(detail.changes.indices.reversed(), id: \.self) { i in
                let event = detail.changes[i]
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("action." + event.action.rawValue) + " · " + String(event.at.prefix(10))).font(.caption)
                    Text(verbatim: event.subject + " · " + event.predicate + " · " + event.object)
                    if let note = event.note { Text(verbatim: note).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func load(refresh: Bool = false) async {
        let scope = store.relationScope
        inspecting = true
        detail = nil
        draft = nil
        issue = nil
        defer { if !Task.isCancelled { inspecting = false } }
        if refresh { await store.reloadGraphRelations() }
        do {
            let item = try await store.inspectRelation(recordID)
            guard !Task.isCancelled, scope == store.relationScope, let snapshot = store.graphRelations else { return }
            if snapshot.records.first(where: { $0.relationId == recordID })?.revision != item.record.revision {
                await store.reloadGraphRelations()
            }
            guard let fresh = store.graphRelations,
                  fresh.records.first(where: { $0.relationId == recordID })?.revision == item.record.revision else {
                issue = "conflict"
                return
            }
            detail = item
            inspectedScope = scope
            draft = ShionRelationDraft(record: item.record, snapshot: fresh)
        } catch { if !Task.isCancelled { issue = "unavailable" } }
    }

    private func simple(_ action: GraphReviewAction) {
        guard let record = detail?.record else { return }
        save(GraphRelationReview(action: action, expectedRevision: record.revision))
    }

    private func save(_ update: GraphRelationReview) {
        guard let item = detail, !busy, inspectedScope == store.relationScope else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.submitRelation(item.record, update: update)
                dismiss()
            } catch ShionRESTError.httpStatus(409, _) {
                issue = "conflict"
                detail = nil
                draft = nil
            } catch ShionRESTError.httpStatus(400, _) {
                issue = "invalid"
            } catch {
                issue = "unavailable"
                detail = nil
                draft = nil
            }
        }
    }
}

private struct ReviewFields: View {
    let store: ShionStore
    @Binding var draft: ShionRelationDraft
    @Environment(\.shionLanguage) private var lang

    private func tr(_ key: String) -> String { ShionL10n.string("graph.review." + key, language: lang) }
    private var day: Binding<Date> {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        return Binding(get: { format.date(from: draft.date) ?? Date() }, set: { draft.date = format.string(from: $0) })
    }

    var body: some View {
        Section {
            if draft.editing {
                TextField(tr("subject"), text: $draft.subject)
                    .onChange(of: draft.subject) { _, _ in draft.subjectKey = nil; draft.replacing = false }
                Picker(tr("relation"), selection: $draft.predicate) {
                    ForEach(ShionRelationDraft.predicates, id: \.self) { Text($0).tag($0) }
                }.onChange(of: draft.predicate) { _, _ in draft.replacing = false }
                TextField(tr("object"), text: $draft.object)
                    .onChange(of: draft.object) { _, _ in draft.objectKey = nil }
                TextField(tr("reason"), text: $draft.note, axis: .vertical)
                    .accessibilityIdentifier("shion.graph.note")
            }
            if draft.record.kind == .statement {
                identity(draft.subject, key: $draft.subjectKey)
                identity(draft.object, key: $draft.objectKey)
                if draft.record.state == .pending {
                    DatePicker(tr("since"), selection: day, displayedComponents: .date)
                }
                if let old = draft.predecessor {
                    Toggle(isOn: $draft.replacing) {
                        Text(ShionL10n.format("graph.review.replace", old.subject, old.object, old.effectiveOn ?? "", language: lang))
                    }.accessibilityIdentifier("shion.graph.replace")
                }
            }
        } header: {
            Text(draft.editing ? tr("correct") : tr("identityTitle"))
        } footer: {
            Text(draft.record.kind == .proposal ? tr("proposalHint") : draft.editing ? tr("editHint") : tr("confirmHint"))
        }
        .onChange(of: draft.subjectKey) { _, _ in draft.replacing = false }
    }

    @ViewBuilder private func identity(_ label: String, key: Binding<String?>) -> some View {
        let options = draft.identities(for: label)
        if !options.isEmpty {
            Picker(label, selection: key) {
                Text(tr("choose")).tag(String?.none)
                Text(tr("separate")).tag(Optional(""))
                ForEach(options) { option in
                    let filename = store.libraryFiles.first(where: { $0.fileId == option.file })?.filename ?? ""
                    Text(option.label + " · " + filename + " · " + String(option.line)).tag(Optional(option.id))
                }
            }
        }
    }
}
