import Foundation
import SwiftUI
import WebKit
import ShionProtocol
import ShionKit
#if os(macOS)
import ServiceManagement
import CoreGraphics
#endif

// MARK: - Zero-Refactor Client Plugin Protocol & Registry
@MainActor
public protocol ShionClientPlugin: AnyObject {
    var extId: String { get }
    func contextPills() -> [ContextAttachment]
    func handleServerEvent(_ envelope: ServerEnvelope, store: ShionStore)
}
@MainActor
public final class ShionPluginRegistry {
    public static let shared = ShionPluginRegistry()
    public private(set) var plugins: [String: any ShionClientPlugin] = [:]
    public init() {}
    public func register(_ plugin: any ShionClientPlugin, attachTo store: ShionStore? = nil) { plugins[plugin.extId] = plugin; if let store { bind(to: store) } }
    public func unregister(extId: String) { plugins.removeValue(forKey: extId) }
    public func aggregatedContextPills() -> [ContextAttachment] { plugins.values.flatMap { $0.contextPills() } }
    public func bind(to store: ShionStore) {
        store.reloadContextPills(pluginPills: aggregatedContextPills())
        store.extensionEventObserver = { [weak self, weak store] env in guard let self, let store else { return }; for p in self.plugins.values { p.handleServerEvent(env, store: store) } }
    }
}
// MARK: - Slot 1: Dynamic MenuBar & Extension Controls (+ SMAppService LoginItem Toggle)

public struct ExtensionSlotControlsMenuContent: View {
    public let store: ShionStore
    public let onOpenPanel: (@MainActor (String) -> Void)?
    @Environment(\.shionLanguage) private var lang

    public init(store: ShionStore, onOpenPanel: (@MainActor (String) -> Void)? = nil) {
        self.store = store; self.onOpenPanel = onOpenPanel
    }

    public var body: some View {
        if store.extensions.isEmpty {
            Text(ShionL10n.string("ext.slot1.no_extensions", language: lang)).foregroundStyle(.secondary)
        } else {
            ForEach(store.extensions, id: \.extId) { ext in
                Menu {
                    if let b = ext.statusBadge, !b.isEmpty { Text("\(ext.displayName) v\(ext.version) · \(b)") }
                    if let score = ext.efficacyScore { Text(ShionL10n.format("ext.slot1.efficacy", Int(score * 100), language: lang)) }
                    if ext.hasPanel {
                        Button { store.focusExtensionPanel(ext.extId); onOpenPanel?(ext.extId) } label: {
                            Label(ShionL10n.format("ext.slot1.open_panel", ext.displayName, language: lang), systemImage: ext.iconSymbol ?? "sidebar.right")
                        }
                    }
                    if let cmds = ext.commands, !cmds.isEmpty {
                        Divider()
                        ForEach(cmds, id: \.commandId) { cmd in
                            Button(role: cmd.destructive == true ? .destructive : nil) {
                                Task { do { try await store.invokeExtensionCommand(extId: ext.extId, commandId: cmd.commandId) } catch { store.recordClientError(error) } }
                            } label: { Label(cmd.label, systemImage: cmd.iconSymbol ?? "terminal") }
                        }
                    }
                    #if os(macOS)
                    if let bid = ext.macSidecarBundleId, !bid.isEmpty {
                        Divider()
                        MacSidecarLoginItemButton(bundleId: bid, store: store)
                    }
                    #endif
                } label: {
                    Label(ext.statusBadge.map { "\(ext.displayName) (\($0))" } ?? ext.displayName, systemImage: ext.iconSymbol ?? "puzzlepiece.extension")
                }
            }
        }
    }
}

#if os(macOS)
private struct MacSidecarLoginItemButton: View {
    let bundleId: String, store: ShionStore
    @Environment(\.shionLanguage) private var lang
    var body: some View {
        let svc = SMAppService.loginItem(identifier: bundleId)
        let enabled = (svc.status == .enabled)
        Button {
            do { if enabled { try svc.unregister() } else { try svc.register() } }
            catch { store.recordClientError(error) }
        } label: {
            Label(ShionL10n.string("ext.slot1.sidecar_login_item", language: lang), systemImage: enabled ? "checkmark.circle.fill" : "circle")
        }
    }
}
#endif

