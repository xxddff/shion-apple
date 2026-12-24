import Foundation
import SwiftUI
import ShionKit
import ShionMacSystem

// MARK: - Reborn Root Workspace View

public struct ShionRootWorkspaceView<MacPreferencesSection: View>: View {
    public let shion: Shion
    public let deskStyle: RebornDeskStyle
    public var newDiscussionTrigger: Int
    public var settingsOpenTrigger: Int
    private let onQuickAsk: (@MainActor () -> Void)?
    private let macPreferencesSection: MacPreferencesSection

    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.shionRecordingCoordinator) private var recordingCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var columnVisibility: NavigationSplitViewVisibility
    @State private var showPairingSheet: Bool
    @State private var showFoldedQuickAsks: Bool = false
    @State private var composerFocusCounter: Int = 1
    @State private var fallbackTalk: Talk
    @State private var graceClock: Date = .now
    @State private var hasReachedOnlineInCurrentPairing: Bool

    @MainActor
    public init(
        shion: Shion,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        initialSidebarOpen: Bool = true,
        initialShowPairingSheet: Bool = false,
        newDiscussionTrigger: Int = 0,
        settingsOpenTrigger: Int = 0,
        onQuickAsk: (@MainActor () -> Void)? = nil,
        @ViewBuilder macPreferencesSection: () -> MacPreferencesSection
    ) {
        self.shion = shion
        self.deskStyle = deskStyle
        self.newDiscussionTrigger = newDiscussionTrigger
        self.settingsOpenTrigger = settingsOpenTrigger
        self.onQuickAsk = onQuickAsk
        self.macPreferencesSection = macPreferencesSection()
        self._columnVisibility = State(initialValue: initialSidebarOpen ? .all : .detailOnly)
        self._showPairingSheet = State(initialValue: initialShowPairingSheet)
        self._hasReachedOnlineInCurrentPairing = State(initialValue: shion.link == .online)

        let initialTalk = shion.shown(in: .main) ?? shion.newTalk(in: .main)
        if shion.shown(in: .main) == nil {
            shion.show(initialTalk, in: .main)
        }
        self._fallbackTalk = State(initialValue: initialTalk)
    }

    @MainActor
    public init(
        shion: Shion,
        deskStyle: RebornDeskStyle = .flatEditorialPaper,
        initialSidebarOpen: Bool = true,
        initialShowPairingSheet: Bool = false,
        newDiscussionTrigger: Int = 0,
        settingsOpenTrigger: Int = 0,
        onQuickAsk: (@MainActor () -> Void)? = nil
    ) where MacPreferencesSection == EmptyView {
        self.init(
            shion: shion,
            deskStyle: deskStyle,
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

    internal var currentTalk: Talk {
        shion.shown(in: .main) ?? fallbackTalk
    }

    private var effectiveHasConnectedOnce: Bool {
        hasReachedOnlineInCurrentPairing || shion.link == .online
    }

    private var displayedLink: LinkState {
        shion.link.effectiveState(
            at: max(graceClock, .now),
            hasConnectedOnce: effectiveHasConnectedOnce
        )
    }

    private var selectedTalkIDBinding: Binding<String?> {
        Binding(
            get: {
                let activeID = currentTalk.id
                return shion.talks.contains(where: { $0.id == activeID }) ? activeID : nil
            },
            set: { newID in
                guard let newID else { return }
                selectTalk(id: newID)
            }
        )
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette

        liveSystemSplitWorkspace(palette: p)
            .tint(p.accent)
            .environment(\.shionDeskStyle, deskStyle)
            .environment(\.shionLanguage, lang)
            .environment(\.locale, lang.locale)
            .onAppear {
                syncConnectionHistory()
                reconcileMainTalk()
            }
            .onChange(of: shion.link) { _, _ in
                syncConnectionHistory()
                reconcileMainTalk()
            }
            .onChange(of: shion.serverAddress) { _, _ in
                hasReachedOnlineInCurrentPairing = (shion.link == .online)
                reconcileMainTalk()
            }
            .onChange(of: shion.shown(in: .main)?.id) { _, _ in
                reconcileMainTalk()
            }
            .task(id: shion.link) {
                syncConnectionHistory()
                graceClock = .now
                if let wait = shion.link.remainingOfflineGrace(at: .now) {
                    try? await Task.sleep(for: .seconds(wait + 0.05))
                    if !Task.isCancelled { graceClock = .now }
                }
            }
            .onChange(of: newDiscussionTrigger) { _, _ in
                startNewDiscussion()
            }
            .onChange(of: settingsOpenTrigger) { _, _ in
                showPairingSheet = true
            }
            .sheet(isPresented: $showPairingSheet) {
                PairingSettingsSheet(
                    shion: shion,
                    initiallyConnectedOnce: effectiveHasConnectedOnce,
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
            List(selection: selectedTalkIDBinding) {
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
                    .shionDebugFrameProbe("shion.sidebar.newDiscussion")
                    .accessibilityIdentifier("shion.sidebar.newDiscussion")
                }

                Section(tr("sidebar.recents_header")) {
                    if shion.talks.isEmpty {
                        Text(tr("sidebar.recents_empty"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    } else {
                        let unfolded = shion.talks.filter { !$0.folded }
                        let folded = shion.talks.filter { $0.folded }

                        ForEach(unfolded) { head in
                            sidebarTalkRow(head: head, palette: p)
                                .tag(Optional(head.id))
                        }

                        if !folded.isEmpty {
                            DisclosureGroup(
                                ShionL10n.format("sidebar.folded_quick_asks", folded.count, language: activeLanguage),
                                isExpanded: $showFoldedQuickAsks
                            ) {
                                ForEach(folded) { head in
                                    sidebarTalkRow(head: head, palette: p)
                                        .tag(Optional(head.id))
                                }
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("shion.sidebar.foldedQuickAsks")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 206, ideal: 232, max: 272)
            .safeAreaBar(edge: .bottom) {
                pairingStatusCapsuleButton(palette: p)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        } detail: {
            deskDetailCanvas(palette: p)
                .frame(minHeight: 0)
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
                                        .fill(linkIndicatorColor(for: displayedLink, palette: p))
                                        .frame(width: 7, height: 7)
                                    Text(displayedLink.shortTitle(in: activeLanguage))
                                        .font(.system(size: 12, weight: .medium))
                                }
                            }
                            .accessibilityIdentifier("shion.desk.floatingPairing")
                        }
                    }
                }
        }
    }

    private func sidebarTalkRow(head: TalkHead, palette p: RebornPalette) -> some View {
        let trimmedTitle = head.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = (trimmedTitle?.isEmpty == false ? trimmedTitle : nil) ?? tr("sidebar.untitled")
        let isSelected = currentTalk.id == head.id
        let isShionOpened = head.origin == .shion
        let titleWeight: Font.Weight = head.unread ? .semibold : (isSelected ? .medium : .regular)
        let hasBadges = isShionOpened || head.needsAction || head.busy

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if head.unread {
                    Circle()
                        .fill(p.accent)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityLabel(tr("sidebar.unread"))
                }

                Text(displayTitle)
                    .font(.system(size: 13, weight: titleWeight))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            if hasBadges {
                HStack(spacing: 5) {
                    if head.needsAction {
                        Text(tr("sidebar.needs_action"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(p.accent.opacity(0.18), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(p.accent.opacity(0.42), lineWidth: 0.75)
                            )
                    }

                    if isShionOpened {
                        Text(tr("sidebar.opened_by_shion"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(p.accent.opacity(0.11), in: Capsule())
                    }

                    if head.busy {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(tr("sidebar.busy"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAction {
            selectTalk(id: head.id)
        }
        .accessibilityIdentifier("shion.sidebar.talk.\(head.id)")
    }

    private func pairingStatusCapsuleButton(palette p: RebornPalette) -> some View {
        let link = displayedLink

        return Button {
            showPairingSheet = true
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(linkIndicatorColor(for: link, palette: p))
                    .frame(width: 7.5, height: 7.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(link.shortTitle(in: activeLanguage))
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
            .background(p.userBubble, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe("shion.sidebar.pairingStatus")
        .accessibilityLabel(tr("sidebar.pairing_hint"))
        .accessibilityIdentifier("shion.sidebar.pairingStatus")
    }

    // MARK: - Warm Linen-Paper Detail Canvas (Empty Desk + Live ConversationView)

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

    private func deskDetailCanvas(palette p: RebornPalette) -> some View {
        let talk = currentTalk

        return ZStack(alignment: .topLeading) {
            deskPaperBackground(palette: p)

            VStack(spacing: 0) {
                if let coordinator = recordingCoordinator, coordinator.hasVisibleBanner {
                    RecordingWorkspaceBannerView(
                        coordinator: coordinator,
                        talk: talk,
                        compact: false
                    )
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 32)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                }

                if talk.isNew && talk.lines.isEmpty && !talk.removed && talk.problem == nil {
                    emptyDeskCenterpiece(talk: talk, palette: p)
                } else {
                    ConversationView(
                        shion: shion,
                        talk: talk,
                        deskStyle: deskStyle,
                        focusTrigger: composerFocusCounter,
                        topBanner: statusBannerView(palette: p),
                        onNewDiscussion: { startNewDiscussion() },
                        onQuickAsk: onQuickAsk,
                        onRequestPairing: { showPairingSheet = true }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onChange(of: recordingCoordinator?.recorder.trouble) { _, newTrouble in
            if newTrouble != nil, let coordinator = recordingCoordinator {
                Task { @MainActor in
                    await coordinator.recoverUnfinished()
                }
            }
        }
    }

    private func emptyDeskCenterpiece(talk: Talk, palette p: RebornPalette) -> some View {
        VStack(spacing: 0) {
            if let banner = statusBannerView(palette: p) {
                banner
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 32)
                    .padding(.top, 14)
            }

            Spacer(minLength: 16)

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
                .shionDebugFrameProbe("shion.desk.emptyWelcome")
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("shion.desk.emptyWelcome")

                ComposerView(
                    shion: shion,
                    talk: talk,
                    isReplyMode: false,
                    focusTrigger: composerFocusCounter,
                    onQuickAsk: onQuickAsk,
                    onRequestPairing: { showPairingSheet = true }
                )

                starterPromptRow(talk: talk, palette: p)
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 32)

            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }

    // MARK: - Responsive Starter Prompt Chips (Zero Truncation at 780pt Minimum Width)

    private func starterPromptRow(talk: Talk, palette p: RebornPalette) -> some View {
        let notesChip = starterChip(
            talk: talk,
            icon: "doc.text",
            titleKey: "desk.starter.notes",
            promptKey: "desk.starter.notes_prompt",
            palette: p
        )
        let draftChip = starterChip(
            talk: talk,
            icon: "text.quote",
            titleKey: "desk.starter.draft",
            promptKey: "desk.starter.draft_prompt",
            palette: p
        )
        let breakdownChip = starterChip(
            talk: talk,
            icon: "list.bullet.indent",
            titleKey: "desk.starter.breakdown",
            promptKey: "desk.starter.breakdown_prompt",
            palette: p
        )

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                notesChip
                draftChip
                breakdownChip
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    notesChip
                    draftChip
                }
                breakdownChip
            }

            VStack(spacing: 8) {
                notesChip
                draftChip
                breakdownChip
            }
        }
    }

    private func starterChip(
        talk: Talk,
        icon: String,
        titleKey: String,
        promptKey: String,
        palette p: RebornPalette
    ) -> some View {
        Button {
            let suggestion = tr(promptKey)
            let trimmed = talk.draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                talk.draft.text = suggestion
            } else if !trimmed.hasPrefix(suggestion) {
                talk.draft.text = suggestion + "\n\n" + talk.draft.text
            }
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
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(p.userBubble, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Status Banner (Trouble, Needs Update, Offline Reconnect, Unpaired Problem)

    private struct StatusBannerItem: Identifiable {
        enum ActionKind {
            case reconnect
            case openPairing
        }

        let id: String
        let message: String
        let actionTitle: String?
        let actionKind: ActionKind?
        let actionIdentifier: String?
    }

    private func activeStatusBanners() -> [StatusBannerItem] {
        var items: [StatusBannerItem] = []
        let lang = activeLanguage
        let link = displayedLink

        if let trouble = shion.trouble {
            let needsPairing = trouble.code == LocalProblem.keychain.rawValue
            items.append(
                StatusBannerItem(
                    id: "banner-trouble-\(trouble.code)",
                    message: trouble.localizedDescription(in: lang, models: shion.models),
                    actionTitle: needsPairing ? tr("desk.open_pairing") : nil,
                    actionKind: needsPairing ? .openPairing : nil,
                    actionIdentifier: needsPairing ? "shion.desk.bannerOpenPairing" : nil
                )
            )
        }

        switch link {
        case .needsUpdate:
            items.append(
                StatusBannerItem(
                    id: "banner-needs-update",
                    message: tr("link.detail.needs_update"),
                    actionTitle: nil,
                    actionKind: nil,
                    actionIdentifier: nil
                )
            )
        case .offline(_, let problem):
            items.append(
                StatusBannerItem(
                    id: "banner-offline-\(problem.code)",
                    message: problem.localizedDescription(in: lang, models: shion.models),
                    actionTitle: tr("pairing.reconnect_button"),
                    actionKind: .reconnect,
                    actionIdentifier: "shion.desk.bannerReconnect"
                )
            )
        case .unpaired(let problem?):
            items.append(
                StatusBannerItem(
                    id: "banner-unpaired-\(problem.code)",
                    message: problem.localizedDescription(in: lang, models: shion.models),
                    actionTitle: tr("desk.open_pairing"),
                    actionKind: .openPairing,
                    actionIdentifier: "shion.desk.bannerOpenPairing"
                )
            )
        case .unpaired(nil), .connecting, .online:
            break
        }

        return items
    }

    private func statusBannerView(palette p: RebornPalette) -> AnyView? {
        let items = activeStatusBanners()
        guard !items.isEmpty else { return nil }
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0

        return AnyView(
            VStack(spacing: 8) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.accent)

                        Text(item.message)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(p.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 6)

                        if let actionTitle = item.actionTitle, let actionKind = item.actionKind {
                            Button(actionTitle) {
                                switch actionKind {
                                case .reconnect:
                                    shion.reconnect()
                                case .openPairing:
                                    showPairingSheet = true
                                }
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(item.actionIdentifier ?? "")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(p.userBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(p.hairline, lineWidth: borderWidth)
                    )
                }
            }
            .accessibilityIdentifier("shion.desk.statusBanner")
        )
    }

    // MARK: - Actions & Draft Reconciliation

    internal func selectTalk(id: String) {
        if case .unpaired = shion.link { return }
        let talk = shion.talk(id)
        shion.show(talk, in: .main)
        fallbackTalk = talk
    }

    internal func startNewDiscussion() {
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        fallbackTalk = talk
        composerFocusCounter &+= 1
    }

    internal func reconcileMainTalk() {
        let active: Talk
        if let shown = shion.shown(in: .main) {
            active = shown
        } else {
            let fresh = shion.newTalk(in: .main)
            shion.show(fresh, in: .main)
            active = fresh
        }

        if fallbackTalk !== active {
            fallbackTalk = active
        }
        if shion.talks.first(where: { $0.id == active.id })?.folded == true {
            showFoldedQuickAsks = true
        }
    }

    private func syncConnectionHistory() {
        switch shion.link {
        case .online:
            hasReachedOnlineInCurrentPairing = true
        case .unpaired, .connecting:
            hasReachedOnlineInCurrentPairing = false
        case .offline, .needsUpdate:
            break
        }
    }

    private func linkIndicatorColor(for link: LinkState, palette p: RebornPalette) -> Color {
        switch link {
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

    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.shionRecordingCoordinator) private var recordingCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var addressInput: String = ""
    @State private var pairingCodeInput: String = ""
    @State private var showProxyHeaders: Bool = false
    @State private var cfClientId: String = ""
    @State private var cfClientSecret: String = ""
    @State private var feedbackProblem: Problem?
    @State private var pairedSuccessMessage: String?
    @State private var isWorking: Bool = false
    @State private var graceClock: Date = .now
    @State private var hasReachedOnlineInCurrentPairing: Bool

    @MainActor
    public init(
        shion: Shion,
        localeManager: ShionLocaleManager = .shared,
        expandProxyByDefault: Bool = false,
        initiallyConnectedOnce: Bool = false,
        onDismiss: (@MainActor () -> Void)? = nil,
        @ViewBuilder extraSection: () -> ExtraSection
    ) {
        self.shion = shion
        self.localeManager = localeManager
        self._showProxyHeaders = State(initialValue: expandProxyByDefault)
        self._hasReachedOnlineInCurrentPairing = State(initialValue: initiallyConnectedOnce || shion.link == .online)
        self.onDismiss = onDismiss
        self.extraSection = extraSection()
    }

    @MainActor
    public init(
        shion: Shion,
        localeManager: ShionLocaleManager = .shared,
        expandProxyByDefault: Bool = false,
        initiallyConnectedOnce: Bool = false,
        onDismiss: (@MainActor () -> Void)? = nil
    ) where ExtraSection == EmptyView {
        self.init(
            shion: shion,
            localeManager: localeManager,
            expandProxyByDefault: expandProxyByDefault,
            initiallyConnectedOnce: initiallyConnectedOnce,
            onDismiss: onDismiss
        ) {
            EmptyView()
        }
    }

    private var activeLanguage: ShionLanguage {
        (languageOverride ?? localeManager.resolvedLanguage).resolved()
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    private var effectiveHasConnectedOnce: Bool {
        hasReachedOnlineInCurrentPairing || shion.link == .online
    }

    private var displayedLink: LinkState {
        shion.link.effectiveState(
            at: max(graceClock, .now),
            hasConnectedOnce: effectiveHasConnectedOnce
        )
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    public var body: some View {
        @Bindable var bindableLocale = localeManager
        let lang = activeLanguage
        let p = palette
        let link = displayedLink
        let systemName = ShionLanguage.system.resolved().displayName(in: lang)

        NavigationStack {
            Form {
                if let trouble = shion.trouble {
                    Section(tr("pairing.trouble_section")) {
                        Label(
                            trouble.localizedDescription(in: lang),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                    }
                }

                Section(tr("pairing.status_section")) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(statusDotColor(for: link, palette: p))
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.shortTitle(in: lang))
                                .font(.headline)
                            Text(link.detailDescription(serverAddress: shion.serverAddress, in: lang))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    if shion.serverAddress != nil {
                        HStack(spacing: 12) {
                            Button(tr("pairing.reconnect_button")) {
                                shion.reconnect()
                            }
                            Button(role: .destructive) {
                                shion.unpair()
                                pairedSuccessMessage = nil
                            } label: {
                                Text(tr("pairing.unpair_button"))
                            }
                        }
                        .disabled(isWorking)
                    }
                }

                Section {
                    TextField(
                        tr("pairing.address_label"),
                        text: $addressInput,
                        prompt: Text(verbatim: tr("pairing.address_placeholder"))
                    )
                    .shionTechnicalFieldStyle()
                    .onSubmit(submitPairingIfReady)
                    .accessibilityIdentifier("shion.pairing.address")

                    TextField(
                        tr("pairing.code_label"),
                        text: $pairingCodeInput,
                        prompt: Text(tr("pairing.code_placeholder"))
                    )
                    .font(.system(.body, design: .monospaced))
                    .shionTechnicalFieldStyle()
                    .onSubmit(submitPairingIfReady)
                    .accessibilityIdentifier("shion.pairing.code")

                    Text(tr("pairing.code_once_hint"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .shionDebugFrameProbe("shion.pairing.codeOnceHint")
                        .accessibilityIdentifier("shion.pairing.codeOnceHint")

                    DisclosureGroup(tr("pairing.proxy_disclosure"), isExpanded: $showProxyHeaders) {
                        TextField(
                            tr("pairing.proxy_client_id"),
                            text: $cfClientId,
                            prompt: Text(tr("pairing.proxy_client_id_placeholder"))
                        )
                        .shionTechnicalFieldStyle()
                        .onSubmit(submitPairingIfReady)
                        .accessibilityIdentifier("shion.pairing.cfClientId")

                        SecureField(
                            tr("pairing.proxy_client_secret"),
                            text: $cfClientSecret,
                            prompt: Text(tr("pairing.proxy_client_secret_placeholder"))
                        )
                        .shionTechnicalFieldStyle()
                        .onSubmit(submitPairingIfReady)
                        .accessibilityIdentifier("shion.pairing.cfClientSecret")

                        Text(tr("pairing.proxy_footer"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("shion.pairing.proxyDisclosure")

                    if let feedbackProblem {
                        Label(feedbackProblem.localizedDescription(in: lang), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let pairedSuccessMessage {
                        Label(pairedSuccessMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    let submitShortcut: KeyboardShortcut? = (!isWorking && canPair) ? .defaultAction : nil
                    Button(action: performPairing) {
                        Label(tr("pairing.pair_button"), systemImage: "link.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .disabled(isWorking || !canPair)
                    .keyboardShortcut(submitShortcut)
                    .shionDebugFrameProbe("shion.pairing.submit")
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
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            onDismiss()
                        } label: {
                            Text(tr("pairing.done_button"))
                                .shionDebugFrameProbe("shion.pairing.done")
                        }
                        .accessibilityIdentifier("shion.pairing.done")
                    }
                }
            }
            .onAppear {
                syncConnectionHistory()
                if addressInput.isEmpty, let existing = shion.serverAddress?.absoluteString {
                    addressInput = existing
                }
                switch shion.link {
                case .offline(_, let problem) where problem.code == LocalProblem.signInRequired.rawValue,
                     .unpaired(let problem?) where problem.code == LocalProblem.signInRequired.rawValue:
                    showProxyHeaders = true
                default:
                    break
                }
            }
            .onChange(of: shion.link) { _, _ in
                syncConnectionHistory()
            }
            .onChange(of: shion.serverAddress) { _, _ in
                hasReachedOnlineInCurrentPairing = (shion.link == .online)
            }
            .task(id: shion.link) {
                syncConnectionHistory()
                graceClock = .now
                if let wait = shion.link.remainingOfflineGrace(at: .now) {
                    try? await Task.sleep(for: .seconds(wait + 0.05))
                    if !Task.isCancelled { graceClock = .now }
                }
            }
        }
        .tint(p.accent)
        .environment(\.shionLanguage, lang)
        .environment(\.locale, lang.locale)
    }

    private var trimmedCode: String { pairingCodeInput.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canPair: Bool { !trimmedCode.isEmpty && !addressInput.allSatisfy(\.isWhitespace) }

    private func syncConnectionHistory() {
        switch shion.link {
        case .online:
            hasReachedOnlineInCurrentPairing = true
        case .unpaired, .connecting:
            hasReachedOnlineInCurrentPairing = false
        case .offline, .needsUpdate:
            break
        }
    }

    private func submitPairingIfReady() {
        guard !isWorking, canPair else { return }
        performPairing()
    }

    private func performPairing() {
        guard !isWorking, canPair else { return }
        feedbackProblem = nil
        pairedSuccessMessage = nil
        guard let address = Access.address(from: addressInput) else {
            feedbackProblem = Problem(.addressInvalid)
            return
        }

        let headers = Access.cloudflare(id: cfClientId, secret: cfClientSecret)
        isWorking = true
        Task {
            do throws(ServerError) {
                try await shion.pair(
                    address: address,
                    code: trimmedCode,
                    deviceName: ThisMac.name,
                    headers: headers
                )
                pairingCodeInput = ""
                pairedSuccessMessage = ShionL10n.format(
                    "pairing.paired_success",
                    address.host() ?? address.absoluteString,
                    language: activeLanguage
                )
            } catch {
                if error.problem.code == LocalProblem.signInRequired.rawValue {
                    showProxyHeaders = true
                }
                feedbackProblem = error.problem
            }
            isWorking = false
        }
    }

    private func statusDotColor(for link: LinkState, palette p: RebornPalette) -> Color {
        switch link {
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
