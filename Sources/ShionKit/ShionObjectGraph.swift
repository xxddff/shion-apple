import Foundation
import ShionProtocol

/// A read-only view over the current workspace. Records are joined by IDs, never
/// by a filename, a title, an embedding hit or similarity between two answers.
public struct ShionObjectGraph: Sendable {
    public enum ID: Hashable, Sendable, Identifiable {
        case file(String)
        case insight(String)
        case branch(ShionBranchKey)
        case memory(String)
        case entity(String)
        case trial(UUID)

        public var id: Self { self }

        public static func discussion(_ threadId: String, _ branchId: String) -> Self {
            .branch(ShionBranchKey(threadId: threadId, branchId: branchId))
        }

        init?(_ source: ContextSource) {
            switch source.kind {
            case .library: self = .file(source.sourceId)
            case .insight: self = .insight(source.sourceId)
            case .memory: self = .memory(source.sourceId)
            case .thread:
                // A stale or ambiguous reference must never follow whichever
                // branch happens to be active today.
                guard let branch = source.branchId else { return nil }
                self = .discussion(source.sourceId, branch)
            case .snapshot: return nil
            }
        }
    }

    public struct Node: Identifiable, Sendable {
        public let id: ID
        public let title: String
        public let branchLabel: String?
        public let decision: String?
        public let filePath: String?
        public let aliases: [String]
        public let category: String?

        init(_ id: ID, _ title: String, branch: ThreadBranchInfo? = nil, filePath: String? = nil,
             aliases: [String] = [], category: String? = nil) {
            self.id = id
            self.title = title
            self.branchLabel = branch?.label
            self.decision = branch?.decision
            self.filePath = filePath
            self.aliases = aliases
            self.category = category
        }
    }

    /// An entry can contain several model responses. A repeated tool read or
    /// a comparison must not inflate the number of answers that received a file.
    public struct Answer: Identifiable, Sendable {
        public let id: String
        public let question: String
        public let createdAt: String
        public fileprivate(set) var models: Set<ModelSlotId> = []
        public fileprivate(set) var truncated = false
    }

    public enum NextTurn: Sendable, Equatable {
        case blocked, pinned, linkedOnly, notPinned
    }

    public enum Locator: Sendable, Hashable {
        case page(Int)
        case second(Int)

        init?(_ cite: EvidenceCite, file: LibraryFileItem) {
            if file.mediaKind == .pdf, let page = cite.pageNumber, page > 0,
               page <= (file.pageCount ?? Int.max) {
                self = .page(page)
            } else if file.mediaKind == .audio, let t = cite.seekSeconds, t >= 0,
                      t <= (file.durationSeconds ?? .infinity), let second = Int(exactly: t.rounded(.down)) {
                self = .second(second)
            } else {
                return nil
            }
        }
    }

    public struct Edge: Identifiable, Sendable {
        public struct Key: Hashable, Sendable {
            public let from: ID
            public let to: ID
        }

        public let id: Key
        public fileprivate(set) var binding: ContextBinding?
        public fileprivate(set) var isAside = false
        public fileprivate(set) var isEvidence = false
        public fileprivate(set) var locators: [Locator] = []
        public fileprivate(set) var trialLabel: String?
        public fileprivate(set) var answers: [Answer] = []
        public fileprivate(set) var relations: [GraphRelation] = []
        public fileprivate(set) var changes: [GraphChange] = []
        /// Only confirmed, directed entity-to-entity relations. Source links,
        /// trial connections and unreviewed claims never appear here.
        public fileprivate(set) var arcs: [GraphArc] = []

        // History describes past delivery. Only the current binding determines
        // the standing policy. The assembler may still run out of budget.
        public var nextTurn: NextTurn? {
            guard binding != nil || !answers.isEmpty else { return nil }
            if binding?.blocked == true { return .blocked }
            if binding?.pinnedBy != nil { return .pinned }
            if binding?.linkedBy != nil { return .linkedOnly }
            return .notPinned
        }