// MARK: - Slot 2: Composer Context Pill Bar (Liquid Glass, Privacy OFF by Default)

public struct ComposerContextPillBar: View {
    public let store: ShionStore
    private let draft: ShionComposerDraft?
    @Environment(\.shionLanguage) private var lang
    public init(store: ShionStore, draft: ShionComposerDraft? = nil) {
        self.store = store
        self.draft = draft
    }

    public var body: some View {
        // The built-in response format has its own one-turn chip.
        let captured = (draft?.pills ?? []).filter { !ShionInteractiveReply.matches($0) }
        let choices = captured + store.availableContextPills.filter { item in !captured.contains { $0.pillId == item.pillId } }
        if !choices.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text(ShionL10n.string("ext.slot2.context_label", language: lang)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(choices, id: \.pillId) { pill in
                        let active = draft == nil ? store.activeContextPillIds.contains(pill.pillId) : captured.contains(pill)
                        Button {
                            if let draft { draft.togglePill(pill) }
                            else { store.toggleContextPill(pill.pillId) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: active ? "checkmark.circle.fill" : (pill.iconSymbol ?? "sparkle")).font(.caption2)
                                Text(pill.label).font(.caption.weight(active ? .semibold : .regular)).lineLimit(1)
                                if pill.untrusted {
                                    Text(ShionL10n.string("ext.slot2.untrusted_badge", language: lang))
                                        .font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.2), in: Capsule()).foregroundStyle(.orange)
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5).shionGlassPill(isActive: active)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Slot 3: Declarative `ShionUIBlockView` + Native OS 26 `McpAppWebView`

public struct ShionUIBlockView: View {
    public let block: ShionUIBlock
    public init(block: ShionUIBlock) { self.block = block }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = block.title, !title.isEmpty { Text(title).font(.caption.weight(.bold)).foregroundStyle(.secondary) }
            switch block.kind {
            case .timeline:
                ForEach(block.timelineItems ?? [], id: \.itemId) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Text(item.timestampLabel).font(.caption2.monospaced().weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        Image(systemName: item.iconSymbol ?? "circle.fill").font(.caption).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.title).font(.subheadline.weight(.semibold))
                                if let d = item.durationLabel { Text(d).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(ShionTheme.cardSurface, in: Capsule()) }
                                if let b = item.badge { Text(b).font(.caption2.weight(.medium)).foregroundStyle(Color.accentColor) }
                            }
                            if let sub = item.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                    }
                }
            case .keyValueGrid:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], alignment: .leading, spacing: 8) {
                    ForEach(Array((block.keyValues ?? []).enumerated()), id: \.offset) { _, kv in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kv.key).font(.caption2).foregroundStyle(.secondary)
                            Text(kv.value).font(kv.monospaced == true ? .callout.monospaced().weight(.semibold) : .callout.weight(.semibold))
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            case .dataTable:
                if let table = block.dataTable {
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 12) { ForEach(Array(table.columns.enumerated()), id: \.offset) { _, c in Text(c).font(.caption.weight(.bold)).frame(minWidth: 96, alignment: .leading) } }
                                .padding(8).background(ShionTheme.cardSurface)
                            ForEach(Array(table.rows.enumerated()), id: \.offset) { rIdx, row in
                                HStack(spacing: 12) { ForEach(Array(row.enumerated()), id: \.offset) { _, cell in Text(cell).font(.caption).frame(minWidth: 96, alignment: .leading) } }
                                    .padding(8).background(rIdx.isMultiple(of: 2) ? Color.clear : ShionTheme.cardSurface.opacity(0.5))
                            }
                        }
                    }
                }
            case .metricStrip:
                HStack(spacing: 10) {
                    ForEach(Array((block.metrics ?? []).enumerated()), id: \.offset) { _, m in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.label).font(.caption2).foregroundStyle(.secondary)
                            Text(m.value).font(.title3.weight(.bold))
                            if let delta = m.delta {
                                HStack(spacing: 3) {
                                    Image(systemName: m.trend == .up ? "arrow.up.right" : (m.trend == .down ? "arrow.down.right" : "minus"))
                                    Text(delta)
                                }
                                .font(.caption2.weight(.semibold)).foregroundStyle(m.trend == .up ? .green : (m.trend == .down ? .orange : .secondary))
                            }
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .padding(12).shionCardChrome(cornerRadius: 12)
    }
}

