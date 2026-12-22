import Foundation
import ShionProtocol

extension ShionRESTClient {
    private func relationURL(_ branch: ShionBranchKey?, id: String? = nil, write: Bool = false,
                             change: Bool = false) throws -> URL {
        var url = config.baseURL.appendingPathComponent(change ? "api/v1/graph/changes" : "api/v1/graph/relations")
        if let id {
            guard id.count == 64, id.allSatisfy(\.isHexDigit) else { throw ShionRESTError.invalidResponse }
            url.appendPathComponent(id)
        }
        if write { url.appendPathComponent("review") }
        if let branch {
            url.append(queryItems: [URLQueryItem(name: "thread_id", value: branch.threadId),
                                    URLQueryItem(name: "branch_id", value: branch.branchId)])
        }
        return url
    }

    public func graphRelations(in branch: ShionBranchKey?) async throws -> GraphRelationSnapshot {
        try await request(GraphRelationSnapshot.self, url: relationURL(branch))
    }

    public func graphChange(_ id: String, in branch: ShionBranchKey?) async throws -> GraphChangeDetail {
        try await request(GraphChangeDetail.self, url: relationURL(branch, id: id, change: true))
    }

    public func decideGraphChange(_ id: String, in branch: ShionBranchKey?,
                                  decision: GraphChangeReview) async throws -> GraphRelationSnapshot {
        try await request(GraphRelationSnapshot.self, url: relationURL(branch, id: id, write: true, change: true),
                          method: "POST", body: decision)
    }

    public func graphDetail(_ id: String, in branch: ShionBranchKey?) async throws -> GraphRelationDetail {
        try await request(GraphRelationDetail.self, url: relationURL(branch, id: id))
    }

    public func reviewRelation(_ id: String, in branch: ShionBranchKey?, update: GraphRelationReview) async throws -> GraphRelationDetail {
        try await request(GraphRelationDetail.self, url: relationURL(branch, id: id, write: true), method: "POST", body: update)
    }
}

/// A change of endpoint, root, source versions or exclusions invalidates cached claims
/// and any in-flight response. No quote is retained in the workspace or bootstrap.
public struct ShionRelationScope: Sendable, Equatable {
    let generation: UInt64
    let root: ShionObjectGraph.ID?
    let branch: ShionBranchKey?
    let revisions: [String: String]
    let discussions: [ShionBranchKey: String]
    let enabled: Bool

    public func contains(_ record: GraphRelation) -> Bool {
        revisions[record.fileId] == record.fileRevision
    }

    public func contains(_ change: GraphChange) -> Bool {
        let origin = change.origin
        guard discussions[.init(threadId: origin.threadId, branchId: origin.branchId)] != nil,
              origin.entryId?.isEmpty == false else { return false }
        switch change.source.kind {
        case .library:
            guard let revision = change.fileRevision else { return false }
            return revisions[change.source.sourceId] == revision
        case .thread:
            return origin.threadId == change.source.sourceId && origin.branchId == change.source.branchId
        default: return false
        }
    }
}

extension ShionStore {
    public var relationScope: ShionRelationScope {
        let branch: ShionBranchKey?
        if case .branch(let key) = graphRoot {
            branch = key
        } else if let selected = selectedThread, selected.activeBranch != nil, !selected.threadId.hasPrefix("pending-") {
            branch = ShionBranchKey(threadId: selected.threadId, branchId: selected.activeBranchId)
        } else {
            branch = nil
        }
        let restrictions = branch.map { bindings(threadId: $0.threadId, branchId: $0.branchId) } ?? []
        let blocked = Set(restrictions.compactMap { binding in
            binding.blocked == true && binding.source.kind == .library ? binding.source.sourceId : nil
        })
        let visible = libraryFiles.filter { $0.indexStatus == .indexed && !blocked.contains($0.fileId) }
        let revisions = Dictionary(visible.map { ($0.fileId, $0.etag ?? $0.updatedAt) }, uniquingKeysWith: { _, v in v })
        let hidden = Set(restrictions.compactMap { binding -> ShionBranchKey? in
            guard binding.blocked == true, binding.source.kind == .thread, let id = binding.source.branchId else { return nil }
            return .init(threadId: binding.source.sourceId, branchId: id)
        })
        var discussions: [ShionBranchKey: String] = [:]
        for thread in threads {
            for item in thread.branches ?? [] {
                let key = ShionBranchKey(threadId: thread.threadId, branchId: item.branchId)
                if !hidden.contains(key) { discussions[key] = item.headEntryId }
            }
        }
        return ShionRelationScope(generation: endpointGeneration, root: graphRoot, branch: branch, revisions: revisions,
                                  discussions: discussions,
                                  enabled: relationReviewEnabled && graphRoot != nil && isConfigured && !isDemoPreview)
    }

    public var graphRelations: GraphRelationSnapshot? {
        guard let loadedRelationScope, loadedRelationScope == relationScope else { return nil }
        return relationSnapshot
    }

    internal func resetRelationReview() {
        relationSnapshot = nil
        loadedRelationScope = nil
        relationRequest = nil
        relationError = nil
    }

