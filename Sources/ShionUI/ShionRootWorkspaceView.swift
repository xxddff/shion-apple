import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

// MARK: - Editorial Model Selection & Sample Turn Preview (PR #0 + Issue #2 Variants)

public enum RebornDeskModelOption: String, CaseIterable, Identifiable, Sendable {
    case auto
    case claudeOpus
    case claudeSonnet
    case geminiPro

    public var id: Self { self }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .auto:
            return ShionL10n.string("desk.composer.model_auto", language: language)
        case .claudeOpus:
            return ShionL10n.string("desk.composer.model_opus", language: language)
        case .claudeSonnet:
            return ShionL10n.string("desk.composer.model_sonnet", language: language)
        case .geminiPro:
            return ShionL10n.string("desk.composer.model_gemini", language: language)
        }
    }
}

/// Sample editorial conversation turn used to visually compare `RebornDeskStyle.cardedWarmGradient`
/// (2024.10–2025.03 boxed card style) against `RebornDeskStyle.flatEditorialPaper` (post-2025.03 unboxed paper style).
public struct RebornPreviewTurn: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let userPrompt: String
    public let assistantIntro: String
    public let assistantPoints: [String]
    public let assistantOutro: String

    public init(
        id: String = "sample-turn-1",
        title: String,
        userPrompt: String,
        assistantIntro: String,
        assistantPoints: [String],
        assistantOutro: String
    ) {
        self.id = id
        self.title = title
        self.userPrompt = userPrompt
        self.assistantIntro = assistantIntro
        self.assistantPoints = assistantPoints
        self.assistantOutro = assistantOutro
    }

    public static func editorialSample(in language: ShionLanguage) -> RebornPreviewTurn {
        RebornPreviewTurn(
            title: ShionL10n.string("preview.turn.title", language: language),
            userPrompt: ShionL10n.string("preview.turn.user", language: language),
            assistantIntro: ShionL10n.string("preview.turn.assistant_intro", language: language),
            assistantPoints: [
                ShionL10n.string("preview.turn.assistant_point1", language: language),
                ShionL10n.string("preview.turn.assistant_point2", language: language)
            ],
            assistantOutro: ShionL10n.string("preview.turn.assistant_outro", language: language)
        )
    }
}

// MARK: - Reborn Root Workspace View

public struct ShionRootWorkspaceView<MacPreferencesSection: View>: View {
    public let shion: Shion
    public let deskStyle: RebornDeskStyle
    public let previewTurns: [RebornPreviewTurn]
    public var newDiscussionTrigger: Int
    public var settingsOpenTrigger: Int
    private let onQuickAsk: (@MainActor () -> Void)?
    private let macPreferencesSection: MacPreferencesSection

    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var columnVisibility: NavigationSplitViewVisibility
    @State private var snapshotSidebarOpen: Bool
    @State private var showPairingSheet: Bool
    @State private var draftText: String = ""
    @State private var selectedModel: RebornDeskModelOption = .auto
    @State private var composerFocusCounter: Int = 1
    @State private var deskNoticeKey: String?

    public init(
        shion: Shion,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        previewTurns: [RebornPreviewTurn] = [],
        initialSidebarOpen: Bool = true,
        initialShowPairingSheet: Bool = false,
        newDiscussionTrigger: Int = 0,
        settingsOpenTrigger: Int = 0,
        onQuickAsk: (@MainActor () -> Void)? = nil,
        @ViewBuilder macPreferencesSection: () -> MacPreferencesSection
    ) {
        self.shion = shion
        self.deskStyle = deskStyle
        self.previewTurns = previewTurns
        self.newDiscussionTrigger = newDiscussionTrigger
        self.settingsOpenTrigger = settingsOpenTrigger
        self.onQuickAsk = onQuickAsk
        self.macPreferencesSection = macPreferencesSection()
        self._columnVisibility = State(initialValue: initialSidebarOpen ? .all : .detailOnly)
        self._snapshotSidebarOpen = State(initialValue: initialSidebarOpen)
        self._showPairingSheet = State(initialValue: initialShowPairingSheet)
    }

