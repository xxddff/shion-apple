import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Compact Spotlight-style vibrancy panel view for ephemeral 12-hour `scratch` quick-asks (`Option+Space`).
public struct QuickAskFloatingView: View {
    public let store: ShionStore
    public var onPinnedToWorkspace: (@MainActor @Sendable (String) -> Void)?
    public var onClosePanel: (@MainActor @Sendable () -> Void)?

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme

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

    private var lang: ShionLanguage {
        (languageOverride ?? ShionLocaleManager.shared.resolvedLanguage).resolved()
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ args: CustomStringConvertible...) -> String {
        var output = ShionL10n.string(key, language: lang)
        for (idx, arg) in args.enumerated() {
            output = output.replacingOccurrences(of: "{\(idx)}", with: arg.description)
        }
        return output
    }

    private var activeScratch: ThreadSummary? {
        store.activeScratchThread
    }

    private var isScratchStreaming: Bool {
        guard let scratch = activeScratch else { return false }
        return store.isThreadStreaming(scratch.threadId, branchId: scratch.activeBranchId)
    }

    public var body: some View {
        let activeLang = lang
        Group {
            if isSnapshotRendering {
                ZStack {
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color(.sRGB, red: 0.065, green: 0.072, blue: 0.110, opacity: 1.0),
                                Color(.sRGB, red: 0.095, green: 0.088, blue: 0.145, opacity: 1.0)
                            ]
                            : [
                                Color(.sRGB, red: 0.910, green: 0.925, blue: 0.960, opacity: 1.0),
                                Color(.sRGB, red: 0.945, green: 0.950, blue: 0.975, opacity: 1.0)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    panelCoreBody
                        .background(
                            ShionTheme.elevatedCardFill(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(
                                    colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
                                    lineWidth: 1.2
                                )
                        )
                        .padding(18)
                }
            } else {
                panelCoreBody
                    .frame(minWidth: 520, idealWidth: 640, minHeight: 300, idealHeight: 440)
                    .background(.ultraThinMaterial)
            }
        }
        .environment(\.shionLanguage, activeLang)
        .environment(\.locale, activeLang.locale)
    }

    private var panelCoreBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            urgentMicroAskStrip

            promptBarSection

            if showCompareSelector || isSnapshotRendering {
                compareModelPillsBar
            }

            Divider()

            streamingAnswerBody

            Divider()

            footerToolbar
        }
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
                    Spacer(minLength: 8)
                    if let options = urgentCard.options {
                        ForEach(Array(options.prefix(3)), id: \.optionId) { option in
                            Button {
                                Task {
                                    try? await store.selectCardOption(card: urgentCard, optionId: option.optionId)
                                }
                            } label: {
                                Text(option.label)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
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
                            .fixedSize(horizontal: true, vertical: false)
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

            if isSnapshotRendering {
                Text(promptText.isEmpty ? tr("quickask.placeholder") : promptText)
                    .font(.body)
                    .foregroundStyle(promptText.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text("⌥Space")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .fixedSize(horizontal: true, vertical: false)

                Label(
                    (store.activeScratchTurns.last?.primaryResponse?.modelId ?? primaryModel).shortLabel(in: lang),
                    systemImage: "cpu"
                )
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ShionTheme.cardSurface, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
            } else {
                TextField(tr("quickask.placeholder"), text: $promptText)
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
                                Label(slot.shortLabel(in: lang), systemImage: "checkmark")
                            } else {
                                Text(slot.shortLabel(in: lang))
                            }
                        }
                    }
                } label: {
                    Label(primaryModel.shortLabel(in: lang), systemImage: "cpu")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ShionTheme.cardSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }

            Button {
                withAnimation(.snappy) {
                    showCompareSelector.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.split.3x1")
                    Text(
                        compareModels.isEmpty
                            ? tr("quickask.compare")
                            : trf("quickask.compare_count", compareModels.count)
                    )
                    .lineLimit(1)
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
            .fixedSize(horizontal: true, vertical: false)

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
        let pillsRow = HStack(spacing: 6) {
            Text(tr("quickask.side_by_side"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            ForEach(ModelSlotId.comparableCases, id: \.rawValue) { slot in
                let isSelected = compareModels.contains(slot)
                Button {
                    compareModels = ShionCompareModelSelection.toggle(slot, in: compareModels)
                } label: {
                    Text(slot.shortLabel(in: lang))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? Color.indigo.opacity(0.22) : ShionTheme.cardSurface,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }

            if !compareModels.isEmpty {
                Button(tr("quickask.clear")) {
                    compareModels.removeAll()
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)

        return Group {
            if isSnapshotRendering {
                pillsRow
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    pillsRow
                }
            }
        }
    }

    // MARK: - Streaming Scratch Answer View

    @ViewBuilder
    private var streamingAnswerBody: some View {
        let turns = store.activeScratchTurns
        if isSnapshotRendering {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(turns) { turn in
                    QuickAskTurnRowView(turn: turn)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        } else {
            ScrollView {
                if turns.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(tr("quickask.empty_title"))
                            .font(.subheadline.weight(.semibold))
                        Text(tr("quickask.empty_desc"))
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
    }

    // MARK: - Footer with `📌 Pin as Topic`

    private var footerToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.presence.statusColor)
                    .frame(width: 7, height: 7)
                Text(store.presence.displayTitle(in: lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if activeScratch != nil {
                Button(tr("quickask.new_scratch")) {
                    store.resetScratchThread()
                    promptText = ""
                }
                .font(.caption)
                .shionActionButton(size: .small)
                .fixedSize(horizontal: true, vertical: false)
            }

            Spacer()

            if let scratch = activeScratch {
                if isSnapshotRendering {
                    HStack(spacing: 5) {
                        Image(systemName: scratch.domain.symbolName)
                            .font(.caption2)
                            .foregroundStyle(scratch.domain.tintColor)
                        Text(scratch.domain.displayTitle(in: lang))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Picker(tr("quickask.domain"), selection: $pinDomain) {
                        ForEach(DomainTag.allCases, id: \.rawValue) { domain in
                            Text(domain.displayTitle(in: lang)).tag(domain)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 160)
                }

                Button {
                    pinCurrentScratch(scratch)
                } label: {
                    Label(tr("quickask.pin_as_topic"), systemImage: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .shionActionButton(prominent: true, size: .small)
                .fixedSize(horizontal: true, vertical: false)
            }

            if let onClosePanel {
                Button(tr("quickask.close")) {
                    onClosePanel()
                }
                .font(.caption)
                .shionActionButton(size: .small)
                .fixedSize(horizontal: true, vertical: false)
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
            return tr("quickask.default_pinned_title")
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
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let prompt = turn.userPrompt, !prompt.isEmpty {
                Text(prompt)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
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
                    if isSnapshotRendering {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(ShionL10n.string("quickask.thinking", language: lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct QuickAskResponseCard: View {
    let response: ShionModelStreamResponse
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionLanguage) private var envLanguage

    private var lang: ShionLanguage {
        envLanguage == .system ? ShionLocaleManager.shared.resolvedLanguage : envLanguage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(response.modelId.shortLabel(in: lang), systemImage: "cpu")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)
                if let facts = response.recalledFactsCount, facts > 0 {
                    let badgeText = ShionL10n.string("threads.hindsight_facts", language: lang)
                        .replacingOccurrences(of: "{0}", with: "\(facts)")
                    Label(badgeText, systemImage: "brain")
                        .font(.caption2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }
                if response.isStreaming {
                    if isSnapshotRendering {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.blue)
                                .frame(width: 6, height: 6)
                            Text(ShionL10n.string("quickask.streaming", language: lang))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                Spacer()
            }

            if !response.toolActivities.isEmpty {
                ForEach(response.toolActivities) { tool in
                    HStack(spacing: 5) {
                        Image(systemName: tool.isRunning ? "gearshape.2.fill" : "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(tool.isRunning ? .blue : .green)
                        Text(tool.summary ?? tool.toolName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ShionTheme.inlineMarkdownText(response.text.isEmpty && response.isStreaming ? "…" : response.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ShionTheme.subtleBorder, lineWidth: 1)
        )
    }
}

#Preview {
    QuickAskFloatingView(store: ShionStore.previewStore())
}
