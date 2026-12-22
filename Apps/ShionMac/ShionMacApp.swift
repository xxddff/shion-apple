#if os(macOS)
import AppKit
import SwiftUI
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit
import ShionUI
#if canImport(KeyboardShortcuts)
import KeyboardShortcuts
#endif
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class ShionSparkleUpdaterBridge {
    let hasConfiguredFeedURL: Bool
    #if canImport(Sparkle)
    private let controller: SPUStandardUpdaterController
    #endif

    init() {
        let feed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.hasConfiguredFeedURL = !feed.isEmpty
        #if canImport(Sparkle)
        self.controller = SPUStandardUpdaterController(startingUpdater: !feed.isEmpty, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
    }

    func checkForUpdates() {
        #if canImport(Sparkle)
        if hasConfiguredFeedURL { controller.checkForUpdates(nil) }
        #endif
    }
}

@main
struct ShionMacApp: App {
    @State private var store: ShionStore
    @State private var quickAskController: QuickAskPanelController
    @State private var globalHotKey: GlobalHotKeyController
    @State private var sparkleUpdater = ShionSparkleUpdaterBridge()
    @Environment(\.openWindow) private var openWindow

    init() {
        let info = ProcessInfo.processInfo
        if let lang = ShionLanguage.detectLaunchOverride(arguments: info.arguments, environment: info.environment) {
            ShionLocaleManager.shared.selectedLanguage = lang
        }
        let interactive = info.arguments.contains("--shion-openui-preview")
        let demo = interactive || info.arguments.contains("--shion-demo-preview") || info.environment["SHION_DEMO_PREVIEW"] == "1"
        let sharedStore = demo ? ShionStore.previewStore(language: ShionLocaleManager.shared.resolvedLanguage, interactive: interactive) : ShionStore(keychainStore: ShionKeychainStore())
        if !demo { sharedStore.requiresLiveConnection = true }

        let panelCtrl = QuickAskPanelController(store: sharedStore) { tid in sharedStore.focusThread(tid); NSApp.activate(ignoringOtherApps: true) }
        _store = State(initialValue: sharedStore)
        _quickAskController = State(initialValue: panelCtrl)
        _globalHotKey = State(initialValue: GlobalHotKeyController { panelCtrl.togglePanel() })
    }

    private var lang: ShionLanguage { ShionLocaleManager.shared.resolvedLanguage }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some Scene {
        Window(Text(tr("mac.window_title")), id: "workspace") {
            let opener = openWindow
            ShionRootWorkspaceView(store: store, initialSection: store.activeWorkspaceSection) {
                MacIntegrationsSettingsSection(hotKey: globalHotKey, sparkle: sparkleUpdater)
            }
            .frame(minWidth: 780, minHeight: 550)
            .onChange(of: ShionLocaleManager.shared.resolvedLanguage) { _, newLang in
                configureNotifications(language: newLang); quickAskController.refreshPanelLocalization()
            }
            .task {
                quickAskController.setOpenWorkspaceHandler { opener(id: "workspace") }
                store.quickPanelHandler = { [weak quickAskController] in quickAskController?.togglePanel() }
                configureNotifications(language: lang)
                if store.isConfigured && store.connectionState == .disconnected { await store.connect() }
            }
        }
        .defaultSize(width: 1080, height: 735)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(tr("desk.new")) { openWindow(id: "workspace"); store.beginDiscussion() }.keyboardShortcut("n")
                Button(tr("desk.search")) { openWindow(id: "workspace"); store.sidebarSearchRequest &+= 1 }.keyboardShortcut("k")
            }
            CommandMenu(Text(tr("workspace.app_name"))) {
                Button("\(tr("mac.cmd.toggle_quickask")) (⌥Space)") { quickAskController.togglePanel() }
                if sparkleUpdater.hasConfiguredFeedURL {
                    Button(tr("mac.menubar.check_updates")) { sparkleUpdater.checkForUpdates() }
                }
            }
        }

        MenuBarExtra { macMenuBarContent } label: { Image(systemName: store.presence.symbolName) }

        Settings {
            ConnectionSettingsView(store: store) {
                MacIntegrationsSettingsSection(hotKey: globalHotKey, sparkle: sparkleUpdater)
            }
            .environment(\.shionLanguage, lang.resolved())
            .environment(\.locale, lang.resolved().locale)
            .frame(minWidth: 540, minHeight: 540)
        }
    }

    @ViewBuilder
    private var macMenuBarContent: some View {
        let opener = openWindow
        Text(ShionL10n.format("mac.menubar.header", store.presence.displayTitle(in: lang), language: lang))
        if let line = store.presenceStatusLine, !line.isEmpty { Text(line) }
        Divider()
        Button(tr("mac.menubar.quick_ask")) { quickAskController.setOpenWorkspaceHandler { opener(id: "workspace") }; quickAskController.togglePanel() }
        Button(tr("mac.menubar.open_workspace")) { opener(id: "workspace"); NSApp.activate(ignoringOtherApps: true) }
        Divider()
        Section(tr("ext.slot1.header")) {
            ExtensionSlotControlsMenuContent(store: store) { extId in
                store.focusExtensionPanel(extId); opener(id: "workspace"); NSApp.activate(ignoringOtherApps: true)
            }
        }
        if let audit = store.undoableAudits.first {
            Divider()
            Button(ShionL10n.format("mac.menubar.undo_item", audit.summary, language: lang)) { Task { try? await store.undoAudit(audit) } }
        }
        Divider()
        Menu(tr("language.section_title")) {
            ForEach(ShionLanguage.allCases) { opt in
                Button { ShionLocaleManager.shared.selectedLanguage = opt } label: {
                    Label(opt.displayName(in: lang), systemImage: ShionLocaleManager.shared.selectedLanguage == opt ? "checkmark" : "globe")
                }
            }
        }
        if sparkleUpdater.hasConfiguredFeedURL { Button(tr("mac.menubar.check_updates")) { sparkleUpdater.checkForUpdates() } }
        if store.connectionState == .connected { Button(tr("mac.menubar.disconnect")) { Task { await store.disconnect() } } }
        else if store.isConfigured { Button(tr("mac.menubar.reconnect")) { Task { await store.connect() } } }
        Button(tr("mac.menubar.quit")) { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
    }

    private func configureNotifications(language: ShionLanguage) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().setNotificationCategories(ShionNotificationSupport.defaultNotificationCategories(language: language))
    }
}