        public func other(than id: ID) -> ID {
            self.id.from == id ? self.id.to : self.id.from
        }
    }

    // Trial overlays keep this value and the view keys them separately.
    public let snapshotID = UUID()
    public private(set) var nodes: [ID: Node] = [:]
    public private(set) var unloadedBranches: [ShionBranchKey] = []
    private var adjacency: [ID: [Edge.Key]] = [:]
    private var edges: [Edge.Key: Edge] = [:]
    // Two branches can inherit the same answer. Keep both routes but count the
    // input once, scoped to its original discussion and source.
    private struct AnswerKey: Hashable, Sendable {
        let thread: String
        let entry: String
    }
    private var answerRoutes: [ID: [AnswerKey: Int]] = [:]

    public func uniqueAnswerCount(for source: ID) -> Int { answerRoutes[source]?.count ?? 0 }

    public func isShared(_ answer: Answer, on edge: Edge) -> Bool {
        guard case .branch(let branch) = edge.id.from, edge.binding?.blocked != true else { return false }
        let key = AnswerKey(thread: branch.threadId, entry: answer.id)
        return (answerRoutes[edge.id.to]?[key] ?? 0) > 1
    }

    /// Build the projection off the UI actor. Only the graph is retained, not
    /// the potentially large transcripts or source files in the input snapshot.
    @concurrent public static func build(threads: [ThreadSummary], files: [LibraryFileItem], insights: [InsightItem],
                                         turns: [ShionBranchKey: [ShionConversationTurn]],
                                         relations: [GraphRelation] = [], maintenance: GraphMaintenance? = nil) async -> Self {
        Self(threads: threads, files: files, insights: insights, turns: turns, relations: relations, maintenance: maintenance)
    }

    public init(threads: [ThreadSummary], files: [LibraryFileItem], insights: [InsightItem],
                turns: [ShionBranchKey: [ShionConversationTurn]], relations: [GraphRelation] = [],
                maintenance: GraphMaintenance? = nil) {
        let filenameCounts = files.reduce(into: [String: Int]()) { $0[$1.filename, default: 0] += 1 }
        for file in files {
            let id = ID.file(file.fileId)
            let path = filenameCounts[file.filename] == 1 ? nil : file.relativePath
            nodes[id] = Node(id, file.filename, filePath: path)
        }
        let visibleInsights = insights.filter { $0.status != .archived }
        for insight in visibleInsights {
            let id = ID.insight(insight.insightId)
            nodes[id] = Node(id, insight.title)
        }
        let visible = threads.filter { $0.archived != true && !$0.threadId.hasPrefix("pending-") }
        // Resolve forward references only after registering all visible branches.
        for thread in visible {
            for branch in thread.branches ?? [] {
                let id = ID.discussion(thread.threadId, branch.branchId)
                nodes[id] = Node(id, thread.title, branch: branch)
                for item in branch.bindings ?? [] where item.source.kind == .memory &&
                    item.blocked != true && (item.linkedBy != nil || item.pinnedBy != nil) {
                    let memory = ID.memory(item.source.sourceId)
                    nodes[memory] = Node(memory, item.label)
                }
            }
        }
        for thread in visible {
            if let parent = thread.returnTo {
                // An aside starts on main. Switching its active fork is not a
                // change in the location from which the aside was created.
                let first = thread.branches?.count == 1 ? thread.branches?.first?.branchId : nil
                connect(.discussion(thread.threadId, first ?? "main"), .discussion(parent.threadId, parent.branchId)) {
                    $0.isAside = true
                }
            }
            for branch in thread.branches ?? [] {
                let key = ShionBranchKey(threadId: thread.threadId, branchId: branch.branchId)
                let id = ID.branch(key)
                for item in branch.bindings ?? [] {
                    guard item.blocked == true || item.linkedBy != nil || item.pinnedBy != nil else { continue }
                    guard let target = ID(item.source) else { continue }
                    connect(id, target) { $0.binding = item }
                }
                if let history = turns[key], !history.isEmpty {
                    addReceipts(history, on: key)
                } else if branch.headEntryId != "root" {
                    unloadedBranches.append(key)
                }
            }
        }
        let filesById = Dictionary(files.map { ($0.fileId, $0) }, uniquingKeysWith: { _, newer in newer })
        // Confirmed relationships form directed edges. Their provenance connects
        // each subject to its source. Pending items never become traversal paths.
        if let maintenance {
            install(maintenance, relations: relations, files: filesById)
        }
        for record in relations where maintenance == nil && record.state == .accepted && record.kind == .statement {
            guard let source = filesById[record.fileId], source.indexStatus == .indexed,
                  (source.etag ?? source.updatedAt) == record.fileRevision,
                  let from = record.subjectKey, let to = record.objectKey, from != to else { continue }
            let subject = ID.entity(from), object = ID.entity(to)
            nodes[subject] = nodes[subject] ?? Node(subject, record.subject)
            nodes[object] = nodes[object] ?? Node(object, record.object)
            connect(subject, object) {
                $0.relations.append(record)
                $0.arcs.append(GraphArc(fromKey: from, toKey: to, predicate: record.predicate, claimId: record.relationId))
            }
            connect(subject, .file(record.fileId)) { $0.relations.append(record) }
        }
        for insight in visibleInsights {
            let id = ID.insight(insight.insightId)
            if let file = insight.sourceFileId {
                connect(id, .file(file)) { $0.isEvidence = true }
            }
            for cite in insight.evidence ?? [] {
                guard let fileId = cite.fileId, let file = filesById[fileId] else { continue }
                connect(id, .file(fileId)) { edge in
                    edge.isEvidence = true
                    if let place = Locator(cite, file: file), !edge.locators.contains(place) {
                        edge.locators.append(place)
                    }
                }
            }
        }
    }

