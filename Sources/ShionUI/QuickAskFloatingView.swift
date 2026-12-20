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
                Text(tr("mac.quickask.panel_title")).font(.headline)
                Spacer()
                ShionModelPicker(selection: $primaryModel)
                Button { showCompare.toggle() } label: {
                    Text(compareModels.count > 1 ? ShionL10n.format("quickask.compare_count", compareModels.count, language: lang) : tr("quickask.compare")).font(.caption.weight(.semibold))
                }.buttonStyle(.bordered).controlSize(.small)
                if let onClosePanel {
                    Button { onClosePanel() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }

            ComposerContextPillBar(store: store)

            if showCompare {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ModelSlotId.comparableCases, id: \.self) { slot in
                            let selected = compareModels.contains(slot)
                            Button { compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels) } label: {
                                Text(slot.shortLabel(in: lang)).font(.caption2.weight(selected ? .bold : .regular)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill(isActive: selected)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if isSnapshot {
                    ShionTextInput(tr("quickask.placeholder"), text: $promptText)
                } else {
                    TextField(tr("quickask.placeholder"), text: $promptText).textFieldStyle(.roundedBorder).focused($isPromptFocused).onSubmit { sendQuickPrompt() }
                }
                Button { toggleVoiceMemo() } label: {
                    Image(systemName: audioRecorder.isRecording ? "stop.circle.fill" : "mic.fill").foregroundStyle(audioRecorder.isRecording ? .red : .primary)
                }.buttonStyle(.bordered)
                Button { sendQuickPrompt() } label: { Image(systemName: "arrow.up.circle.fill") }
                    .buttonStyle(.borderedProminent).disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if turns.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("quickask.empty_title")).font(.subheadline.weight(.semibold))
                            Text(tr("quickask.empty_desc")).font(.caption).foregroundStyle(.secondary)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 12)
                    } else {
                        ForEach(turns) { ConversationTurnCardView(turn: $0) }
                    }
                }
            }

            HStack {
                if let scratch = store.activeScratchThread {
                    Button { store.resetScratchThread() } label: { Label(tr("quickask.new_scratch"), systemImage: "sparkles").font(.caption) }
                        .buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    Button {
                        Task {
                            do { try await store.pinThread(threadId: scratch.threadId, pinned: true, title: scratch.title); onPinnedToWorkspace?(scratch.threadId) }
                            catch { store.recordClientError(error) }
                        }
                    } label: { Label(tr("quickask.pin_as_topic"), systemImage: "pin.fill").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                } else {
                    Spacer()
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
        guard !content.isEmpty else { return }
        promptText = ""
        let compare = compareModels.count > 1 ? compareModels : nil
        Task { do { try await store.sendQuickAsk(prompt: content, primaryModel: primaryModel, compareModels: compare) } catch { store.recordClientError(error) } }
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
