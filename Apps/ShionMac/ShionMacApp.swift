#if os(macOS)
import AppKit
import SwiftUI
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit
import ShionUI

@main
struct ShionMacApp: App {
    @State private var store: ShionStore
    @State private var quickAskController: QuickAskPanelController
    @Environment(\.openWindow) private var openWindow

    init() {
        let processInfo = ProcessInfo.processInfo
        if let launchLang = ShionLanguage.detectLaunchOverride(
            arguments: processInfo.arguments,
            environment: processInfo.environment
        ) {
            ShionLocaleManager.shared.selectedLanguage = launchLang
        }
        let demoMode = processInfo.arguments.contains("--shion-demo-preview")
            || processInfo.environment["SHION_DEMO_PREVIEW"] == "1"
        let activeLang = ShionLocaleManager.shared.resolvedLanguage

        let keychain = ShionKeychainStore()
        let sharedStore = demoMode
            ? ShionStore.previewStore(language: activeLang)
            : ShionStore(keychainStore: keychain)
        _store = State(initialValue: sharedStore)
        _quickAskController = State(
            initialValue: QuickAskPanelController(store: sharedStore) { threadId in
                sharedStore.selectedThreadId = threadId
                NSApp.activate(ignoringOtherApps: true)
            }
        )
    }

    private var lang: ShionLanguage {
        ShionLocaleManager.shared.resolvedLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ arg: CustomStringConvertible) -> String {
        ShionL10n.string(key, language: lang).replacingOccurrences(of: "{0}", with: arg.description)
    }

    var body: some Scene {
        WindowGroup(Text(tr("mac.window_title")), id: "workspace") {
            ShionRootWorkspaceView(store: store)
                .frame(minWidth: 920, minHeight: 600)
                .onChange(of: ShionLocaleManager.shared.resolvedLanguage) { _, newLang in
                    configureMacNotifications(language: newLang)
                    quickAskController.refreshPanelLocalization()
                }
                .task {
                    configureMacNotifications(language: lang)
                    if store.isConfigured && store.connectionState == .disconnected {
                        await store.connect()
                    }
                }
        }
        .commands {
            CommandMenu(Text(tr("workspace.app_name"))) {
                Button(tr("mac.cmd.toggle_quickask")) {
                    quickAskController.togglePanel()
                }
                .keyboardShortcut(.space, modifiers: [.option])
            }
        }

        MenuBarExtra {
            macMenuBarContent
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.presence.symbolName)
                if store.pendingCardCount > 0 {
                    Text("\(store.pendingCardCount)")
                }
            }
        }

        Settings {
            ConnectionSettingsView(store: store)
                .frame(minWidth: 520, minHeight: 500)
        }
    }

    @ViewBuilder
    private var macMenuBarContent: some View {
        let activeLang = lang
        let localeManager = ShionLocaleManager.shared

        Text(trf("mac.menubar.header", store.presence.displayTitle(in: activeLang)))

        if let statusLine = store.presenceStatusLine, !statusLine.isEmpty {
            Text(statusLine)
        }

        Divider()

        Button(tr("mac.menubar.quick_ask")) {
            quickAskController.togglePanel()
        }

        Button(tr("mac.menubar.open_workspace")) {
            openWindow(id: "workspace")
            NSApp.activate(ignoringOtherApps: true)
        }

        if !store.pendingCards.isEmpty {
            Divider()
            Text(trf("mac.menubar.pending_cards", store.pendingCardCount))
            ForEach(Array(store.pendingCards.prefix(4)), id: \.cardId) { card in
                Button("\(card.kind.displayTitle(in: activeLang)): \(card.title)") {
                    openWindow(id: "workspace")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }

        if !store.undoableAudits.isEmpty {
            Divider()
            if let latestAudit = store.undoableAudits.first {
                Button(trf("mac.menubar.undo_item", latestAudit.summary)) {
                    let targetStore = store
                    Task {
                        try? await targetStore.undoAudit(latestAudit)
                    }
                }
            }
        }

        Divider()

        Menu(tr("language.section_title")) {
            ForEach(ShionLanguage.allCases) { option in
                Button {
                    localeManager.selectedLanguage = option
                } label: {
                    if localeManager.selectedLanguage == option {
                        Label(option.displayName(in: activeLang), systemImage: "checkmark")
                    } else {
                        Text(option.displayName(in: activeLang))
                    }
                }
            }
        }

        if store.connectionState == .connected {
            Button(tr("mac.menubar.disconnect")) {
                let targetStore = store
                Task {
                    await targetStore.disconnect()
                }
            }
        } else if store.isConfigured {
            Button(tr("mac.menubar.reconnect")) {
                let targetStore = store
                Task {
                    await targetStore.connect()
                }
            }
        }

        Button(tr("mac.menubar.quit")) {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func configureMacNotifications(language: ShionLanguage) {
        // Guard against unsigned / unbundled test invocation where UNUserNotificationCenter requires a valid app bundle.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(ShionNotificationSupport.defaultNotificationCategories(language: language))
    }
}
#endif
