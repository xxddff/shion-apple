#if os(iOS)
import UIKit
import SwiftUI
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit
import ShionUI

/// Stateless lock-screen APNs notification action router using shared App Group Keychain & `ShionRESTClient`.
final class ShionIOSNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = ShionIOSNotificationCenterDelegate()

    private struct UncheckedCompletionBox: @unchecked Sendable {
        let invoke: () -> Void
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionIdentifier = response.actionIdentifier
        let userText = (response as? UNTextInputNotificationResponse)?.userText

        guard let apnsPayload = try? ShionNotificationSupport.decodePayload(
            from: response.notification.request.content.userInfo
        ),
        let resolvePayload = ShionNotificationSupport.buildResolvePayload(
            for: actionIdentifier,
            payload: apnsPayload,
            userText: userText
        ) else {
            completionHandler()
            return
        }

        let completionBox = UncheckedCompletionBox(invoke: completionHandler)
        let keychain = ShionKeychainStore(accessGroup: ShionEndpointConfig.defaultAppGroupIdentifier)

        Task {
            defer { completionBox.invoke() }
            guard let config = try? keychain.loadEndpointConfig() else { return }
            let restClient = ShionRESTClient(config: config)
            _ = try? await restClient.resolveCard(resolvePayload)
        }
    }
}

/// UIKit application delegate handling APNs registration and lock-screen notification category wiring.
@MainActor
final class ShionIOSAppDelegate: NSObject, UIApplicationDelegate {
    weak var store: ShionStore?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let processInfo = ProcessInfo.processInfo
        if let launchLang = ShionLanguage.detectLaunchOverride(
            arguments: processInfo.arguments,
            environment: processInfo.environment
        ) {
            ShionLocaleManager.shared.selectedLanguage = launchLang
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = ShionIOSNotificationCenterDelegate.shared
        center.setNotificationCategories(
            ShionNotificationSupport.defaultNotificationCategories(
                language: ShionLocaleManager.shared.resolvedLanguage
            )
        )
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        let environment: ClientHelloPayloadApnsEnvironment
        #if DEBUG
        environment = .development
        #else
        environment = .production
        #endif

        Task { @MainActor [weak self] in
            await self?.store?.registerApnsDeviceToken(hexToken, environment: environment)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        // Unsigned Simulator builds do not issue live APNs tokens; fail gracefully without interrupting UI.
    }
}

@main
struct ShionIOSApp: App {
    @UIApplicationDelegateAdaptor(ShionIOSAppDelegate.self) private var appDelegate
    @State private var store: ShionStore
    private let isDemoPreviewMode: Bool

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
        self.isDemoPreviewMode = demoMode
        let activeLang = ShionLocaleManager.shared.resolvedLanguage
        let keychain = ShionKeychainStore(accessGroup: ShionEndpointConfig.defaultAppGroupIdentifier)
        let initialStore = demoMode
            ? ShionStore.previewStore(language: activeLang)
            : ShionStore(keychainStore: keychain)
        if !demoMode {
            initialStore.requiresLiveConnection = true
        }
        _store = State(initialValue: initialStore)
    }

    var body: some Scene {
        WindowGroup {
            ShionRootWorkspaceView(store: store, initialSection: store.activeWorkspaceSection)
                .onChange(of: ShionLocaleManager.shared.resolvedLanguage) { _, newLang in
                    UNUserNotificationCenter.current().setNotificationCategories(
                        ShionNotificationSupport.defaultNotificationCategories(language: newLang)
                    )
                }
                .task {
                    appDelegate.store = store
                    guard !isDemoPreviewMode else { return }
                    await requestPushAuthorizationIfAvailable()
                    if store.isConfigured && store.connectionState == .disconnected {
                        await store.connect()
                    }
                }
        }
    }

    @MainActor
    private func requestPushAuthorizationIfAvailable() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        if granted {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }
}
#endif
