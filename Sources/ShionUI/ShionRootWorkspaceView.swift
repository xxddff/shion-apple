import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

public struct ShionRootWorkspaceView<MacPreferencesSection: View>: View {
    public let store: ShionStore
    private let macPreferencesSection: MacPreferencesSection

    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.shionSnapshotLayoutMode) private var snapshotLayoutMode
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var selectedDestination: ShionSidebarDestination?
    @State private var selectedTab: ShionWorkspaceSection
    @State private var showSettingsSheet = false
    @State private var showQuickAskSheet = false
    @State private var searchDiscussions = false
    @State private var columns: NavigationSplitViewVisibility = .automatic
    @State private var mobileExtensionPanelId: String?

    public init(store: ShionStore, initialSection: ShionWorkspaceSection = .conversation, @ViewBuilder macPreferencesSection: () -> MacPreferencesSection) {
        self.store = store
        self.macPreferencesSection = macPreferencesSection()
        self._selectedDestination = State(initialValue: .core(initialSection))
        self._selectedTab = State(initialValue: initialSection)
    }

    public init(store: ShionStore, initialSection: ShionWorkspaceSection = .conversation) where MacPreferencesSection == EmptyView {
        self.init(store: store, initialSection: initialSection) { EmptyView() }
    }

    private var lang: ShionLanguage { (languageOverride ?? ShionLocaleManager.shared.resolvedLanguage).resolved() }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public var body: some View {
        let activeLang = lang
        @Bindable var workspace = store
        VStack(spacing: 0) {
            if let err = store.lastError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
                    Text("\(err.code): \(err.message)").font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    Button(tr("workspace.dismiss")) { store.dismissError() }.font(.caption.weight(.bold)).buttonStyle(.bordered).tint(.white).controlSize(.mini)
                }.padding(.horizontal, 14).padding(.vertical, 6).background(err.recoverable ? Color.orange : Color.red)
            }
            mainContainer
        }
        .environment(\.shionLanguage, activeLang)
        .environment(\.locale, activeLang.locale)
        .tint(WorkspacePalette(colorScheme).ink)
        .onChange(of: store.sidebarSearchRequest) { _, _ in searchDiscussions = true }
        .onChange(of: store.readingFileId) { _, id in if id != nil { columns = .detailOnly } }
        .sheet(item: $workspace.graphRoot) { root in
            ObjectGraphView(store: store, root: root)
                .environment(\.shionLanguage, activeLang)
                #if os(macOS)
                .frame(minWidth: 748, idealWidth: 850, minHeight: 485, idealHeight: 610)
                #endif
        }
        .sheet(isPresented: $searchDiscussions) {
            DiscussionPicker(store: store) { searchDiscussions = false }
                .environment(\.shionLanguage, activeLang)
                #if os(macOS)
                .frame(minWidth: 470, minHeight: 450)
                #endif
        }
        .onAppear {
            if !store.isDemoPreview { ShionPluginRegistry.shared.bind(to: store) }
            guard !isSnapshot else { return }
            syncFromStore()
            if store.consumePendingSettingsRequest() || (store.requiresLiveConnection && !store.isConfigured) { showSettingsSheet = true }
        }
        .task(id: store.connectionState == .connected) {
            guard !isSnapshot, !store.isDemoPreview, store.connectionState == .connected else { return }
            while !Task.isCancelled {
                await store.refreshModelCatalog()
                do { try await Task.sleep(for: .seconds(600)) } catch { break }
            }
        }
        .onChange(of: store.activeWorkspaceSectionId) { _, _ in if !isSnapshot { syncFromStore() } }
        .onChange(of: store.selectedExtensionPanelId) { _, id in if !isSnapshot { selectedDestination = id.map(ShionSidebarDestination.extensionPanel) ?? .core(store.activeWorkspaceSection) } }
        .onChange(of: selectedDestination) { _, dest in
            guard !isSnapshot, let dest else { return }
            switch dest {
            case .core(let sec): selectedTab = sec; if store.activeWorkspaceSection != sec || store.selectedExtensionPanelId != nil { store.activeWorkspaceSection = sec }
            case .extensionPanel(let id): if store.selectedExtensionPanelId != id { store.focusExtensionPanel(id) }
            }
        }
        .onChange(of: selectedTab) { _, tab in guard !isSnapshot else { return }; selectedDestination = .core(tab); if store.activeWorkspaceSection != tab { store.activeWorkspaceSection = tab } }
        .onChange(of: store.settingsOpenTrigger) { _, _ in guard !isSnapshot else { return }; _ = store.consumePendingSettingsRequest(); showSettingsSheet = true }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack { ConnectionSettingsView(store: store, onDismiss: { showSettingsSheet = false }) { macPreferencesSection } }
                .environment(\.shionLanguage, activeLang).environment(\.locale, activeLang.locale)
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 520)
                #endif
        }
        .sheet(isPresented: $showQuickAskSheet) {
            QuickAskFloatingView(store: store, onExpand: { store.focusThread($0); showQuickAskSheet = false }, onClosePanel: { showQuickAskSheet = false }, onOpenSettings: { showQuickAskSheet = false; showSettingsSheet = true })
                .environment(\.shionLanguage, activeLang).environment(\.locale, activeLang.locale)
                #if os(macOS)
                .frame(minWidth: 580, minHeight: 420)
                #endif
        }
        .sheet(item: Binding(get: { mobileExtensionPanelId.map(ExtIdBox.init) }, set: { mobileExtensionPanelId = $0?.id })) { box in
            NavigationStack {
                ExtensionPanelView(extId: box.id, store: store)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("settings.done")) { mobileExtensionPanelId = nil } } }
            }.environment(\.shionLanguage, activeLang).environment(\.locale, activeLang.locale)
        }
        .sheet(item: Binding(get: { store.activeConsentRequest.map(ConsentRequestBox.init) }, set: { _ in })) { box in
            LocalConsentSheetView(request: box.request, store: store)
                .id(box.request.requestId)
                .interactiveDismissDisabled(true)
                .environment(\.shionLanguage, activeLang)
                .environment(\.locale, activeLang.locale)
        }
    }

    private func syncFromStore() {
        if let id = store.selectedExtensionPanelId { selectedDestination = .extensionPanel(id) }
        else { let s = store.activeWorkspaceSection; selectedTab = s; selectedDestination = .core(s) }
    }

    @ViewBuilder private var mainContainer: some View {
        #if os(macOS)
        let destination = store.selectedExtensionPanelId.map(ShionSidebarDestination.extensionPanel) ?? (selectedDestination ?? .core(selectedTab))
        let reading = destination == .core(.conversation) && store.readingFile != nil
        let rail = !reading && store.sidebarOpen && snapshotLayoutMode != .compactIOS
        HStack(spacing: 0) {
            if rail {
                ThreadsSidebarColumnView(store: store).frame(width: 223)
                Divider()
            }
            VStack(spacing: 0) {
                if !rail && destination != .core(.conversation) {
                    HStack {
                        DeskIcon(tr("desk.navigation"), "sidebar.left") { store.sidebarOpen = true }
                        Button(tr("desk.back")) { store.endReading(); store.focusThread() }
                        Spacer()
                    }.padding(.leading, 86).padding(.vertical, 6)
                }
                detailContent(for: destination).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(WorkspacePalette(colorScheme).paper.ignoresSafeArea())
        #else
        if horizontalSizeClass == .regular { splitWorkspace } else { compactTabWorkspace }
        #endif
    }

    private var splitWorkspace: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $selectedDestination) {
                Section(tr("workspace.sidebar_header")) {
                    ForEach(ShionWorkspaceSection.allCases) { sec in
                        HStack {
                            Label(sec.title(in: lang), systemImage: sec.symbolName); Spacer()
                            let count = badgeCount(for: sec)
                            if count > 0 { Text("\(count)").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 1).background(Color.accentColor.opacity(0.18), in: Capsule()).foregroundStyle(Color.accentColor) }
                        }.tag(ShionSidebarDestination.core(sec))
                    }
                }
                if !store.panelExtensions.isEmpty {
                    Section(tr("workspace.extensions_header")) {
                        ForEach(store.panelExtensions, id: \.extId) { ext in
                            HStack {
                                Label(ext.displayName, systemImage: ext.iconSymbol ?? "puzzlepiece.extension"); Spacer()
                                if let b = ext.statusBadge { Text(b).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                            }.tag(ShionSidebarDestination.extensionPanel(ext.extId))
                        }
                    }
                }
                Section(tr("workspace.status_header")) {
                    HStack(spacing: 6) {
                        Circle().fill(transportColor).frame(width: 8, height: 8)
                        Text(store.isDemoPreview ? tr("demo.offline") : store.connectionState.shortTitle(in: lang, isConfigured: store.isConfigured)).font(.caption.weight(.semibold))
                    }.selectionDisabled()
                }
            }
            .listStyle(.sidebar).navigationTitle(tr("workspace.app_name"))
        } detail: {
            detailContent(for: selectedDestination ?? .core(.conversation)).toolbar { workspaceToolbarItems }
        }
    }

    private var compactTabWorkspace: some View {
        TabView(selection: $selectedTab) {
            ForEach(ShionWorkspaceSection.allCases) { sec in
                NavigationStack { detailContent(for: .core(sec)).toolbar { workspaceToolbarItems } }
                    .tabItem { Label(sec.title(in: lang), systemImage: sec.symbolName) }.tag(sec)
            }
        }
    }

    @ViewBuilder private func detailContent(for destination: ShionSidebarDestination) -> some View {
        switch destination {
        case .core(.conversation):
            ThreadsWorkspaceView(store: store)
        case .core(.insights): InsightsWorkspaceView(store: store)
        case .core(.library): LibraryWorkspaceView(store: store)
        case .extensionPanel(let extId): ExtensionPanelView(extId: extId, store: store)
        }
    }

    @ToolbarContentBuilder private var workspaceToolbarItems: some ToolbarContent {
        #if os(macOS)
        ToolbarItem(placement: .automatic) {
            Button { showSettingsSheet = true } label: {
                HStack(spacing: 5) {
                    Circle().fill(transportColor).frame(width: 7, height: 7)
                    Text(store.isDemoPreview ? tr("demo.offline") : store.connectionState.shortTitle(in: lang, isConfigured: store.isConfigured)).font(.caption.weight(.medium))
                }.padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill()
            }.buttonStyle(.plain)
        }
        #endif
        if selectedTab != .conversation && !store.extensions.isEmpty {
            ToolbarItem(placement: .automatic) {
                Menu {
                    ExtensionSlotControlsMenuContent(store: store) { id in
                        #if os(iOS)
                        if horizontalSizeClass != .regular { mobileExtensionPanelId = id }
                        #endif
                    }
                } label: { Label(tr("workspace.toolbar.extensions"), systemImage: "puzzlepiece.extension") }
            }
        }
        if selectedTab != .conversation {
        ToolbarItem(placement: .automatic) {
            Menu {
                ForEach(ShionLanguage.allCases) { opt in
                    Button { ShionLocaleManager.shared.selectedLanguage = opt } label: { Label(opt.displayName(in: lang), systemImage: ShionLocaleManager.shared.selectedLanguage == opt ? "checkmark" : "globe") }
                }
            } label: { Label(tr("language.toolbar_accessibility"), systemImage: "globe") }
        }
        }
        ToolbarItem(placement: .automatic) {
            Button { store.prepareQuickAsk(offerReading: true); store.requestQuickAskFocus(); showQuickAskSheet = true } label: { Label(tr("workspace.toolbar.quick_ask"), systemImage: "bolt.horizontal.circle") }
                .accessibilityIdentifier("shion.quick.open")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showSettingsSheet = true } label: { Label(tr("workspace.toolbar.settings"), systemImage: "gearshape") }
                .accessibilityIdentifier("shion.settings.open")
        }
    }

    private func badgeCount(for sec: ShionWorkspaceSection) -> Int {
        switch sec { case .conversation: store.sidebarThreads.count; case .insights: store.insights.count; case .library: store.libraryFiles.count }
    }
    private var transportColor: Color {
        switch store.connectionState { case .connected: .green; case .connecting, .reconnecting: .orange; case .disconnected: .secondary }
    }
}

private struct ExtIdBox: Identifiable { let id: String }
private struct ConsentRequestBox: Identifiable {
    let request: LocalConsentRequestPayload
    var id: String { request.requestId }
}
