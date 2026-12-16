import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Multiplatform connection & Cloudflare Access Service Token settings form persisted via `ShionKeychainStore`.
public struct ConnectionSettingsView: View {
    public let store: ShionStore
    public var onDismiss: (@MainActor @Sendable () -> Void)?

    @State private var serverURLString: String = ""
    @State private var cfAccessClientId: String = ""
    @State private var cfAccessClientSecret: String = ""
    @State private var deviceBearerToken: String = ""
    @State private var statusBannerMessage: String?
    @State private var isErrorBanner: Bool = false
    @State private var isBusy: Bool = false

    public init(store: ShionStore, onDismiss: (@MainActor @Sendable () -> Void)? = nil) {
        self.store = store
        self.onDismiss = onDismiss
    }

    public var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Circle()
                        .fill(connectionIndicatorColor)
                        .frame(width: 10, height: 10)
                    Text(connectionStateLabel)
                        .font(.headline)
                    Spacer()
                    if let cursor = store.lastEventCursor, !cursor.isEmpty {
                        Text("Cursor: \(cursor)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if store.connectionState == .connected || store.connectionState == .reconnecting {
                    HStack(spacing: 8) {
                        Image(systemName: store.presence.symbolName)
                            .foregroundStyle(store.presence.statusColor)
                        Text("Shion Presence: \(store.presence.displayTitle)")
                            .font(.subheadline)
                        if let line = store.presenceStatusLine, !line.isEmpty {
                            Text("· \(line)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Live Transport Status")
            }

            Section {
                TextField("https://shion.example.com", text: $serverURLString)
                    .shionTechnicalFieldStyle()

                if let previewConfig = buildValidatedConfig() {
                    LabeledContent("WebSocket Endpoint") {
                        Text(previewConfig.webSocketURL().absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            } header: {
                Text("Shion Server Endpoint")
            } footer: {
                Text("Use your Cloudflare Tunnel HTTPS hostname (or local http://127.0.0.1:8787 during development).")
            }

            Section {
                TextField("CF-Access-Client-Id", text: $cfAccessClientId)
                    .shionTechnicalFieldStyle()
                SecureField("CF-Access-Client-Secret", text: $cfAccessClientSecret)
                    .shionTechnicalFieldStyle()
            } header: {
                Text("Cloudflare Access Service Token")
            } footer: {
                Text("Stored in shared App Group Keychain (\(ShionEndpointConfig.defaultAppGroupIdentifier)) so background Share and Lock-Screen Notification actions authenticate without interactive browser redirects.")
            }

            Section {
                SecureField("Bearer Device Token", text: $deviceBearerToken)
                    .shionTechnicalFieldStyle()
            } header: {
                Text("Application Bearer Token")
            } footer: {
                Text("Sent as Authorization: Bearer <token> alongside Cloudflare Access headers.")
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
                HStack(spacing: 12) {
                    Button {
                        saveAndConnect()
                    } label: {
                        Label("Save & Connect", systemImage: "bolt.horizontal.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || buildValidatedConfig() == nil)

                    Button {
                        saveOnly()
                    } label: {
                        Text("Save to Keychain")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy || buildValidatedConfig() == nil)

                    if store.connectionState != .disconnected {
                        Button {
                            Task {
                                isBusy = true
                                await store.disconnect()
                                isBusy = false
                                showFeedback("Disconnected from server.", isError: false)
                            }
                        } label: {
                            Text("Disconnect")
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                    }

                    Spacer()

                    if store.isConfigured {
                        Button(role: .destructive) {
                            clearStoredCredentials()
                        } label: {
                            Label("Clear Keychain", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Connection Settings")
        .toolbar {
            if let onDismiss {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDismiss()
                    }
                }
            }
        }
        .onAppear {
            populateFieldsFromStore()
        }
    }

    // MARK: - Helpers

    private var connectionStateLabel: String {
        switch store.connectionState {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .reconnecting: return "Reconnecting…"
        case .disconnected: return store.isConfigured ? "Disconnected" : "Not Configured"
        }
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
            showFeedback("Enter a valid http:// or https:// server URL.", isError: true)
            return
        }
        do {
            try store.saveConfiguration(config)
            showFeedback("Saved credentials to Keychain.", isError: false)
        } catch {
            showFeedback(error.localizedDescription, isError: true)
        }
    }

    private func saveAndConnect() {
        guard let config = buildValidatedConfig() else {
            showFeedback("Enter a valid http:// or https:// server URL.", isError: true)
            return
        }
        isBusy = true
        Task {
            do {
                try store.saveConfiguration(config)
                await store.configureAndConnect(config, persistToKeychain: false)
                isBusy = false
                showFeedback("Saved configuration and initiated WebSocket handshake.", isError: false)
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
                showFeedback("Cleared saved endpoint and credentials from Keychain.", isError: false)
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
