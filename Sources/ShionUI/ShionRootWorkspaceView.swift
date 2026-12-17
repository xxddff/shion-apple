import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Adaptive Multiplatform Root Workspace:
/// - 3-column `NavigationSplitView` on macOS and iPadOS (`horizontalSizeClass == .regular`)
/// - 3-Tab `TabView` on iOS (`Inbox Cards`, `Threads`, `Watches & Shelf`)
/// Includes live connection & presence status indicator, live language switcher, Quick-Ask sheet trigger, and Settings button.
public struct ShionRootWorkspaceView: View {
    public let store: ShionStore

    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionSnapshotLayoutMode) private var snapshotLayoutMode
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var selectedSection: ShionWorkspaceSection
    @State private var selectedSidebarSection: ShionWorkspaceSection?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedWatchOrShelfItem: WatchesAndShelfListColumnView.SelectionItem? = .uploadDrawer

    @State private var showSettingsSheet: Bool = false
    @State private var showQuickAskSheet: Bool = false
    @State private var showNewTopicSheet: Bool = false

    public init(store: ShionStore, initialSection: ShionWorkspaceSection = .inboxCards) {
        self.store = store
        self._selectedSection = State(initialValue: initialSection)
        self._selectedSidebarSection = State(initialValue: initialSection)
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

    public var body: some View {
        let activeLang = lang
        VStack(spacing: 0) {
            if let serverError = store.lastError {
                serverErrorBanner(serverError)
            }

            adaptiveMainContainer
        }
        .environment(\.shionLanguage, activeLang)
        .environment(\.locale, activeLang.locale)
        .onAppear {
            guard !isSnapshotRendering else { return }
            let target = store.activeWorkspaceSection
            if selectedSection != target {
                selectedSection = target
            }
            if selectedSidebarSection != target {
                selectedSidebarSection = target
            }
            if store.selectedCardId == nil {
                store.selectedCardId = store.pendingCards.first?.cardId
            }
            if store.consumePendingSettingsRequest() {
                showQuickAskSheet = false
                showSettingsSheet = true
            }
        }
        .onChange(of: selectedSidebarSection) { _, newValue in
            if let newValue {
                if selectedSection != newValue {
                    selectedSection = newValue
                }
                if !isSnapshotRendering && store.activeWorkspaceSection != newValue {
                    store.activeWorkspaceSection = newValue
                }
            } else {
                selectedSidebarSection = selectedSection
            }
        }
        .onChange(of: selectedSection) { _, newValue in
            if selectedSidebarSection != newValue {
                selectedSidebarSection = newValue
            }
            if !isSnapshotRendering && store.activeWorkspaceSection != newValue {
                store.activeWorkspaceSection = newValue
            }
        }
        .onChange(of: store.activeWorkspaceSectionId) { _, _ in
            guard !isSnapshotRendering else { return }
            let target = store.activeWorkspaceSection
            if selectedSection != target {
                selectedSection = target
            }
            if selectedSidebarSection != target {
                selectedSidebarSection = target
            }
        }
        .onChange(of: store.settingsOpenTrigger) { _, _ in
            guard !isSnapshotRendering else { return }
            _ = store.consumePendingSettingsRequest()
            showQuickAskSheet = false
            showSettingsSheet = true
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                ConnectionSettingsView(store: store) {
                    showSettingsSheet = false
                }
            }
            .environment(\.shionLanguage, activeLang)
            .environment(\.locale, activeLang.locale)
            .frame(minWidth: 460, minHeight: 520)
        }
        .sheet(isPresented: $showQuickAskSheet) {
            QuickAskFloatingView(
                store: store,
                onPinnedToWorkspace: { threadId in
                    store.focusThread(threadId)
                    selectedSection = .threads
                    showQuickAskSheet = false
                },
                onClosePanel: {
                    showQuickAskSheet = false
                },
                onOpenSettings: {
                    showQuickAskSheet = false
                    showSettingsSheet = true
                }
            )
            .environment(\.shionLanguage, activeLang)
            .environment(\.locale, activeLang.locale)
        }
        .sheet(isPresented: $showNewTopicSheet) {
            NewTopicComposerSheet(store: store) {
                showNewTopicSheet = false
            }
            .environment(\.shionLanguage, activeLang)
            .environment(\.locale, activeLang.locale)
        }
    }

    @ViewBuilder
    private var adaptiveMainContainer: some View {
        if isSnapshotRendering {
            if snapshotLayoutMode == .compactIOS {
                snapshotCompactIOSWorkspace
            } else {
                snapshotDesktopSplitWorkspace
            }
        } else {
            liveAdaptiveMainContainer
        }
    }

    @ViewBuilder
    private var liveAdaptiveMainContainer: some View {
        #if os(macOS)
        threeColumnSplitWorkspace
        #else
        if horizontalSizeClass == .regular {
            threeColumnSplitWorkspace
        } else {
            compactThreeTabWorkspace
        }
        #endif
    }

    // MARK: - 1. macOS & iPadOS 3-Column `NavigationSplitView`

    private var threeColumnSplitWorkspace: some View {
        @Bindable var bindableStore = store

        return NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedSidebarSection) {
                Section(tr("workspace.sidebar_header")) {
                    ForEach(ShionWorkspaceSection.allCases, id: \.self) { section in
                        HStack {
                            Label(section.title(in: lang), systemImage: section.symbolName)
                            Spacer()
                            if let count = badgeCount(for: section), count > 0 {
                                Text("\(count)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .tag(section)
                    }
                }

                Section(tr("workspace.status_header")) {
                    connectionStatusRow
                        .selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(tr("workspace.app_name"))
            .modifier(WorkspaceToolbarModifier(
                language: lang,
                connectionPill: connectionToolbarPill,
                onOpenQuickAsk: {
                    store.requestQuickAskFocus()
                    showQuickAskSheet = true
                },
                onOpenSettings: { showSettingsSheet = true }
            ))
        } content: {
            switch selectedSection {
            case .inboxCards:
                InboxCardsListColumnView(store: store, selectedCardId: $bindableStore.selectedCardId)
            case .threads:
                ThreadsSidebarColumnView(store: store)
            case .watchesAndShelf:
                WatchesAndShelfListColumnView(store: store, selection: $selectedWatchOrShelfItem)
            }
        } detail: {
            switch selectedSection {
            case .inboxCards:
                splitInboxDetailColumn
            case .threads:
                splitThreadDetailColumn
            case .watchesAndShelf:
                splitWatchesAndShelfDetailColumn
            }
        }
    }

    @ViewBuilder
    private var splitInboxDetailColumn: some View {
        let activeCard: ShionCard? = {
            if let selectedCardId = store.selectedCardId,
               let match = store.pendingCards.first(where: { $0.cardId == selectedCardId }) {
                return match
            }
            return store.pendingCards.first
        }()

        if let card = activeCard {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ShionCardRendererView(card: card, store: store) {
                        store.focusThread()
                        selectedSection = .threads
                    }
                }
                .padding(20)
            }
            .navigationTitle(card.kind.displayTitle(in: lang))
        } else {
            ContentUnavailableView {
                Label(tr("inbox.empty.clear_title"), systemImage: "checkmark.seal")
            } description: {
                Text(tr("inbox.empty.description"))
            } actions: {
                if store.requiresLiveConnection && !store.isConfigured {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Label(tr("workspace.toolbar.settings"), systemImage: "gearshape")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 10) {
                        Button {
                            store.requestQuickAskFocus()
                            showQuickAskSheet = true
                        } label: {
                            Label(tr("workspace.toolbar.quick_ask_shortcut"), systemImage: "bolt.horizontal.circle")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            showNewTopicSheet = true
                        } label: {
                            Label(tr("threads.new_topic"), systemImage: "plus")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var splitThreadDetailColumn: some View {
        if let selectedThread = store.selectedThread {
            ThreadConversationDetailView(thread: selectedThread, store: store)
        } else {
            ContentUnavailableView {
                Label(tr("workspace.empty_topic.title"), systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text(tr("workspace.empty_topic.description"))
            } actions: {
                HStack(spacing: 10) {
                    Button {
                        showNewTopicSheet = true
                    } label: {
                        Label(tr("threads.new_topic"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)

                    if store.requiresLiveConnection && !store.isConfigured {
                        Button {
                            showSettingsSheet = true
                        } label: {
                            Label(tr("workspace.toolbar.settings"), systemImage: "gearshape")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var splitWatchesAndShelfDetailColumn: some View {
        switch selectedWatchOrShelfItem {
        case .watch(let watchId):
            if let watch = store.watches.first(where: { $0.watchId == watchId }) {
                ScrollView {
                    LongHorizonWatchCardView(watch: watch, store: store)
                        .padding(20)
                }
                .navigationTitle(watch.title)
            } else {
                WatchesAndShelfView(store: store)
            }

        case .document(let docId):
            if let doc = store.referenceShelf.first(where: { $0.docId == docId }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ReferenceDocumentRowView(document: doc)
                        ReferenceShelfUploadDrawerView(store: store)
                    }
                    .padding(20)
                }
                .navigationTitle(doc.title)
            } else {
                WatchesAndShelfView(store: store)
            }

        case .uploadDrawer, .none:
            WatchesAndShelfView(store: store)
        }
    }

    // MARK: - 2. Compact iOS 3-Tab `TabView`

    private var compactThreeTabWorkspace: some View {
        TabView(selection: $selectedSection) {
            NavigationStack {
                InboxCardsView(store: store) {
                    store.focusThread()
                    selectedSection = .threads
                }
                .modifier(WorkspaceToolbarModifier(
                    language: lang,
                    connectionPill: connectionToolbarPill,
                    onOpenQuickAsk: {
                        store.requestQuickAskFocus()
                        showQuickAskSheet = true
                    },
                    onOpenSettings: { showSettingsSheet = true }
                ))
            }
            .tabItem {
                Label(
                    ShionWorkspaceSection.inboxCards.title(in: lang),
                    systemImage: ShionWorkspaceSection.inboxCards.symbolName
                )
            }
            .badge(store.pendingCardCount)
            .tag(ShionWorkspaceSection.inboxCards)

            NavigationStack {
                ThreadsWorkspaceView(store: store)
                    .modifier(WorkspaceToolbarModifier(
                        language: lang,
                        connectionPill: connectionToolbarPill,
                        onOpenQuickAsk: {
                            store.requestQuickAskFocus()
                            showQuickAskSheet = true
                        },
                        onOpenSettings: { showSettingsSheet = true }
                    ))
            }
            .tabItem {
                Label(
                    ShionWorkspaceSection.threads.title(in: lang),
                    systemImage: ShionWorkspaceSection.threads.symbolName
                )
            }
            .tag(ShionWorkspaceSection.threads)

            NavigationStack {
                WatchesAndShelfView(store: store)
                    .modifier(WorkspaceToolbarModifier(
                        language: lang,
                        connectionPill: connectionToolbarPill,
                        onOpenQuickAsk: {
                            store.requestQuickAskFocus()
                            showQuickAskSheet = true
                        },
                        onOpenSettings: { showSettingsSheet = true }
                    ))
            }
            .tabItem {
                Label(
                    ShionWorkspaceSection.watchesAndShelf.title(in: lang),
                    systemImage: ShionWorkspaceSection.watchesAndShelf.symbolName
                )
            }
            .tag(ShionWorkspaceSection.watchesAndShelf)
        }
    }

    // MARK: - Connection Status Indicator & Toolbar Controls

    private var connectionToolbarPill: some View {
        Button {
            showSettingsSheet = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(transportDotColor)
                    .frame(width: 8, height: 8)
                Text(shortConnectionText)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(ShionTheme.cardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var snapshotLanguageBadgePill: some View {
        HStack(spacing: 5) {
            Image(systemName: "globe")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(lang.compactBadgeLabel())
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(ShionTheme.cardSurface, in: Capsule())
    }

    private var connectionStatusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(transportDotColor)
                    .frame(width: 8, height: 8)
                Text(shortConnectionText)
                    .font(.caption.weight(.semibold))
            }
            HStack(spacing: 5) {
                Image(systemName: store.presence.symbolName)
                    .font(.caption2)
                    .foregroundStyle(store.presence.statusColor)
                Text(trf("workspace.presence_line", store.presence.displayTitle(in: lang)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func serverErrorBanner(_ errorPayload: ServerErrorPayload) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 1) {
                Text(trf("workspace.server_error_title", errorPayload.code))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Text(errorPayload.message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.92))
            }
            Spacer()
            Button(tr("workspace.dismiss")) {
                store.dismissError()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(.white)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(errorPayload.recoverable ? Color.orange : Color.red)
    }

    private func badgeCount(for section: ShionWorkspaceSection) -> Int? {
        switch section {
        case .inboxCards:
            return store.pendingCardCount
        case .threads:
            return store.sidebarThreads.count
        case .watchesAndShelf:
            return store.activeWatches.count
        }
    }

    private var transportDotColor: Color {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .disconnected: return .secondary
        }
    }

    private var shortConnectionText: String {
        store.connectionState.shortTitle(in: lang, isConfigured: store.isConfigured)
    }

    // MARK: - 3. Deterministic Pure-SwiftUI Snapshot Workspace Layouts (`ImageRenderer`)

    private var snapshotDesktopSplitWorkspace: some View {
        HStack(spacing: 0) {
            snapshotMacSidebar
                .frame(width: 214)

            Rectangle()
                .fill(ShionTheme.subtleBorder)
                .frame(width: 1)

            VStack(spacing: 0) {
                snapshotMacToolbar

                Rectangle()
                    .fill(ShionTheme.subtleBorder)
                    .frame(height: 1)

                GeometryReader { proxy in
                    Group {
                        switch selectedSection {
                        case .inboxCards:
                            snapshotDesktopInboxCanvas
                        case .threads:
                            snapshotDesktopThreadsCanvas
                        case .watchesAndShelf:
                            WatchesAndShelfView(store: store)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ShionTheme.windowBackground(for: colorScheme))
        }
        .background(ShionTheme.windowBackground(for: colorScheme))
    }

    private var snapshotMacSidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(Color(.sRGB, red: 1.0, green: 0.373, blue: 0.341, opacity: 1.0)).frame(width: 11, height: 11)
                Circle().fill(Color(.sRGB, red: 0.996, green: 0.737, blue: 0.180, opacity: 1.0)).frame(width: 11, height: 11)
                Circle().fill(Color(.sRGB, red: 0.157, green: 0.784, blue: 0.251, opacity: 1.0)).frame(width: 11, height: 11)
                Spacer()
                Text("Shion v1.0")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 4)

            Text(tr("workspace.sidebar_header_caps"))
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(ShionWorkspaceSection.allCases) { section in
                    let isSelected = section == selectedSection
                    HStack(spacing: 8) {
                        Image(systemName: section.symbolName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                            .frame(width: 20)
                        Text(section.title(in: lang))
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let count = badgeCount(for: section), count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    isSelected ? Color.white.opacity(0.24) : Color.accentColor.opacity(0.18),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        isSelected ? Color.accentColor : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
            }

            Spacer()

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("workspace.live_transport_caps"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)

                connectionStatusRow

                if let statusLine = store.presenceStatusLine, !statusLine.isEmpty {
                    Text(statusLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shionCardChrome(cornerRadius: 10)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ShionTheme.sidebarBackground(for: colorScheme))
    }

    private var snapshotMacToolbar: some View {
        HStack(spacing: 12) {
            Image(systemName: selectedSection.symbolName)
                .font(.headline)
                .foregroundStyle(Color.accentColor)

            Text(selectedSection.title(in: lang))
                .font(.headline.weight(.semibold))

            Text(selectedSection.subtitle(in: lang))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            connectionToolbarPill

            snapshotLanguageBadgePill

            Button {
            } label: {
                Label(tr("workspace.toolbar.quick_ask_shortcut"), systemImage: "bolt.horizontal.circle")
                    .font(.caption.weight(.semibold))
            }
            .shionActionButton(size: .small)

            Button {
            } label: {
                Label(tr("workspace.toolbar.settings"), systemImage: "gearshape")
                    .font(.caption.weight(.semibold))
            }
            .shionActionButton(size: .small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .shionBarChrome()
    }

    private var snapshotDesktopInboxCanvas: some View {
        let cards = store.pendingCards
        let leftColumnCards = cards.enumerated().compactMap { idx, card in idx % 2 == 0 ? card : nil }
        let rightColumnCards = cards.enumerated().compactMap { idx, card in idx % 2 == 1 ? card : nil }

        return VStack(alignment: .leading, spacing: 10) {
            SilentUndoBanner(store: store)

            HStack(spacing: 8) {
                snapshotFilterCapsule(
                    title: trf("inbox.filter_all", cards.count),
                    symbol: nil,
                    isSelected: true
                )
                ForEach(ShionCardKind.allCases, id: \.self) { kind in
                    let count = cards.filter { $0.kind == kind }.count
                    snapshotFilterCapsule(
                        title: trf("inbox.filter_kind", kind.displayTitle(in: lang), count),
                        symbol: kind.symbolName,
                        isSelected: false
                    )
                }
                Spacer()
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(leftColumnCards, id: \.cardId) { card in
                        ShionCardRendererView(card: card, store: store)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rightColumnCards, id: \.cardId) { card in
                        ShionCardRendererView(card: card, store: store)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var snapshotDesktopThreadsCanvas: some View {
        let domainGroups = ShionThreadFilter.groupedByDomain(store.allThreads)
        let activeThread = store.selectedThread ?? store.sidebarThreads.first

        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tr("workspace.snapshot.pinned_topics_header"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                    } label: {
                        Label(tr("workspace.snapshot.new_short"), systemImage: "square.and.pencil")
                            .font(.caption2.weight(.semibold))
                    }
                    .shionActionButton(size: .mini)
                }

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(domainGroups) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(group.domain.displayTitle(in: lang), systemImage: group.domain.symbolName)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(group.domain.tintColor)

                            ForEach(group.threads, id: \.threadId) { thread in
                                let isSelected = thread.threadId == activeThread?.threadId
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Image(systemName: thread.originCardId != nil ? "rectangle.stack.badge.play" : "pin.fill")
                                            .font(.caption2)
                                            .foregroundStyle(isSelected ? .white : group.domain.tintColor)
                                        Text(thread.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(isSelected ? .white : .primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        if let branches = thread.branches, branches.count > 1 {
                                            Label("\(branches.count)", systemImage: "arrow.triangle.branch")
                                                .font(.caption2)
                                                .foregroundStyle(isSelected ? Color.white.opacity(0.88) : .secondary)
                                        }
                                    }
                                    if let consensus = thread.pinnedConsensusSummary, !consensus.isEmpty {
                                        Text(consensus)
                                            .font(.caption2)
                                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isSelected ? Color.accentColor : ShionTheme.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            }
                        }
                    }
                }

                Spacer()
            }
            .padding(12)
            .frame(width: 248)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(ShionTheme.chromeBarBackground(for: colorScheme).opacity(0.65))

            Rectangle()
                .fill(ShionTheme.subtleBorder)
                .frame(width: 1)

            if let activeThread {
                ThreadConversationDetailView(thread: activeThread, store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var snapshotCompactIOSWorkspace: some View {
        let proposalCount = store.pendingCards.filter { $0.kind == .proposal }.count
        let microAskCount = store.pendingCards.filter { $0.kind == .microAsk }.count

        return VStack(spacing: 0) {
            // iOS Status Bar
            HStack {
                Text("9:41")
                    .font(.caption.weight(.semibold))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "cellularbars")
                    Image(systemName: "wifi")
                    Image(systemName: "battery.100")
                }
                .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .shionBarChrome()

            // iOS Navigation Header
            HStack(spacing: 10) {
                Text(selectedSection.title(in: lang))
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                connectionToolbarPill
                Image(systemName: "globe")
                    .font(.body)
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "bolt.horizontal.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "gearshape")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .shionBarChrome()

            Rectangle()
                .fill(ShionTheme.subtleBorder)
                .frame(height: 1)

            // Compact Mobile Inbox Feed (Pinned Viewport via GeometryReader)
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 10) {
                    SilentUndoBanner(store: store)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            snapshotFilterCapsule(
                                title: trf("inbox.filter_all", store.pendingCards.count),
                                symbol: nil,
                                isSelected: true
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            snapshotFilterCapsule(
                                title: trf("inbox.filter_kind", ShionCardKind.proposal.displayTitle(in: lang), proposalCount),
                                symbol: "lightbulb.max",
                                isSelected: false
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            snapshotFilterCapsule(
                                title: trf("inbox.filter_kind", ShionCardKind.microAsk.displayTitle(in: lang), microAskCount),
                                symbol: "hand.tap",
                                isSelected: false
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                        }

                        HStack(spacing: 6) {
                            snapshotFilterCapsule(
                                title: trf("inbox.filter_all", store.pendingCards.count),
                                symbol: nil,
                                isSelected: true
                            )
                            snapshotFilterCapsule(
                                title: trf("inbox.filter_kind", ShionCardKind.proposal.displayTitle(in: lang), proposalCount),
                                symbol: "lightbulb.max",
                                isSelected: false
                            )
                            Spacer(minLength: 0)
                        }
                    }

                    ForEach(Array(store.pendingCards.prefix(2)), id: \.cardId) { card in
                        ShionCardRendererView(card: card, store: store)
                    }
                }
                .padding(12)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background(ShionTheme.windowBackground(for: colorScheme))

            Rectangle()
                .fill(ShionTheme.subtleBorder)
                .frame(height: 1)

            // iOS 3-Tab Bar + Home Indicator
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(ShionWorkspaceSection.allCases) { tab in
                        let isSelected = tab == selectedSection
                        VStack(spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: tab.symbolName)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 30, height: 20)
                                if tab == .inboxCards && store.pendingCardCount > 0 {
                                    Text("\(store.pendingCardCount)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.red, in: Capsule())
                                        .offset(x: 6, y: -4)
                                }
                            }
                            Text(tab.title(in: lang))
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 8)

                Capsule()
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 124, height: 4)
                    .padding(.bottom, 6)
            }
            .shionBarChrome()
        }
        .background(ShionTheme.windowBackground(for: colorScheme))
    }

    private func snapshotFilterCapsule(title: String, symbol: String?, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2)
            }
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            isSelected ? Color.accentColor.opacity(0.18) : ShionTheme.cardSurface,
            in: Capsule()
        )
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
    }
}

private struct WorkspaceToolbarModifier<Pill: View>: ViewModifier {
    let language: ShionLanguage
    let connectionPill: Pill
    let onOpenQuickAsk: @MainActor @Sendable () -> Void
    let onOpenSettings: @MainActor @Sendable () -> Void

    func body(content: Content) -> some View {
        let localeManager = ShionLocaleManager.shared
        content.toolbar {
            ToolbarItem(placement: .automatic) {
                connectionPill
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Section(ShionL10n.string("language.section_title", language: language)) {
                        ForEach(ShionLanguage.allCases) { option in
                            Button {
                                localeManager.selectedLanguage = option
                            } label: {
                                if localeManager.selectedLanguage == option {
                                    Label(option.displayName(in: language), systemImage: "checkmark")
                                } else {
                                    Text(option.displayName(in: language))
                                }
                            }
                        }
                    }
                } label: {
                    Label(
                        ShionL10n.string("language.toolbar_accessibility", language: language),
                        systemImage: "globe"
                    )
                }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    onOpenQuickAsk()
                } label: {
                    Label(
                        ShionL10n.string("workspace.toolbar.quick_ask", language: language),
                        systemImage: "bolt.horizontal.circle"
                    )
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    onOpenSettings()
                } label: {
                    Label(
                        ShionL10n.string("workspace.toolbar.settings", language: language),
                        systemImage: "gearshape"
                    )
                }
            }
        }
    }
}

#Preview {
    ShionRootWorkspaceView(store: ShionStore.previewStore())
}
