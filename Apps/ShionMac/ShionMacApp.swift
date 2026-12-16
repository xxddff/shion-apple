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
        let keychain = ShionKeychainStore()
        let sharedStore = ShionStore(keychainStore: keychain)
        _store = State(initialValue: sharedStore)
        _quickAskController = State(
            initialValue: QuickAskPanelController(store: sharedStore) { threadId in
                sharedStore.selectedThreadId = threadId
                NSApp.activate(ignoringOtherApps: true)
            }
        )
    }

    var body: some Scene {
        WindowGroup("Shion", id: "workspace") {
            ShionRootWorkspaceView(store: store)
                .frame(minWidth: 920, minHeight: 600)
                .task {
                    configureMacNotifications()
                    if store.isConfigured && store.connectionState == .disconnected {
                        await store.connect()
                    }
                }
        }
        .commands {
            CommandMenu("Shion") {
                Button("Toggle Quick Ask Panel") {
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
                .frame(minWidth: 520, minHeight: 460)
        }
    }

    @ViewBuilder
    private var macMenuBarContent: some View {
        Text("Shion · \(store.presence.displayTitle)")

        if let statusLine = store.presenceStatusLine, !statusLine.isEmpty {
            Text(statusLine)
        }

        Divider()

        Button("Quick Ask Floating Panel (⌥Space)") {
            quickAskController.togglePanel()
        }

        Button("Open Shion Workspace") {
            openWindow(id: "workspace")
            NSApp.activate(ignoringOtherApps: true)
        }

        if !store.pendingCards.isEmpty {
            Divider()
            Text("Pending Cards (\(store.pendingCardCount))")
            ForEach(Array(store.pendingCards.prefix(4)), id: \.cardId) { card in
                Button("\(card.kind.displayTitle): \(card.title)") {
                    openWindow(id: "workspace")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }

        if !store.undoableAudits.isEmpty {
            Divider()
            if let latestAudit = store.undoableAudits.first {
                Button("Undo: \(latestAudit.summary)") {
                    let targetStore = store
                    Task {
                        try? await targetStore.undoAudit(latestAudit)
                    }
                }
            }
        }

        Divider()

        if store.connectionState == .connected {
            Button("Disconnect Server") {
                let targetStore = store
                Task {
                    await targetStore.disconnect()
                }
            }
        } else if store.isConfigured {
            Button("Reconnect Server") {
                let targetStore = store
                Task {
                    await targetStore.connect()
                }
            }
        }

        Button("Quit Shion") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func configureMacNotifications() {
        // Guard against unsigned / unbundled test invocation where UNUserNotificationCenter requires a valid app bundle.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(ShionNotificationSupport.defaultNotificationCategories())
    }
}
#endif