    private mutating func install(_ projected: GraphMaintenance, relations: [GraphRelation],
                                  files: [String: LibraryFileItem]) {
        let current = relations.filter { r in
            guard r.state == .accepted, r.kind == .statement, let f = files[r.fileId] else { return false }
            return f.indexStatus == .indexed && (f.etag ?? f.updatedAt) == r.fileRevision
        }
        let claims = Dictionary(current.map { ($0.relationId, $0) }, uniquingKeysWith: { first, _ in first })
        let approved = projected.changes.filter { c in
            guard c.state == .accepted, let source = ID(c.source), nodes[source] != nil else { return false }
            if case .file(let id) = source {
                guard let f = files[id], let revision = c.fileRevision else { return false }
                return f.indexStatus == .indexed && (f.etag ?? f.updatedAt) == revision
            }
            return true
        }
        let changes = Dictionary(approved.map { ($0.changeId, $0) }, uniquingKeysWith: { first, _ in first })
        guard approved.count == projected.changes.filter({ $0.state == .accepted }).count,
              projected.arcs.allSatisfy({ arc in
                  if let id = arc.changeId { return changes[id] != nil }
                  if let id = arc.claimId { return claims[id] != nil }
                  return false
              }) else { return }
        for entity in projected.entities {
            let key = ID.entity(entity.key)
            nodes[key] = Node(key, entity.label, aliases: entity.aliases, category: entity.category)
        }
        // Prefer confirmed semantic links over a path through their common document.
        for arc in projected.arcs {
            let a = ID.entity(arc.fromKey), b = ID.entity(arc.toKey)
            if let id = arc.claimId, let r = claims[id] {
                connect(a, b) { $0.relations.append(r); $0.arcs.append(arc) }
            } else if let id = arc.changeId, let c = changes[id] {
                connect(a, b) { $0.changes.append(c); $0.arcs.append(arc) }
            }
        }
        for arc in projected.arcs {
            let a = ID.entity(arc.fromKey)
            if let id = arc.claimId, let r = claims[id] {
                connect(a, .file(r.fileId)) { $0.relations.append(r) }
            } else if let id = arc.changeId, let c = changes[id], let source = ID(c.source) {
                connect(a, source) { $0.changes.append(c) }
            }
        }
        for entity in projected.entities {
            for id in entity.changeIds {
                guard let c = changes[id], let source = ID(c.source) else { continue }
                connect(.entity(entity.key), source) { edge in
                    if !edge.changes.contains(where: { $0.changeId == id }) { edge.changes.append(c) }
                }
            }
        }
    }