    private func installGraphSnapshot(_ response: GraphRelationSnapshot, in scope: ShionRelationScope) throws {
        let filtered = response.records.filter(scope.contains)
        guard Set(filtered.map(\.relationId)).count == filtered.count else { throw ShionRESTError.invalidResponse }
        let maintenance = response.maintenance
        if let m = maintenance {
            guard Set(m.changes.map(\.changeId)).count == m.changes.count,
                  Set(m.entities.map(\.key)).count == m.entities.count else { throw ShionRESTError.invalidResponse }
            // Never install a partially authorized merge. A stale local library
            // or an archived discussion requires a fresh bootstrap first.
            if m.changes.contains(where: { !scope.contains($0) }) || filtered.count != response.records.count {
                relationSnapshot = nil
                loadedRelationScope = nil
                relationError = "graph.change.scopeChanged"
                return
            } else { relationError = nil }
        } else { relationError = nil }
        relationSnapshot = GraphRelationSnapshot(today: response.today, maintenance: maintenance, records: filtered,
            processing: response.processing?.filter { scope.revisions[$0] != nil },
            failed: response.failed?.filter { scope.revisions[$0] != nil })
        loadedRelationScope = scope
    }

    public func reloadGraphRelations() async {
        let scope = relationScope
        guard scope.enabled, let rest = makeRESTClient() else { resetRelationReview(); return }
        let requestID = UUID()
        relationRequest = requestID
        defer { if relationRequest == requestID { relationRequest = nil } }
        do {
            let response = try await rest.graphRelations(in: scope.branch)
            guard !Task.isCancelled, relationRequest == requestID, relationScope == scope else { return }
            try installGraphSnapshot(response, in: scope)
        } catch {
            guard !Task.isCancelled, relationRequest == requestID, relationScope == scope else { return }
            resetRelationReview()
            relationError = "graph.review.unavailable"
        }
    }

    public func inspectGraphChange(_ id: String) async throws -> GraphChangeDetail {
        let scope = relationScope
        guard scope.enabled, let rest = makeRESTClient(),
              graphRelations?.maintenance?.changes.contains(where: { $0.changeId == id }) == true
        else { throw ShionRESTError.invalidResponse }
        let detail = try await rest.graphChange(id, in: scope.branch)
        guard scope == relationScope, detail.change.changeId == id, scope.contains(detail.change),
              !detail.quote.isEmpty, !detail.reason.isEmpty else { throw CancellationError() }
        return detail
    }

    public func decideGraphChange(_ change: GraphChange, action: GraphChangeDecision) async throws {
        let scope = relationScope
        guard scope.enabled, scope.contains(change), let rest = makeRESTClient(),
              action != .approve || change.state == .pending && change.requires.isEmpty else {
            throw ShionRESTError.invalidResponse
        }
        do {
            let result = try await rest.decideGraphChange(change.changeId, in: scope.branch,
                decision: GraphChangeReview(action: action, expectedRevision: change.revision))
            guard scope == relationScope else { throw CancellationError() }
            relationRequest = nil
            try installGraphSnapshot(result, in: scope)
        } catch {
            if relationScope == scope { await reloadGraphRelations() }
            throw error
        }
    }

    public func inspectRelation(_ id: String) async throws -> GraphRelationDetail {
        let scope = relationScope
        guard scope.enabled, let rest = makeRESTClient(), graphRelations?.records.contains(where: { $0.relationId == id }) == true
        else { throw ShionRESTError.invalidResponse }
        let result = try await rest.graphDetail(id, in: scope.branch)
        guard scope == relationScope, result.record.relationId == id, scope.contains(result.record) else { throw CancellationError() }
        return result
    }

    @discardableResult
    public func submitRelation(_ record: GraphRelation, update: GraphRelationReview) async throws -> GraphRelationDetail {
        let scope = relationScope
        guard scope.enabled, scope.contains(record), let rest = makeRESTClient(),
              update.expectedRevision == record.revision else { throw ShionRESTError.invalidResponse }
        do {
            let response = try await rest.reviewRelation(record.relationId, in: scope.branch, update: update)
            guard relationScope == scope, response.record.relationId == record.relationId,
                  scope.contains(response.record) else { throw CancellationError() }
            // A replacement may have closed a second interval. Keep the current
            // same-scope snapshot until its replacement arrives so an unrelated
            // edit does not transiently remove the entity the user is browsing.
            await reloadGraphRelations()
            return response
        } catch {
            if relationScope == scope { await reloadGraphRelations() }
            throw error
        }
    }
}

