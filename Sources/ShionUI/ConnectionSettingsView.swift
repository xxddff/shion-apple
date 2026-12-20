import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Multiplatform connection, Zero-Trust Cloudflare Access Service Token, live UI Language, and optional Mac preferences form.
public struct ConnectionSettingsView<ExtraSection: View>: View {
    public let store: ShionStore
    public let localeManager: ShionLocaleManager
    public var onDismiss: (@MainActor @Sendable () -> Void)?
    private let extraSection: ExtraSection

    @Environment(\.shionLanguageOverride) private var languageOverride
    @State private var serverURLString = ""
    @State private var cfAccessClientId = ""
    @State private var cfAccessClientSecret = ""
    @State private var deviceBearerToken = ""
    @State private var statusBannerMessage: String?
    @State private var isErrorBanner = false
    @State private var isBusy = false

    @MainActor
    public init(store: ShionStore, localeManager: ShionLocaleManager = .shared, onDismiss: (@MainActor @Sendable () -> Void)? = nil, @ViewBuilder extraSection: () -> ExtraSection) {
        self.store = store; self.localeManager = localeManager; self.onDismiss = onDismiss; self.extraSection = extraSection()
    }

    @MainActor
    public init(store: ShionStore, localeManager: ShionLocaleManager = .shared, onDismiss: (@MainActor @Sendable () -> Void)? = nil) where ExtraSection == EmptyView {
        self.init(store: store, localeManager: localeManager, onDismiss: onDismiss) { EmptyView() }
    }