    public init(
        shion: Shion,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        previewTurns: [RebornPreviewTurn] = [],
        initialSidebarOpen: Bool = true,
        initialShowPairingSheet: Bool = false,
        newDiscussionTrigger: Int = 0,
        settingsOpenTrigger: Int = 0,
        onQuickAsk: (@MainActor () -> Void)? = nil
    ) where MacPreferencesSection == EmptyView {
        self.init(
            shion: shion,
            deskStyle: deskStyle,
            previewTurns: previewTurns,
            initialSidebarOpen: initialSidebarOpen,
            initialShowPairingSheet: initialShowPairingSheet,
            newDiscussionTrigger: newDiscussionTrigger,
            settingsOpenTrigger: settingsOpenTrigger,
            onQuickAsk: onQuickAsk
        ) {
            EmptyView()
        }
    }

    private var activeLanguage: ShionLanguage {
        (languageOverride ?? ShionLocaleManager.shared.resolvedLanguage).resolved()
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    private var hasDraftContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette

        Group {
            if isSnapshot {
                snapshotSplitWorkspace(palette: p)
            } else {
                liveSystemSplitWorkspace(palette: p)
            }
        }
        .tint(p.accent)
        .environment(\.shionDeskStyle, deskStyle)
        .environment(\.shionLanguage, lang)
        .environment(\.locale, lang.locale)
        .onChange(of: newDiscussionTrigger) { _, _ in
            guard !isSnapshot else { return }
            startNewDiscussion()
        }
        .onChange(of: settingsOpenTrigger) { _, _ in
            guard !isSnapshot else { return }
            showPairingSheet = true
        }
        .sheet(isPresented: $showPairingSheet) {
            PairingSettingsSheet(
                shion: shion,
                onDismiss: { showPairingSheet = false }
            ) {
                macPreferencesSection
            }
            .environment(\.shionLanguage, lang)
            .environment(\.locale, lang.locale)
            #if os(macOS)
            .frame(minWidth: 500, idealWidth: 540, minHeight: 480, idealHeight: 530)
            #endif
        }
    }

    // MARK: - Live System NavigationSplitView (Genuine macOS 26/27 Sidebar & Toolbar Material)