extension GraphMaintenance {
    /// Keep a file's original claim and quote intact when an endpoint has been
    /// merged or renamed. Resolve the current labels only from the same visible
    /// snapshot, and link to the affected entities' approved identity changes.
    public func redirectedClaim(_ record: GraphRelation) -> (summary: String, changes: [GraphChange])? {
        guard record.state == .accepted, let arc = arcs.first(where: { $0.claimId == record.relationId }),
              let from = entities.first(where: { $0.key == arc.fromKey }),
              let to = entities.first(where: { $0.key == arc.toKey }) else { return nil }
        let changedSource = record.subjectKey != from.key || record.subject != from.label
        let changedTarget = record.objectKey != to.key || record.object != to.label
        guard changedSource || changedTarget else { return nil }
        let ids = Set((changedSource ? from.changeIds : []) + (changedTarget ? to.changeIds : []))
        let related = changes.filter {
            $0.state == .accepted && ids.contains($0.changeId) && ($0.action == .merge || $0.action == .correct)
        }
        return ([from.label, arc.predicate, to.label].joined(separator: "  →  "), related)
    }
}

/// Explicit, reviewable choices for homonyms. An empty key means “create a
/// distinct object”; nil means the reviewer has not resolved a choice yet.
public struct ShionRelationDraft: Sendable {
    public let record: GraphRelation
    public var subject: String
    public var object: String
    public var predicate: String
    public var subjectKey: String?
    public var objectKey: String?
    public var date: String
    public var note = ""
    public var replacing = false
    public var editing = false
    public let candidates: [GraphRelation]

    public static let predicates = ["后测间隔", "负责", "属于", "修订自"]

    public init(record: GraphRelation, snapshot: GraphRelationSnapshot) {
        self.record = record
        subject = record.subject
        object = record.object
        predicate = record.predicate
        date = record.effectiveOn ?? snapshot.today
        candidates = snapshot.records.filter { $0.state == .accepted || $0.state == .planned }
        subjectKey = record.subjectKey
        objectKey = record.objectKey
    }

    public struct Identity: Identifiable, Sendable {
        public let id: String
        public let file: String
        public let label: String
        public let line: Int
    }

    public func identities(for name: String) -> [Identity] {
        let term = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var items: [Identity] = []
        for r in candidates {
            let pair = [(r.subject, r.subjectKey), (r.object, r.objectKey)]
            for (label, key) in pair where label == term {
                guard let key, seen.insert(key).inserted else { continue }
                items.append(Identity(id: key, file: r.fileId, label: r.subject + " · " + r.predicate + " · " + r.object,
                                      line: r.line))
            }
        }
        return items
    }

    public var predecessor: GraphRelation? {
        guard record.state == .pending, predicate == "后测间隔", let subjectKey, !subjectKey.isEmpty else { return nil }
        return candidates.first { $0.subjectKey == subjectKey && $0.predicate == predicate && $0.endsBefore == nil }
    }

    public var validationKey: String? {
        guard record.state == .pending || editing && [.accepted, .planned].contains(record.state),
              record.endsBefore == nil else { return "graph.review.locked" }
        let a = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = object.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !b.isEmpty, a.utf16.count <= 96, b.utf16.count <= 96, Self.predicates.contains(predicate)
        else { return "graph.review.fields" }
        if record.kind == .proposal {
            guard editing && record.state == .pending else { return "graph.review.locked" }
            if a == record.subject && b == record.object && predicate == record.predicate { return "graph.review.changeRequired" }
            if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.utf16.count > 280 {
                return "graph.review.noteRequired"
            }
            return nil
        }
        for (name, key) in [(a, subjectKey), (b, objectKey)] {
            let options = identities(for: name)
            if let key {
                if !key.isEmpty && !options.contains(where: { $0.id == key }) { return "graph.review.identity" }
            } else if !options.isEmpty { return "graph.review.identity" }
        }
        if let left = subjectKey, let right = objectKey, !left.isEmpty, !right.isEmpty,
           left == right || left.split(separator: ":").first != right.split(separator: ":").first {
            return "graph.review.incompatible"
        }
        if let previous = predecessor {
            guard replacing else { return "graph.review.confirmReplace" }
            if let since = previous.effectiveOn, date <= since { return "graph.review.later" }
        }
        if editing {
            if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.utf16.count > 280 {
                return "graph.review.noteRequired"
            }
            if a == record.subject && b == record.object && predicate == record.predicate &&
                (subjectKey ?? "") == (record.subjectKey ?? "") && (objectKey ?? "") == (record.objectKey ?? "") {
                return "graph.review.changeRequired"
            }
        } else if a != record.subject || b != record.object || predicate != record.predicate {
            return "graph.review.fields"
        }
        return nil
    }

    public var update: GraphRelationReview? {
        guard validationKey == nil else { return nil }
        if record.kind == .proposal {
            return GraphRelationReview(action: .amend, expectedRevision: record.revision,
                subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), predicate: predicate,
                object: object.trimmingCharacters(in: .whitespacesAndNewlines),
                note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return GraphRelationReview(action: editing ? .correct : .confirm, expectedRevision: record.revision,
            subject: editing ? subject.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            predicate: editing ? predicate : nil, object: editing ? object.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            subjectKey: subjectKey?.isEmpty == false ? subjectKey : nil,
            objectKey: objectKey?.isEmpty == false ? objectKey : nil,
            effectiveOn: date, replacesId: predecessor?.relationId, replacesRevision: predecessor?.revision,
            note: editing ? note.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
    }
}