    private var lang: ShionLanguage { (languageOverride ?? localeManager.resolvedLanguage).resolved() }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    public var body: some View {
        @Bindable var bindableLocale = localeManager
        let activeLang = lang
        let systemName = ShionLanguage.system.resolved().displayName(in: activeLang)

        Form {
            Section {
                Picker(tr("language.picker_label"), selection: $bindableLocale.selectedLanguage) {
                    Text(ShionL10n.format("language.follow_system_resolved", systemName, language: activeLang)).tag(ShionLanguage.system)
                    Text(ShionLanguage.zhHans.displayName(in: activeLang)).tag(ShionLanguage.zhHans)
                    Text(ShionLanguage.ja.displayName(in: activeLang)).tag(ShionLanguage.ja)
                    Text(ShionLanguage.en.displayName(in: activeLang)).tag(ShionLanguage.en)
                }
            } header: { Text(tr("language.section_title")) } footer: { Text(tr("language.section_footer")) }

            extraSection

            Section(tr("settings.live_transport_header")) {
                HStack(spacing: 10) {
                    Circle().fill(indicatorColor).frame(width: 9, height: 9)
                    Text(store.connectionState.displayTitle(in: activeLang, isConfigured: store.isConfigured)).font(.headline)
                    Spacer()
                    if let cursor = store.lastEventCursor, !cursor.isEmpty {
                        Text(ShionL10n.format("settings.cursor", cursor, language: activeLang)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                TextField("https://shion.example.com", text: $serverURLString).shionTechnicalFieldStyle()
                    .accessibilityIdentifier("shion.settings.address")
                if let previewConfig = validatedConfig() {
                    LabeledContent(tr("settings.ws_endpoint")) {
                        Text(previewConfig.webSocketURL().absoluteString).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } header: { Text(tr("settings.server_header")) } footer: { Text(tr("settings.server_footer")) }

            Section {
                TextField("CF-Access-Client-Id", text: $cfAccessClientId).shionTechnicalFieldStyle()
                SecureField("CF-Access-Client-Secret", text: $cfAccessClientSecret).shionTechnicalFieldStyle()
            } header: { Text(tr("settings.cf_header")) } footer: {
                Text(ShionL10n.format("settings.cf_footer", ShionEndpointConfig.defaultAppGroupIdentifier, language: activeLang))
            }

            Section {
                SecureField(tr("settings.bearer_placeholder"), text: $deviceBearerToken).shionTechnicalFieldStyle()
            } header: { Text(tr("settings.bearer_header")) } footer: { Text(tr("settings.bearer_footer")) }

            if let statusBannerMessage {
                Section {
                    Label(statusBannerMessage, systemImage: isErrorBanner ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(isErrorBanner ? .red : .green).font(.subheadline)
                }
            }

            Section {
                HStack(spacing: 10) {
                    Button { saveAndConnect() } label: { Label(tr("settings.save_and_connect"), systemImage: "bolt.horizontal.circle.fill") }
                        .buttonStyle(.borderedProminent).disabled(isBusy || validatedConfig() == nil)
                    Button(tr("settings.save_only")) { saveOnly() }.buttonStyle(.bordered).disabled(isBusy || validatedConfig() == nil)
                    if store.connectionState != .disconnected {
                        Button(tr("settings.disconnect")) {
                            Task { isBusy = true; await store.disconnect(); isBusy = false; showFeedback(tr("settings.feedback.disconnected"), isError: false) }
                        }.buttonStyle(.bordered)
                    }
                    Spacer()
                    if store.isConfigured {
                        Button(role: .destructive) { clearCredentials() } label: { Label(tr("settings.clear_keychain"), systemImage: "trash") }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(tr("settings.nav_title"))
        .environment(\.shionLanguage, activeLang)
        .environment(\.locale, activeLang.locale)
        .toolbar {
            if let onDismiss {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("settings.done")) { onDismiss() }.accessibilityIdentifier("shion.settings.done")
                }
            }
        }
        .onAppear { populateFields() }
    }

    private var indicatorColor: Color {
        switch store.connectionState { case .connected: .green; case .connecting, .reconnecting: .orange; case .disconnected: .secondary }
    }

    private func populateFields() {
        guard let existing = store.endpointConfig ?? (try? store.loadSavedConfiguration()) else { return }
        serverURLString = existing.baseURL.absoluteString
        cfAccessClientId = existing.cfAccessClientId ?? ""
        cfAccessClientSecret = existing.cfAccessClientSecret ?? ""
        deviceBearerToken = existing.deviceBearerToken ?? ""
    }

    private func validatedConfig() -> ShionEndpointConfig? {
        let trimmed = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        let id = cfAccessClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let sec = cfAccessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let tok = deviceBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return ShionEndpointConfig(baseURL: url, cfAccessClientId: id.isEmpty ? nil : id, cfAccessClientSecret: sec.isEmpty ? nil : sec, deviceBearerToken: tok.isEmpty ? nil : tok)
    }

    private func saveOnly() {
        guard let cfg = validatedConfig() else { showFeedback(tr("settings.feedback.invalid_url"), isError: true); return }
        do { try store.saveConfiguration(cfg); showFeedback(tr("settings.feedback.saved_only"), isError: false) }
        catch { showFeedback(error.localizedDescription, isError: true) }
    }

    private func saveAndConnect() {
        guard let cfg = validatedConfig() else { showFeedback(tr("settings.feedback.invalid_url"), isError: true); return }
        isBusy = true
        Task {
            do { try store.saveConfiguration(cfg); await store.configureAndConnect(cfg, persistToKeychain: false); isBusy = false; showFeedback(tr("settings.feedback.saved_connected"), isError: false) }
            catch { isBusy = false; showFeedback(error.localizedDescription, isError: true) }
        }
    }

    private func clearCredentials() {
        isBusy = true
        Task {
            do {
                try await store.clearConfiguration()
                serverURLString = ""; cfAccessClientId = ""; cfAccessClientSecret = ""; deviceBearerToken = ""
                isBusy = false; showFeedback(tr("settings.feedback.cleared"), isError: false)
            } catch { isBusy = false; showFeedback(error.localizedDescription, isError: true) }
        }
    }

    private func showFeedback(_ msg: String, isError: Bool) { statusBannerMessage = msg; isErrorBanner = isError }
}
