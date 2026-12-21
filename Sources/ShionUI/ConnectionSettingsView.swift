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
            if store.isDemoPreview {
                Section { Label(tr("demo.offline"), systemImage: "play.rectangle") }
            } else if !store.isConfigured {
                Section {
                    Label(tr("settings.setup_intro"), systemImage: "link")
                        .foregroundStyle(.secondary)
                }
            }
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
                        .accessibilityIdentifier("shion.settings.transport." + store.clientPlatform.rawValue)
                    Spacer()
                    if let cursor = store.lastEventCursor, !cursor.isEmpty {
                        Text(ShionL10n.format("settings.cursor", cursor, language: activeLang)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                // The section already names the field. A Form can show the title
                // as a separate label even after an address has been entered.
                TextField(text: $serverURLString, prompt: Text(verbatim: tr("settings.server_prompt"))) {
                    Text(verbatim: tr("settings.server_header"))
                }
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .shionTechnicalFieldStyle()
                .accessibilityIdentifier("shion.settings.address")
                if !serverURLString.isEmpty, ShionEndpointConfig.serverURL(serverURLString) == nil {
                    Text(tr("settings.feedback.invalid_url")).font(.caption).foregroundStyle(.red)
                        .accessibilityIdentifier("shion.settings.invalid")
                } else if let previewConfig = validatedConfig() {
                    let endpoint = previewConfig.webSocketURL().absoluteString
                    LabeledContent(tr("settings.ws_endpoint")) {
                        Text(verbatim: endpoint)
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(verbatim: tr("settings.ws_endpoint")))
                    .accessibilityValue(Text(verbatim: endpoint))
                    .accessibilityIdentifier("shion.settings.websocket")
                }
            } header: { Text(tr("settings.server_header")) } footer: { Text(verbatim: tr("settings.server_footer")) }

            Section {
                TextField("CF-Access-Client-Id", text: $cfAccessClientId).shionTechnicalFieldStyle()
                SecureField("CF-Access-Client-Secret", text: $cfAccessClientSecret).shionTechnicalFieldStyle()
                if incompletePair { Text(tr("settings.incomplete_pair")).font(.caption).foregroundStyle(.red) }
            } header: { Text(tr("settings.cf_header")) } footer: {
                #if os(macOS)
                Text(tr("settings.mac_cf_footer"))
                #else
                Text(ShionL10n.format("settings.cf_footer", ShionEndpointConfig.defaultAppGroupIdentifier, language: activeLang))
                #endif
            }

            Section {
                SecureField(tr("settings.bearer_placeholder"), text: $deviceBearerToken).shionTechnicalFieldStyle()
                    .accessibilityIdentifier("shion.settings.token")
            } header: { Text(tr("settings.bearer_header")) } footer: { Text(tr("settings.bearer_footer")) }

            if let statusBannerMessage {
                Section {
                    Label(statusBannerMessage, systemImage: isErrorBanner ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(isErrorBanner ? .red : .green).font(.subheadline)
                        .accessibilityIdentifier(isErrorBanner ? "shion.settings.failure" : "shion.settings.success")
                }
            }

            Section {
                Button { saveAndConnect() } label: { Label(tr("settings.save_and_connect"), systemImage: "bolt.horizontal.circle.fill") }
                    .buttonStyle(.borderedProminent).disabled(validatedConfig() == nil)
                    .accessibilityIdentifier("shion.settings.connect")
                Button(tr("settings.save_only")) { saveOnly() }.disabled(validatedConfig() == nil)
                if store.connectionState != .disconnected {
                    Button(tr("settings.disconnect")) {
                        Task { isBusy = true; await store.disconnect(); isBusy = false; showFeedback(tr("settings.feedback.disconnected"), isError: false) }
                    }
                }
                if store.isConfigured {
                    Button(role: .destructive) { clearCredentials() } label: { Label(tr("settings.clear_keychain"), systemImage: "trash") }
                }
            }.disabled(isBusy || store.isDemoPreview)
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

    private var incompletePair: Bool {
        cfAccessClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty !=
            cfAccessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func validatedConfig() -> ShionEndpointConfig? {
        guard let url = ShionEndpointConfig.serverURL(serverURLString), !incompletePair else { return nil }
        let id = cfAccessClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let sec = cfAccessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let tok = deviceBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return ShionEndpointConfig(baseURL: url, cfAccessClientId: id.isEmpty ? nil : id, cfAccessClientSecret: sec.isEmpty ? nil : sec, deviceBearerToken: tok.isEmpty ? nil : tok)
    }

    private func saveOnly() {
        guard let cfg = validatedConfig() else { showFeedback(tr("settings.feedback.invalid_url"), isError: true); return }
        isBusy = true
        Task {
            defer { isBusy = false }
            await store.disconnect()
            do { try store.saveConfiguration(cfg); showFeedback(tr("settings.feedback.saved_only"), isError: false) }
            catch { showFeedback(error.localizedDescription, isError: true) }
        }
    }

    private func saveAndConnect() {
        guard let cfg = validatedConfig() else { showFeedback(tr("settings.feedback.invalid_url"), isError: true); return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await store.verifyAndConnect(cfg)
                showFeedback(tr("settings.feedback.saved_connected"), isError: false)
            } catch ShionRESTError.httpStatus(let status, _) {
                let key = status == 401 ? "settings.device_rejected" :
                    (status == 403 || (300..<400).contains(status) ? "settings.access_rejected" : "settings.connect_failed")
                showFeedback(tr(key) + " (HTTP \(status))", isError: true)
            } catch {
                showFeedback(tr("settings.connect_failed") + " " + error.localizedDescription, isError: true)
            }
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