    private func liveSystemSplitWorkspace(palette p: RebornPalette) -> some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List {
                Section {
                    HStack(spacing: 9) {
                        ShionMark(size: 22)
                        Text(tr("workspace.app_name"))
                            .shionEditorialSerif(size: 18, weight: .semibold, language: activeLanguage)
                            .foregroundStyle(p.inkPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)

                    Button(action: startNewDiscussion) {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.accent)
                            Text(tr("sidebar.new_discussion"))
                                .font(.system(size: 13.5, weight: .medium))
                            Spacer(minLength: 4)
                            Text("⌘N")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shion.sidebar.newDiscussion")
                }

                Section(tr("sidebar.recents_header")) {
                    if previewTurns.isEmpty {
                        Text(tr("sidebar.recents_empty"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(previewTurns) { turn in
                            Label(turn.title, systemImage: "bubble.left")
                                .font(.system(size: 13, weight: .medium))
                        }
                    }
                }

                Section(tr("sidebar.workspace_header")) {
                    liveSidebarPlaceholderRow(
                        icon: "lightbulb",
                        title: tr("sidebar.insights"),
                        badge: tr("sidebar.soon_badge"),
                        highlighted: false,
                        palette: p
                    )
                    liveSidebarPlaceholderRow(
                        icon: "bell",
                        title: tr("sidebar.notifications"),
                        badge: shion.pendingActionCount > 0 ? "\(shion.pendingActionCount)" : tr("sidebar.soon_badge"),
                        highlighted: shion.pendingActionCount > 0,
                        palette: p
                    )
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 206, ideal: 228, max: 264)
            .safeAreaBar(edge: .bottom) {
                pairingStatusCapsuleButton(palette: p, useGlassInLiveMode: false)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        } detail: {
            deskDetailCanvas(palette: p, includeSnapshotChromeBar: false)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: startNewDiscussion) {
                            Label(tr("desk.new"), systemImage: "square.and.pencil")
                        }
                        .accessibilityIdentifier("shion.desk.newTalk")
                    }
                    if columnVisibility == .detailOnly {
                        ToolbarItem(placement: .automatic) {
                            Button {
                                showPairingSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(linkIndicatorColor(palette: p))
                                        .frame(width: 7, height: 7)
                                    Text(shion.link.shortTitle(in: activeLanguage))
                                        .font(.system(size: 12, weight: .medium))
                                }
                            }
                            .accessibilityIdentifier("shion.desk.floatingPairing")
                        }
                    }
                }
        }
    }

    private func liveSidebarPlaceholderRow(
        icon: String,
        title: String,
        badge: String,
        highlighted: Bool,
        palette p: RebornPalette
    ) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: icon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(badge)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(highlighted ? p.onAccent : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    highlighted ? p.accent : Color.primary.opacity(0.08),
                    in: Capsule()
                )
        }
    }

    // MARK: - Snapshot Split Preview (Headless ImageRenderer Fallback for NSSplitView)

    private func snapshotSplitWorkspace(palette p: RebornPalette) -> some View {
        HStack(spacing: 0) {
            if snapshotSidebarOpen {
                snapshotSidebarColumn(palette: p)
                    .frame(width: 228)
                Rectangle()
                    .fill(p.hairline)
                    .frame(width: 1)
            }

            deskDetailCanvas(palette: p, includeSnapshotChromeBar: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func snapshotSidebarColumn(palette p: RebornPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
                .frame(height: 44)

            HStack(spacing: 10) {
                ShionMark(size: 25)
                Text(tr("workspace.app_name"))
                    .shionEditorialSerif(size: 19.5, weight: .semibold, language: activeLanguage)
                    .foregroundStyle(p.inkPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)

            Button(action: startNewDiscussion) {
                HStack(spacing: 9) {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(p.accent)
                        .frame(width: 22, height: 22)
                        .background(p.accent.opacity(0.14), in: Circle())
                    Text(tr("sidebar.new_discussion"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(p.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("⌘N")
                        .font(.system(size: 11))
                        .foregroundStyle(p.inkMuted)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(p.composerCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(p.composerHairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 18)

            ShionScrollArea {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(tr("sidebar.recents_header"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 8)

                        if previewTurns.isEmpty {
                            Text(tr("sidebar.recents_empty"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    p.userBubble.opacity(0.75),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        } else {
                            ForEach(previewTurns) { turn in
                                HStack(spacing: 8) {
                                    Image(systemName: "bubble.left")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.accent)
                                    Text(turn.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(p.inkPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    p.userBubble,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("sidebar.workspace_header"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)

                        snapshotPlaceholderRow(
                            icon: "lightbulb",
                            title: tr("sidebar.insights"),
                            badge: tr("sidebar.soon_badge"),
                            highlighted: false,
                            palette: p
                        )
                        snapshotPlaceholderRow(
                            icon: "bell",
                            title: tr("sidebar.notifications"),
                            badge: shion.pendingActionCount > 0 ? "\(shion.pendingActionCount)" : tr("sidebar.soon_badge"),
                            highlighted: shion.pendingActionCount > 0,
                            palette: p
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 8)

            pairingStatusCapsuleButton(palette: p, useGlassInLiveMode: false)
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        }
        .background(p.snapshotSidebar)
    }

    private func snapshotPlaceholderRow(
        icon: String,
        title: String,
        badge: String,
        highlighted: Bool,
        palette p: RebornPalette
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13.5))
                .foregroundStyle(p.inkSecondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13.5))
                .foregroundStyle(p.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(badge)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(highlighted ? p.onAccent : p.inkMuted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    highlighted ? p.accent : p.userBubble,
                    in: Capsule()
                )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func pairingStatusCapsuleButton(palette p: RebornPalette, useGlassInLiveMode: Bool) -> some View {
        Button {
            showPairingSheet = true
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(linkIndicatorColor(palette: p))
                    .frame(width: 7.5, height: 7.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(shion.link.shortTitle(in: activeLanguage))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(p.inkPrimary)
                        .lineLimit(1)
                    if let host = shion.serverAddress?.host(), !host.isEmpty {
                        Text(host)
                            .font(.system(size: 11))
                            .foregroundStyle(p.inkMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                useGlassInLiveMode ? Color.clear : p.userBubble,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    useGlassInLiveMode ? Color.clear : p.hairline,
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("sidebar.pairing_hint"))
        .accessibilityIdentifier("shion.sidebar.pairingStatus")
    }

    // MARK: - Warm Linen-Paper Detail Canvas (Empty Desk + 1-Turn Editorial Previews)

    @ViewBuilder
    private func deskPaperBackground(palette p: RebornPalette) -> some View {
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

    private func deskDetailCanvas(palette p: RebornPalette, includeSnapshotChromeBar: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            deskPaperBackground(palette: p)

            if previewTurns.isEmpty {
                emptyDeskCenterpiece(palette: p)
            } else {
                conversationPreviewCanvas(palette: p, includeTopClearance: includeSnapshotChromeBar)
            }

            if includeSnapshotChromeBar {
                snapshotTopFloatingBar(palette: p)
            }
        }
    }

    private func emptyDeskCenterpiece(palette p: RebornPalette) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 64)

            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    ShionMark(size: 38)
                        .padding(.bottom, 2)

                    Text(tr("desk.welcome.heading"))
                        .shionEditorialSerif(size: 30, weight: .medium, language: activeLanguage)
                        .foregroundStyle(p.inkPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(tr("desk.welcome.subtitle"))
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(p.inkSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)

                composerCard(palette: p, isReplyMode: false)

                starterPromptRow(palette: p)

                if let noticeKey = deskNoticeKey {
                    inlineDeskBanner(noticeKey: noticeKey, palette: p)
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 32)

            Spacer(minLength: 78)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 1-Turn Editorial Preview Canvas (cardedWarmGradient vs flatEditorialPaper)

    @ViewBuilder
    private func conversationPreviewCanvas(palette p: RebornPalette, includeTopClearance: Bool) -> some View {
        let turnsScroll = ShionScrollArea {
            VStack(alignment: .leading, spacing: 26) {
                ForEach(previewTurns) { turn in
                    editorialTurnView(turn: turn, palette: p)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, includeTopClearance ? 58 : 28)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }

        let bottomBar = VStack(spacing: 8) {
            if let noticeKey = deskNoticeKey {
                inlineDeskBanner(noticeKey: noticeKey, palette: p)
                    .frame(maxWidth: 680)
            }
            composerCard(palette: p, isReplyMode: true)
        }
        .padding(.horizontal, 32)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)

        if isSnapshot {
            VStack(spacing: 0) {
                turnsScroll
                bottomBar
            }
        } else {
            turnsScroll
                .safeAreaBar(edge: .bottom) {
                    bottomBar
                }
        }
    }

    private func editorialTurnView(turn: RebornPreviewTurn, palette p: RebornPalette) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            // User Prompt in warm rounded pill (#EFE9DE light / #2A2622 dark)
            HStack(alignment: .top, spacing: 11) {
                Circle()
                    .fill(p.accent.opacity(0.18))
                    .frame(width: 26, height: 26)
                    .overlay(
                        Text("S")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.accent)
                    )

                Text(turn.userPrompt)
                    .font(.system(size: 15, weight: .regular))
                    .lineSpacing(5)
                    .foregroundStyle(p.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(p.userBubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(p.hairline, lineWidth: colorSchemeContrast == .increased ? 1.5 : 1)
            )

            // Assistant Editorial Serif Reply:
            // - cardedWarmGradient (2024.10–2025.03): inside a soft warm card (#FFFDF9 / #23201D) with 1pt hairline
            // - flatEditorialPaper (post-2025.03): unboxed directly on the warm linen paper
            if deskStyle == .cardedWarmGradient {
                assistantEditorialProse(turn: turn, palette: p)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.composerCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(p.composerHairline, lineWidth: colorSchemeContrast == .increased ? 1.5 : 1)
                    )
                    .shadow(color: p.composerShadow, radius: 10, x: 0, y: 3)
            } else {
                assistantEditorialProse(turn: turn, palette: p)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func assistantEditorialProse(turn: RebornPreviewTurn, palette p: RebornPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ShionMark(size: 20)
                Text(tr("workspace.app_name"))
                    .shionEditorialSerif(size: 14, weight: .semibold, language: activeLanguage)
                    .foregroundStyle(p.inkSecondary)
            }

            Text(turn.assistantIntro)
                .shionEditorialSerif(size: 15.5, weight: .regular, language: activeLanguage)
                .foregroundStyle(p.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(turn.assistantPoints.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle()
                            .fill(p.accent)
                            .frame(width: 5.5, height: 5.5)
                            .padding(.top, 7)
                        Text(point)
                            .shionEditorialSerif(size: 15.5, weight: .regular, language: activeLanguage)
                            .foregroundStyle(p.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)

            Text(turn.assistantOutro)
                .shionEditorialSerif(size: 15.5, weight: .regular, language: activeLanguage)
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Snapshot Floating Top Chrome (GlassEffectContainer)

    private func snapshotTopFloatingBar(palette p: RebornPalette) -> some View {
        ShionFloatingGlassGroup(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            snapshotSidebarOpen.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(p.inkPrimary)
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("sidebar.toggle"))

                    Rectangle()
                        .fill(p.hairline)
                        .frame(width: 1, height: 14)

                    Button(action: startNewDiscussion) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(tr("desk.new"))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(p.inkPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .shionFloatingGlassPill()

                Spacer(minLength: 8)

                if !snapshotSidebarOpen {
                    Button {
                        showPairingSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(linkIndicatorColor(palette: p))
                                .frame(width: 7, height: 7)
                            Text(shion.link.shortTitle(in: activeLanguage))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(p.inkPrimary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .shionFloatingGlassPill()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, snapshotSidebarOpen ? 18 : 82)
        .padding(.trailing, 18)
        .padding(.top, 10)
    }

    // MARK: - Concentric Rounded Composer Card (maxWidth: 680pt, 18pt Continuous Container)

    private func composerCard(palette p: RebornPalette, isReplyMode: Bool) -> some View {
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0

        return VStack(alignment: .leading, spacing: 10) {
            composerEditor(palette: p, isReplyMode: isReplyMode)

            HStack(spacing: 8) {
                Button {
                    composerFocusCounter &+= 1
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 28, height: 28)
                        .background(p.paper, in: Circle())
                        .overlay(Circle().strokeBorder(p.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(tr("desk.composer.attach"))
                .accessibilityLabel(tr("desk.composer.attach"))

                if let onQuickAsk {
                    Button(action: onQuickAsk) {
                        Text(tr("quickask.shortcut_hint"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(p.paper, in: Capsule())
                            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 8)

                modelSelectorPill(palette: p)

                Button(action: handleSend) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.onAccent.opacity(hasDraftContent ? 1.0 : 0.94))
                        .frame(width: 32, height: 32)
                        .background(
                            p.accent.opacity(hasDraftContent ? 1.0 : 0.84),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help(tr("desk.composer.send"))
                .accessibilityLabel(tr("desk.composer.send"))
                .accessibilityIdentifier("shion.desk.composer.send")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 11)
        .frame(maxWidth: 680)
        .clipShape(outerShape)
        .background(p.composerCard, in: outerShape)
        .overlay(outerShape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
        .shadow(color: p.composerShadow, radius: 14, x: 0, y: 5)
    }

    @ViewBuilder
    private func composerEditor(palette p: RebornPalette, isReplyMode: Bool) -> some View {
        let placeholder = tr(isReplyMode ? "desk.composer.reply_placeholder" : "desk.composer.placeholder")
        if isSnapshot {
            Text(draftText.isEmpty ? placeholder : draftText)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(draftText.isEmpty ? p.inkMuted : p.inkPrimary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, minHeight: isReplyMode ? 36 : 46, alignment: .topLeading)
                .padding(.vertical, 2)
        } else {
            #if os(macOS)
            MacMessageInput(
                text: $draftText,
                placeholder: placeholder,
                compact: false,
                enabled: true,
                focus: composerFocusCounter,
                submit: handleSend
            )
            .frame(maxWidth: .infinity, minHeight: isReplyMode ? 36 : 42)
            .accessibilityIdentifier("shion.desk.composer.input")
            #else
            TextField(placeholder, text: $draftText, axis: .vertical)
                .lineLimit(2...6)
                .font(.system(size: 15))
                .foregroundStyle(p.inkPrimary)
                .textFieldStyle(.plain)
                .onSubmit(handleSend)
                .accessibilityIdentifier("shion.desk.composer.input")
            #endif
        }
    }

    @ViewBuilder
    private func modelSelectorPill(palette p: RebornPalette) -> some View {
        if isSnapshot {
            HStack(spacing: 5) {
                Text(selectedModel.displayTitle(in: activeLanguage))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(p.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        } else {
            Menu {
                ForEach(RebornDeskModelOption.allCases) { option in
                    Button {
                        selectedModel = option
                    } label: {
                        HStack {
                            Text(option.displayTitle(in: activeLanguage))
                            if selectedModel == option {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(selectedModel.displayTitle(in: activeLanguage))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
            .padding(.leading, 10)
            .padding(.trailing, 24)
            .padding(.vertical, 5.5)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                    .padding(.trailing, 10)
                    .allowsHitTesting(false)
            }
            .background(p.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
            .accessibilityLabel(tr("desk.composer.model_picker"))
            .accessibilityIdentifier("shion.desk.composer.model")
        }
    }

    private func starterPromptRow(palette p: RebornPalette) -> some View {
        HStack(spacing: 8) {
            starterChip(
                icon: "doc.text",
                titleKey: "desk.starter.notes",
                promptKey: "desk.starter.notes_prompt",
                palette: p
            )
            starterChip(
                icon: "envelope.open",
                titleKey: "desk.starter.reply",
                promptKey: "desk.starter.reply_prompt",
                palette: p
            )
            starterChip(
                icon: "calendar",
                titleKey: "desk.starter.plan",
                promptKey: "desk.starter.plan_prompt",
                palette: p
            )
        }
    }

    private func starterChip(
        icon: String,
        titleKey: String,
        promptKey: String,
        palette p: RebornPalette
    ) -> some View {
        Button {
            draftText = tr(promptKey)
            deskNoticeKey = nil
            composerFocusCounter &+= 1
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.accent)
                Text(tr(titleKey))
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(p.userBubble, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func inlineDeskBanner(noticeKey: String, palette p: RebornPalette) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(p.accent)
                .frame(width: 7, height: 7)
            Text(tr(noticeKey))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .lineLimit(2)
            Spacer(minLength: 6)
            if shion.link != .online {
                Button(tr("desk.open_pairing")) {
                    showPairingSheet = true
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(p.accent)
                .buttonStyle(.plain)
            }
            Button(tr("desk.dismiss")) {
                deskNoticeKey = nil
            }
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(p.inkMuted)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(p.userBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.hairline, lineWidth: 1))
    }

    // MARK: - Actions & Helpers

    private func startNewDiscussion() {
        draftText = ""
        deskNoticeKey = nil
        composerFocusCounter &+= 1
    }

    private func handleSend() {
        guard hasDraftContent else {
            composerFocusCounter &+= 1
            return
        }
        if shion.link == .online {
            deskNoticeKey = "desk.staged_banner"
        } else {
            deskNoticeKey = "desk.unpaired_banner"
        }
    }

    private func linkIndicatorColor(palette p: RebornPalette) -> Color {
        switch shion.link {
        case .online:
            return Color(.sRGB, red: 0.22, green: 0.62, blue: 0.38, opacity: 1.0)
        case .connecting:
            return Color(.sRGB, red: 0.80, green: 0.54, blue: 0.18, opacity: 1.0)
        case .offline:
            return Color(.sRGB, red: 0.78, green: 0.44, blue: 0.20, opacity: 1.0)
        case .needsUpdate:
            return p.accent
        case .unpaired:
            return p.inkMuted
        }
    }
}

// MARK: - Pairing Settings Sheet & Preferences Form

public typealias PairingSettingsSheet = PairingSettingsView

public struct PairingSettingsView<ExtraSection: View>: View {
    public let shion: Shion
    public let localeManager: ShionLocaleManager
    public var onDismiss: (@MainActor () -> Void)?
    private let extraSection: ExtraSection

    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var addressInput: String = ""
    @State private var pairingCodeInput: String = ""
    @State private var feedbackProblem: Problem?
    @State private var pairedSuccessMessage: String?
    @State private var isWorking: Bool = false

    @MainActor
    public init(
        shion: Shion,
        localeManager: ShionLocaleManager = .shared,
        onDismiss: (@MainActor () -> Void)? = nil,
        @ViewBuilder extraSection: () -> ExtraSection
    ) {
        self.shion = shion
        self.localeManager = localeManager
        self.onDismiss = onDismiss
        self.extraSection = extraSection()
    }

    @MainActor
    public init(
        shion: Shion,
        localeManager: ShionLocaleManager = .shared,
        onDismiss: (@MainActor () -> Void)? = nil
    ) where ExtraSection == EmptyView {
        self.init(shion: shion, localeManager: localeManager, onDismiss: onDismiss) {
            EmptyView()
        }
    }

    private var activeLanguage: ShionLanguage {
        (languageOverride ?? localeManager.resolvedLanguage).resolved()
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

        if isSnapshot {
            snapshotCardBody(palette: p, language: lang)
        } else {
            liveFormBody(palette: p, language: lang)
        }
    }

    private func liveFormBody(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        @Bindable var bindableLocale = localeManager
        let systemName = ShionLanguage.system.resolved().displayName(in: lang)

        return NavigationStack {
            Form {
                Section(tr("pairing.status_section")) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(statusDotColor(palette: p))
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shion.link.shortTitle(in: lang))
                                .font(.headline)
                            Text(shion.link.detailDescription(serverAddress: shion.serverAddress, in: lang))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    if shion.serverAddress != nil {
                        HStack(spacing: 12) {
                            Button(tr("pairing.reconnect_button")) {
                                isWorking = true
                                Task {
                                    await shion.reconnect()
                                    isWorking = false
                                }
                            }
                            Button(role: .destructive) {
                                isWorking = true
                                Task {
                                    await shion.unpair()
                                    pairedSuccessMessage = nil
                                    isWorking = false
                                }
                            } label: {
                                Text(tr("pairing.unpair_button"))
                            }
                        }
                        .disabled(isWorking)
                    }
                }

                Section {
                    TextField(tr("pairing.address_label"), text: $addressInput, prompt: Text(verbatim: tr("pairing.address_placeholder")))
                        .shionTechnicalFieldStyle()
                        .accessibilityIdentifier("shion.pairing.address")

                    SecureField(tr("pairing.code_label"), text: $pairingCodeInput, prompt: Text(tr("pairing.code_placeholder")))
                        .shionTechnicalFieldStyle()
                        .accessibilityIdentifier("shion.pairing.code")

                    if let feedbackProblem {
                        Label(feedbackProblem.localizedDescription(in: lang), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let pairedSuccessMessage {
                        Label(pairedSuccessMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    Button(action: performPairing) {
                        Label(tr("pairing.pair_button"), systemImage: "link.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .disabled(isWorking)
                    .accessibilityIdentifier("shion.pairing.submit")
                } header: {
                    Text(tr("pairing.form_section"))
                } footer: {
                    Text(tr("pairing.form_footer"))
                }

                Section {
                    Picker(tr("language.picker_label"), selection: $bindableLocale.selectedLanguage) {
                        Text(ShionL10n.format("language.follow_system_resolved", systemName, language: lang))
                            .tag(ShionLanguage.system)
                        Text(ShionLanguage.zhHans.displayName(in: lang))
                            .tag(ShionLanguage.zhHans)
                        Text(ShionLanguage.ja.displayName(in: lang))
                            .tag(ShionLanguage.ja)
                        Text(ShionLanguage.en.displayName(in: lang))
                            .tag(ShionLanguage.en)
                    }
                } header: {
                    Text(tr("language.section_title"))
                } footer: {
                    Text(tr("language.section_footer"))
                }

                extraSection
            }
            .formStyle(.grouped)
            .navigationTitle(tr("pairing.title"))
            .toolbar {
                if let onDismiss {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("pairing.done_button")) {
                            onDismiss()
                        }
                        .accessibilityIdentifier("shion.pairing.done")
                    }
                }
            }
            .onAppear {
                if addressInput.isEmpty, let existing = shion.serverAddress?.absoluteString {
                    addressInput = existing
                }
            }
        }
        .tint(p.accent)
        .environment(\.shionLanguage, lang)
        .environment(\.locale, lang.locale)
    }

    /// Snapshot-safe rendering of `PairingSettingsView` for headless `ImageRenderer` verification.
    private func snapshotCardBody(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ShionMark(size: 26)
                Text(tr("pairing.title"))
                    .shionEditorialSerif(size: 19, weight: .semibold, language: lang)
                    .foregroundStyle(p.inkPrimary)
                Spacer()
                if onDismiss != nil {
                    Text(tr("pairing.done_button"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.accent)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("pairing.status_section"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                HStack(spacing: 10) {
                    Circle()
                        .fill(statusDotColor(palette: p))
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shion.link.shortTitle(in: lang))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.inkPrimary)
                        Text(shion.link.detailDescription(serverAddress: shion.serverAddress, in: lang))
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.inkSecondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(p.composerCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.composerHairline, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(tr("pairing.form_section"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.inkMuted)

                VStack(alignment: .leading, spacing: 10) {
                    snapshotFieldRow(
                        label: tr("pairing.address_label"),
                        value: shion.serverAddress?.absoluteString ?? tr("pairing.address_placeholder"),
                        isPlaceholder: shion.serverAddress == nil,
                        palette: p
                    )
                    Divider()
                    snapshotFieldRow(
                        label: tr("pairing.code_label"),
                        value: tr("pairing.code_placeholder"),
                        isPlaceholder: true,
                        palette: p
                    )
                    HStack {
                        Spacer()
                        Text(tr("pairing.pair_button"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(p.accent, in: Capsule())
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background(p.composerCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.composerHairline, lineWidth: 1))

                Text(tr("pairing.form_footer"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.inkMuted)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("language.section_title"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                HStack {
                    Text(tr("language.picker_label"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(p.inkPrimary)
                    Spacer()
                    Text(lang.displayName(in: lang))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                }
                .padding(14)
                .background(p.composerCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.composerHairline, lineWidth: 1))
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.paper)
    }

    private func snapshotFieldRow(
        label: String,
        value: String,
        isPlaceholder: Bool,
        palette p: RebornPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(p.inkSecondary)
            Text(verbatim: value)
                .font(.system(size: 13.5))
                .foregroundStyle(isPlaceholder ? p.inkMuted : p.inkPrimary)
        }
    }

    private func performPairing() {
        feedbackProblem = nil
        pairedSuccessMessage = nil

        let trimmedAddress = addressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedAddress),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host() != nil
        else {
            feedbackProblem = Problem(code: "invalid_address")
            return
        }

        let trimmedCode = pairingCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            feedbackProblem = Problem(code: "empty_code")
            return
        }

        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await shion.pair(address: url, code: trimmedCode)
                pairingCodeInput = ""
                pairedSuccessMessage = ShionL10n.format(
                    "pairing.paired_success",
                    url.host() ?? url.absoluteString,
                    language: activeLanguage
                )
            } catch {
                feedbackProblem = Problem(code: "unreachable", values: ["host": url.host() ?? trimmedAddress])
            }
        }
    }

    private func statusDotColor(palette p: RebornPalette) -> Color {
        switch shion.link {
        case .online:
            return Color(.sRGB, red: 0.22, green: 0.62, blue: 0.38, opacity: 1.0)
        case .connecting, .offline:
            return Color(.sRGB, red: 0.80, green: 0.54, blue: 0.18, opacity: 1.0)
        case .needsUpdate:
            return p.accent
        case .unpaired:
            return p.inkMuted
        }
    }
}
