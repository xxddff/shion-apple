import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Floating `Option+Space` Quick Ask View with Liquid Glass chrome, Slot 2 Context Pill Bar,
/// 3-model comparison toggle, 1-tap voice capture, and `Pin as Topic`.
public struct QuickAskFloatingView: View {
    public let store: ShionStore
    public var onPinnedToWorkspace: (@MainActor (String) -> Void)?
    public var onClosePanel: (@MainActor () -> Void)?
    public var onOpenSettings: (@MainActor () -> Void)?

    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isPromptFocused: Bool
    @State private var audioRecorder: ShionAudioRecorder
    @State private var sendingVoice = false

    public init(store: ShionStore, recorder: ShionAudioRecorder? = nil, onPinnedToWorkspace: (@MainActor (String) -> Void)? = nil, onClosePanel: (@MainActor () -> Void)? = nil, onOpenSettings: (@MainActor () -> Void)? = nil) {
        _audioRecorder = State(initialValue: recorder ?? ShionAudioRecorder())
        self.store = store; self.onPinnedToWorkspace = onPinnedToWorkspace; self.onClosePanel = onClosePanel; self.onOpenSettings = onOpenSettings
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public var body: some View {
        @Bindable var draft = store.quickDraft
        let turns = store.activeScratchTurns
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle.fill").font(.title3).foregroundStyle(Color.accentColor)
                if store.supportsRouting && !isSnapshot {
                    Menu {
                        Button(tr("context.auto")) { store.automaticQuickAsk() }
                        Button(tr("context.new")) { store.resetScratchThread(); draft.references = [] }
                        Divider()
                        Section(tr("context.next_target")) {
                            ForEach(store.threads.filter { !$0.threadId.hasPrefix("pending-") }, id: \.threadId) { target in
                                Button {
                                    store.navigate(to: target.location, quick: true)
                                    draft.references.removeAll()
                                    draft.primaryModel = target.primaryModel ?? .auto
                                } label: {
                                    Label(target.title, systemImage: store.quickTarget?.threadId == target.threadId ? "checkmark" : "text.bubble")
                                }
                            }
                        }
                    } label: {
                        Text(store.startFreshQuickAsk ? tr("context.new") : (store.activeScratchThread?.title ?? tr("mac.quickask.panel_title")))
                            .font(.headline).lineLimit(1)
                    }
                    .disabled(sendingVoice || draft.resolvingRoute || draft.routeQuestion != nil)
                } else {
                    Text(tr("mac.quickask.panel_title")).font(.headline)
                }
                Spacer()
                ContextChooser(store: store, thread: store.activeScratchThread, next: $draft.references)
                ShionModelPicker(selection: $draft.primaryModel, models: store.models)
                Button { draft.showCompareBar.toggle() } label: {
                    Label(draft.compareSelection.count > 1 ? ShionL10n.format("quickask.compare_count", draft.compareSelection.count, language: lang) : tr("quickask.compare"), systemImage: "rectangle.split.3x1").font(.caption.weight(.semibold))
                    #if os(iOS)
                        .labelStyle(.iconOnly)
                    #endif
                }.buttonStyle(.bordered).controlSize(.small)
                if let onClosePanel {
                    Button { onClosePanel() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        .accessibilityLabel(tr("context.done")).accessibilityIdentifier("shion.quick.close")
                }
            }

            ComposerContextPillBar(store: store, draft: draft)
            RouteChoiceView(store: store, draft: draft)
            if draft.resolvingRoute { ProgressView().controlSize(.small) }
            if let thread = store.activeScratchThread {
                DiscussionLinks(store: store, thread: thread, quick: true)
            }

            if draft.showCompareBar {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ModelSlotId.comparableCases, id: \.self) { slot in
                            let selected = draft.compareSelection.contains(slot)
                            Button { draft.compareSelection = ShionCompareModelSelection.toggle(slot, in: draft.compareSelection) } label: {
                                Text(slot.shortLabel(in: lang)).font(.caption2.weight(selected ? .bold : .regular)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill(isActive: selected)
                            }.buttonStyle(.plain)
                                .disabled(!selected && !store.models.isEmpty && !store.models.contains { $0.slotId == slot && $0.available })
                        }
                    }
                }
            }

            ForEach(draft.stagedAttachments, id: \.attachmentId) { ref in
                HStack {
                    Label(ref.filename, systemImage: "paperclip").lineLimit(1).font(.caption)
                    Button { draft.stagedAttachments.removeAll { $0.attachmentId == ref.attachmentId } } label: {
                        Image(systemName: "xmark.circle")
                    }
                }
            }
            if audioRecorder.isRecording { RecordingControls(recorder: audioRecorder) }
            if sendingVoice { ProgressView().controlSize(.small) }
            HStack(spacing: 8) {
                if isSnapshot {
                    ShionTextInput(tr("quickask.placeholder"), text: $draft.promptText)
                } else {
                    TextField(tr("quickask.placeholder"), text: $draft.promptText).textFieldStyle(.roundedBorder).focused($isPromptFocused).onSubmit { sendQuickPrompt() }
                        .accessibilityIdentifier("shion.quick.input")
                }
                Button { toggleVoiceMemo() } label: {
                    Image(systemName: audioRecorder.isRecording ? "stop.circle.fill" : "mic.fill").foregroundStyle(audioRecorder.isRecording ? .red : .primary)
                }.buttonStyle(.bordered)
                    .disabled(store.isDemoPreview || sendingVoice || audioRecorder.requestingAccess || draft.resolvingRoute || draft.routeQuestion != nil)
                    .accessibilityLabel(tr(audioRecorder.isRecording ? "audio.finish" : "threads.record_audio"))
                Button { sendQuickPrompt() } label: { Image(systemName: "arrow.up.circle.fill") }
                    .buttonStyle(.borderedProminent).disabled(sendingVoice || draft.resolvingRoute || draft.routeQuestion != nil || (draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.stagedAttachments.isEmpty))
            }

