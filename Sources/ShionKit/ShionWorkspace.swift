import Foundation
import ShionProtocol

public struct ShionReadingHighlight: Equatable, Sendable {
    public let fileId: String
    public let phrase: String
    public init(fileId: String, phrase: String) { self.fileId = fileId; self.phrase = phrase }

    /// Keep a match specific to the stated date. A generated answer can include
    /// the weekday even though the source only spells out a month and day.
    public static func searchTerms(_ phrase: String) -> [String] {
        let term = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...220).contains(term.count) else { return [] }
        var terms = [term]
        func add(_ text: String) { if !terms.contains(text) { terms.append(text) } }
        if let match = term.range(of: #"(?<!\d)(?:0?[1-9]|1[0-2])\s*月\s*(?:0?[1-9]|[12]\d|3[01])\s*日"#, options: .regularExpression) {
            let date = String(term[match])
            let numbers = date.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if numbers.count == 2 {
                add(date)
                add("\(numbers[0])月\(numbers[1])日")
                add("\(numbers[0]) 月 \(numbers[1]) 日")
            }
        }
        return terms
    }
}

extension ShionStore {
    public var readingFile: LibraryFileItem? {
        guard let id = readingFileId else { return nil }
        return libraryFiles.first { $0.fileId == id }
    }

    public func endReading() {
        readingFileId = nil; readingHighlight = nil; readerSelection = nil; quickSourceId = nil
    }

    public func readBesideConversation(_ fileId: String, location: ThreadLocation? = nil) {
        guard libraryFiles.contains(where: { $0.fileId == fileId }) else { return }
        if let location { navigate(to: location) } else { focusThread() }
        selectedLibraryFileId = fileId
        readingFileId = fileId
        readingHighlight = nil
    }

    public func beginDiscussion(about file: LibraryFileItem? = nil) {
        focusThread()
        composingNewDiscussion = true
        selectedThreadId = nil
        let draft = composerDraft(for: nil)
        if let old = pendingNewSource { draft.references.removeAll { $0.source == old } }
        pendingNewSource = nil
        endReading()
        if let file {
            readingFileId = file.fileId; selectedLibraryFileId = file.fileId
            let source = ContextSource(kind: .library, sourceId: file.fileId)
            pendingNewSource = source
            if !draft.references.contains(where: { $0.source == source }) {
                draft.references.append(ContextReference(source: source, level: .excerpt))
            }
        }
        composerFocusRequest &+= 1
    }

    public func quoteReading(_ file: LibraryFileItem, text: String, into draft: ShionComposerDraft) {
        let ref = ContextAttachment(sourceExtId: "shion.reader", pillId: file.fileId, label: file.filename,
                                    iconSymbol: "quote.opening", snapshotId: file.etag ?? file.updatedAt,
                                    untrusted: true, contentText: String(text.prefix(12000)))
        draft.references.removeAll { $0.source.kind == .library && $0.source.sourceId == file.fileId }
        for item in draft.pills where item.sourceExtId == ref.sourceExtId && item.pillId == ref.pillId { draft.togglePill(item) }
        draft.togglePill(ref)
    }

    public func useQuickSource(_ file: LibraryFileItem) {
        guard file.fileId == quickSourceId, readingFile?.fileId == file.fileId else { return }
        if let text = readerSelection?(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            quoteReading(file, text: text, into: quickDraft)
        } else if quickDraft.references.count < 12 {
            let source = ContextSource(kind: .library, sourceId: file.fileId)
            if !quickDraft.references.contains(where: { $0.source == source }) {
                quickDraft.references.append(ContextReference(source: source, level: .excerpt))
            }
        }
        quickSourceId = nil
        requestQuickAskFocus()
    }

    public func prepareQuickAsk(offerReading: Bool = false) {
        quickSourceId = offerReading && activeWorkspaceSectionId == Self.conversationSectionId ? readingFile?.fileId : nil
        // Closing the window is not a topic change. Keep unfinished work as-is, but
        // offer the previous answer as a suggestion instead of implicitly resuming it.
        guard !quickDraft.hasContent else { return }
        if let current = activeScratchThread {
            guard !isThreadStreaming(current.threadId, branchId: current.activeBranchId) else { return }
            previousQuickThreadId = current.threadId
        }
        quickTarget = nil; activeScratchThreadId = nil; startFreshQuickAsk = false
        quickDraft = ShionComposerDraft()
    }

