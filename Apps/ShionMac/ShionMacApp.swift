#if os(macOS)
import AppKit
import SwiftUI
import ShionKit
import ShionMacSystem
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
        let feed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.hasConfiguredFeedURL = !feed.isEmpty
        #if canImport(Sparkle)
        self.controller = SPUStandardUpdaterController(
            startingUpdater: !feed.isEmpty,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        #endif
    }

    func checkForUpdates() {
        #if canImport(Sparkle)
        if hasConfiguredFeedURL {
            controller.checkForUpdates(nil)
        }
        #endif
    }
}

@MainActor
final class ShionAppTerminationDelegate: NSObject, NSApplicationDelegate {
    static weak var sharedShion: Shion?
    static weak var sharedRecordingCoordinator: ShionRecordingCoordinator?

    weak var shion: Shion?
    weak var recordingCoordinator: ShionRecordingCoordinator?
    private var isTerminating = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let activeShion = shion ?? Self.sharedShion
        let activeCoordinator = recordingCoordinator ?? Self.sharedRecordingCoordinator
        guard let coordinator = activeCoordinator, coordinator.isRecording else {
            activeShion?.flush()
            return .terminateNow
        }
        guard !isTerminating else {
            return .terminateLater
        }
        isTerminating = true
        Task { @MainActor in
            await coordinator.stopForAppTermination()
            activeShion?.flush()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct ShionMacApp: App {
    @NSApplicationDelegateAdaptor(ShionAppTerminationDelegate.self) private var appDelegate
    private let deskStyle: RebornDeskStyle

    @State private var shion: Shion
    @State private var recordingCoordinator: ShionRecordingCoordinator
    @State private var recordingStatusBar: RecordingStatusBarController
    @State private var quickAskController: QuickAskPanelController
    @State private var globalHotKey: GlobalHotKeyController
    @State private var sparkleUpdater = ShionSparkleUpdaterBridge()
    @State private var newDiscussionTrigger = 0
    @State private var pairingOpenTrigger = 0
    @State private var menuGraceClock: Date = .now
    @State private var hasReachedOnlineInCurrentPairing: Bool

    @Environment(\.openWindow) private var openWindow

    init() {
        let info = ProcessInfo.processInfo
        if let lang = ShionLanguage.detectLaunchOverride(arguments: info.arguments, environment: info.environment) {
            ShionLocaleManager.shared.selectedLanguage = lang
        }
        self.deskStyle = RebornDeskStyle.detectLaunchOverride(
            arguments: info.arguments,
            environment: info.environment
        ) ?? .flatEditorialPaper

        let isSampleLaunch = info.arguments.contains("--shion-sample")
        let rootShion = Self.sample(info.arguments) ?? Shion.onThisMac()
        rootShion.start()

        let coordinator: ShionRecordingCoordinator
        if isSampleLaunch {
            let sampleFolder = FileManager.default.temporaryDirectory
                .appending(path: "shion-sample-recordings-\(UUID().uuidString)", directoryHint: .isDirectory)
            coordinator = ShionRecordingCoordinator(recordingsFolder: sampleFolder)
        } else {
            coordinator = ShionRecordingCoordinator()
        }

        let panelController = QuickAskPanelController(shion: rootShion)
        panelController.setRecordingCoordinator(coordinator)
        let statusBarController = RecordingStatusBarController(
            coordinator: coordinator,
            shion: rootShion
        )

        ShionAppTerminationDelegate.sharedShion = rootShion
        ShionAppTerminationDelegate.sharedRecordingCoordinator = coordinator

        if !isSampleLaunch {
            ThisMac.onSelection { taken in
                panelController.receiveExternalCapture(taken)
            }
            Task { @MainActor in
                await coordinator.recoverUnfinished()
            }
        }
        _shion = State(initialValue: rootShion)
        _hasReachedOnlineInCurrentPairing = State(initialValue: rootShion.link == .online)
        _recordingCoordinator = State(initialValue: coordinator)
        _recordingStatusBar = State(initialValue: statusBarController)
        _quickAskController = State(initialValue: panelController)
        _globalHotKey = State(initialValue: GlobalHotKeyController {
            panelController.togglePanel()
        })
    }

    /// `--shion-sample 文件`：拿协议里的样例当内容，不连服务端，也不碰钥匙串。给真窗口截图用。
    private static func sample(_ arguments: [String]) -> Shion? {
        guard let i = arguments.firstIndex(of: "--shion-sample"), arguments.indices.contains(i + 1),
              let text = try? String(contentsOfFile: arguments[i + 1], encoding: .utf8) else { return nil }
        return try? Shion.replay(text, address: URL(string: "https://shion.example"))
    }

    private var lang: ShionLanguage {
        ShionLocaleManager.shared.resolvedLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private var effectiveHasConnectedOnce: Bool {
        hasReachedOnlineInCurrentPairing || shion.link == .online
    }

    private var effectiveMenuLink: LinkState {
        let _ = menuGraceClock
        return shion.link.effectiveState(at: .now, hasConnectedOnce: effectiveHasConnectedOnce)
    }

    private var menuBarSymbolName: String {
        let effectiveLink = effectiveMenuLink
        switch effectiveLink {
        case .online:
            return "sparkles"
        case .connecting:
            return "bolt.horizontal.circle"
        case .offline, .needsUpdate:
            return "exclamationmark.circle"
        case .unpaired:
            return "sparkles"
        }
    }

    var body: some Scene {
        Window(Text(tr("mac.window_title")), id: "workspace") {
            let opener = openWindow
            ShionRootWorkspaceView(
                shion: shion,
                deskStyle: deskStyle,
                newDiscussionTrigger: newDiscussionTrigger,
                settingsOpenTrigger: pairingOpenTrigger,
                onQuickAsk: { quickAskController.togglePanel() }
            ) {
                MacIntegrationsSettingsSection(hotKey: globalHotKey, sparkle: sparkleUpdater)
            }
            .environment(\.shionQuickAskShortcutConflict, globalHotKey.conflict != nil)
            .environment(\.shionRecordingCoordinator, recordingCoordinator)
            .frame(minWidth: 780, minHeight: 540)
            .onChange(of: ShionLocaleManager.shared.resolvedLanguage) { _, _ in
                quickAskController.refreshPanelLocalization()
            }
            .onChange(of: shion.serverAddress) { _, _ in
                hasReachedOnlineInCurrentPairing = (shion.link == .online)
            }
            .task {
                appDelegate.shion = shion
                appDelegate.recordingCoordinator = recordingCoordinator
                let openWorkspaceAction: @MainActor () -> Void = {
                    opener(id: "workspace")
                    NSApp.activate(ignoringOtherApps: true)
                }
                quickAskController.setOpenWorkspaceHandler(openWorkspaceAction)
                recordingStatusBar.setOpenWorkspaceHandler(openWorkspaceAction)
                quickAskController.setRequestPairingHandler {
                    opener(id: "workspace")
                    pairingOpenTrigger &+= 1
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            .task(id: shion.link) {
                switch shion.link {
                case .online:
                    hasReachedOnlineInCurrentPairing = true
                case .unpaired, .connecting:
                    hasReachedOnlineInCurrentPairing = false
                case .offline, .needsUpdate:
                    break
                }
                menuGraceClock = .now
                if let wait = shion.link.remainingOfflineGrace(at: .now) {
                    try? await Task.sleep(for: .seconds(wait + 0.05))
                    if !Task.isCancelled { menuGraceClock = .now }
                }
            }
        }
        .defaultSize(width: 1080, height: 735)
        .windowStyle(.hiddenTitleBar)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {
                Button(tr("mac.cmd.new_discussion")) {
                    openWindow(id: "workspace")
                    newDiscussionTrigger &+= 1
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu(Text(tr("workspace.app_name"))) {
                Button("\(tr("mac.cmd.toggle_quickask")) (⌥Space)") {
                    quickAskController.togglePanel()
                }
                .keyboardShortcut(.space, modifiers: .option)

                if recordingCoordinator.isRecording {
                    Button(
                        ShionL10n.format(
                            "desk.record.menu_active",
                            ShionRecordingCoordinator.formatElapsedSeconds(recordingCoordinator.recorder.seconds),
                            language: lang
                        )
                    ) {
                        openWindow(id: "workspace")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                } else {
                    Button(tr("desk.record.menu_start")) {
                        if !recordingCoordinator.hasAcknowledgedConsent {
                            openWindow(id: "workspace")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                        recordingCoordinator.requestStartRecording()
                    }
                }

                if sparkleUpdater.hasConfiguredFeedURL {
                    Button(tr("mac.menubar.check_updates")) {
                        sparkleUpdater.checkForUpdates()
                    }
                }
            }
        }

        MenuBarExtra {
            macMenuBarContent
        } label: {
            HStack(spacing: 4) {
                Image(systemName: menuBarSymbolName)
                if shion.pendingActionCount > 0 {
                    Text("\(shion.pendingActionCount)")
                        .monospacedDigit()
                }
            }
        }

        Settings {
            PairingSettingsView(shion: shion, initiallyConnectedOnce: effectiveHasConnectedOnce) {
                MacIntegrationsSettingsSection(hotKey: globalHotKey, sparkle: sparkleUpdater)
            }
            .environment(\.shionLanguage, lang.resolved())
            .environment(\.locale, lang.resolved().locale)
            .frame(minWidth: 520, minHeight: 500)
        }
    }

    @ViewBuilder
    private var macMenuBarContent: some View {
        let opener = openWindow
        let effectiveLink = effectiveMenuLink
        Text(ShionL10n.format("mac.menubar.status_header", effectiveLink.shortTitle(in: lang), language: lang))
        if shion.pendingActionCount > 0 {
            Text(ShionL10n.format("mac.menubar.pending_actions", shion.pendingActionCount, language: lang))
        }
        Divider()
        Button(tr("mac.menubar.quick_ask")) {
            quickAskController.setOpenWorkspaceHandler {
                opener(id: "workspace")
                NSApp.activate(ignoringOtherApps: true)
            }
            quickAskController.setRequestPairingHandler {
                opener(id: "workspace")
                pairingOpenTrigger &+= 1
                NSApp.activate(ignoringOtherApps: true)
            }
            quickAskController.togglePanel()
        }
        Button(tr("mac.menubar.open_workspace")) {
            opener(id: "workspace")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button(tr("mac.menubar.new_discussion")) {
            opener(id: "workspace")
            newDiscussionTrigger &+= 1
            NSApp.activate(ignoringOtherApps: true)
        }
        if recordingCoordinator.isRecording {
            Button(
                ShionL10n.format(
                    "desk.record.menu_active",
                    ShionRecordingCoordinator.formatElapsedSeconds(recordingCoordinator.recorder.seconds),
                    language: lang
                )
            ) {
                opener(id: "workspace")
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            Button(tr("desk.record.menu_start")) {
                if !recordingCoordinator.hasAcknowledgedConsent {
                    opener(id: "workspace")
                    NSApp.activate(ignoringOtherApps: true)
                }
                recordingCoordinator.requestStartRecording()
            }
        }
        Divider()
        Button(tr("mac.menubar.pairing_settings")) {
            opener(id: "workspace")
            pairingOpenTrigger &+= 1
            NSApp.activate(ignoringOtherApps: true)
        }
        if shion.serverAddress != nil && effectiveLink != .online {
            Button(tr("mac.menubar.reconnect")) {
                shion.reconnect()
            }
        }
        Menu(tr("language.section_title")) {
            ForEach(ShionLanguage.allCases) { option in
                Button {
                    ShionLocaleManager.shared.selectedLanguage = option
                } label: {
                    Label(
                        option.displayName(in: lang),
                        systemImage: ShionLocaleManager.shared.selectedLanguage == option ? "checkmark" : "globe"
                    )
                }
            }
        }
        if sparkleUpdater.hasConfiguredFeedURL {
            Button(tr("mac.menubar.check_updates")) {
                sparkleUpdater.checkForUpdates()
            }
        }
        Divider()
        Button(tr("mac.menubar.quit")) {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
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
                    get: {
                        hotKey.isEnabled
                            ? KeyboardShortcuts.Shortcut(
                                carbonKeyCode: hotKey.carbonKeyCode,
                                carbonModifiers: hotKey.carbonModifiers
                            )
                            : nil
                    },
                    set: {
                        hotKey.updateShortcut(
                            carbonKeyCode: $0?.carbonKeyCode,
                            carbonModifiers: $0?.carbonModifiers
                        )
                    }
                )
            )
            #endif

            if let conflict = hotKey.conflict {
                let message: String = {
                    switch conflict {
                    case .alreadyClaimed:
                        return ShionL10n.string("mac.settings.hotkey_already_claimed", language: lang)
                    case .osStatus(let code):
                        return ShionL10n.format("mac.settings.hotkey_conflict", code, language: lang)
                    }
                }()
                Label(
                    message,
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            } else if hotKey.isRegistered {
                Label(
                    ShionL10n.string("mac.settings.hotkey_ready", language: lang),
                    systemImage: "checkmark.seal.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack {
                Button {
                    sparkle.checkForUpdates()
                } label: {
                    Label(
                        ShionL10n.string("mac.settings.sparkle_check", language: lang),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(!sparkle.hasConfiguredFeedURL)

                if !sparkle.hasConfiguredFeedURL {
                    Text(ShionL10n.string("mac.settings.sparkle_unconfigured", language: lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
#endif
