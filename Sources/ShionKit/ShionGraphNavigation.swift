import ShionProtocol

extension ShionStore {
    public func objectGraph() async -> ShionObjectGraph {
        await ShionObjectGraph.build(threads: threads, files: libraryFiles, insights: insights,
                                     turns: turnsByBranch, relations: graphRelations?.records ?? [],
                                     maintenance: graphRelations?.maintenance)
    }

    /// Validate both endpoints and the exact locator again before navigating.
    /// The graph never opens an external deep link or guesses from a filename.
    @discardableResult
    public func openGraphEvidence(_ edge: ShionObjectGraph.Edge.Key, at place: ShionObjectGraph.Locator) -> Bool {
        guard case .insight(let id) = edge.from, case .file(let fileId) = edge.to,
              let file = libraryFiles.first(where: { $0.fileId == fileId }),
              let insight = insights.first(where: { $0.insightId == id && $0.status != .archived }),
              insight.evidence?.contains(where: {
                  $0.fileId == fileId && ShionObjectGraph.Locator($0, file: file) == place
              }) == true else { return false }
        switch place {
        case .page(let page):
            activeCitationTarget = ShionCitationTarget(fileId: fileId, label: file.filename, pageNumber: page)
        case .second(let second):
            activeCitationTarget = ShionCitationTarget(fileId: fileId, label: file.filename, seekSeconds: Double(second))
        }
        focusLibrary(fileId)
        graphRoot = nil
        return true
    }

    /// Only an explicit open action leaves the graph. Exploring and searching
    /// never set a draft destination or attach the object to a future prompt.
    @discardableResult
    public func openGraphObject(_ id: ShionObjectGraph.ID, entryId: String? = nil,
                                beside fileId: String? = nil) -> Bool {
        switch id {
        case .file(let id):
            guard libraryFiles.contains(where: { $0.fileId == id }) else { return false }
            activeCitationTarget = nil
            focusLibrary(id)
        case .insight(let id):
            guard insights.contains(where: { $0.insightId == id && $0.status != .archived }) else { return false }
            focusInsights(id)
        case .memory, .trial, .entity:
            return false
        case .branch(let key):
            guard let thread = threads.first(where: { $0.threadId == key.threadId }),
                  let branch = thread.branches?.first(where: { $0.branchId == key.branchId }) else { return false }
            if let entryId {
                guard turnsByBranch[key]?.contains(where: { turn in
                    turn.isComplete && turn.responsesByModel.values.contains { $0.entryId == entryId }
                }) == true else { return false }
            }
            let location = ThreadLocation(threadId: key.threadId, branchId: key.branchId, entryId: entryId)
            if let fileId, libraryFiles.contains(where: { $0.fileId == fileId }),
               branch.bindings?.contains(where: {
                   $0.source.kind == .library && $0.source.sourceId == fileId && $0.blocked == true
               }) != true {
                readBesideConversation(fileId, location: location)
            } else {
                endReading()
                navigate(to: location)
            }
            graphAnswerTarget = entryId == nil ? nil : location
        }
        graphRoot = nil
        return true
    }
}