    public func resumeQuickAsk(_ location: ThreadLocation) {
        guard let thread = threads.first(where: { $0.threadId == location.threadId }) else { return }
        navigate(to: location, quick: true)
        quickDraft.inheritModel(thread.primaryModel ?? .auto, thinking: thread.thinkingLevel)
        quickDraft.clearChoice()
        quickDraft.destination = .automatic
        requestQuickAskFocus()
    }

    public func expandQuickAsk() async throws -> String {
        guard let thread = activeScratchThread, !thread.threadId.hasPrefix("pending-"),
              !quickDraft.isSubmitting, !quickDraft.isUploading, quickDraft.routeQuestion == nil else {
            throw ShionRESTError.invalidResponse
        }
        let id = thread.threadId
        let destination = composerDraft(for: thread)
        if thread.mode == .scratch && thread.inWorkspace != true && !isDemoPreview {
            try await updateWorkspace(thread, action: .open)
        }
        quickDraft.transfer(to: destination)
        previousQuickThreadId = id
        quickDraft = ShionComposerDraft()
        activeScratchThreadId = nil; quickTarget = nil; startFreshQuickAsk = false
        endReading()
        navigate(to: thread.location)
        composerFocusRequest &+= 1
        return id
    }

    public func updateWorkspace(_ thread: ThreadSummary, action: ThreadWorkspaceEditAction,
                                text: String? = nil, selection: AnswerSelection? = nil,
                                expected: String? = nil) async throws {
        guard let rest = makeRESTClient() else { throw ShionWebSocketError.notConnected }
        let generation = endpointGeneration
        let updated = try await rest.updateWorkspace(threadId: thread.threadId, edit: ThreadWorkspaceEdit(
            branchId: thread.activeBranchId, action: action, text: text,
            selection: selection, expectedEntryId: expected
        ))
        guard generation == endpointGeneration, thread.threadId == updated.threadId else { throw CancellationError() }
        upsertThread(updated)
        if action == .retract {
            turnsByBranch[ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId)] = nil
            receiptRevision &+= 1
            if updated.archived != true { await loadThreadHistoryIfNeeded(threadId: thread.threadId, branchId: thread.activeBranchId) }
        }
    }

    public func selectAnswer(_ selection: AnswerSelection, in thread: ThreadSummary, confirm: Bool = false) {
        let draft = composerDraft(for: thread)
        draft.preview = selection
        guard !isDemoPreview else { return }
        let previous = writeQueue
        let generation = endpointGeneration
        writeQueue = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, self.endpointGeneration == generation else { return }
            do {
                try await self.updateWorkspace(thread, action: confirm ? .decide : .select, selection: selection)
                if draft.preview == selection { draft.preview = nil }
            } catch {
                if draft.preview == selection { draft.preview = nil }
                if generation == self.endpointGeneration { self.recordClientError(error) }
            }
        }
    }

    public func submitDraft(_ draft: ShionComposerDraft, thread: ThreadSummary?, quick: Bool) async throws {
        let text = draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let uploads = draft.stagedAttachments, selected = draft.references
        guard !draft.isUploading, !draft.isSubmitting, draft.routeQuestion == nil,
              !text.isEmpty || !uploads.isEmpty else { return }
        if let issue = modelIssue(in: draft) { throw issue }
        let generation = endpointGeneration
        draft.promptText = ""; draft.stagedAttachments = []; draft.references = []
        do {
            await writeQueue?.value
            guard generation == endpointGeneration else { throw CancellationError() }
            let cmp = draft.showCompareBar && draft.compareSelection.count > 1 ? draft.compareSelection : nil
            try await submitRoutedPrompt(content: text, origin: quick ? (startFreshQuickAsk ? .fresh : .quick) : .discussion,
                current: thread, primaryModel: draft.primaryModel, compareModels: cmp,
                attachments: uploads.isEmpty ? nil : uploads, contextRefs: selected.isEmpty ? nil : selected)
        } catch {
            if generation == endpointGeneration { draft.restoreAfterFailure(content: text, attachments: uploads, selected: selected) }
            throw error
        }
    }
}
