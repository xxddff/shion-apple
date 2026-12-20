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
    @State private var promptText = ""
    @State private var references: [ContextReference] = []
    @State private var primaryModel: ModelSlotId = .auto
    @State private var showCompare = false
    @State private var compareModels: [ModelSlotId] = []
    @State private var audioRecorder = ShionAudioRecorder()

    public init(store: ShionStore, onPinnedToWorkspace: (@MainActor (String) -> Void)? = nil, onClosePanel: (@MainActor () -> Void)? = nil, onOpenSettings: (@MainActor () -> Void)? = nil) {
        self.store = store; self.onPinnedToWorkspace = onPinnedToWorkspace; self.onClosePanel = onClosePanel; self.onOpenSettings = onOpenSettings
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public var body: some View {
        let turns = store.activeScratchTurns
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle.fill").font(.title3).foregroundStyle(Color.accentColor)
                if store.supportsRouting && !isSnapshot {
                    Menu {
                        Button(tr("context.auto")) { store.automaticQuickAsk() }
                        Button(tr("context.new")) { store.resetScratchThread(); references = [] }
                        Divider()
                        Section(tr("context.next_target")) {
                            ForEach(store.threads.filter { !$0.threadId.hasPrefix("pending-") }, id: \.threadId) { target in
                                Button {
                                    store.navigate(to: target.location, quick: true)
                                    references.removeAll()
                                    primaryModel = target.primaryModel ?? .auto
                                } label: {
                                    Label(target.title, systemImage: store.quickTarget?.threadId == target.threadId ? "checkmark" : "text.bubble")
                                }
                            }
                        }
                    } label: {
                        Text(store.startFreshQuickAsk ? tr("context.new") : (store.activeScratchThread?.title ?? tr("mac.quickask.panel_title")))
                            .font(.headline).lineLimit(1)
                    }
                    .disabled(store.resolvingRoute || store.routeQuestion != nil)
                } else {
                    Text(tr("mac.quickask.panel_title")).font(.headline)
                }
                Spacer()
                ContextChooser(store: store, thread: store.activeScratchThread, next: $references)
                ShionModelPicker(selection: $primaryModel, models: store.models)
                Button { showCompare.toggle() } label: {
                    Label(compareModels.count > 1 ? ShionL10n.format("quickask.compare_count", compareModels.count, language: lang) : tr("quickask.compare"), systemImage: "rectangle.split.3x1").font(.caption.weight(.semibold))
                    #if os(iOS)
                        .labelStyle(.iconOnly)
                    #endif
                }.buttonStyle(.bordered).controlSize(.small)
                if let onClosePanel {
                    Button { onClosePanel() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        .accessibilityLabel(tr("context.done")).accessibilityIdentifier("shion.quick.close")
                }
            }

            ComposerContextPillBar(store: store)
            RouteChoiceView(store: store, quick: true)
            if store.resolvingRoute { ProgressView().controlSize(.small) }
            if let thread = store.activeScratchThread {
                DiscussionLinks(store: store, thread: thread, quick: true)
            }

            if showCompare {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ModelSlotId.comparableCases, id: \.self) { slot in
                            let selected = compareModels.contains(slot)
                            Button { compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels) } label: {
                                Text(slot.shortLabel(in: lang)).font(.caption2.weight(selected ? .bold : .regular)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill(isActive: selected)
                            }.buttonStyle(.plain)
                                .disabled(!selected && !store.models.isEmpty && !store.models.contains { $0.slotId == slot && $0.available })
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if isSnapshot {
                    ShionTextInput(tr("quickask.placeholder"), text: $promptText)
                } else {
                    TextField(tr("quickask.placeholder"), text: $promptText).textFieldStyle(.roundedBorder).focused($isPromptFocused).onSubmit { sendQuickPrompt() }
                        .accessibilityIdentifier("shion.quick.input")
                }
                Button { toggleVoiceMemo() } label: {
                    Image(systemName: audioRecorder.isRecording ? "stop.circle.fill" : "mic.fill").foregroundStyle(audioRecorder.isRecording ? .red : .primary)
                }.buttonStyle(.bordered)
                Button { sendQuickPrompt() } label: { Image(systemName: "arrow.up.circle.fill") }
                    .buttonStyle(.borderedProminent).disabled(store.resolvingRoute || store.routeQuestion != nil || promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ShionScrollArea {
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
                    Button { store.resetScratchThread(); references = [] } label: { Label(tr("quickask.new_scratch"), systemImage: "sparkles").font(.caption) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(store.resolvingRoute)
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
                        Button(tr("context.new")) { store.resetScratchThread(); references = [] }
                            .buttonStyle(.bordered).controlSize(.small).disabled(store.resolvingRoute)
                    }
                    if !store.isConfigured, let onOpenSettings {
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
        .onChange(of: store.quickAskFocusTrigger) { _, _ in guard !isSnapshot else { return }; isPromptFocused = true }
    }

    private func sendQuickPrompt() {
        let content = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, !store.resolvingRoute, store.routeQuestion == nil else { return }
        let refs = references
        promptText = ""
        references = []
        let compare = compareModels.count > 1 ? compareModels : nil
        Task {
            do {
                try await store.submitRoutedPrompt(content: content, origin: store.startFreshQuickAsk ? .fresh : .quick,
                    current: store.activeScratchThread, primaryModel: primaryModel, compareModels: compare,
                    contextRefs: refs.isEmpty ? nil : refs)
            } catch {
                if promptText.isEmpty { promptText = content; references = refs }
                store.recordClientError(error)
            }
        }
    }

    private func toggleVoiceMemo() {
        if audioRecorder.isRecording {
            guard let url = audioRecorder.stopRecording() else { return }
            Task {
                do {
                    let ref = try await store.uploadAttachment(fileURL: url, sourceHint: .voiceMemo)
                    try await store.sendQuickAsk(prompt: ref.filename, primaryModel: primaryModel, attachments: [ref])
                } catch { store.recordClientError(error) }
            }
        } else {
            do { try audioRecorder.startRecording() } catch { store.recordClientError(error) }
        }
    }
}