public struct McpAppWebView: View {
    public let descriptor: McpAppResourceDescriptor
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.shionLanguage) private var lang
    @State private var webPage: WebPage?

    public init(descriptor: McpAppResourceDescriptor) { self.descriptor = descriptor }

    public var body: some View {
        let h = CGFloat(max(140, min(descriptor.preferredHeight ?? 280, 640)))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield").font(.caption2).foregroundStyle(.teal)
                Text(ShionL10n.string("ext.slot3.mcp_sandbox_badge", language: lang)).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(descriptor.resourceUri).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            if isSnapshot {
                RoundedRectangle(cornerRadius: 10).fill(ShionTheme.cardSurface).frame(height: h).overlay(Text(descriptor.resourceUri).font(.caption.monospaced()))
            } else if let webPage {
                WebView(webPage).frame(height: h).clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                ProgressView().frame(maxWidth: .infinity).frame(height: h)
            }
        }
        .padding(10).shionCardChrome(cornerRadius: 12)
        .task(id: descriptor) {
            guard !isSnapshot else { return }
            let page: WebPage
            if let existing = webPage {
                page = existing
            } else {
                var cfg = WebPage.Configuration()
                cfg.websiteDataStore = .nonPersistent()
                let created = WebPage(configuration: cfg)
                webPage = created
                page = created
            }
            _ = page.load(html: Self.buildSandboxedEnvelopeHTML(for: descriptor), baseURL: URL(string: "about:blank")!)
        }
        .onDisappear {
            if let webPage { _ = webPage.load(html: "<!doctype html><html><body></body></html>", baseURL: URL(string: "about:blank")!) }
            webPage = nil
        }
    }

    private struct SandboxBootstrapConfig: Encodable, Sendable {
        let resourceUri: String
        let toolName: String
        let toolInputJson: String
        let toolResultJson: String
    }

    public nonisolated static func isValidCSPHostSource(_ token: String) -> Bool {
        guard !token.isEmpty, !token.localizedCaseInsensitiveContains("unsafe-") else {
            return false
        }
        return token.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39,
                 0x41...0x5A,
                 0x61...0x7A,
                 0x2E, // .
                 0x2A, // *
                 0x3A, // :
                 0x2F, // /
                 0x5F, // _
                 0x2D: // -
                return true
            default:
                return false
            }
        }
    }

    public nonisolated static func sanitizeCSPDomains(_ domains: [String]?) -> [String] {
        (domains ?? []).filter(isValidCSPHostSource)
    }

    public nonisolated static func buildSandboxedEnvelopeHTML(for d: McpAppResourceDescriptor) -> String {
        let conn = sanitizeCSPDomains(d.csp?.connectDomains).joined(separator: " ")
        let res = sanitizeCSPDomains(d.csp?.resourceDomains).joined(separator: " ")
        let frm = sanitizeCSPDomains(d.csp?.frameDomains).joined(separator: " ")
        let csp = [
            "default-src 'none'",
            "script-src 'unsafe-inline' \(res)".trimmingCharacters(in: .whitespaces),
            "style-src 'unsafe-inline' \(res)".trimmingCharacters(in: .whitespaces),
            "img-src data: blob: \(res)".trimmingCharacters(in: .whitespaces),
            conn.isEmpty ? "connect-src 'none'" : "connect-src \(conn)",
            frm.isEmpty ? "" : "frame-src \(frm)"
        ].filter { !$0.isEmpty }.joined(separator: "; ")

        let inner = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(esc(csp))\">\(d.htmlContent)"
        let cfg = SandboxBootstrapConfig(
            resourceUri: d.resourceUri,
            toolName: d.toolName ?? "",
            toolInputJson: d.toolInputJson ?? "{}",
            toolResultJson: d.toolResultJson ?? "{}"
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let rawCfgJson = (try? encoder.encode(cfg)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let safeCfgJson = escapeForInlineScript(rawCfgJson)

        let hostScript = """
        const f=document.getElementById('mcp');
        const cfg=\(safeCfgJson);
        const spec={"method":"ui/initialize","initialized":"ui/notifications/initialized","toolInput":"ui/notifications/tool-input","toolResult":"ui/notifications/tool-result"};
        function parseObj(raw){try{const v=JSON.parse(raw);return(v&&typeof v==='object')?v:{};}catch(_){return{};}}
        function currentTheme(){return(window.matchMedia&&window.matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light';}
        let deliveredOnLoad=false;
        function sendInitialNotifications(force){
        if(!f||!f.contentWindow)return;
        if(!force&&deliveredOnLoad)return;
        deliveredOnLoad=true;
        const inputObj=parseObj(cfg.toolInputJson);
        const resultObj=parseObj(cfg.toolResultJson);
        f.contentWindow.postMessage({jsonrpc:'2.0',method:spec.toolInput,params:{arguments:inputObj,toolName:cfg.toolName,resourceUri:cfg.resourceUri}},'*');
        const resultParams=Array.isArray(resultObj.content)?resultObj:{content:[{type:'text',text:cfg.toolResultJson}],structuredContent:resultObj};
        f.contentWindow.postMessage({jsonrpc:'2.0',method:spec.toolResult,params:resultParams},'*');
        }
        window.addEventListener('message',(ev)=>{
        if(!f||ev.source!==f.contentWindow)return;
        const msg=ev.data;
        if(!msg||typeof msg!=='object'||msg.jsonrpc!=='2.0')return;
        if(msg.method===spec.method){
        f.contentWindow.postMessage({jsonrpc:'2.0',id:msg.id??null,result:{protocolVersion:'2026-01-26',hostInfo:{name:'Shion',version:'1.0.0'},hostCapabilities:{},hostContext:{theme:currentTheme()}}},'*');
        sendInitialNotifications(true);
        }else if(msg.method===spec.initialized){
        sendInitialNotifications(true);
        }
        });
        f.addEventListener('load',()=>{sendInitialNotifications(false);});
        """
        return "<!doctype html><html><head><meta charset=\"utf-8\"><style>html,body,iframe{margin:0;padding:0;width:100%;height:100%;border:0;background:transparent;}</style></head><body><iframe id=\"mcp\" sandbox=\"allow-scripts\" srcdoc=\"\(esc(inner))\"></iframe><script>\(hostScript)</script></body></html>"
    }

    private nonisolated static func escapeForInlineScript(_ json: String) -> String {
        json
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private nonisolated static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

public typealias McpAppSandboxWebView = McpAppWebView

public struct ExtensionPanelView: View {
    public let extId: String, store: ShionStore
    public init(extId: String, store: ShionStore) { self.extId = extId; self.store = store }

    public var body: some View {
        let cap = store.extensions.first { $0.extId == extId }
        let panel = store.extensionPanels[extId]
        ShionScrollArea {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: cap?.iconSymbol ?? "puzzlepiece.extension.fill").font(.title2).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(panel?.title ?? cap?.displayName ?? extId).font(.title3.weight(.bold))
                            if let b = panel?.statusBadge ?? cap?.statusBadge { Text(b).font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).shionGlassPill(isActive: true) }
                        }
                        if let sub = panel?.subtitle { Text(sub).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    ForEach(cap?.commands ?? [], id: \.commandId) { cmd in
                        Button { Task { do { try await store.invokeExtensionCommand(extId: extId, commandId: cmd.commandId) } catch { store.recordClientError(error) } } } label: {
                            Label(cmd.label, systemImage: cmd.iconSymbol ?? "play.fill")
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                ForEach(panel?.uiBlocks ?? [], id: \.blockId) { ShionUIBlockView(block: $0) }
                if let mcp = panel?.mcpAppUi { McpAppWebView(descriptor: mcp) }
            }
            .padding(20)
        }
        .navigationTitle(cap?.displayName ?? extId)
    }
}

// MARK: - Slot 4: Local Physical-Presence Consent Sheet

public struct LocalConsentSheetView: View {
    public let request: LocalConsentRequestPayload, store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @State private var selectedIds: Set<String> = []
    @State private var remainingSeconds = 30
    @State private var didRespond = false

    public init(request: LocalConsentRequestPayload, store: ShionStore) { self.request = request; self.store = store }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.shield.fill").font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ShionL10n.string("ext.slot4.header", language: lang)).font(.caption.weight(.bold)).foregroundStyle(.orange)
                    Text(request.title).font(.headline)
                }
                Spacer()
                Text(ShionL10n.format("ext.slot4.countdown", remainingSeconds, language: lang))
                    .font(.caption.monospaced().weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4).shionGlassPill(isActive: true)
            }
            Text(request.summary).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let r = request.timeRangeLabel { Label(r, systemImage: "clock").font(.caption.weight(.medium)) }
                if let s = request.scopeLabel { Label(s, systemImage: "scope").font(.caption.weight(.medium)) }
            }
            .foregroundStyle(.secondary)

            if let filters = request.selectableFilters, !filters.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ShionL10n.string("ext.slot4.filters_header", language: lang)).font(.caption.weight(.semibold))
                    ForEach(filters, id: \.filterId) { item in
                        let checked = selectedIds.contains(item.filterId)
                        Button {
                            if checked { selectedIds.remove(item.filterId) } else { selectedIds.insert(item.filterId) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(checked ? Color.accentColor : .secondary)
                                if let sym = item.iconSymbol { Image(systemName: sym).font(.caption) }
                                Text(item.label).font(.subheadline); Spacer()
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12).shionCardChrome(cornerRadius: 10)
            }

            if request.requireUnlockedScreen {
                Label(ShionL10n.string("ext.slot4.require_unlocked_note", language: lang), systemImage: "lock.open.desktopcomputer").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button(ShionL10n.string("ext.slot4.deny", language: lang), role: .destructive) { submit(approved: false, reason: .userDenied) }.buttonStyle(.bordered)
                Spacer()
                Button { submit(approved: true, reason: nil) } label: { Label(ShionL10n.string("ext.slot4.allow_once", language: lang), systemImage: "checkmark.shield.fill") }.buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(minWidth: 420)
        .id(request.requestId)
        .interactiveDismissDisabled(true)
        .onAppear {
            didRespond = false
            selectedIds = Set((request.selectableFilters ?? []).filter(\.defaultSelected).map(\.filterId))
            remainingSeconds = max(1, request.timeoutSeconds)
            if request.requireUnlockedScreen && Self.isMacScreenLocked() { submit(approved: false, reason: .screenLocked) }
        }
        .onDisappear {
            if !didRespond && store.activeConsentRequest?.requestId == request.requestId {
                submit(approved: false, reason: .userDenied)
            }
        }
        .task(id: request.requestId) {
            while !Task.isCancelled && !didRespond {
                if request.requireUnlockedScreen && Self.isMacScreenLocked() { submit(approved: false, reason: .screenLocked); return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled && !didRespond else { return }
                if remainingSeconds <= 1 { submit(approved: false, reason: .timeout); return }
                remainingSeconds -= 1
            }
        }
    }

    private func submit(approved: Bool, reason: LocalConsentResponsePayloadRejectedReason?) {
        guard !didRespond else { return }; didRespond = true
        let resp = LocalConsentResponsePayload(requestId: request.requestId, extId: request.extId, approved: approved, allowedFilterIds: approved ? Array(selectedIds).sorted() : nil, rejectedReason: approved ? nil : reason)
        Task { do { try await store.respondToLocalConsent(resp) } catch { store.recordClientError(error) } }
    }

    public static func isMacScreenLocked() -> Bool {
        #if os(macOS)
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? (dict["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
        #else
        return false
        #endif
    }
}
