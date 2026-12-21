import Foundation
import ShionProtocol

public struct ShionReadingHighlight: Equatable, Sendable {
    public let fileId: String
    public let phrase: String
    public init(fileId: String, phrase: String) { self.fileId = fileId; self.phrase = phrase }
}

extension ShionStore {
    public var readingFile: LibraryFileItem? {
        guard let id = readingFileId else { return nil }
        return libraryFiles.first { $0.fileId == id }
    }

    public func endReading() {
        readingFileId = nil; readingHighlight = nil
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

    public func prepareQuickAsk() {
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
        quickDraft.primaryModel = thread.primaryModel ?? .auto
        quickDraft.clearChoice()
        quickDraft.destination = .automatic
        requestQuickAskFocus()
    }

    public func expandQuickAsk() async throws -> String {
        guard let thread = activeScratchThread, !thread.threadId.hasPrefix("pending-"),
              !quickDraft.resolvingRoute, !quickDraft.isUploading, quickDraft.routeQuestion == nil else {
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
        guard !draft.isUploading, !draft.resolvingRoute, draft.routeQuestion == nil,
              !text.isEmpty || !uploads.isEmpty else { return }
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
