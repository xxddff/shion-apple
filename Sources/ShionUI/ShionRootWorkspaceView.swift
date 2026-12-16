import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Adaptive Multiplatform Root Workspace:
/// - 3-column `NavigationSplitView` on macOS and iPadOS (`horizontalSizeClass == .regular`)
/// - 3-Tab `TabView` on iOS (`Inbox Cards`, `Threads`, `Watches & Shelf`)
/// Includes live connection & presence status indicator, Quick-Ask sheet trigger, and toolbar Settings button.
public struct ShionRootWorkspaceView: View {
    public let store: ShionStore

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var selectedSection: ShionWorkspaceSection = .inboxCards
    @State private var selectedSidebarSection: ShionWorkspaceSection? = .inboxCards
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedCardId: String?
    @State private var selectedWatchOrShelfItem: WatchesAndShelfListColumnView.SelectionItem? = .uploadDrawer

    @State private var showSettingsSheet: Bool = false
    @State private var showQuickAskSheet: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let serverError = store.lastError {
                serverErrorBanner(serverError)
            }

            adaptiveMainContainer
        }
        .onChange(of: selectedSidebarSection) { _, newValue in
            if let newValue, newValue != selectedSection {
                selectedSection = newValue
            }
        }
        .onChange(of: selectedSection) { _, newValue in
            if selectedSidebarSection != newValue {
                selectedSidebarSection = newValue
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                ConnectionSettingsView(store: store) {
                    showSettingsSheet = false
                }
            }
            .frame(minWidth: 460, minHeight: 480)
        }
        .sheet(isPresented: $showQuickAskSheet) {
            QuickAskFloatingView(
                store: store,
                onPinnedToWorkspace: { threadId in
                    store.selectedThreadId = threadId
                    selectedSection = .threads
                    showQuickAskSheet = false
                },
                onClosePanel: {
                    showQuickAskSheet = false
                }
            )
        }
    }

    @ViewBuilder
    private var adaptiveMainContainer: some View {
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
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedSidebarSection) {
                Section("Shion Workspace") {
                    ForEach(ShionWorkspaceSection.allCases) { section in
                        HStack {
                            Label(section.title, systemImage: section.symbolName)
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
                        .tag(Optional(section))
                    }
                }

                Section("Status") {
                    connectionStatusRow
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Shion")
            .modifier(WorkspaceToolbarModifier(
                connectionPill: connectionToolbarPill,
                onOpenQuickAsk: { showQuickAskSheet = true },
                onOpenSettings: { showSettingsSheet = true }
            ))
        } content: {
            switch selectedSection {
            case .inboxCards:
                InboxCardsListColumnView(store: store, selectedCardId: $selectedCardId)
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
            if let selectedCardId,
               let match = store.pendingCards.first(where: { $0.cardId == selectedCardId }) {
                return match
            }
            return store.pendingCards.first
        }()

        if let card = activeCard {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ShionCardRendererView(card: card, store: store) {
                        selectedSection = .threads
                    }
                }
                .padding(20)
            }
            .navigationTitle(card.kind.displayTitle)
        } else {
            InboxCardsView(store: store) {
                selectedSection = .threads
            }
        }
    }

    @ViewBuilder
    private var splitThreadDetailColumn: some View {
        if let selectedThread = store.selectedThread {
            ThreadConversationDetailView(thread: selectedThread, store: store)
        } else {
            ContentUnavailableView(
                "Select or Create a Topic",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Choose a pinned or card-upgraded topic from the middle column.")
            )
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
                    selectedSection = .threads
                }
                .modifier(WorkspaceToolbarModifier(
                    connectionPill: connectionToolbarPill,
                    onOpenQuickAsk: { showQuickAskSheet = true },
                    onOpenSettings: { showSettingsSheet = true }
                ))
            }
            .tabItem {
                Label(ShionWorkspaceSection.inboxCards.title, systemImage: ShionWorkspaceSection.inboxCards.symbolName)
            }
            .badge(store.pendingCardCount)
            .tag(ShionWorkspaceSection.inboxCards)

            NavigationStack {
                ThreadsWorkspaceView(store: store)
                    .modifier(WorkspaceToolbarModifier(
                        connectionPill: connectionToolbarPill,
                        onOpenQuickAsk: { showQuickAskSheet = true },
                        onOpenSettings: { showSettingsSheet = true }
                    ))
            }
            .tabItem {
                Label(ShionWorkspaceSection.threads.title, systemImage: ShionWorkspaceSection.threads.symbolName)
            }
            .tag(ShionWorkspaceSection.threads)

            NavigationStack {
                WatchesAndShelfView(store: store)
                    .modifier(WorkspaceToolbarModifier(
                        connectionPill: connectionToolbarPill,
                        onOpenQuickAsk: { showQuickAskSheet = true },
                        onOpenSettings: { showSettingsSheet = true }
                    ))
            }
            .tabItem {
                Label(ShionWorkspaceSection.watchesAndShelf.title, systemImage: ShionWorkspaceSection.watchesAndShelf.symbolName)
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
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(ShionTheme.cardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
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
                Text("Shion: \(store.presence.displayTitle)")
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
                Text("Server Error (\(errorPayload.code))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Text(errorPayload.message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.92))
            }
            Spacer()
            Button("Dismiss") {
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
        switch store.connectionState {
        case .connected: return "Online"
        case .connecting: return "Connecting"
        case .reconnecting: return "Reconnecting"
        case .disconnected: return store.isConfigured ? "Offline" : "Setup Needed"
        }
    }
}

private struct WorkspaceToolbarModifier<Pill: View>: ViewModifier {
    let connectionPill: Pill
    let onOpenQuickAsk: @MainActor @Sendable () -> Void
    let onOpenSettings: @MainActor @Sendable () -> Void

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .automatic) {
                connectionPill
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    onOpenQuickAsk()
                } label: {
                    Label("Quick Ask", systemImage: "bolt.horizontal.circle")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    onOpenSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
    }
}

#Preview {
    ShionRootWorkspaceView(store: ShionStore.previewStore())
}
