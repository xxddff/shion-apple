import SwiftUI
import ShionKit
import ShionProtocol

private typealias Graph = ShionObjectGraph

struct ObjectGraphView: View {
    let store: ShionStore
    let root: ShionObjectGraph.ID
    @State private var trials: [ShionObjectGraph.Trial] = []
    @State private var graph: ShionObjectGraph?
    @Environment(\.scenePhase) private var scenePhase

    private struct SyncKey: Equatable {
        let scope: ShionRelationScope
        let active: Bool
    }

    private struct Revision: Equatable {
        let threads: [ThreadSummary]
        let files: [LibraryFileItem]
        let insights: [InsightItem]
        let receipts: UInt64
        let relations: [GraphRelation]
        let maintenance: GraphMaintenance?
    }

    var body: some View {
        let revision = Revision(threads: store.allThreads, files: store.libraryFiles,
                                insights: store.insights, receipts: store.receiptRevision,
                                relations: store.graphRelations?.records ?? [], maintenance: store.graphRelations?.maintenance)
        let sync = SyncKey(scope: store.relationScope, active: scenePhase == .active)
        Group {
            if let graph {
                GraphExplorer(store: store, graph: graph.adding(trials), root: root, trials: $trials)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: revision) {
            let result = await store.objectGraph()
            if !Task.isCancelled { graph = result }
        }
        .task(id: sync) {
            guard sync.active, store.relationReviewEnabled else { return }
            await store.reloadGraphRelations()
            while !Task.isCancelled && store.graphRelations?.processing?.isEmpty == false {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await store.reloadGraphRelations()
            }
        }
    }
}

private struct GraphExplorer: View {
    let store: ShionStore
    let graph: Graph
    let root: Graph.ID
    @Binding var trials: [Graph.Trial]
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var path: [Graph.ID] = []
    @State private var query = ""
    private struct SearchRequest: Equatable {
        let snapshot: UUID
        let trials: [Graph.Trial]
        let start: Graph.ID
        let query: String
    }
    @State private var completed: SearchRequest?
    @State private var results: [Graph.Match] = []
    @State private var loading: ShionBranchKey?
    @State private var warning: String?
    @State private var limit = 10
    @State private var editingLink = false
    @State private var review: GraphReviewSelection?
    @State private var refreshing = false
    #if os(macOS)
    @State private var showMap = true
    private var hasMap: Bool {
        guard case .entity = focus, !typeSize.isAccessibilitySize else { return false }
        return graph.connections(of: focus).contains { !$0.arcs.isEmpty }
    }
    #endif
    private var focus: Graph.ID { path.last ?? root }
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                Divider()
                GeometryReader { area in
                    ScrollView {
                        if let current = graph.nodes[focus] {
                            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                if store.relationReviewEnabled {
                                    GraphReviewTray(store: store, focus: current.id) { review = $0 }
                                }
                                graphContent(current, width: area.size.width)
                            } else {
                                routes
                            }
                        } else {
                            Text(tr("graph.gone")).padding()
                        }
                    }.id(focus)
                }
                Divider()
                coverage
            }
            .background(p.sidebar)
            .navigationTitle(tr("graph.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { editingLink = true } label: {
                        Label(tr("graph.try"), systemImage: "plus")
                    }.disabled(graph.nodes[focus] == nil)
                        .accessibilityIdentifier("shion.graph.try")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("context.done")) { store.graphRoot = nil }
                        .accessibilityIdentifier("shion.graph.close")
                }
                if store.relationReviewEnabled {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            refreshing = true
                            Task { await store.reloadGraphRelations(); refreshing = false }
                        } label: { Label(tr("graph.review.refresh"), systemImage: "arrow.clockwise") }
                            .disabled(refreshing)
                            .accessibilityIdentifier("shion.graph.refresh")
                    }
                }
            }
            .sheet(item: $review) { selection in
                GraphReviewDesk(store: store, selection: selection)
                    .environment(\.shionLanguage, lang)
            }
            .onChange(of: store.graphRelations?.maintenance, initial: true) { _, snapshot in
                guard snapshot != nil, !store.reviewChangeIDs.isEmpty else { return }
                review = GraphReviewSelection(recordID: nil, fileID: nil, focusIDs: store.reviewChangeIDs)
                store.reviewChangeIDs = []
            }
            .sheet(isPresented: $editingLink) {
                GraphTrialEditor(graph: graph, origin: focus) { trial in
                    trials.append(trial)
                    visit([trial.to])
                }
            }
            .onChange(of: graph.nodes[focus] == nil) { _, disappeared in
                if disappeared {
                    path = []
                    resetSelection()
                }
            }
            .task(id: loading) {
                guard let key = loading else { return }
                defer { loading = nil }
                await store.loadThreadHistoryIfNeeded(threadId: key.threadId, branchId: key.branchId)
                guard !Task.isCancelled else { return }
                if store.turnsByBranch[key]?.isEmpty != false { warning = tr("graph.noHistory") }
            }
        }
        .tint(p.ink)
    }

    @ViewBuilder private func graphContent(_ current: Graph.Node, width: CGFloat) -> some View {
        #if os(macOS)
        if showMap && hasMap {
            MacRelationMap(graph: graph, focus: current.id, width: width,
                           visit: { visit([$0]) }, inspect: { arc in
                review = GraphReviewSelection(recordID: arc.claimId, fileID: nil, changeID: arc.changeId)
            })
        } else {
            diagram(current, wide: width >= 630 && !typeSize.isAccessibilitySize)
        }
        #else
        diagram(current, wide: width >= 630 && !typeSize.isAccessibilitySize)
        #endif
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !trials.isEmpty {
                HStack {
                    Text(ShionL10n.format("graph.temporary", trials.count, language: lang))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(tr("graph.undo")) {
                        guard let last = trials.popLast() else { return }
                        if let index = path.firstIndex(of: last.to) {
                            path.removeSubrange(index...)
                        }
                        resetSelection()
                    }.fixedSize()
                }.font(.caption).foregroundStyle(p.ink)
            }
            HStack(spacing: 10) {
                if !path.isEmpty {
                    DeskIcon(tr("graph.back"), "chevron.left") {
                        _ = path.popLast()
                        resetSelection()
                    }.accessibilityIdentifier("shion.graph.back")
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("graph.search"), text: $query).textFieldStyle(.plain)
                        .accessibilityIdentifier("shion.graph.search")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(tr("collection.clear"))
                    }
                }.padding(9).background(p.field, in: RoundedRectangle(cornerRadius: 10))
                #if os(macOS)
                if hasMap {
                    Picker(tr("graph.title"), selection: $showMap) {
                        Text(tr("graph.map")).tag(true)
                        Text(tr("graph.details")).tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                #endif
            }
            if !path.isEmpty {
                Button {
                    path = []
                    resetSelection()
                } label: {
                    Label(breadcrumb([root] + path), systemImage: "arrow.uturn.backward")
                        .lineLimit(2).truncationMode(.middle)
                }.buttonStyle(.plain).foregroundStyle(p.ink).font(.caption)
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func resetSelection() {
        query = ""
        warning = nil
        limit = 10
    }

    private func visit(_ ids: [Graph.ID]) {
        for id in ids {
            if id == root { path = [] }
            else if let i = path.firstIndex(of: id) { path.removeSubrange((i + 1)..<path.count) }
            else { path.append(id) }
        }
        resetSelection()
    }

    private func breadcrumb(_ ids: [Graph.ID]) -> String {
        ids.compactMap { graph.nodes[$0] }.map { node in
            node.branchLabel == "main" ? node.title + " · " + tr("graph.main") : node.name
        }.joined(separator: "  ›  ")
    }

    private var routes: some View {
        let request = SearchRequest(snapshot: graph.snapshotID, trials: trials, start: focus, query: query)
        let matches = completed == request ? results : []
        return VStack(alignment: .leading, spacing: 10) {
            if completed != request {
                ProgressView().padding()
            } else if matches.isEmpty {
                Text(tr("graph.noPath")).foregroundStyle(.secondary).padding()
            }
            ForEach(matches) { match in
                if let id = match.path.last, let node = graph.nodes[id] {
                    Button { visit(Array(match.path.dropFirst())) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            heading(node)
                            Group {
                                switch match.reason {
                                case .title: EmptyView()
                                case .decision: Text(tr("graph.decisionMatch"))
                                case .question(let text): Text(tr("graph.questionMatch") + " · " + text)
                                case .evidence(let place): Text(tr("graph.evidence") + " · " + locatorLabel(place))
                                case .trial(let label): Text(tr("graph.trial") + " · " + label)
                                case .reviewed(let label): Text(tr("graph.review.accepted") + " · " + label)
                                }
                            }.font(.callout).foregroundStyle(p.ink)
                            Text(breadcrumb(match.path)).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            .background(p.paper, in: RoundedRectangle(cornerRadius: 13))
                    }.buttonStyle(.plain).accessibilityIdentifier("shion.graph.path")
                }
            }
        }.padding(16)
        .task(id: request) {
            guard completed != request else { return }
            let found = await graph.search(from: request.start, matching: request.query)
            guard !Task.isCancelled else { return }
            results = found
            completed = request
        }
    }

    private func diagram(_ current: Graph.Node, wide: Bool) -> some View {
        let edges = graph.connections(of: current.id)
        let layout = wide && !edges.isEmpty
            ? AnyLayout(HStackLayout(alignment: edges.count > 5 ? .top : .center, spacing: 60))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        return layout {
            VStack(alignment: .leading, spacing: 10) {
                heading(current)
                let count = graph.uniqueAnswerCount(for: current.id)
                if count > 0 {
                    Text(ShionL10n.format("graph.uniqueAnswers", count, language: lang))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if current.canOpen { openButton(current) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.mist, in: RoundedRectangle(cornerRadius: 16))
            .frame(width: wide && !edges.isEmpty ? 210 : nil)
            .anchorPreference(key: GraphAnchors.self, value: .bounds) { [.focus: $0] }

            VStack(alignment: .leading, spacing: 12) {
                if edges.isEmpty {
                    let pending = store.graphRelations?.maintenance?.changes.contains {
                        $0.state == .pending && $0.isRelated(to: current.id)
                    } == true
                    Text(tr(pending ? "graph.pendingHint" : "graph.empty"))
                        .foregroundStyle(.secondary).padding(.vertical, 12)
                }
                ForEach(edges.prefix(limit)) { edge in
                    if let neighbor = graph.nodes[edge.other(than: current.id)] {
                        connection(edge, to: neighbor)
                            .anchorPreference(key: GraphAnchors.self, value: .bounds) { [.edge(edge.id): $0] }
                    }
                }
                if edges.count > limit {
                    Button(ShionL10n.format("graph.more", edges.count - limit, language: lang)) { limit += 10 }
                        .buttonStyle(.plain).foregroundStyle(p.ink)
                }
            }
            .padding(.leading, wide || edges.isEmpty ? 0 : 26)
        }
        .backgroundPreferenceValue(GraphAnchors.self) { points in
            GraphLines(points: points, wide: wide).foregroundStyle(p.accent.opacity(0.65))
        }
        .padding(18)
    }

    private func heading(_ node: Graph.Node) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(tr(node.kind) + (node.branchLabel.map { " · " + ($0 == "main" ? tr("graph.main") : $0) } ?? ""),
                  systemImage: node.symbol)
                .foregroundStyle(p.ink).font(.caption.weight(.medium))
            Text(node.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let category = node.category, category != "entity", category != "value" {
                Text(verbatim: category).font(.caption).foregroundStyle(p.ink)
            }
            if !node.aliases.isEmpty {
                Text(tr("graph.change.aliases") + " · " + node.aliases.joined(separator: " / "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let path = node.filePath {
                Text(path).font(.caption).foregroundStyle(.secondary)
            }
            if let text = node.decision, !text.isEmpty {
                Label(tr("desk.resolved") + " · " + text, systemImage: "bookmark.fill")
                    .font(.callout).foregroundStyle(p.ink)
            }
        }
    }

    private func connection(_ edge: Graph.Edge, to node: Graph.Node) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { visit([node.id]) } label: {
                HStack {
                    heading(node)
                    Spacer(minLength: 4)
                    Image(systemName: edge.nextTurn == .blocked ? "eye.slash" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(edge.nextTurn == .blocked)
                .accessibilityIdentifier(neighborIdentifier(node.id))
            relation(edge)
            if !edge.answers.isEmpty {
                let count = ShionL10n.format("graph.answers", edge.answers.count, language: lang)
                if edge.nextTurn == .blocked {
                    Text(count).font(.caption).foregroundStyle(.secondary)
                } else {
                    DisclosureGroup(count) {
                        ForEach(edge.answers) { answer in
                            answerLink(answer, edge: edge)
                        }
                    }.font(.callout).accessibilityIdentifier("shion.graph.answers")
                }
            }
            if node.canOpen, edge.nextTurn != .blocked { openButton(node) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(p.paper, in: RoundedRectangle(cornerRadius: 14))
    }

    private func neighborIdentifier(_ id: Graph.ID) -> String {
        if case .entity(let key) = id { return "shion.graph.entity." + key }
        return "shion.graph.neighbor"
    }

    @ViewBuilder private func relation(_ edge: Graph.Edge) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(edge.changes, id: \.changeId) { change in
                Button {
                    review = GraphReviewSelection(recordID: nil, fileID: nil, changeID: change.changeId)
                } label: {
                    Label(change.after, systemImage: change.graphSymbol).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).foregroundStyle(p.ink)
            }
            ForEach(edge.relations, id: \.relationId) { record in
                let subject = graph.nodes[edge.id.from]?.title ?? record.subject
                let object = graph.nodes[edge.id.to]?.category != nil ? graph.nodes[edge.id.to]?.title ?? record.object : record.object
                Button {
                    review = GraphReviewSelection(recordID: record.relationId, fileID: record.fileId)
                } label: {
                    Label(subject + " · " + record.predicate + " · " + object,
                          systemImage: record.correction == nil ? "checkmark.seal" : "pencil.circle")
                        .multilineTextAlignment(.leading)
                }
                .disabled(store.graphRelations?.records.contains { $0.relationId == record.relationId } != true)
                .buttonStyle(.plain).foregroundStyle(p.ink)
                .accessibilityIdentifier("shion.graph.reviewed." + record.relationId)
            }
            if let label = edge.trialLabel {
                Label(tr("graph.trial") + " · " + label, systemImage: edge.id.from == focus ? "arrow.right" : "arrow.left")
                    .foregroundStyle(p.ink)
            }
            if edge.isEvidence {
                Label(tr("graph.evidence"), systemImage: "quote.opening")
                ForEach(edge.locators, id: \.self) { place in
                    Button {
                        if !store.openGraphEvidence(edge.id, at: place) { warning = tr("graph.gone") }
                    } label: {
                        Label(locatorLabel(place), systemImage: "scope")
                    }.buttonStyle(.plain).foregroundStyle(p.ink)
                }
            }
            if edge.isAside {
                Label(tr(edge.id.from == focus ? "graph.parent" : "desk.aside"), systemImage: "arrow.turn.down.right")
            }
            if let policy = edge.nextTurn {
                if case .branch = edge.id.to, case .branch = edge.id.from {
                    Text(tr(edge.id.from == focus ? "graph.outgoing" : "graph.incoming"))
                }
                if let actor = edge.binding?.linkedBy {
                    Label(tr(actor == .user ? "graph.userLink" : "graph.agentLink"), systemImage: "link")
                }
                switch policy {
                case .blocked: Label(tr("graph.blocked"), systemImage: "eye.slash")
                case .pinned: Label(tr("graph.pinned"), systemImage: "pin.fill").foregroundStyle(p.ink)
                case .linkedOnly: Text(tr("graph.navigation"))
                case .notPinned: Label(tr("graph.notPinned"), systemImage: "pin.slash")
                }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }

    private func locatorLabel(_ place: Graph.Locator) -> String {
        switch place {
        case .page(let page): ShionL10n.format("library.page_badge", page, language: lang)
        case .second(let seconds):
            ShionL10n.format("library.seek_badge", String(format: "%02ld:%02ld", seconds / 60, seconds % 60), language: lang)
        }
    }

    private func answerLink(_ answer: Graph.Answer, edge: Graph.Edge) -> some View {
        Button {
            open(edge.id.from, entry: answer.id, source: edge.id.to)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(answer.question.isEmpty ? answer.createdAt : answer.question).lineLimit(3)
                if graph.isShared(answer, on: edge) {
                    Label(tr("graph.sharedAnswer"), systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text(answer.models.map(\.rawValue).sorted().joined(separator: " · ")).lineLimit(2)
                    if answer.truncated { Text(tr("graph.truncated")) }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.forward")
                }.font(.caption2).foregroundStyle(.secondary)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(tr("graph.jump"))
            .accessibilityIdentifier("shion.graph.answer." + answer.id)
    }

    private func openButton(_ node: Graph.Node) -> some View {
        Button {
            open(node.id, source: focus)
        } label: {
            Label(tr("graph.open"), systemImage: "arrow.up.forward")
        }.buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(p.ink)
    }

    private func open(_ id: Graph.ID, entry: String? = nil, source: Graph.ID) {
        let fileId: String?
        if case .file(let file) = source { fileId = file } else { fileId = nil }
        if !store.openGraphObject(id, entryId: entry, beside: fileId) { warning = tr("graph.gone") }
    }

    private var unloaded: [Graph.Node] {
        guard store.isConfigured, !store.isDemoPreview else { return [] }
        return graph.unloadedBranches.compactMap { graph.nodes[.branch($0)] }
    }

    private var coverage: some View {
        let available = unloaded
        return VStack(alignment: .leading, spacing: 5) {
            if let warning { Text(warning).foregroundStyle(.secondary) }
            HStack(spacing: 12) {
                Text(tr("graph.scope")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if loading != nil { ProgressView().controlSize(.small) }
                else if !available.isEmpty {
                    Menu(tr("graph.load")) {
                        ForEach(available) { node in
                            if case .branch(let id) = node.id {
                                Button(node.name) { warning = nil; loading = id }
                            }
                        }
                    }.fixedSize()
                }
            }
        }.font(.caption).padding(.horizontal, 16).padding(.vertical, 12)
    }
}

private extension Graph.Node {
    var name: String { title + ((branchLabel ?? filePath).map { " · " + $0 } ?? "") }
    var canOpen: Bool {
        switch id {
        case .trial, .memory, .entity: false
        default: true
        }
    }
    var kind: String {
        switch id {
        case .file: "graph.file"
        case .insight: "graph.insight"
        case .branch: "graph.branch"
        case .memory: "graph.memory"
        case .entity: "graph.review.entity"
        case .trial: "graph.trialObject"
        }
    }
    var symbol: String {
        switch id {
        case .file: "doc.text"
        case .insight: "lightbulb"
        case .branch: "bubble.left.and.bubble.right"
        case .memory: "brain"
        case .entity: "point.3.connected.trianglepath.dotted"
        case .trial: "circle.dotted"
        }
    }
}

private struct GraphTrialEditor: View {
    let graph: Graph
    let origin: Graph.ID
    let add: (Graph.Trial) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shionLanguage) private var lang
    @State private var relation = ""
    @State private var title = ""
    @State private var existing = false
    @State private var target: Graph.ID?
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    private var candidates: [Graph.Node] {
        graph.nodes.values.filter { graph.canConnect(origin, to: $0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var proposed: Graph.Trial? {
        if existing {
            guard let target else { return nil }
            return graph.trial(from: origin, label: relation, to: .existing(target))
        }
        return graph.trial(from: origin, label: relation, to: .named(title))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let source = graph.nodes[origin] {
                        Label(source.name, systemImage: source.symbol)
                    }
                    TextField(tr("graph.relation"), text: $relation)
                        .accessibilityIdentifier("shion.graph.relation")
                    Picker(tr("graph.destination"), selection: $existing) {
                        Text(tr("graph.newObject")).tag(false)
                        Text(tr("graph.existing")).tag(true)
                    }.pickerStyle(.segmented)
                    if existing {
                        Picker(tr("graph.destination"), selection: $target) {
                            Text(tr("graph.choose")).tag(Optional<Graph.ID>.none)
                            ForEach(candidates) { node in
                                Label(node.name, systemImage: node.symbol).tag(Optional(node.id))
                            }
                        }
                    } else {
                        TextField(tr("graph.name"), text: $title)
                            .accessibilityIdentifier("shion.graph.name")
                    }
                } footer: {
                    Text(tr("graph.trialNote"))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("graph.try"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("threads.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("graph.connect")) {
                        guard let proposed else { return }
                        add(proposed)
                        dismiss()
                    }.disabled(proposed == nil).accessibilityIdentifier("shion.graph.connect")
                }
            }
        }
        #if os(macOS)
        .frame(width: 440, height: 360)
        #endif
    }
}

/// Anchors follow the actual SwiftUI text layout, including expanded receipts
/// and accessibility sizes. The lines are decorative, never the hit targets.
private struct GraphAnchors: PreferenceKey {
    enum Port: Hashable { case focus, edge(Graph.Edge.Key) }
    typealias Value = [Port: Anchor<CGRect>]
    static var defaultValue: Value { [:] }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct GraphLines: View {
    let points: GraphAnchors.Value
    let wide: Bool
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                guard let focus = points[.focus] else { return }
                let root = proxy[focus]
                for (port, target) in points {
                    guard case .edge = port else { continue }
                    let row = proxy[target]
                    let end = CGPoint(x: row.minX, y: row.midY)
                    if wide {
                        let mid = (root.maxX + row.minX) / 2
                        path.move(to: CGPoint(x: root.maxX, y: root.midY))
                        path.addCurve(to: end, control1: CGPoint(x: mid, y: root.midY),
                                      control2: CGPoint(x: mid, y: row.midY))
                    } else {
                        let x = root.minX + 9
                        path.move(to: CGPoint(x: x, y: root.maxY))
                        path.addLine(to: CGPoint(x: x, y: row.midY - 12))
                        path.addQuadCurve(to: end, control: CGPoint(x: x, y: row.midY))
                    }
                }
            }.stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
