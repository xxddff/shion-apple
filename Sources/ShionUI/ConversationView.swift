import Foundation
import SwiftUI
import ShionKit
#if os(macOS)
import AppKit
#endif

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

        switch line.content {
        case .asked(let asked):
            askedRow(asked, palette: p, language: lang)
        case .answered(let answered):
            answeredRow(answered, palette: p, language: lang)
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

        return VStack(alignment: .leading, spacing: compact ? 6 : 8) {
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

            if asked.phase != .done {
                askedPhaseFooter(asked, palette: p, language: lang)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            HStack(spacing: 6) {
                Circle()
                    .fill(p.inkMuted.opacity(0.65))
                    .frame(width: 5.5, height: 5.5)
                    .accessibilityHidden(true)
                Text(tr("talk.phase.sending"))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(p.inkMuted)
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
                ForEach(answered.blocks) { block in
                    switch block.kind {
                    case .text(let text):
                        if !text.isEmpty {
                            EditorialMarkdownView(text, compact: compact)
                        } else if answered.phase == .running {
                            runningProsePlaceholder(palette: p, language: lang)
                        }
                    case .unknown(let type, let fallback):
                        InertExtensionBlockView(type: type, fallback: fallback, compact: compact)
                    }
                }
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

            if talk.retryTarget == answered.id {
                inPlaceRetryButton(lineID: answered.id, titleKey: "talk.action.retry_answer", palette: p)
            }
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
            if !isLoadingOlder,
               isPinnedToBottom,
               newMetrics.contentHeight > oldMetrics.contentHeight,
               let lastId = talk.lines.last?.id {
                showJumpToLatest = false
                scrollPosition.scrollTo(id: lastId, anchor: .bottom)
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
        .shionTestAnchor("shion.talk.pendingExisting")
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
        .shionTestAnchor("shion.talk.jumpToLatest") {
            performJumpToLatest()
        }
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
