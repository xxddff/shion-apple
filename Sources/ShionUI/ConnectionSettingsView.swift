import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Multiplatform connection, Cloudflare Access Service Token, and live UI Language settings form.
public struct ConnectionSettingsView: View {
    public let store: ShionStore
    public let localeManager: ShionLocaleManager
    public var onDismiss: (@MainActor @Sendable () -> Void)?

    @Environment(\.shionLanguageOverride) private var languageOverride

    @State private var serverURLString: String = ""
    @State private var cfAccessClientId: String = ""
    @State private var cfAccessClientSecret: String = ""
    @State private var deviceBearerToken: String = ""
    @State private var statusBannerMessage: String?
    @State private var isErrorBanner: Bool = false
    @State private var isBusy: Bool = false

    @MainActor
    public init(
        store: ShionStore,
        localeManager: ShionLocaleManager = .shared,
        onDismiss: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.store = store
        self.localeManager = localeManager
        self.onDismiss = onDismiss
    }

    private var lang: ShionLanguage {
        (languageOverride ?? localeManager.resolvedLanguage).resolved()
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ args: CustomStringConvertible...) -> String {
        var output = ShionL10n.string(key, language: lang)
        for (idx, arg) in args.enumerated() {
            output = output.replacingOccurrences(of: "{\(idx)}", with: arg.description)
        }
        return output
    }

