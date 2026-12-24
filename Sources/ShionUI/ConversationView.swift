import Foundation
import Prose
import SwiftUI
import ShionKit
#if os(macOS)
import AppKit
#endif

private struct ShionPasteboardNameKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var shionPasteboardName: String? {
        get { self[ShionPasteboardNameKey.self] }
        set { self[ShionPasteboardNameKey.self] = newValue }
    }
}

// MARK: - Fine-Grained Conversation Line Row (Reusable in Main Desk & Quick Ask)

public struct ConversationLineRow: View {
    public let shion: Shion
    public let talk: Talk
    public let line: Line
    public var deskStyle: RebornDeskStyle
    public var compact: Bool

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.shionPasteboardName) private var shionPasteboardName
    @Environment(\.shionOpenAttachmentAction) private var openAttachmentAction
    @Environment(\.shionOpenCitationFileAction) private var openCitationFileAction
    @Environment(\.shionOpenWebURLAction) private var openWebURLAction

    @State private var expandedSearchGroupIDs: Set<String> = []
    @State private var didCopyAnswer = false
    @State private var fileFetchProblems: [Int: Problem] = [:]
    @State private var openingSearchSnapshotIDs: Set<String> = []
    @State private var searchSnapshotProblems: [String: Problem] = [:]
    @State private var searchSnapshotTasks: [String: Task<Void, Never>] = [:]
    @State private var searchSnapshotTokens: [String: UUID] = [:]
    @State private var selectedCitationNumber: Int? = nil
    @State private var clickedCitation: IndexedCitationSource? = nil
    @State private var clickedSpot = CGRect.zero
    @State private var citationClick = CitationClick()

    public init(
        shion: Shion,
        talk: Talk,
        line: Line,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        compact: Bool = false
    ) {
        self.shion = shion
        self.talk = talk
        self.line = line
        self.deskStyle = deskStyle
        self.compact = compact
    }

    private var activeLanguage: ShionLanguage {
        if let languageOverride {
            return languageOverride.resolved()
        }
        if environmentLanguage != .system {
            return environmentLanguage.resolved()
        }
        return ShionLocaleManager.shared.resolvedLanguage
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    private var borderWidth: CGFloat {
        colorSchemeContrast == .increased ? 1.5 : 1.0
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette

        Group {
            switch line.content {
            case .asked(let asked):
                askedRow(asked, palette: p, language: lang)
            case .answered(let answered):
                answeredRow(answered, palette: p, language: lang)
            }
        }
        .onChange(of: line.id) { _, _ in
            fileFetchProblems = [:]
            cancelAllSearchSnapshots()
            searchSnapshotProblems = [:]
        }
        .onDisappear {
            cancelAllSearchSnapshots()
        }
    }

    // MARK: - User Prompt Row (.asked)

    private func askedRow(
        _ asked: Asked,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let cornerRadius: CGFloat = compact ? 13 : 16
        let bubbleShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let hasVisibleText = !asked.text.allSatisfy(\.isWhitespace)

        return VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            if hasVisibleText || asked.files.isEmpty {
                Text(verbatim: asked.text)
                    .font(.system(size: compact ? 14 : 15, weight: .regular))
                    .lineSpacing(compact ? 4 : 5)
                    .foregroundStyle(p.inkPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? 12 : 16)
                    .padding(.vertical, compact ? 10 : 13)
                    .background(p.userBubble, in: bubbleShape)
                    .overlay(bubbleShape.strokeBorder(p.hairline, lineWidth: borderWidth))
            }

            if !asked.files.isEmpty {
                askedAttachmentsSection(asked, palette: p, language: lang)
            }

            if asked.phase != .done {
                askedPhaseFooter(asked, palette: p, language: lang)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .shionDebugFrameProbe("shion.talk.asked.\(asked.id)")
    }

    private enum AttachmentLayoutRun: Identifiable {
        case audio(index: Int, file: Attached)
        case nonAudio([(index: Int, file: Attached)])

        var id: String {
            switch self {
            case .audio(let index, let file):
                return "audio-\(index)-\(file.id)"
            case .nonAudio(let items):
                let first = items.first?.index ?? 0
                let last = items.last?.index ?? 0
                return "files-\(first)-\(last)"
            }
        }
    }

    private static func groupAttachmentRuns(_ files: [Attached]) -> [AttachmentLayoutRun] {
        var runs: [AttachmentLayoutRun] = []
        var currentNonAudio: [(index: Int, file: Attached)] = []

        for (index, file) in files.enumerated() {
            if RecordingTranscriptSupport.isAudioOrRecording(file) {
                if !currentNonAudio.isEmpty {
                    runs.append(.nonAudio(currentNonAudio))
                    currentNonAudio.removeAll(keepingCapacity: true)
                }
                runs.append(.audio(index: index, file: file))
            } else {
                currentNonAudio.append((index: index, file: file))
            }
        }

        if !currentNonAudio.isEmpty {
            runs.append(.nonAudio(currentNonAudio))
        }

        return runs
    }

    @ViewBuilder
    private func askedAttachmentsSection(
        _ asked: Asked,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(asked.files.enumerated()), id: \.offset) { index, file in
                        if RecordingTranscriptSupport.isAudioOrRecording(file) {
                            AudioRecordingAttachmentCardView(
                                shion: shion,
                                talk: talk,
                                asked: asked,
                                index: index,
                                file: file,
                                compact: true,
                                palette: p,
                                language: lang
                            )
                        } else {
                            askedAttachmentCard(
                                asked: asked,
                                index: index,
                                file: file,
                                palette: p,
                                language: lang
                            )
                        }
                    }
                }
            } else {
                let columns = [
                    GridItem(.flexible(minimum: 140), spacing: 8, alignment: .top),
                    GridItem(.flexible(minimum: 140), spacing: 8, alignment: .top)
                ]
                let runs = Self.groupAttachmentRuns(asked.files)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(runs) { run in
                        switch run {
                        case .audio(let index, let file):
                            AudioRecordingAttachmentCardView(
                                shion: shion,
                                talk: talk,
                                asked: asked,
                                index: index,
                                file: file,
                                compact: false,
                                palette: p,
                                language: lang
                            )
                        case .nonAudio(let items):
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
                                ForEach(items, id: \.index) { entry in
                                    askedAttachmentCard(
                                        asked: asked,
                                        index: entry.index,
                                        file: entry.file,
                                        palette: p,
                                        language: lang
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        .shionDebugFrameProbe("shion.talk.askedFiles.\(asked.id)")
        .accessibilityIdentifier("shion.talk.askedFiles.\(asked.id)")
    }

    private func askedAttachmentCard(
        asked: Asked,
        index: Int,
        file: Attached,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
        let sentBytes = talk.sent[file.hash]
        let subtitle = Self.attachmentSubtitle(
            for: file,
            phase: asked.phase,
            sentBytes: sentBytes,
            language: lang
        )
        let isOpeningDisabled = (asked.phase == .sending && shion.local(file) == nil)
        let uploadProgress: Double? = {
            guard asked.phase == .sending,
                  let sentBytes,
                  file.size > 0,
                  sentBytes < file.size else {
                return nil
            }
            return min(max(Double(sentBytes) / Double(file.size), 0.0), 1.0)
        }()

        return VStack(alignment: .leading, spacing: 4) {
            Button {
                Task { @MainActor in
                    do throws(ServerError) {
                        fileFetchProblems[index] = nil
                        _ = try await AttachmentSupport.openAttachment(
                            file,
                            using: shion,
                            customHandler: openAttachmentAction
                        )
                    } catch {
                        fileFetchProblems[index] = error.problem
                    }
                }
            } label: {
                HStack(spacing: compact ? 9 : 11) {
                    askedAttachmentLeadingVisual(for: file, palette: p)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: file.name)
                            .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
                            .foregroundStyle(p.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if !subtitle.isEmpty {
                            Text(verbatim: subtitle)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(p.inkMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 8 : 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.userBubble, in: cardShape)
                .overlay(alignment: .bottomLeading) {
                    if let uploadProgress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(p.accent.opacity(0.14))
                                Rectangle()
                                    .fill(p.accent)
                                    .frame(width: max(4, geo.size.width * uploadProgress))
                            }
                            .frame(height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .clipShape(cardShape)
                .overlay(cardShape.strokeBorder(p.hairline, lineWidth: borderWidth))
                .contentShape(cardShape)
            }
            .buttonStyle(.plain)
            .disabled(isOpeningDisabled)
            .help(ShionL10n.format("talk.file.open_help", file.name, language: lang))
            .shionDebugFrameProbe("shion.talk.file.\(asked.id).\(index)")
            .accessibilityIdentifier("shion.talk.file.\(asked.id).\(index)")

            if let fetchProblem = fileFetchProblems[index] {
                Text(fetchProblem.localizedDescription(in: lang, models: shion.models))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(p.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("shion.talk.fileProblem.\(asked.id).\(index)")
            }
        }
    }

    @ViewBuilder
    private func askedAttachmentLeadingVisual(
        for file: Attached,
        palette p: RebornPalette
    ) -> some View {
        #if os(macOS)
        if let nsImage = AttachmentSupport.localThumbnail(for: file, in: shion) {
            let thumbSize: CGFloat = compact ? 34 : 42
            let thumbShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: thumbSize, height: thumbSize)
                .clipShape(thumbShape)
                .overlay(thumbShape.strokeBorder(p.hairline, lineWidth: 0.75))
                .accessibilityHidden(true)
        } else {
            askedAttachmentSymbolBadge(for: file, palette: p)
        }
        #else
        askedAttachmentSymbolBadge(for: file, palette: p)
        #endif
    }

    private func askedAttachmentSymbolBadge(
        for file: Attached,
        palette p: RebornPalette
    ) -> some View {
        let badgeSize: CGFloat = compact ? 32 : 36
        let badgeShape = RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
        return Image(systemName: AttachmentSupport.symbolName(for: file.mediaType, fileName: file.name))
            .font(.system(size: compact ? 14 : 15.5, weight: .medium))
            .foregroundStyle(p.accent)
            .frame(width: badgeSize, height: badgeSize)
            .background(p.composerCard, in: badgeShape)
            .overlay(badgeShape.strokeBorder(p.hairline, lineWidth: 0.75))
            .accessibilityHidden(true)
    }

    internal static func attachmentSubtitle(
        for file: Attached,
        phase: Phase,
        sentBytes: Int?,
        language: ShionLanguage
    ) -> String {
        var parts: [String] = []
        if phase == .sending, let sentBytes, file.size > 0 {
            let clampedSent = min(max(0, sentBytes), file.size)
            let sentLabel = clampedSent == 0 ? "0 B" : AttachmentSupport.formatByteCount(clampedSent)
            parts.append("\(sentLabel) / \(AttachmentSupport.formatByteCount(file.size))")
        } else if file.size > 0 {
            parts.append(AttachmentSupport.formatByteCount(file.size))
        }

        if file.unread {
            switch phase {
            case .sending:
                break
            case .queued:
                parts.append(ShionL10n.string("talk.file.saved_queued", language: language))
            case .running, .done, .stopped, .failed, .unknown:
                parts.append(ShionL10n.string("talk.file.saved_unread", language: language))
            }
        }

        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func askedPhaseFooter(
        _ asked: Asked,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let hasAnswerRow = talk.lines.contains {
            if case .answered(let answered) = $0.content {
                return answered.questions.contains(asked.id)
            }
            return false
        }

        switch asked.phase {
        case .sending:
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(p.inkMuted.opacity(0.65))
                        .frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                    Text(tr("talk.phase.sending"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(p.inkMuted)
                }

                if !asked.files.isEmpty {
                    Button {
                        talk.stop(asked.id)
                    } label: {
                        Text(tr("talk.action.cancel_sending"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.accent)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(talk.removed)
                    .shionDebugFrameProbe("shion.talk.withdraw.\(asked.id)")
                    .accessibilityIdentifier("shion.talk.withdraw.\(asked.id)")
                }
            }
            .padding(.horizontal, 6)

        case .queued:
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(p.accent.opacity(0.65))
                        .frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                    Text(tr("talk.phase.queued"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(p.inkMuted)
                }

                Button {
                    talk.stop(asked.id)
                } label: {
                    Text(tr("talk.action.withdraw_queued"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
                .disabled(talk.removed)
                .accessibilityIdentifier("shion.talk.withdraw.\(asked.id)")
            }
            .padding(.horizontal, 6)

        case .running:
            if !hasAnswerRow {
                HStack(spacing: 6) {
                    Circle()
                        .fill(p.accent)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(tr("talk.phase.running"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                }
                .padding(.horizontal, 6)
            }

        case .stopped:
            if !hasAnswerRow {
                HStack(spacing: 10) {
                    Text(tr("talk.phase.stopped"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(p.inkMuted)

                    if talk.retryTarget == asked.id {
                        inPlaceRetryButton(lineID: asked.id, titleKey: "talk.action.retry_answer", palette: p)
                    }
                }
                .padding(.horizontal, 6)
            }

        case .failed:
            if asked.unsent || !hasAnswerRow {
                let message = asked.problem?.localizedDescription(in: lang, models: shion.models) ?? tr("talk.phase.failed")

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.accent)
                            .accessibilityHidden(true)

                        Text(message)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(p.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if asked.unsent {
                        HStack(spacing: 8) {
                            inPlaceRetryButton(lineID: asked.id, titleKey: "talk.action.retry", palette: p)

                            Button {
                                talk.takeBack(asked.id)
                            } label: {
                                Text(tr("talk.action.take_back"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(p.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background(p.composerCard, in: Capsule())
                                    .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(talk.removed)
                            .accessibilityIdentifier("shion.talk.takeBack.\(asked.id)")
                        }
                    } else if talk.retryTarget == asked.id {
                        inPlaceRetryButton(lineID: asked.id, titleKey: "talk.action.retry_answer", palette: p)
                    }
                }
                .padding(.horizontal, 6)
            }

        case .done, .unknown:
            EmptyView()
        }
    }

    // MARK: - Assistant Editorial Reply Row (.answered)

    @ViewBuilder
    private func answeredRow(
        _ answered: Answered,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let prose = answeredProseContent(answered, palette: p, language: lang)

        if compact {
            prose
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if deskStyle == .cardedWarmGradient {
            let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            prose
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.composerCard, in: cardShape)
                .overlay(cardShape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
                .shadow(color: p.composerShadow, radius: 10, x: 0, y: 3)
        } else {
            prose
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func answeredProseContent(
        _ answered: Answered,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let resolvedModelName = shion.models.first(where: { $0.id == answered.model })?.name ?? answered.model
        let citationPlan = AnswerCitationPlan(answered: answered)

        return VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            HStack(spacing: 8) {
                ShionMark(size: compact ? 17 : 20)

                Text(tr("workspace.app_name"))
                    .shionEditorialSerif(size: compact ? 13 : 14, weight: .semibold, language: lang)
                    .foregroundStyle(p.inkSecondary)

                if !resolvedModelName.isEmpty {
                    Text(verbatim: "·")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(p.inkMuted)
                        .accessibilityHidden(true)

                    Text(verbatim: resolvedModelName)
                        .font(.system(size: compact ? 11.5 : 12, weight: .regular))
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)
                }

                if answered.phase == .running {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(p.accent)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(tr("talk.phase.running"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.accent)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(p.accent.opacity(0.12), in: Capsule())
                } else if answered.phase == .stopped {
                    Text(tr("talk.phase.stopped"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(p.codeBlock, in: Capsule())
                }

                Spacer(minLength: 0)
            }

            if answered.blocks.isEmpty && answered.phase == .running {
                runningProsePlaceholder(palette: p, language: lang)
            } else {
                ForEach(groupAnswerBlocks(answered.blocks, phase: answered.phase)) { item in
                    switch item {
                    case .single(let block, let isGrowingTail):
                        switch block.kind {
                        case .text(let text):
                            if !text.isEmpty {
                                EditorialMarkdownView(
                                    text,
                                    finished: !isGrowingTail,
                                    compact: compact,
                                    cites: Set(block.cites.map(\.mark)),
                                    citationBadges: citationPlan.badges(for: block),
                                    onSelectCitation: { number in
                                        if let spot = citationClick.spot {
                                            clickedSpot = spot
                                            clickedCitation = citationPlan.displayedSources.first { $0.number == number }
                                        } else {
                                            selectedCitationNumber = (selectedCitationNumber == number) ? nil : number
                                        }
                                    }
                                )
                            } else if isGrowingTail {
                                runningProsePlaceholder(palette: p, language: lang)
                            }
                        case .search(let search):
                            searchBlockRow(id: block.id, search: search, palette: p, language: lang)
                        case .unknown(let type, let fallback):
                            InertExtensionBlockView(type: type, fallback: fallback, compact: compact)
                        }
                    case .foldedDoneSearches(let groupID, let searches):
                        foldedSearchesView(groupID: groupID, searches: searches, palette: p, language: lang)
                    }
                }
            }

            if !citationPlan.displayedSources.isEmpty {
                AnswerCitationsStripView(
                    answerID: answered.id,
                    sources: citationPlan.displayedSources,
                    selectedNumber: $selectedCitationNumber,
                    shion: shion,
                    talk: talk,
                    compact: compact,
                    language: lang,
                    palette: p,
                    contrast: colorSchemeContrast
                )
            }

            if let problem = answered.problem {
                answeredProblemCard(
                    message: problem.localizedDescription(in: lang, models: shion.models),
                    palette: p
                )
            } else if answered.phase == .failed {
                answeredProblemCard(
                    message: tr("talk.phase.failed"),
                    palette: p
                )
            }

            let canShowCopy = !compact
                && answered.phase != .running
                && Self.hasCopyableAnswerText(in: answered.blocks)
            let canShowRetry = (talk.retryTarget == answered.id)

            if canShowRetry || canShowCopy {
                HStack(spacing: 8) {
                    if canShowRetry {
                        inPlaceRetryButton(lineID: answered.id, titleKey: "talk.action.retry_answer", palette: p)
                    }
                    if canShowCopy {
                        copyFullAnswerButton(answered: answered, palette: p)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { citationClick.origin = $0 }
        .popover(item: $clickedCitation, attachmentAnchor: .rect(.rect(clickedSpot)), arrowEdge: .bottom) { item in
            CitationDetailPopoverView(
                answerID: answered.id,
                item: item,
                shion: shion,
                talk: talk,
                language: lang,
                palette: p,
                contrast: colorSchemeContrast,
                onDismiss: { clickedCitation = nil }
            )
            .inPopover(opening: openCitationFileAction, openingWebURL: openWebURLAction)
        }
    }

    /// Only the trailing block of a `.running` answer can still be growing text; any block followed by a tool call
    /// or subsequent block is already complete and must render with `finished: true` (and no empty placeholder).
    nonisolated internal static func isGrowingTextBlock(at index: Int, in blocks: [Block], phase: Phase) -> Bool {
        guard phase == .running,
              index == blocks.indices.last,
              case .text = blocks[index].kind else {
            return false
        }
        return true
    }

    nonisolated internal static func hasCopyableAnswerText(in blocks: [Block]) -> Bool {
        blocks.contains { block in
            guard case .text(let text) = block.kind else { return false }
            return !text.allSatisfy(\.isWhitespace)
        }
    }

    /// Concatenates non-whitespace `.text` blocks verbatim without stripping leading indentation or trailing newlines.
    /// When citations are shown in rendered prose, relabels active inline markers to `[1]`, `[2?]`, ... and appends
    /// the localized plain-text footnote section.
    nonisolated internal static func copyableAnswerText(
        in blocks: [Block],
        language: ShionLanguage = .zhHans
    ) -> String {
        let plan = AnswerCitationPlan(blocks: blocks, phase: .done, forceFinished: true)
        var result = ""
        for block in blocks {
            guard case .text(let text) = block.kind,
                  !text.allSatisfy(\.isWhitespace) else {
                continue
            }
            let renderedText: String
            if plan.displayedSources.isEmpty {
                renderedText = text
            } else {
                let blockLabels = plan.labels(for: block)
                renderedText = blockLabels.isEmpty ? text : Prose.relabel(text, blockLabels)
            }
            if !result.isEmpty {
                if result.hasSuffix("\n\n") || renderedText.hasPrefix("\n\n") {
                    // Already separated by at least one blank line
                } else if result.hasSuffix("\n") || renderedText.hasPrefix("\n") {
                    result.append("\n")
                } else {
                    result.append("\n\n")
                }
            }
            result.append(renderedText)
        }
        guard !plan.displayedSources.isEmpty, !result.isEmpty else {
            return result
        }
        let footnotes = CitationSupport.plainFootnoteSection(
            for: plan.displayedSources,
            language: language
        )
        guard !footnotes.isEmpty else {
            return result
        }
        if result.hasSuffix("\n\n") {
            return result + footnotes
        } else if result.hasSuffix("\n") {
            return result + "\n" + footnotes
        } else {
            return result + "\n\n" + footnotes
        }
    }

    /// Parses each non-whitespace `.text` block independently as a finished `Prose` document and concatenates
    /// the resulting block trees before calling `Prose.html` once, matching on-screen per-block boundaries.
    /// When citations are shown in rendered prose, namespaces per-block citation marks to `[1]`, `[2?]`, ...
    /// and appends the HTML footnote section.
    nonisolated internal static func copyableAnswerHTML(
        in blocks: [Block],
        language: ShionLanguage = .zhHans
    ) -> String {
        let plan = AnswerCitationPlan(blocks: blocks, phase: .done, forceFinished: true)
        if plan.displayedSources.isEmpty {
            var parsedBlocks: [Prose.Block] = []
            for block in blocks {
                guard case .text(let text) = block.kind,
                      !text.allSatisfy(\.isWhitespace) else {
                    continue
                }
                parsedBlocks.append(contentsOf: Prose.parse(text, finished: true))
            }
            return Prose.html(parsedBlocks)
        }

        var namespacedBlocks: [Prose.Block] = []
        var namespacedLabels: [String: String] = [:]

        for (blockIdx, block) in blocks.enumerated() {
            guard case .text(let text) = block.kind,
                  !text.allSatisfy(\.isWhitespace) else {
                continue
            }
            let declaredMarks = Set(block.cites.map(\.mark))
            let tree = Prose.parse(text, finished: true, cites: declaredMarks)
            let prefix = "\(blockIdx):"
            let blockLabels = plan.labels(for: block)
            for (mark, label) in blockLabels {
                namespacedLabels[prefix + mark] = label
            }
            namespacedBlocks.append(contentsOf: namespaceCiteMarks(in: tree, prefix: prefix))
        }

        return Prose.html(namespacedBlocks, labels: namespacedLabels)
            + CitationSupport.htmlFootnoteSection(for: plan.displayedSources, language: language)
    }

    nonisolated private static func namespaceCiteMarks(
        in blocks: [Prose.Block],
        prefix: String
    ) -> [Prose.Block] {
        blocks.map { block in
            switch block {
            case .heading(let level, let inlines):
                return .heading(level: level, namespaceCiteMarks(in: inlines, prefix: prefix))
            case .paragraph(let inlines):
                return .paragraph(namespaceCiteMarks(in: inlines, prefix: prefix))
            case .quote(let inner):
                return .quote(namespaceCiteMarks(in: inner, prefix: prefix))
            case .list(let start, let items):
                let mappedItems = items.map { item -> Prose.Item in
                    var copy = item
                    copy.blocks = namespaceCiteMarks(in: item.blocks, prefix: prefix)
                    return copy
                }
                return .list(start: start, mappedItems)
            case .table(let table):
                var copy = table
                copy.header = table.header.map { namespaceCiteMarks(in: $0, prefix: prefix) }
                copy.rows = table.rows.map { row in
                    row.map { namespaceCiteMarks(in: $0, prefix: prefix) }
                }
                return .table(copy)
            case .code, .math, .rule:
                return block
            }
        }
    }

    nonisolated private static func namespaceCiteMarks(
        in inlines: [Prose.Inline],
        prefix: String
    ) -> [Prose.Inline] {
        inlines.map { inline in
            switch inline {
            case .cite(let mark):
                return .cite(prefix + mark)
            case .strong(let inner):
                return .strong(namespaceCiteMarks(in: inner, prefix: prefix))
            case .emphasis(let inner):
                return .emphasis(namespaceCiteMarks(in: inner, prefix: prefix))
            case .strikethrough(let inner):
                return .strikethrough(namespaceCiteMarks(in: inner, prefix: prefix))
            case .link(let inner, let url, let title):
                return .link(namespaceCiteMarks(in: inner, prefix: prefix), url: url, title: title)
            case .image(let inner, let url, let title):
                return .image(namespaceCiteMarks(in: inner, prefix: prefix), url: url, title: title)
            case .text, .code, .math, .lineBreak:
                return inline
            }
        }
    }

    @discardableResult
    internal static func writeAnswerToPasteboard(
        blocks: [Block],
        language: ShionLanguage = .zhHans,
        pasteboardName: String? = nil
    ) -> Bool {
        let text = copyableAnswerText(in: blocks, language: language)
        guard !text.isEmpty else { return false }
        #if os(macOS)
        let board: NSPasteboard = if let customName = pasteboardName {
            NSPasteboard(name: NSPasteboard.Name(customName))
        } else {
            .general
        }
        let html = copyableAnswerHTML(in: blocks, language: language)
        board.clearContents()
        let htmlOK = board.setString(html, forType: .html)
        let textOK = board.setString(text, forType: .string)
        let wroteOK = htmlOK && textOK
        return wroteOK
        #else
        return false
        #endif
    }

    private func copyFullAnswerButton(answered: Answered, palette p: RebornPalette) -> some View {
        let answerID = answered.id
        let labelText = didCopyAnswer ? tr("talk.action.copied_answer") : tr("talk.action.copy_answer")
        let iconName = didCopyAnswer ? "checkmark" : "doc.on.doc"

        return Button {
            guard Self.writeAnswerToPasteboard(
                blocks: answered.blocks,
                language: activeLanguage,
                pasteboardName: shionPasteboardName
            ) else { return }
            didCopyAnswer = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1600))
                didCopyAnswer = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.system(size: 10.5, weight: .medium))
                Text(labelText)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(didCopyAnswer ? p.accent : p.inkMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(p.codeBlock.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe("shion.talk.copy.\(answerID)")
        .help(tr("talk.action.copy_answer"))
        .accessibilityLabel(labelText)
        .accessibilityIdentifier("shion.talk.copy.\(answerID)")
    }

    private enum GroupedAnswerBlockItem: Identifiable {
        case single(Block, isGrowingTail: Bool)
        case foldedDoneSearches(groupID: String, items: [(id: String, search: Search)])

        var id: String {
            switch self {
            case .single(let block, _):
                return block.id
            case .foldedDoneSearches(let groupID, _):
                return groupID
            }
        }
    }

    /// Keeps 1–2 consecutive completed searches and any active/failed/stopped search directly legible inline,
    /// while folding runs of 3+ consecutive `.done` searches (without inline problem) into an expandable summary pill.
    private func groupAnswerBlocks(_ blocks: [Block], phase: Phase) -> [GroupedAnswerBlockItem] {
        var result: [GroupedAnswerBlockItem] = []
        var index = 0
        while index < blocks.count {
            if case .search(let firstSearch) = blocks[index].kind,
               firstSearch.state == .done,
               firstSearch.problem == nil {
                var run: [(id: String, search: Search)] = [(blocks[index].id, firstSearch)]
                var cursor = index + 1
                while cursor < blocks.count,
                      case .search(let nextSearch) = blocks[cursor].kind,
                      nextSearch.state == .done,
                      nextSearch.problem == nil {
                    run.append((blocks[cursor].id, nextSearch))
                    cursor += 1
                }
                if run.count >= 3 {
                    result.append(.foldedDoneSearches(groupID: "search-group-\(run[0].id)", items: run))
                } else {
                    for offset in index..<cursor {
                        result.append(
                            .single(
                                blocks[offset],
                                isGrowingTail: Self.isGrowingTextBlock(at: offset, in: blocks, phase: phase)
                            )
                        )
                    }
                }
                index = cursor
            } else {
                result.append(
                    .single(
                        blocks[index],
                        isGrowingTail: Self.isGrowingTextBlock(at: index, in: blocks, phase: phase)
                    )
                )
                index += 1
            }
        }
        return result
    }

    @ViewBuilder
    private func foldedSearchesView(
        groupID: String,
        searches: [(id: String, search: Search)],
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let isExpanded = expandedSearchGroupIDs.contains(groupID)
        let hasPageOpen = searches.contains { Self.isPageOpenSearch($0.search) }
        let allPageOpens = hasPageOpen && searches.allSatisfy { Self.isPageOpenSearch($0.search) }
        let firstTarget = searches.first.map { Self.searchDisplayTarget(for: $0.search) } ?? ""
        let summaryText: String = if allPageOpens {
            firstTarget.isEmpty
                ? "\(tr("talk.page.done_empty")) (\(searches.count))"
                : ShionL10n.format("talk.page.folded_summary", searches.count, firstTarget, language: lang)
        } else if hasPageOpen {
            firstTarget.isEmpty
                ? "\(tr("talk.page.done_empty")) (\(searches.count))"
                : ShionL10n.format("talk.page.folded_mixed_summary", searches.count, firstTarget, language: lang)
        } else {
            firstTarget.isEmpty
                ? "\(tr("talk.search.done_empty")) (\(searches.count))"
                : ShionL10n.format("talk.search.folded_summary", searches.count, firstTarget, language: lang)
        }
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            Button {
                if isExpanded {
                    expandedSearchGroupIDs.remove(groupID)
                    for entry in searches {
                        cancelSearchSnapshot(id: entry.id)
                    }
                } else {
                    expandedSearchGroupIDs.insert(groupID)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: hasPageOpen ? "globe" : "magnifyingglass")
                        .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                        .accessibilityHidden(true)

                    Text(verbatim: summaryText)
                        .font(.system(size: compact ? 12 : 12.5, weight: .regular))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.inkMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 6.5 : 7.5)
                .background(p.codeBlock, in: shape)
                .overlay(shape.strokeBorder(p.hairline, lineWidth: borderWidth))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.talk.searchGroup.\(groupID)")
            .accessibilityIdentifier("shion.talk.searchGroup.\(groupID)")

            if isExpanded {
                ForEach(searches, id: \.id) { entry in
                    searchBlockRow(id: entry.id, search: entry.search, palette: p, language: lang)
                        .padding(.leading, 10)
                }
            }
        }
    }

    nonisolated internal static func isPageOpenSearch(_ search: Search) -> Bool {
        search.url != nil || search.opened != nil
    }

    nonisolated internal static func searchDisplayTarget(for search: Search) -> String {
        if isPageOpenSearch(search) {
            if let openedName = search.opened?.name.trimmingCharacters(in: .whitespacesAndNewlines),
               !openedName.isEmpty {
                return openedName
            }
            if let urlString = search.url?.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines),
               !urlString.isEmpty {
                return urlString
            }
        }
        return search.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated internal static func localizedSearchTraceText(
        for search: Search,
        language lang: ShionLanguage
    ) -> String {
        let target = searchDisplayTarget(for: search)
        if isPageOpenSearch(search) {
            switch (search.state, target.isEmpty) {
            case (.running, false):
                return ShionL10n.format("talk.page.running", target, language: lang)
            case (.running, true):
                return ShionL10n.string("talk.page.running_empty", language: lang)
            case (.done, false):
                return ShionL10n.format("talk.page.done", target, language: lang)
            case (.done, true):
                return ShionL10n.string("talk.page.done_empty", language: lang)
            case (.failed, false):
                return ShionL10n.format("talk.page.failed", target, language: lang)
            case (.failed, true):
                return ShionL10n.string("talk.page.failed_empty", language: lang)
            case (.stopped, false):
                return ShionL10n.format("talk.page.stopped", target, language: lang)
            case (.stopped, true):
                return ShionL10n.string("talk.page.stopped_empty", language: lang)
            case (.unknown, false):
                return ShionL10n.format("talk.page.unknown", target, language: lang)
            case (.unknown, true):
                return ShionL10n.string("talk.page.unknown_empty", language: lang)
            }
        } else {
            switch (search.state, target.isEmpty) {
            case (.running, false):
                return ShionL10n.format("talk.search.running", target, language: lang)
            case (.running, true):
                return ShionL10n.string("talk.search.running_empty", language: lang)
            case (.done, false):
                return ShionL10n.format("talk.search.done", target, language: lang)
            case (.done, true):
                return ShionL10n.string("talk.search.done_empty", language: lang)
            case (.failed, false):
                return ShionL10n.format("talk.search.failed", target, language: lang)
            case (.failed, true):
                return ShionL10n.string("talk.search.failed_empty", language: lang)
            case (.stopped, false):
                return ShionL10n.format("talk.search.stopped", target, language: lang)
            case (.stopped, true):
                return ShionL10n.string("talk.search.stopped_empty", language: lang)
            case (.unknown, false):
                return ShionL10n.format("talk.search.unknown", target, language: lang)
            case (.unknown, true):
                return ShionL10n.string("talk.search.unknown_empty", language: lang)
            }
        }
    }

    @ViewBuilder
    private func searchBlockRow(
        id: String,
        search: Search,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let isPageOpen = Self.isPageOpenSearch(search)
        let labelText = Self.localizedSearchTraceText(for: search, language: lang)
        let hasSnapshotAction = (search.opened.map { !$0.fileId.isEmpty } ?? false)
        let hasLinkAction = (search.url != nil)
        let hasActions = hasSnapshotAction || hasLinkAction
        let problemText = search.problem?.localizedDescription(in: lang, models: shion.models)
        let snapshotErrorText = searchSnapshotProblems[id]?.localizedDescription(in: lang, models: shion.models)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let strokeColor: Color = if search.problem != nil {
            p.accent.opacity(0.32)
        } else {
            switch search.state {
            case .running: p.accent.opacity(0.32)
            case .failed: p.accent.opacity(0.28)
            case .done, .stopped, .unknown: p.hairline
            }
        }
        let textColor: Color = switch search.state {
        case .running: p.inkPrimary
        case .done, .failed, .unknown: p.inkSecondary
        case .stopped: p.inkMuted
        }
        let combinedAXLabel: String = [labelText, problemText, snapshotErrorText]
            .compactMap { $0 }
            .joined(separator: " · ")

        let cardBody = VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                searchLeadingIndicator(for: search.state, isPageOpen: isPageOpen, palette: p)

                Text(verbatim: labelText)
                    .font(.system(size: compact ? 12 : 12.5, weight: search.state == .running ? .medium : .regular))
                    .lineSpacing(3)
                    .foregroundStyle(textColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !compact, hasActions {
                    openedPageActionButtons(id: id, search: search, palette: p, language: lang)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if compact, hasActions {
                HStack(spacing: 6) {
                    openedPageActionButtons(id: id, search: search, palette: p, language: lang)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 21)
            }

            if let problemText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)
                        .accessibilityHidden(true)

                    Text(verbatim: problemText)
                        .font(.system(size: compact ? 11.5 : 12, weight: .regular))
                        .lineSpacing(2.5)
                        .foregroundStyle(p.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 21)
                .shionDebugFrameProbe("shion.talk.searchProblem.\(id)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel(problemText)
                .accessibilityIdentifier("shion.talk.searchProblem.\(id)")
            }

            if let snapshotErrorText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)
                        .accessibilityHidden(true)

                    Text(verbatim: snapshotErrorText)
                        .font(.system(size: compact ? 11.5 : 12, weight: .regular))
                        .lineSpacing(2.5)
                        .foregroundStyle(p.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 21)
                .shionDebugFrameProbe("shion.talk.searchError.\(id)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel(snapshotErrorText)
                .accessibilityIdentifier("shion.talk.searchError.\(id)")
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6.5 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.codeBlock, in: shape)
        .overlay(shape.strokeBorder(strokeColor, lineWidth: borderWidth))
        .shionDebugFrameProbe("shion.talk.search.\(id)")

        if hasActions || problemText != nil || snapshotErrorText != nil {
            cardBody
                .accessibilityElement(children: .contain)
                .accessibilityLabel(combinedAXLabel)
                .accessibilityIdentifier("shion.talk.search.\(id)")
        } else {
            cardBody
                .accessibilityElement(children: .combine)
                .accessibilityLabel(labelText)
                .accessibilityIdentifier("shion.talk.search.\(id)")
        }
    }

    @ViewBuilder
    private func openedPageActionButtons(
        id: String,
        search: Search,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        HStack(spacing: 6) {
            if let opened = search.opened, !opened.fileId.isEmpty {
                let isFetching = openingSearchSnapshotIDs.contains(id)
                let snapshotTitle = isFetching
                    ? ShionL10n.string("talk.page.opening_snapshot", language: lang)
                    : ShionL10n.string("talk.page.open_snapshot", language: lang)
                let snapshotID = "shion.talk.searchSnapshot.\(id)"

                Button {
                    triggerOpenSearchSnapshot(id: id, opened: opened)
                } label: {
                    HStack(spacing: 4.5) {
                        if isFetching {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                        }

                        Text(snapshotTitle)
                            .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isFetching ? p.inkMuted : p.accent)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(p.composerCard, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            isFetching ? p.hairline : p.accent.opacity(0.34),
                            lineWidth: borderWidth
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isFetching)
                .shionDebugFrameProbe(snapshotID)
                .accessibilityLabel(snapshotTitle)
                .accessibilityIdentifier(snapshotID)
            }

            if let webURL = search.url {
                let linkTitle = ShionL10n.string("talk.page.open_url", language: lang)
                let linkID = "shion.talk.searchLink.\(id)"

                Button {
                    CitationSupport.openWebURL(webURL, customHandler: openWebURLAction)
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .accessibilityHidden(true)

                        Text(linkTitle)
                            .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(p.inkSecondary)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(p.composerCard, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(p.hairline, lineWidth: borderWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(webURL.absoluteString)
                .shionDebugFrameProbe(linkID)
                .accessibilityLabel(linkTitle)
                .accessibilityIdentifier(linkID)
            }
        }
    }

    private func cancelSearchSnapshot(id: String) {
        searchSnapshotTasks[id]?.cancel()
        searchSnapshotTasks[id] = nil
        searchSnapshotTokens[id] = nil
        openingSearchSnapshotIDs.remove(id)
    }

    private func cancelAllSearchSnapshots() {
        for task in searchSnapshotTasks.values {
            task.cancel()
        }
        searchSnapshotTasks = [:]
        searchSnapshotTokens = [:]
        openingSearchSnapshotIDs = []
    }

    private func triggerOpenSearchSnapshot(id: String, opened: OpenedPage) {
        guard !opened.fileId.isEmpty, !openingSearchSnapshotIDs.contains(id) else { return }
        let attached = Attached(opened)
        let token = UUID()
        openingSearchSnapshotIDs.insert(id)
        searchSnapshotProblems[id] = nil
        searchSnapshotTasks[id]?.cancel()
        searchSnapshotTokens[id] = token
        searchSnapshotTasks[id] = Task { @MainActor in
            defer {
                if searchSnapshotTokens[id] == token {
                    openingSearchSnapshotIDs.remove(id)
                    searchSnapshotTasks[id] = nil
                    searchSnapshotTokens[id] = nil
                }
            }
            do throws(ServerError) {
                let url = try await shion.file(attached)
                guard !Task.isCancelled, searchSnapshotTokens[id] == token else { return }
                CitationSupport.openCitationFile(attached, at: url, customHandler: openCitationFileAction)
            } catch {
                guard !Task.isCancelled, searchSnapshotTokens[id] == token else { return }
                searchSnapshotProblems[id] = error.problem
            }
        }
    }

    @ViewBuilder
    private func searchLeadingIndicator(
        for state: Search.State,
        isPageOpen: Bool,
        palette p: RebornPalette
    ) -> some View {
        switch state {
        case .running:
            if reduceMotion {
                Image(systemName: isPageOpen ? "globe" : "magnifyingglass")
                    .font(.system(size: compact ? 11 : 11.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 13, height: 13)
                    .accessibilityHidden(true)
            }
        case .done, .unknown:
            Image(systemName: isPageOpen ? "globe" : "magnifyingglass")
                .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: isPageOpen ? "globe" : "exclamationmark.magnifyingglass")
                .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                .foregroundStyle(p.accent)
                .accessibilityHidden(true)
        case .stopped:
            Image(systemName: isPageOpen ? "globe" : "stop.circle")
                .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .accessibilityHidden(true)
        }
    }

    private func inPlaceRetryButton(lineID: Line.ID, titleKey: String, palette p: RebornPalette) -> some View {
        let canRetry = (talk.sendProblem == nil && !talk.removed)
        return Button {
            talk.retry(lineID)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                Text(tr(titleKey))
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(canRetry ? p.accent : p.inkMuted)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(p.composerCard, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!canRetry)
        .accessibilityIdentifier("shion.talk.retry.\(lineID)")
    }

    private func runningProsePlaceholder(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        Text(tr("talk.phase.running"))
            .shionEditorialSerif(size: compact ? 14 : 15, weight: .regular, language: lang)
            .foregroundStyle(p.inkMuted)
    }

    private func answeredProblemCard(message: String, palette p: RebornPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.accent)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: compact ? 12.5 : 13, weight: .regular))
                .lineSpacing(3.5)
                .foregroundStyle(p.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(p.codeBlock, in: shape)
        .overlay(shape.strokeBorder(p.accent.opacity(0.38), lineWidth: 1))
    }
}

// MARK: - Main Conversation Log View

public struct ConversationView: View {
    public let shion: Shion
    @Bindable public var talk: Talk
    public var deskStyle: RebornDeskStyle
    public var focusTrigger: Int
    public var topBanner: AnyView?
    public var onNewDiscussion: (@MainActor () -> Void)?
    public var onQuickAsk: (@MainActor () -> Void)?
    public var onRequestPairing: (@MainActor () -> Void)?

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @State private var isLoadingOlder = false
    @State private var isPinnedToBottom = true
    @State private var isTailVisibleInViewport = false
    @State private var isHostWindowKey = false
    @State private var showJumpToLatest = false
    @State private var hasPositionedNonEmptyLines = false
    @State private var isRestoringScroll = false
    @State private var rowFrames: [String: CGRect] = [:]

    private struct ScrollMetrics: Equatable {
        var contentHeight: CGFloat
        var visibleMinY: CGFloat
        var visibleHeight: CGFloat
        var distanceFromBottom: CGFloat
        var isTailInViewport: Bool
    }

    public init(
        shion: Shion,
        talk: Talk,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        focusTrigger: Int = 1,
        topBanner: AnyView? = nil,
        onNewDiscussion: (@MainActor () -> Void)? = nil,
        onQuickAsk: (@MainActor () -> Void)? = nil,
        onRequestPairing: (@MainActor () -> Void)? = nil
    ) {
        self.shion = shion
        self.talk = talk
        self.deskStyle = deskStyle
        self.focusTrigger = focusTrigger
        self.topBanner = topBanner
        self.onNewDiscussion = onNewDiscussion
        self.onQuickAsk = onQuickAsk
        self.onRequestPairing = onRequestPairing
    }

    private var activeLanguage: ShionLanguage {
        if let languageOverride {
            return languageOverride.resolved()
        }
        if environmentLanguage != .system {
            return environmentLanguage.resolved()
        }
        return ShionLocaleManager.shared.resolvedLanguage
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette

        ZStack {
            paperBackground(palette: p)

            if talk.removed {
                removedDiscussionState(palette: p, language: lang)
            } else {
                activeConversationCanvas(palette: p, language: lang)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Paper Canvas Background

    @ViewBuilder
    private func paperBackground(palette p: RebornPalette) -> some View {
        if deskStyle == .cardedWarmGradient && !reduceTransparency {
            LinearGradient(
                colors: [p.paperGradientTop, p.paperGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        } else {
            p.paper.ignoresSafeArea()
        }
    }

    // MARK: - Removed Discussion State

    private func removedDiscussionState(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        VStack(spacing: 16) {
            ShionMark(size: 32)
                .opacity(0.82)

            Text(tr("talk.removed.heading"))
                .shionEditorialSerif(size: 22, weight: .medium, language: lang)
                .foregroundStyle(p.inkPrimary)
                .multilineTextAlignment(.center)

            Text(Problem(.talkRemoved).localizedDescription(in: lang))
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .multilineTextAlignment(.center)

            Button {
                onNewDiscussion?()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(tr("talk.removed.action"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(p.onAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(p.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityIdentifier("shion.talk.removedAction")
        }
        .padding(32)
        .frame(maxWidth: 460)
    }

    // MARK: - Active Scrollable Conversation Log + Floating Controls + Bottom SafeAreaBar

    private func activeConversationCanvas(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        let lineIDs = talk.lines.map(\.id)
        let seenGate = TalkSeenGate.make(
            shion: shion,
            talk: talk,
            isHostWindowFrontmostKey: isHostWindowKey,
            isTailVisibleInViewport: !talk.lines.isEmpty && isTailVisibleInViewport
        )

        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                paginationHeader(palette: p)

                if talk.lines.isEmpty && !talk.isNew && talk.problem == nil {
                    existingTalkPendingPlaceholder(palette: p, language: lang)
                }

                ForEach(talk.lines) { line in
                    ConversationLineRow(
                        shion: shion,
                        talk: talk,
                        line: line,
                        deskStyle: deskStyle,
                        compact: false
                    )
                    .id(line.id)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("shion.talk.scrollContent"))
                    } action: { newRect in
                        let quantized = CGRect(
                            x: 0,
                            y: round(newRect.minY),
                            width: round(newRect.width),
                            height: round(newRect.height)
                        )
                        if rowFrames[line.id] != quantized {
                            rowFrames[line.id] = quantized
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
            .coordinateSpace(name: "shion.talk.scrollContent")
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
            let distance = max(0, geometry.contentSize.height - geometry.visibleRect.maxY)
            let tailVisible = geometry.contentSize.height > 0
                && geometry.visibleRect.height > 0
                && distance <= 4.0
            return ScrollMetrics(
                contentHeight: round(geometry.contentSize.height),
                visibleMinY: round(geometry.visibleRect.minY),
                visibleHeight: round(geometry.visibleRect.height),
                distanceFromBottom: round(distance),
                isTailInViewport: tailVisible
            )
        } action: { oldMetrics, newMetrics in
            if isTailVisibleInViewport != newMetrics.isTailInViewport {
                isTailVisibleInViewport = newMetrics.isTailInViewport
            }
            guard hasPositionedNonEmptyLines, !isRestoringScroll else { return }
            let contentGrew = newMetrics.contentHeight > oldMetrics.contentHeight
            let viewportShrank = oldMetrics.visibleHeight > 0
                && newMetrics.visibleHeight < oldMetrics.visibleHeight
            if !isLoadingOlder,
               isPinnedToBottom,
               (contentGrew || viewportShrank),
               let lastId = talk.lines.last?.id {
                showJumpToLatest = false
                scrollPosition.scrollTo(id: lastId, anchor: .bottom)
                if viewportShrank {
                    Task { @MainActor in
                        if isPinnedToBottom {
                            scrollPosition.scrollTo(id: lastId, anchor: .bottom)
                        }
                    }
                }
            } else {
                isPinnedToBottom = newMetrics.distanceFromBottom <= 60
                let shouldShowJump = newMetrics.distanceFromBottom > 120 && !talk.lines.isEmpty
                if showJumpToLatest != shouldShowJump {
                    showJumpToLatest = shouldShowJump
                }
                updateReadingBookmark(metrics: newMetrics)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if topBanner != nil || talk.problem != nil {
                VStack(spacing: 8) {
                    if let topBanner {
                        topBanner
                    }
                    if let talkProblem = talk.problem {
                        talkProblemBanner(problem: talkProblem, palette: p, language: lang)
                    }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, 32)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .top) {
            let topPaper = (deskStyle == .cardedWarmGradient && !reduceTransparency)
                ? p.paperGradientTop
                : p.paper
            LinearGradient(
                colors: [
                    topPaper,
                    topPaper.opacity(0.95),
                    topPaper.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 56)
            .frame(maxWidth: .infinity)
            .ignoresSafeArea(.container, edges: .top)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if showJumpToLatest {
                jumpToLatestButton(palette: p)
                    .padding(.bottom, 10)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let edgePaper = (deskStyle == .cardedWarmGradient && !reduceTransparency)
                ? p.paperGradientBottom
                : p.paper
            HStack {
                Spacer(minLength: 0)
                ComposerView(
                    shion: shion,
                    talk: talk,
                    isReplyMode: true,
                    focusTrigger: focusTrigger,
                    onQuickAsk: onQuickAsk,
                    onRequestPairing: onRequestPairing
                )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .background(
                LinearGradient(
                    colors: [
                        edgePaper.opacity(0.0),
                        edgePaper.opacity(0.88),
                        edgePaper
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            )
        }
        .background(
            hostWindowObserverView
        )
        .onAppear {
            if !talk.lines.isEmpty {
                restoreInitialScrollPosition()
            }
            if seenGate.shouldMarkSeen {
                talk.seen()
            }
        }
        .onChange(of: seenGate) { _, newGate in
            if newGate.shouldMarkSeen {
                talk.seen()
            }
        }
        .onChange(of: talk.id) { _, _ in
            isLoadingOlder = false
            showJumpToLatest = false
            isTailVisibleInViewport = false
            hasPositionedNonEmptyLines = false
            isRestoringScroll = false
            rowFrames = [:]
            if !talk.lines.isEmpty {
                restoreInitialScrollPosition()
            } else {
                isPinnedToBottom = true
            }
        }
        .onChange(of: lineIDs) { oldIDs, newIDs in
            let validSet = Set(newIDs)
            rowFrames = rowFrames.filter { validSet.contains($0.key) }
            guard !newIDs.isEmpty else {
                showJumpToLatest = false
                isTailVisibleInViewport = false
                isPinnedToBottom = true
                return
            }
            if !hasPositionedNonEmptyLines {
                restoreInitialScrollPosition()
                return
            }
            guard !isLoadingOlder, !isRestoringScroll else { return }
            if newIDs.last != oldIDs.last, let lastId = newIDs.last {
                let localUserJustAsked: Bool = {
                    guard let lastLine = talk.lines.last else { return false }
                    if case .asked(let asked) = lastLine.content {
                        return asked.phase == .sending
                    }
                    return false
                }()
                if isPinnedToBottom || localUserJustAsked {
                    isPinnedToBottom = true
                    showJumpToLatest = false
                    scrollPosition.scrollTo(id: lastId, anchor: .bottom)
                }
            }
        }
        .onChange(of: scrollPosition.viewID(type: String.self)) { _, newID in
            guard hasPositionedNonEmptyLines, !isRestoringScroll, !isLoadingOlder, let newID else { return }
            // Only fall back to viewID when row geometry has not yet resolved a bookmark
            if rowFrames.isEmpty, talk.reading != newID {
                talk.reading = newID
                talk.readingPart = nil
            }
        }
    }

    // MARK: - Existing Unfetched Talk Calm Placeholder (Never Shows Empty-Desk Welcome)

    private func existingTalkPendingPlaceholder(
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let isOffline: Bool = {
            if case .offline = shion.link.effectiveState(at: .now) { return true }
            return false
        }()
        let trimmedTitle = talk.head?.title?.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 12) {
            if let title = trimmedTitle, !title.isEmpty {
                Text(verbatim: title)
                    .shionEditorialSerif(size: 20, weight: .medium, language: lang)
                    .foregroundStyle(p.inkPrimary)
                    .multilineTextAlignment(.center)
            }

            if isOffline {
                Text(tr("talk.loading.offline_hint"))
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(p.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(tr("talk.loading.fetching"))
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(p.inkSecondary)
                }
            }
        }
        .padding(.vertical, 56)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .shionDebugFrameProbe("shion.talk.pendingExisting")
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shion.talk.pendingExisting")
    }

    // MARK: - Top Banners & Pagination Header

    private func talkProblemBanner(
        problem: Problem,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.accent)
                .accessibilityHidden(true)

            Text(problem.localizedDescription(in: lang, models: shion.models))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(p.composerCard, in: shape)
        .overlay(shape.strokeBorder(p.accent.opacity(0.42), lineWidth: 1))
        .shadow(color: p.composerShadow, radius: 8, x: 0, y: 2)
        .accessibilityIdentifier("shion.talk.problemBanner")
    }

    @ViewBuilder
    private func paginationHeader(palette p: RebornPalette) -> some View {
        if talk.olderLimited {
            HStack {
                Spacer(minLength: 0)
                Text(tr("talk.pagination.older_limited"))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(p.inkMuted)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 4)
            .accessibilityIdentifier("shion.talk.olderLimited")
        } else if talk.hasOlder {
            HStack {
                Spacer(minLength: 0)
                Button {
                    guard !isLoadingOlder else { return }
                    Task { @MainActor in
                        let anchor = talk.lines.first?.id
                        isLoadingOlder = true
                        await talk.loadOlder()
                        isLoadingOlder = false
                        if let anchor {
                            scrollPosition.scrollTo(id: anchor, anchor: .top)
                        }
                    }
                } label: {
                    Text(isLoadingOlder ? tr("talk.pagination.loading") : tr("talk.pagination.load_older"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(p.userBubble, in: Capsule())
                        .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isLoadingOlder)
                .accessibilityIdentifier("shion.talk.loadOlder")
                Spacer(minLength: 0)
            }
            .padding(.bottom, 4)
        }
    }

    // MARK: - Floating Jump-to-Latest Pill

    private func performJumpToLatest() {
        isPinnedToBottom = true
        showJumpToLatest = false
        if let lastId = talk.lines.last?.id {
            if reduceMotion {
                scrollPosition.scrollTo(id: lastId, anchor: .bottom)
            } else {
                withAnimation(.snappy(duration: 0.22)) {
                    scrollPosition.scrollTo(id: lastId, anchor: .bottom)
                }
            }
        }
    }

    private func jumpToLatestButton(palette p: RebornPalette) -> some View {
        Button {
            performJumpToLatest()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                Text(tr("talk.scroll.jump_to_latest"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.inkPrimary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .shionFloatingGlassPill()
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe("shion.talk.jumpToLatest")
        .accessibilityLabel(tr("talk.scroll.jump_to_latest"))
        .accessibilityIdentifier("shion.talk.jumpToLatest")
    }

    // MARK: - Initial Reading Position Restoration & Long-Line Fractional Bookmarking

    private func updateReadingBookmark(metrics: ScrollMetrics) {
        guard !talk.lines.isEmpty, metrics.visibleHeight > 0 else { return }

        if metrics.isTailInViewport, let lastID = talk.lines.last?.id {
            let lastPart: Double?
            if let rect = rowFrames[lastID], rect.height > metrics.visibleHeight + 1.0 {
                lastPart = 1.0
            } else {
                lastPart = nil
            }
            if talk.reading != lastID { talk.reading = lastID }
            if talk.readingPart != lastPart { talk.readingPart = lastPart }
            return
        }

        let targetID: String?
        if let hit = talk.lines.first(where: { line in
            guard let rect = rowFrames[line.id] else { return false }
            return rect.maxY > metrics.visibleMinY + 6.0
        })?.id {
            targetID = hit
        } else {
            targetID = scrollPosition.viewID(type: String.self)
        }

        guard let targetID else { return }

        let targetPart: Double?
        if let rect = rowFrames[targetID], rect.height > metrics.visibleHeight + 1.0 {
            let span = rect.height - metrics.visibleHeight
            let raw = Double((metrics.visibleMinY - rect.minY) / span)
            let clamped = min(max(raw, 0.0), 1.0)
            targetPart = (clamped * 1000.0).rounded() / 1000.0
        } else {
            targetPart = nil
        }

        if talk.reading != targetID {
            talk.reading = targetID
        }
        if talk.readingPart != targetPart {
            talk.readingPart = targetPart
        }
    }

    private func restoreInitialScrollPosition() {
        hasPositionedNonEmptyLines = true
        isRestoringScroll = true
        let applyScroll: () -> Void

        if let saved = talk.reading, talk.lines.contains(where: { $0.id == saved }) {
            let isLast = (saved == talk.lines.last?.id)
            if let part = talk.readingPart, part.isFinite {
                let clamped = min(max(part, 0.0), 1.0)
                let atTail = isLast && clamped >= 0.98
                isPinnedToBottom = atTail
                showJumpToLatest = !atTail && talk.lines.count > 2
                applyScroll = {
                    scrollPosition.scrollTo(id: saved, anchor: UnitPoint(x: 0.5, y: clamped))
                }
            } else {
                isPinnedToBottom = isLast
                showJumpToLatest = !isLast && talk.lines.count > 2
                applyScroll = {
                    scrollPosition.scrollTo(id: saved, anchor: isLast ? .bottom : .top)
                }
            }
        } else if let lastId = talk.lines.last?.id {
            isPinnedToBottom = true
            showJumpToLatest = false
            applyScroll = {
                scrollPosition.scrollTo(id: lastId, anchor: .bottom)
            }
        } else {
            isPinnedToBottom = true
            showJumpToLatest = false
            applyScroll = {}
        }

        applyScroll()
        Task { @MainActor in
            applyScroll()
            try? await Task.sleep(for: .milliseconds(60))
            isRestoringScroll = false
        }
    }

    @ViewBuilder
    private var hostWindowObserverView: some View {
        #if os(macOS)
        HostWindowKeyProbe(isFrontmostKeyWindow: $isHostWindowKey)
            .frame(width: 0, height: 0)
        #else
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { isHostWindowKey = true }
        #endif
    }
}

// MARK: - Unified Read-Receipt Gate & Host NSWindow Key-State Probe

struct TalkSeenGate: Equatable {
    let talkID: String
    let lastLineID: String?
    let lastLinePhase: Phase?
    let unread: Bool?
    let updated: Date?
    let isOnline: Bool
    let isHostWindowFrontmostKey: Bool
    let isTailVisibleInViewport: Bool

    var shouldMarkSeen: Bool {
        isOnline
            && isHostWindowFrontmostKey
            && isTailVisibleInViewport
            && unread == true
            && lastLineID != nil
    }

    @MainActor
    static func make(
        shion: Shion,
        talk: Talk,
        isHostWindowFrontmostKey: Bool,
        isTailVisibleInViewport: Bool
    ) -> TalkSeenGate {
        let lastPhase: Phase? = switch talk.lines.last?.content {
        case .asked(let asked): asked.phase
        case .answered(let answered): answered.phase
        case nil: nil
        }
        return TalkSeenGate(
            talkID: talk.id,
            lastLineID: talk.lines.last?.id,
            lastLinePhase: lastPhase,
            unread: talk.head?.unread,
            updated: talk.head?.updated,
            isOnline: shion.link == .online,
            isHostWindowFrontmostKey: isHostWindowFrontmostKey,
            isTailVisibleInViewport: isTailVisibleInViewport
        )
    }
}

#if os(macOS)
struct HostWindowKeyProbe: NSViewRepresentable {
    @Binding var isFrontmostKeyWindow: Bool

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onStateChange = { isFrontmost in
            if isFrontmostKeyWindow != isFrontmost {
                isFrontmostKeyWindow = isFrontmost
            }
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onStateChange = { isFrontmost in
            if isFrontmostKeyWindow != isFrontmost {
                isFrontmostKeyWindow = isFrontmost
            }
        }
        nsView.scheduleRefresh()
    }

    @MainActor
    final class ProbeNSView: NSView {
        var onStateChange: ((Bool) -> Void)?
        private weak var observedWindow: NSWindow?
        private var lastDelivered: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            rebuildObservers()
            scheduleRefresh()
        }

        override func removeFromSuperview() {
            NotificationCenter.default.removeObserver(self)
            observedWindow = nil
            super.removeFromSuperview()
        }

        private func rebuildObservers() {
            guard observedWindow !== window else { return }
            NotificationCenter.default.removeObserver(self)
            observedWindow = window
            guard let win = window else { return }

            let center = NotificationCenter.default
            let windowNotifications: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.willBeginSheetNotification,
                NSWindow.didEndSheetNotification,
                NSWindow.willCloseNotification
            ]
            for name in windowNotifications {
                center.addObserver(
                    self,
                    selector: #selector(handleWindowOrAppNotification(_:)),
                    name: name,
                    object: win
                )
            }
            let appNotifications: [Notification.Name] = [
                NSApplication.didBecomeActiveNotification,
                NSApplication.didResignActiveNotification
            ]
            for name in appNotifications {
                center.addObserver(
                    self,
                    selector: #selector(handleWindowOrAppNotification(_:)),
                    name: name,
                    object: nil
                )
            }
        }

        @objc private func handleWindowOrAppNotification(_ notification: Notification) {
            deliverNow()
        }

        func scheduleRefresh() {
            let computed = computeIsFrontmostKey()
            guard lastDelivered != computed else { return }
            Task { @MainActor [weak self] in
                self?.deliverNow()
            }
        }

        private func computeIsFrontmostKey() -> Bool {
            guard let win = window else { return false }
            let isNonActivatingPanel = (win as? NSPanel)?.styleMask.contains(.nonactivatingPanel) == true
            return (NSApp.isActive || isNonActivatingPanel)
                && win.isVisible
                && win.isKeyWindow
                && win.attachedSheet == nil
        }

        private func deliverNow() {
            let current = computeIsFrontmostKey()
            guard lastDelivered != current else { return }
            lastDelivered = current
            onStateChange?(current)
        }
    }
}
#endif