    private mutating func connect(_ from: ID, _ to: ID, update: (inout Edge) -> Void) {
        guard from != to, nodes[from] != nil, nodes[to] != nil else { return }
        let key = Edge.Key(from: from, to: to)
        if edges[key] == nil {
            adjacency[from, default: []].append(key)
            adjacency[to, default: []].append(key)
        }
        update(&edges[key, default: Edge(id: key)])
    }

    private mutating func addReceipts(_ turns: [ShionConversationTurn], on branch: ShionBranchKey) {
        var seen: [ID: [String: Int]] = [:]
        for turn in turns.reversed() where turn.isComplete &&
            turn.threadId == branch.threadId && turn.branchId == branch.branchId {
            for receipt in turn.contextReceipts where receipt.calls > 0 {
                guard let response = turn.responsesByModel[receipt.modelId],
                      !response.isStreaming, let entry = response.entryId, !entry.isEmpty else { continue }
                for item in receipt.items where item.chars > 0 && (item.state == .sent || item.state == .truncated) {
                    guard let target = ID(item.reference.source) else { continue }
                    let owner = ID.branch(branch)
                    if seen[target]?[entry] == nil, nodes[target] != nil, owner != target,
                       edges[.init(from: owner, to: target)]?.binding?.blocked != true {
                        let key = AnswerKey(thread: branch.threadId, entry: entry)
                        answerRoutes[target, default: [:]][key, default: 0] += 1
                    }
                    connect(.branch(branch), target) { edge in
                        let index = seen[target]?[entry] ?? edge.answers.count
                        if index == edge.answers.count {
                            seen[target, default: [:]][entry] = index
                            edge.answers.append(Answer(id: entry, question: String((turn.userPrompt ?? "").prefix(120)),
                                                       createdAt: turn.createdAt))
                        }
                        edge.answers[index].models.insert(receipt.modelId)
                        edge.answers[index].truncated = edge.answers[index].truncated || item.state == .truncated
                    }
                }
            }
        }
    }

    /// Traversal works in either direction. The edge keeps its original direction
    /// so the UI can always name the branch that owns the policy and receipts.
    public func connections(of id: ID) -> [Edge] {
        (adjacency[id] ?? []).compactMap { edges[$0] }
    }

    /// Ephemeral what-if links are scoped to a single presentation. They carry
    /// neither a context binding nor authority to open, read or write a source.
    public struct Trial: Sendable, Equatable {
        public let from: ID
        public let to: ID
        public let label: String
        fileprivate let newTitle: String?
    }

    public enum Destination: Sendable {
        case existing(ID)
        case named(String)
    }

    public func canConnect(_ from: ID, to: ID) -> Bool {
        guard from != to, nodes[from] != nil, nodes[to] != nil else { return false }
        return edges[.init(from: from, to: to)] == nil && edges[.init(from: to, to: from)] == nil
    }