            ConversationScrollArea(turns: turns) {
                VStack(alignment: .leading, spacing: 10) {
                    if turns.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("quickask.empty_title")).font(.subheadline.weight(.semibold))
                            Text(tr("quickask.empty_desc")).font(.caption).foregroundStyle(.secondary)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 12)
                    } else {
                        ForEach(turns) { turn in
                            ConversationTurnCardView(turn: turn)
                            ContextTrail(store: store, turn: turn)
                        }
                    }
                }
            }

            HStack {
                if let scratch = store.activeScratchThread {
                    Button { store.resetScratchThread(); draft.references = [] } label: { Label(tr("quickask.new_scratch"), systemImage: "sparkles").font(.caption) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(draft.resolvingRoute)
                    Spacer()
                    Button {
                        Task {
                            do {
                                if scratch.mode == .scratch { try await store.pinThread(threadId: scratch.threadId, pinned: true, title: scratch.title) }
                                onPinnedToWorkspace?(scratch.threadId)
                            }
                            catch { store.recordClientError(error) }
                        }
                    } label: { Label(tr(scratch.mode == .pinned ? "context.open_thread" : "quickask.pin_as_topic"), systemImage: scratch.mode == .pinned ? "arrow.up.right.square" : "pin.fill").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                } else {
                    Spacer()
                    if store.supportsRouting && !store.startFreshQuickAsk {
                        Button(tr("context.new")) { store.resetScratchThread(); draft.references = [] }
                            .buttonStyle(.bordered).controlSize(.small).disabled(draft.resolvingRoute)
                    }
                    if !store.isConfigured, !store.isDemoPreview, let onOpenSettings {
                        Button(tr("workspace.toolbar.settings")) { onOpenSettings() }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isSnapshot ? ShionTheme.windowBackground(for: colorScheme) : Color.clear)
        .task(id: store.activeScratchThread.map { "\($0.threadId)::\($0.activeBranchId)" } ?? "none") {
            guard !isSnapshot, let scratch = store.activeScratchThread else { return }
            await store.loadThreadHistoryIfNeeded(threadId: scratch.threadId, branchId: scratch.activeBranchId)
        }
        .onAppear { guard !isSnapshot else { return }; isPromptFocused = true }
        .onDisappear { audioRecorder.pauseForReview() }
        .onChange(of: store.endpointGeneration) { _, _ in audioRecorder.discard() }
        .onChange(of: store.quickAskFocusTrigger) { _, _ in guard !isSnapshot else { return }; isPromptFocused = true }
    }

    private func sendQuickPrompt() {
        let draft = store.quickDraft
        let generation = store.endpointGeneration
        let content = draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty || !draft.stagedAttachments.isEmpty, !sendingVoice, !draft.resolvingRoute, draft.routeQuestion == nil else { return }
        let refs = draft.references
        let files = draft.stagedAttachments
        draft.stagedAttachments = []
        let model = draft.primaryModel
        draft.promptText = ""
        draft.references = []
        let compare = draft.compareSelection.count > 1 ? draft.compareSelection : nil
        Task {
            do {
                guard generation == store.endpointGeneration else { return }
                try await store.submitRoutedPrompt(content: content, origin: store.startFreshQuickAsk ? .fresh : .quick,
                    current: store.activeScratchThread, primaryModel: model, compareModels: compare,
                    attachments: files.isEmpty ? nil : files, contextRefs: refs.isEmpty ? nil : refs)
            } catch {
                guard generation == store.endpointGeneration else { return }
                draft.restoreAfterFailure(content: content, attachments: files, selected: refs)
                store.recordClientError(error)
            }
        }
    }

    private func toggleVoiceMemo() {
        let draft = store.quickDraft
        if audioRecorder.isRecording {
            guard let url = audioRecorder.stopRecording() else { return }
            let generation = store.endpointGeneration
            let current = store.activeScratchThread
            let origin: ContextRouteRequestOrigin = store.startFreshQuickAsk ? .fresh : .quick
            let selected = draft.primaryModel
            let comparison = draft.compareSelection.count > 1 ? draft.compareSelection : nil
            let content = draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
            let refs = draft.references
            sendingVoice = true
            Task {
                defer { sendingVoice = false }
                do {
                    guard generation == store.endpointGeneration else { return }
                    let ref = try await store.uploadAttachment(fileURL: url, sourceHint: .voiceMemo)
                    try? FileManager.default.removeItem(at: url)
                    guard generation == store.endpointGeneration else { return }
                    try await store.submitRoutedPrompt(content: content.isEmpty ? tr("quickask.voice_prompt") : content,
                        origin: origin, current: current, primaryModel: selected, compareModels: comparison,
                        attachments: draft.stagedAttachments + [ref], contextRefs: refs.isEmpty ? nil : refs)
                    if draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines) == content { draft.promptText = "" }
                    if draft.references == refs { draft.references = [] }
                    draft.stagedAttachments = []
                } catch { if generation == store.endpointGeneration { store.recordClientError(error) } }
            }
        } else {
            Task {
                do { try await audioRecorder.startRecording() }
                catch is CancellationError {} catch { store.recordClientError(error) }
            }
        }
    }
}
