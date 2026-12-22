import Foundation
import SwiftUI
import ShionKit
import ShionProtocol

public struct QuickAskFloatingView: View {
    public let store: ShionStore
    private let onExpand: (@MainActor (String) -> Void)?
    private let onClosePanel: (@MainActor () -> Void)?
    private let onOpenSettings: (@MainActor () -> Void)?
    private let onHeight: (@MainActor (CGFloat) -> Void)?
    @State private var dictation: ShionDictation
    @State private var expanding = false
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var snapshot
    @Environment(\.colorScheme) private var scheme
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var draft: ShionComposerDraft { store.quickDraft }
    private var thread: ThreadSummary? { store.activeScratchThread }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public init(store: ShionStore, dictation: ShionDictation? = nil,
                onExpand: (@MainActor (String) -> Void)? = nil,
                onClosePanel: (@MainActor () -> Void)? = nil,
                onOpenSettings: (@MainActor () -> Void)? = nil,
                onHeight: (@MainActor (CGFloat) -> Void)? = nil) {
        self.store = store
        _dictation = State(initialValue: dictation ?? ShionDictation())
        self.onExpand = onExpand; self.onClosePanel = onClosePanel; self.onOpenSettings = onOpenSettings
        self.onHeight = onHeight
    }

    private var lastQuestion: ThreadSummary? {
        guard let id = store.previousQuickThreadId, !store.startFreshQuickAsk else { return nil }
        return store.threads.first { $0.threadId == id && !$0.threadId.hasPrefix("pending-") }
    }

    #if os(macOS)
    @State private var measuredAnswerHeight: CGFloat?

    // Text estimates are only needed before the first layout or in an
    // offscreen snapshot. A short text alternative can represent a tall chart.
    private var answerHeight: CGFloat {
        if let measuredAnswerHeight, !snapshot { return measuredAnswerHeight }
        let turns = store.activeScratchTurns
        guard let last = turns.last else { return 92 }
        let length = last.orderedResponses.reduce(last.userPrompt?.count ?? 0) { $0 + $1.text.count }
        let extra = min(2, last.orderedResponses.reduce(0) { $0 + $1.uiBlocks.count }) * 220
        return min(412, CGFloat(118 + extra + (length / 36) * 23 + (turns.count > 1 ? 44 : 0)))
    }
    #endif

    public var body: some View {
        VStack(spacing: 0) {
            if let thread, draft.routeQuestion == nil {
                header(thread)
                ReturnToDiscussion(store: store, thread: thread, quick: true)
                #if os(macOS)
                ConversationLog(store: store, thread: thread, quick: true, onContentHeight: { height in
                    // Leave room for ConversationScrollArea's bottom marker.
                    guard height.isFinite, height > 0 else { return }
                    measuredAnswerHeight = min(528, max(92, height + 1))
                })
                    .id(thread.threadId + "/" + thread.activeBranchId)
                    .frame(height: answerHeight)
                #else
                ConversationLog(store: store, thread: thread, quick: true)
                    .id(thread.threadId + "/" + thread.activeBranchId)
                    .frame(minHeight: 128)
                #endif
                Divider()
            }
            if let error = store.lastError {
                HStack {
                    Text(error.message).font(.caption).lineLimit(3).textSelection(.enabled)
                    Spacer()
                    DeskIcon(tr("workspace.dismiss"), "xmark") { store.dismissError() }
                }.padding(.horizontal, 18).padding(.top, 8)
            }
            MessageComposer(store: store, thread: thread, draft: draft, dictation: dictation,
                            quick: true, onClose: onClosePanel)
                .padding(.horizontal, 16).padding(.vertical, thread == nil ? 16 : 11)
                .background(thread == nil ? p.paper : p.field)
                .disabled(expanding)
            if thread == nil && draft.routeQuestion == nil {
                if let file = store.readingFile, store.quickSourceId == file.fileId,
                   draft.references.isEmpty && draft.pills.isEmpty && !dictation.isActive {
                    Button { store.useQuickSource(file) } label: {
                        Label(tr("desk.reference") + " · " + file.filename, systemImage: "quote.opening").lineLimit(1)
                    }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(p.ink)
                        .padding(.horizontal, 21).padding(.bottom, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("shion.quick.useReading")
                } else if let lastQuestion, draft.promptText.isEmpty && !dictation.isActive {
                    Button { store.resumeQuickAsk(lastQuestion.location) } label: {
                        Label(ShionL10n.format("quickask.resume", lastQuestion.title, language: lang),
                              systemImage: "clock.arrow.circlepath").lineLimit(1)
                    }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .padding(.horizontal, 21).padding(.bottom, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !store.isConfigured && !store.isDemoPreview, let onOpenSettings {
                    Button(tr("workspace.toolbar.settings"), action: onOpenSettings).padding(.bottom, 14)
                }
            }
        }
        .background(p.paper).tint(p.ink)
        #if os(macOS)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if !snapshot { onHeight?(height) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(p.paper).ignoresSafeArea()
        #else
        .presentationDetents(thread == nil ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        #endif
        .onDisappear { dictation.cancel() }
        .onChange(of: thread?.threadId) { _, _ in dictation.stop() }
        .task(id: thread?.location.threadId.appending(thread?.activeBranchId ?? "")) {
            guard !snapshot, let thread else { return }
            await store.loadThreadHistoryIfNeeded(threadId: thread.threadId, branchId: thread.activeBranchId)
        }
    }

    private func header(_ thread: ThreadSummary) -> some View {
        HStack(spacing: 8) {
            ShionMark(size: 24)
            if snapshot { Text(thread.title).lineLimit(1).foregroundStyle(.secondary) }
            else {
            Menu {
                Button(tr("context.auto")) { store.automaticQuickAsk() }
                Button(tr("quickask.independent")) { store.resetScratchThread() }
                Divider()
                ForEach(store.threads.filter { !$0.threadId.hasPrefix("pending-") }.prefix(24), id: \.threadId) { t in
                    Button(t.title) { store.resumeQuickAsk(t.location) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(thread.title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }.frame(maxWidth: 220, alignment: .leading)
            }
            .buttonStyle(.plain).menuIndicator(.hidden)
            .foregroundStyle(.secondary).font(.system(size: 13))
            }
            Spacer(minLength: 0)
            if let onExpand {
                Button {
                    expanding = true
                    Task {
                        defer { expanding = false }
                        do { onExpand(try await store.expandQuickAsk()) }
                        catch { store.recordClientError(error) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(tr("quickask.expand"))
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption2)
                    }.font(.system(size: 13, weight: .medium)).foregroundStyle(p.ink)
                }.buttonStyle(WorkspaceButtonStyle(inset: 4)).fixedSize()
                    .disabled(expanding || draft.isSubmitting || dictation.isActive || draft.isUploading || thread.threadId.hasPrefix("pending-"))
                    .accessibilityIdentifier("shion.quick.expand")
            }
            if let onClosePanel { DeskIcon(tr("quickask.close"), "xmark", action: onClosePanel).accessibilityIdentifier("shion.quick.close") }
        }.padding(.leading, 17).padding(.trailing, 11).padding(.vertical, 8)
    }
}
