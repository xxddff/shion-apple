#if os(iOS)
import UIKit
import SwiftUI
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit
import ShionUI

final class ShionIOSNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = ShionIOSNotificationCenterDelegate()
    private struct CompletionBox: @unchecked Sendable { let run: () -> Void }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let userText = (response as? UNTextInputNotificationResponse)?.userText
        guard let apns = try? ShionNotificationSupport.decodePayload(from: response.notification.request.content.userInfo),
              let resolve = ShionNotificationSupport.buildResolvePayload(for: response.actionIdentifier, payload: apns, userText: userText) else {
            completionHandler(); return
        }
        let box = CompletionBox(run: completionHandler)
        let keychain = ShionKeychainStore()
        Task {
            defer { box.run() }
            guard let config = try? keychain.loadEndpointConfig() else { return }
            _ = try? await ShionRESTClient(config: config).resolveCard(resolve)
        }
    }
}

@MainActor
final class ShionIOSAppDelegate: NSObject, UIApplicationDelegate {
    weak var store: ShionStore?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let info = ProcessInfo.processInfo
        if let lang = ShionLanguage.detectLaunchOverride(arguments: info.arguments, environment: info.environment) {
            ShionLocaleManager.shared.selectedLanguage = lang
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = ShionIOSNotificationCenterDelegate.shared
        center.setNotificationCategories(ShionNotificationSupport.defaultNotificationCategories(language: ShionLocaleManager.shared.resolvedLanguage))
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        let env: ClientHelloPayloadApnsEnvironment = .development
        #else
        let env: ClientHelloPayloadApnsEnvironment = .production
        #endif
        Task { @MainActor [weak self] in await self?.store?.registerApnsDeviceToken(hex, environment: env) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
}

@main
struct ShionIOSApp: App {
    @UIApplicationDelegateAdaptor(ShionIOSAppDelegate.self) private var appDelegate
    @State private var store: ShionStore
    private let isDemoPreviewMode: Bool

    init() {
        let info = ProcessInfo.processInfo
        if let lang = ShionLanguage.detectLaunchOverride(arguments: info.arguments, environment: info.environment) {
            ShionLocaleManager.shared.selectedLanguage = lang
        }
        let interactive = info.arguments.contains("--shion-openui-preview")
        let demo = interactive || info.arguments.contains("--shion-demo-preview") || info.environment["SHION_DEMO_PREVIEW"] == "1"
        self.isDemoPreviewMode = demo
        let initialStore = demo ? ShionStore.previewStore(language: ShionLocaleManager.shared.resolvedLanguage, interactive: interactive) : ShionStore(keychainStore: ShionKeychainStore())
        if !demo { initialStore.requiresLiveConnection = true }
        _store = State(initialValue: initialStore)
    }

    var body: some Scene {
        WindowGroup {
            ShionRootWorkspaceView(store: store, initialSection: store.activeWorkspaceSection)
                .onChange(of: ShionLocaleManager.shared.resolvedLanguage) { _, newLang in
                    UNUserNotificationCenter.current().setNotificationCategories(ShionNotificationSupport.defaultNotificationCategories(language: newLang))
                }
                .task {
                    appDelegate.store = store
                    guard !isDemoPreviewMode else { return }
                    if store.isConfigured && store.connectionState == .disconnected { await store.connect() }
                }
                .task(id: store.connectionState) {
                    #if !targetEnvironment(simulator)
                    guard !isDemoPreviewMode, store.connectionState == .connected else { return }
                    if (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) == true {
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                    #endif
                }
        }
    }
}
#endif
