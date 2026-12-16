import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Compact Spotlight-style vibrancy panel view for ephemeral 12-hour `scratch` quick-asks (`Option+Space`).
public struct QuickAskFloatingView: View {
    public let store: ShionStore
    public var onPinnedToWorkspace: (@MainActor @Sendable (String) -> Void)?
    public var onClosePanel: (@MainActor @Sendable () -> Void)?

    @State private var promptText: String = ""
    @State private var primaryModel: ModelSlotId = .auto
    @State private var compareModels: [ModelSlotId] = []
    @State private var showCompareSelector: Bool = false
    @State private var pinDomain: DomainTag = .general
    @State private var isSubmitting: Bool = false

    public init(
        store: ShionStore,
        onPinnedToWorkspace: (@MainActor @Sendable (String) -> Void)? = nil,
        onClosePanel: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.store = store
        self.onPinnedToWorkspace = onPinnedToWorkspace
        self.onClosePanel = onClosePanel
    }

    private var activeScratch: ThreadSummary? {
        store.activeScratchThread
    }

    private var isScratchStreaming: Bool {
        guard let scratch = activeScratch else { return false }
        return store.isThreadStreaming(scratch.threadId, branchId: scratch.activeBranchId)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            urgentMicroAskStrip

            promptBarSection

            if showCompareSelector {
                compareModelPillsBar
            }

            Divider()

            streamingAnswerBody

            Divider()

            footerToolbar
        }
        .frame(minWidth: 520, idealWidth: 640, minHeight: 300, idealHeight: 440)
        .background(.ultraThinMaterial)
    }

    // MARK: - Top Inline High-Priority Micro-Ask Quick-Resolve Strip

    @ViewBuilder
    private var urgentMicroAskStrip: some View {
        if let urgentCard = store.highPriorityMicroAsks.first ?? store.quickStripMicroAsks.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(.orange)
                    Text(urgentCard.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    if let options = urgentCard.options {
                        ForEach(Array(options.prefix(3)), id: \.optionId) { option in
                            Button {
                                Task {
                                    try? await store.selectCardOption(card: urgentCard, optionId: option.optionId)
                                }
                            } label: {
                                Text(option.label)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        option.recommended == true
                                            ? Color.accentColor.opacity(0.22)
                                            : Color.primary.opacity(0.08),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(option.effectPreview ?? option.label)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.orange.opacity(0.11))

            Divider()
        }
    }

    // MARK: - Spotlight Prompt Input Bar

    private var promptBarSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            TextField("Quick Ask Shion (auto-archives after 12h unless pinned)…", text: $promptText)
                .textFieldStyle(.plain)
                .font(.body)
                .onSubmit {
                    submitQuickAsk()
                }

            Menu {
                ForEach(ModelSlotId.interactiveCases, id: \.rawValue) { slot in
                    Button {
                        primaryModel = slot
                    } label: {
                        if primaryModel == slot {
                            Label(slot.shortLabel, systemImage: "checkmark")
                        } else {
                            Text(slot.shortLabel)
                        }
                    }
                }
            } label: {
                Label(primaryModel.shortLabel, systemImage: "cpu")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(ShionTheme.cardSurface, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.snappy) {
                    showCompareSelector.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.split.3x1")
                    Text(compareModels.isEmpty ? "Compare" : "Compare (\(compareModels.count))")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    !compareModels.isEmpty ? Color.indigo.opacity(0.20) : ShionTheme.cardSurface,
                    in: Capsule()
                )
                .foregroundStyle(!compareModels.isEmpty ? Color.indigo : Color.primary)
            }
            .buttonStyle(.plain)

            if isScratchStreaming, let scratch = activeScratch {
                Button {
                    Task {
                        try? await store.abortThread(threadId: scratch.threadId)
                    }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    submitQuickAsk()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(canSubmit ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var compareModelPillsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Side-by-Side (up to 3):")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(ModelSlotId.comparableCases, id: \.rawValue) { slot in
                    let isSelected = compareModels.contains(slot)
                    Button {
                        compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels)
                    } label: {
                        Text(slot.shortLabel)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? Color.indigo.opacity(0.22) : ShionTheme.cardSurface,
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }

                if !compareModels.isEmpty {
                    Button("Clear") {
                        compareModels.removeAll()
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Streaming Scratch Answer View

    private var streamingAnswerBody: some View {
        ScrollView {
            let turns = store.activeScratchTurns
            if turns.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bolt.horizontal.circle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Ephemeral Scratch Quick-Ask")
                        .font(.subheadline.weight(.semibold))
                    Text("Zero sidebar clutter — conclusions still distill to Hindsight after 12h of inactivity, or tap Pin as Topic to keep.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(turns) { turn in
                        QuickAskTurnRowView(turn: turn)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - Footer with `📌 Pin as Topic`

    private var footerToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.presence.statusColor)
                    .frame(width: 7, height: 7)
                Text(store.presence.displayTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if activeScratch != nil {
                Button("New Scratch") {
                    store.resetScratchThread()
                    promptText = ""
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer()

            if let scratch = activeScratch {
                Picker("Domain", selection: $pinDomain) {
                    ForEach(DomainTag.allCases, id: \.rawValue) { domain in
                        Text(domain.displayTitle).tag(domain)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 150)

                Button {
                    pinCurrentScratch(scratch)
                } label: {
                    Label("📌 Pin as Topic", systemImage: "pin.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if let onClosePanel {
                Button("Close") {
                    onClosePanel()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Actions

    private var canSubmit: Bool {
        !isSubmitting && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitQuickAsk() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        promptText = ""
        isSubmitting = true
        let compare = compareModels.count > 1 ? compareModels : nil
        Task {
            defer { isSubmitting = false }
            try? await store.sendQuickAsk(
                prompt: trimmed,
                primaryModel: primaryModel,
                compareModels: compare
            )
        }
    }

    private func pinCurrentScratch(_ scratch: ThreadSummary) {
        let derivedTitle: String = {
            if !scratch.title.isEmpty && scratch.title != "Scratch" {
                return scratch.title
            }
            if let firstPrompt = store.activeScratchTurns.first?.userPrompt, !firstPrompt.isEmpty {
                return String(firstPrompt.prefix(64))
            }
            return "Pinned Quick-Ask Topic"
        }()

        Task {
            try? await store.pinThread(
                threadId: scratch.threadId,
                pinned: true,
                title: derivedTitle,
                domain: pinDomain
            )
            store.resetScratchThread()
            onPinnedToWorkspace?(scratch.threadId)
        }
    }
}

private struct QuickAskTurnRowView: View {
    let turn: ShionConversationTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let prompt = turn.userPrompt, !prompt.isEmpty {
                Text(prompt)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if turn.isMultiModelComparison && turn.orderedResponses.count > 1 {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(turn.orderedResponses) { response in
                        QuickAskResponseCard(response: response)
                    }
                }
            } else if let response = turn.primaryResponse {
                QuickAskResponseCard(response: response)
            } else if !turn.isComplete {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Thinking…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct QuickAskResponseCard: View {
    let response: ShionModelStreamResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(response.modelId.shortLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.indigo)
                if let facts = response.recalledFactsCount, facts > 0 {
                    Label("\(facts) facts", systemImage: "brain")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if response.isStreaming {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer()
            }

            if !response.toolActivities.isEmpty {
                ForEach(response.toolActivities) { tool in
                    HStack(spacing: 4) {
                        Image(systemName: tool.isRunning ? "gearshape.2.fill" : "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(tool.isRunning ? .blue : .green)
                        Text(tool.summary ?? tool.toolName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Text(response.text.isEmpty && response.isStreaming ? "…" : response.text)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#Preview {
    QuickAskFloatingView(store: ShionStore.previewStore())
}