private struct MacIntegrationsSettingsSection: View {
    let hotKey: GlobalHotKeyController
    let sparkle: ShionSparkleUpdaterBridge
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        Section(ShionL10n.string("mac.settings.section_header", language: lang)) {
            #if canImport(KeyboardShortcuts)
            KeyboardShortcuts.Recorder(
                ShionL10n.string("mac.settings.hotkey_label", language: lang),
                shortcut: Binding(
                    get: { hotKey.isEnabled ? KeyboardShortcuts.Shortcut(carbonKeyCode: hotKey.carbonKeyCode, carbonModifiers: hotKey.carbonModifiers) : nil },
                    set: { hotKey.updateShortcut(carbonKeyCode: $0?.carbonKeyCode, carbonModifiers: $0?.carbonModifiers) }
                )
            )
            #endif
            if let conflict = hotKey.conflictMessage {
                Label(ShionL10n.format("mac.settings.hotkey_conflict", conflict, language: lang), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            } else if hotKey.isRegistered {
                Label(ShionL10n.string("mac.settings.hotkey_ready", language: lang), systemImage: "checkmark.seal.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button { sparkle.checkForUpdates() } label: { Label(ShionL10n.string("mac.settings.sparkle_check", language: lang), systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!sparkle.hasConfiguredFeedURL)
                if !sparkle.hasConfiguredFeedURL {
                    Text(ShionL10n.string("mac.settings.sparkle_unconfigured", language: lang)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
#endif