    public var body: some View {
        @Bindable var bindableLocale = localeManager
        let activeLang = lang
        let systemResolvedName = ShionLanguage.resolveSystemLanguage().displayName(in: activeLang)

        Form {
            Section {
                Picker(tr("language.picker_label"), selection: $bindableLocale.selectedLanguage) {
                    Text(trf("language.follow_system_resolved", systemResolvedName))
                        .tag(ShionLanguage.system)
                    Text(ShionLanguage.zhHans.displayName(in: activeLang))
                        .tag(ShionLanguage.zhHans)
                    Text(ShionLanguage.ja.displayName(in: activeLang))
                        .tag(ShionLanguage.ja)
                    Text(ShionLanguage.en.displayName(in: activeLang))
                        .tag(ShionLanguage.en)
                }
            } header: {
                Text(tr("language.section_title"))
            } footer: {
                Text(tr("language.section_footer"))
            }

            Section {
                HStack(spacing: 10) {
                    Circle()
                        .fill(connectionIndicatorColor)
                        .frame(width: 10, height: 10)
                    Text(connectionStateLabel)
                        .font(.headline)
                    Spacer()
                    if let cursor = store.lastEventCursor, !cursor.isEmpty {
                        Text(trf("settings.cursor", cursor))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if store.connectionState == .connected || store.connectionState == .reconnecting {
                    HStack(spacing: 8) {
                        Image(systemName: store.presence.symbolName)
                            .foregroundStyle(store.presence.statusColor)
                        Text(trf("settings.presence", store.presence.displayTitle(in: activeLang)))
                            .font(.subheadline)
                        if let line = store.presenceStatusLine, !line.isEmpty {
                            Text("· \(line)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(tr("settings.live_transport_header"))
            }

            Section {
                TextField("https://shion.example.com", text: $serverURLString)
                    .shionTechnicalFieldStyle()

                if let previewConfig = buildValidatedConfig() {
                    LabeledContent(tr("settings.ws_endpoint")) {
                        Text(previewConfig.webSocketURL().absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            } header: {
                Text(tr("settings.server_header"))
            } footer: {
                Text(tr("settings.server_footer"))
            }

            Section {
                TextField("CF-Access-Client-Id", text: $cfAccessClientId)
                    .shionTechnicalFieldStyle()
                SecureField("CF-Access-Client-Secret", text: $cfAccessClientSecret)
                    .shionTechnicalFieldStyle()
            } header: {
                Text(tr("settings.cf_header"))
            } footer: {
                Text(trf("settings.cf_footer", ShionEndpointConfig.defaultAppGroupIdentifier))
            }

            Section {
                SecureField(tr("settings.bearer_placeholder"), text: $deviceBearerToken)
                    .shionTechnicalFieldStyle()
            } header: {
                Text(tr("settings.bearer_header"))
            } footer: {
                Text(tr("settings.bearer_footer"))
            }

            if let statusBannerMessage {
                Section {
                    Label(
                        statusBannerMessage,
                        systemImage: isErrorBanner ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .foregroundStyle(isErrorBanner ? Color.red : Color.green)
                    .font(.subheadline)
                }
            }

            Section {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        actionButtonsContent
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        actionButtonsContent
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
                    Button(tr("settings.done")) {
                        onDismiss()
                    }
                }
            }
        }
        .onAppear {
            populateFieldsFromStore()
        }
        .onChange(of: store.endpointConfig) { _, _ in
            populateFieldsFromStore()
        }
    }

    @ViewBuilder
    private var actionButtonsContent: some View {
        Button {
            saveAndConnect()
        } label: {
            Label(tr("settings.save_and_connect"), systemImage: "bolt.horizontal.circle.fill")
        }
        .buttonStyle(.borderedProminent)
        .disabled(isBusy || buildValidatedConfig() == nil)

        Button {
            saveOnly()
        } label: {
            Text(tr("settings.save_only"))
        }
        .buttonStyle(.bordered)
        .disabled(isBusy || buildValidatedConfig() == nil)

        if store.connectionState != .disconnected {
            Button {
                Task {
                    isBusy = true
                    await store.disconnect()
                    isBusy = false
                    showFeedback(tr("settings.feedback.disconnected"), isError: false)
                }
            } label: {
                Text(tr("settings.disconnect"))
            }
            .buttonStyle(.bordered)
            .disabled(isBusy)
        }

        Spacer(minLength: 4)

        if store.isConfigured {
            Button(role: .destructive) {
                clearStoredCredentials()
            } label: {
                Label(tr("settings.clear_keychain"), systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .disabled(isBusy)
        }
    }

    // MARK: - Helpers

    private var connectionStateLabel: String {
        store.connectionState.displayTitle(in: lang, isConfigured: store.isConfigured)
    }

    private var connectionIndicatorColor: Color {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .disconnected: return .secondary
        }
    }

    private func populateFieldsFromStore() {
        let existing = store.endpointConfig ?? (try? store.loadSavedConfiguration())
        guard let existing else { return }
        serverURLString = existing.baseURL.absoluteString
        cfAccessClientId = existing.cfAccessClientId ?? ""
        cfAccessClientSecret = existing.cfAccessClientSecret ?? ""
        deviceBearerToken = existing.deviceBearerToken ?? ""
    }

    private func buildValidatedConfig() -> ShionEndpointConfig? {
        let trimmedURL = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty,
              let url = URL(string: trimmedURL),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil else {
            return nil
        }

        let trimmedClientId = cfAccessClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedClientSecret = cfAccessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBearer = deviceBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)

        return ShionEndpointConfig(
            baseURL: url,
            cfAccessClientId: trimmedClientId.isEmpty ? nil : trimmedClientId,
            cfAccessClientSecret: trimmedClientSecret.isEmpty ? nil : trimmedClientSecret,
            deviceBearerToken: trimmedBearer.isEmpty ? nil : trimmedBearer
        )
    }

    private func saveOnly() {
        guard let config = buildValidatedConfig() else {
            showFeedback(tr("settings.feedback.invalid_url"), isError: true)
            return
        }
        do {
            try store.saveConfiguration(config)
            showFeedback(tr("settings.feedback.saved_only"), isError: false)
        } catch {
            showFeedback(error.localizedDescription, isError: true)
        }
    }

    private func saveAndConnect() {
        guard let config = buildValidatedConfig() else {
            showFeedback(tr("settings.feedback.invalid_url"), isError: true)
            return
        }
        isBusy = true
        Task {
            do {
                try store.saveConfiguration(config)
                await store.configureAndConnect(config, persistToKeychain: false)
                isBusy = false
                showFeedback(tr("settings.feedback.saved_connected"), isError: false)
            } catch {
                isBusy = false
                showFeedback(error.localizedDescription, isError: true)
            }
        }
    }

    private func clearStoredCredentials() {
        isBusy = true
        Task {
            do {
                try await store.clearConfiguration()
                serverURLString = ""
                cfAccessClientId = ""
                cfAccessClientSecret = ""
                deviceBearerToken = ""
                isBusy = false
                showFeedback(tr("settings.feedback.cleared"), isError: false)
            } catch {
                isBusy = false
                showFeedback(error.localizedDescription, isError: true)
            }
        }
    }

    private func showFeedback(_ message: String, isError: Bool) {
        statusBannerMessage = message
        isErrorBanner = isError
    }
}

#Preview {
    NavigationStack {
        ConnectionSettingsView(store: ShionStore.previewStore())
    }
}