    public func trial(from: ID, label: String, to destination: Destination) -> Trial? {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard nodes[from] != nil, (1...40).contains(label.count) else { return nil }
        switch destination {
        case .existing(let to):
            guard canConnect(from, to: to) else { return nil }
            return Trial(from: from, to: to, label: label, newTitle: nil)
        case .named(let name):
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...120).contains(title.count) else { return nil }
            return Trial(from: from, to: .trial(UUID()), label: label, newTitle: title)
        }
    }

    public func adding(_ trials: [Trial]) -> Self {
        var result = self
        for trial in trials where result.nodes[trial.from] != nil {
            if let title = trial.newTitle {
                result.nodes[trial.to] = Node(trial.to, title)
            }
            // Revalidate after server updates. Disconnected trial objects and
            // edges superseded by a real (possibly blocked) binding disappear.
            guard result.canConnect(trial.from, to: trial.to) else { continue }
            result.connect(trial.from, trial.to) { $0.trialLabel = trial.label }
        }
        return result
    }

    public struct Match: Sendable, Identifiable {
        public enum Reason: Sendable {
            case title, decision, question(String), evidence(Locator), trial(String), reviewed(String)
        }
        public let path: [ID]
        public let reason: Reason
        public var id: [ID] { path }
    }

    public func paths(from start: ID, matching query: String, limit: Int = 20) -> [[ID]] {
        matches(from: start, matching: query, limit: limit).map(\.path)
    }

    @concurrent public func search(from start: ID, matching query: String) async -> [Match] {
        matches(from: start, matching: query)
    }

    /// Literal search over visible objects and their incoming evidence. A wording
    /// shortcut may match a decision but must never fabricate a rationale for it.
    public func matches(from start: ID, matching query: String, limit: Int = 20) -> [Match] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?？。")))
        guard nodes[start] != nil, !term.isEmpty, limit > 0 else { return [] }
        let compact = term.filter { !$0.isWhitespace }
        let prefixes = ["为什么定为", "为什么定在", "为什么改成", "为什么改为", "为什么选择", "为什么选"]
        let decisionTerm = prefixes.first(where: { compact.hasPrefix($0) && compact.count > $0.count })
            .map { String(compact.dropFirst($0.count)) }
        // Flexible spacing helps with Chinese/Japanese dates, but removing spaces
        // in arbitrary Latin phrases both costs time and matches unrelated words.
        let flexible = compact.unicodeScalars.contains { $0.value > 127 }
        let folded = term.lowercased()
        func contains(_ value: String) -> Bool {
            if !flexible { return value.lowercased().contains(folded) }
            if value.localizedCaseInsensitiveContains(term) { return true }
            return value.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(compact)
        }
        func reason(_ node: Node, _ edge: Edge) -> Match.Reason? {
            if [node.title, node.branchLabel, node.filePath].compactMap({ $0 }).contains(where: contains)
                || node.aliases.contains(where: contains) { return .title }
            if let decision = node.decision,
               contains(decision) || decisionTerm.map({ decision.filter { !$0.isWhitespace }.contains($0) }) == true {
                return .decision
            }
            if let trial = edge.trialLabel, contains(trial) { return .trial(trial) }
            if let change = edge.changes.first(where: { contains($0.after) }) { return .reviewed(change.after) }
            if let record = edge.relations.first(where: { contains($0.predicate) }) {
                return .reviewed(record.subject + " · " + record.predicate + " · " + record.object)
            }
            for loc in edge.locators {
                switch loc {
                case .second(let second):
                    if compact == String(format: "%02ld:%02ld", second / 60, second % 60) { return .evidence(loc) }
                case .page(let page):
                    if ["p.\(page)", "p\(page)", "第\(page)页", "\(page)ページ"].contains(compact.lowercased()) {
                        return .evidence(loc)
                    }
                }
            }
            if let answer = edge.answers.first(where: { contains($0.question) }) { return .question(answer.question) }
            return nil
        }
        var parent = [start: start]
        var queue = [start]
        var matches: [Match] = []
        var cursor = 0
        while cursor < queue.count {
            if Task.isCancelled { return [] }
            let current = queue[cursor]
            cursor += 1
            for key in adjacency[current] ?? [] {
                guard let edge = edges[key], edge.binding?.blocked != true else { continue }
                let next = key.from == current ? key.to : key.from
                guard parent[next] == nil, let node = nodes[next] else { continue }
                parent[next] = current
                queue.append(next)
                if let why = reason(node, edge) {
                    var path = [next]
                    var step = next
                    while step != start, let prev = parent[step] {
                        path.append(prev)
                        step = prev
                    }
                    matches.append(Match(path: path.reversed(), reason: why))
                    if matches.count == limit { return matches }
                }
            }
        }
        return matches
    }
}
