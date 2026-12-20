import Foundation
import SwiftUI
import Textual
import ShionProtocol
import ShionKit

public enum ShionWorkspaceSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case conversation = "conversation", insights = "insights", library = "library"
    public var id: Self { self }
    public func title(in lang: ShionLanguage) -> String { ShionL10n.string("workspace.section.\(rawValue)", language: lang) }
    public func subtitle(in lang: ShionLanguage) -> String { ShionL10n.string("workspace.subtitle.\(rawValue)", language: lang) }
    public var symbolName: String {
        switch self {
        case .conversation: "bubble.left.and.text.bubble.right"
        case .insights: "lightbulb.max"
        case .library: "books.vertical"
        }
    }
}

public enum ShionSidebarDestination: Hashable, Identifiable, Sendable {
    case core(ShionWorkspaceSection), extensionPanel(String)
    public var id: Self { self }
}

extension ShionStore {
    public var activeWorkspaceSection: ShionWorkspaceSection {
        get { ShionWorkspaceSection(rawValue: activeWorkspaceSectionId) ?? .conversation }
        set { selectedExtensionPanelId = nil; activeWorkspaceSectionId = newValue.rawValue }
    }
}

public enum ShionSnapshotLayoutMode: String, Sendable, Equatable { case adaptive, desktopSplit, compactIOS }
private struct ShionSnapshotRenderingKey: EnvironmentKey { static let defaultValue = false }
private struct ShionSnapshotLayoutModeKey: EnvironmentKey { static let defaultValue: ShionSnapshotLayoutMode = .adaptive }
private struct ShionLanguageKey: EnvironmentKey { static let defaultValue: ShionLanguage = .system }
private struct ShionLanguageOverrideKey: EnvironmentKey { static let defaultValue: ShionLanguage? = nil }

extension EnvironmentValues {
    public var shionSnapshotRendering: Bool { get { self[ShionSnapshotRenderingKey.self] } set { self[ShionSnapshotRenderingKey.self] = newValue } }
    public var shionSnapshotLayoutMode: ShionSnapshotLayoutMode { get { self[ShionSnapshotLayoutModeKey.self] } set { self[ShionSnapshotLayoutModeKey.self] = newValue } }
    public var shionLanguage: ShionLanguage { get { self[ShionLanguageKey.self] } set { self[ShionLanguageKey.self] = newValue } }
    public var shionLanguageOverride: ShionLanguage? { get { self[ShionLanguageOverrideKey.self] } set { self[ShionLanguageOverrideKey.self] = newValue } }
}

private struct ShionLocaleScopeModifier: ViewModifier {
    let localeManager: ShionLocaleManager
    @Environment(\.shionLanguageOverride) private var overrideLang
    func body(content: Content) -> some View {
        let effective = (overrideLang ?? localeManager.resolvedLanguage).resolved()
        content.environment(\.shionLanguage, effective).environment(\.locale, effective.locale)
    }
}

extension View {
    @MainActor public func shionLocaleScope(_ localeManager: ShionLocaleManager = .shared) -> some View {
        modifier(ShionLocaleScopeModifier(localeManager: localeManager))
    }
}

/// Rich GFM Markdown + Tables + Code/Diff + LaTeX Math view powered by `Textual` (`StructuredText`).
public struct ShionMarkdownView: View {
    public let markdown: String
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    public init(_ markdown: String) { self.markdown = markdown }
    public var body: some View {
        if isSnapshot {
            ShionTheme.inlineMarkdownText(markdown).font(.callout)
        } else {
            let prepared = ConversationText.prepare(markdown)
            StructuredText(markdown: prepared.source, syntaxExtensions: prepared.hasMath ? [.math] : [])
                .textual.structuredTextStyle(.gitHub)
                .textual.overflowMode(.wrap)
                .textual.textSelection(.enabled)
        }
    }
}

/// ImageRenderer does not rasterize AppKit scroll content. Draw the same
/// children in a clipped, top-aligned viewport during snapshot tests.
struct ShionScrollArea<Content: View>: View {
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @ViewBuilder let content: () -> Content
    var body: some View {
        if isSnapshot {
            GeometryReader { proxy in
                content()
                    .frame(width: proxy.size.width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .clipped()
            }
        } else {
            ScrollView { content() }
        }
    }
}

public enum ShionTheme {
    public static var cardSurface: Color { Color.primary.opacity(0.05) }
    public static var subtleBorder: Color { Color.primary.opacity(0.11) }
    public static var codeBlockBackground: Color { Color.primary.opacity(0.07) }
    public static func windowBackground(for s: ColorScheme) -> Color {
        s == .dark ? Color(.sRGB, red: 0.088, green: 0.094, blue: 0.114, opacity: 1) : Color(.sRGB, red: 0.955, green: 0.960, blue: 0.975, opacity: 1)
    }
    public static func sidebarBackground(for s: ColorScheme) -> Color {
        s == .dark ? Color(.sRGB, red: 0.064, green: 0.068, blue: 0.084, opacity: 1) : Color(.sRGB, red: 0.916, green: 0.924, blue: 0.946, opacity: 1)
    }
    public static func elevatedCardFill(for s: ColorScheme) -> Color {
        s == .dark ? Color(.sRGB, red: 0.138, green: 0.146, blue: 0.176, opacity: 1) : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)
    }
    public static func inlineMarkdownText(_ raw: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: raw, options: opts)).map(Text.init) ?? Text(raw)
    }
}

private struct ShionLiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder func body(content: Content) -> some View {
        if isSnapshot {
            content
                .background(ShionTheme.elevatedCardFill(for: scheme), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(ShionTheme.subtleBorder, lineWidth: 1))
        } else {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

private struct ShionLiquidGlassPillModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @ViewBuilder func body(content: Content) -> some View {
        if isSnapshot {
            content
                .background(isActive ? Color.accentColor.opacity(0.22) : ShionTheme.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(isActive ? Color.accentColor : ShionTheme.subtleBorder, lineWidth: 1))
        } else if isActive {
            content.glassEffect(.regular.tint(.accentColor), in: .capsule)
        } else {
            content.glassEffect()
        }
    }
}

extension View {
    public func shionCardChrome(cornerRadius: CGFloat = 14) -> some View { modifier(ShionLiquidGlassCardModifier(cornerRadius: cornerRadius)) }
    public func shionGlassPill(isActive: Bool = false) -> some View { modifier(ShionLiquidGlassPillModifier(isActive: isActive)) }
    public func shionTechnicalFieldStyle() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled(true)
        #else
        self.autocorrectionDisabled(true)
        #endif
    }
}

/// Snapshot-safe text input: renders native `TextField` in live app and pure SwiftUI chrome inside headless `ImageRenderer`.
public struct ShionTextInput: View {
    public let placeholder: String
    @Binding public var text: String
    public var vertical: Bool
    public var lineRange: ClosedRange<Int>
    public var onSubmit: (() -> Void)?
    @Environment(\.shionSnapshotRendering) private var isSnapshot

    public init(_ placeholder: String, text: Binding<String>, vertical: Bool = false, lineRange: ClosedRange<Int> = 1...4, onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder; self._text = text; self.vertical = vertical; self.lineRange = lineRange; self.onSubmit = onSubmit
    }

    public var body: some View {
        if isSnapshot {
            Text(text.isEmpty ? placeholder : text)
                .font(.callout).foregroundStyle(text.isEmpty ? .secondary : .primary).lineLimit(lineRange.upperBound)
                .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ShionTheme.subtleBorder, lineWidth: 1))
        } else if vertical {
            TextField(placeholder, text: $text, axis: .vertical).lineLimit(lineRange).textFieldStyle(.roundedBorder).onSubmit { onSubmit?() }
        } else {
            TextField(placeholder, text: $text).textFieldStyle(.roundedBorder).onSubmit { onSubmit?() }
        }
    }
}

/// Snapshot-safe model picker: renders native `Picker` in live app and pure SwiftUI pill inside headless `ImageRenderer`.
public struct ShionModelPicker: View {
    @Binding public var selection: ModelSlotId
    private let models: [ModelSlotStatus]
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot
    public init(selection: Binding<ModelSlotId>, models: [ModelSlotStatus] = []) {
        self._selection = selection
        self.models = models
    }
    public var body: some View {
        if isSnapshot {
            Label(selection.shortLabel(in: lang), systemImage: "cpu").font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5).shionGlassPill()
        } else {
            #if os(iOS)
            Menu {
                Picker(ShionL10n.string("model.choose", language: lang), selection: $selection) { choices }
            } label: {
                HStack(spacing: 4) {
                    Text(selection.shortLabel(in: lang)).font(.caption.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.82)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }.frame(minWidth: 48, maxWidth: 110).padding(.vertical, 7)
            }
            .accessibilityLabel(ShionL10n.string("model.choose", language: lang))
            .accessibilityValue(selection.shortLabel(in: lang))
            .accessibilityIdentifier("shion.model.choose")
            #else
            Picker(ShionL10n.string("model.choose", language: lang), selection: $selection) { choices }
                .labelsHidden().frame(maxWidth: 170)
            #endif
        }
    }

    @ViewBuilder private var choices: some View {
        ForEach(ModelSlotId.interactiveCases, id: \.self) { slot in
            Text(slot.shortLabel(in: lang)).tag(slot)
                .disabled(!models.isEmpty && !models.contains { $0.slotId == slot && $0.available })
        }
    }
}

extension DomainTag {
    public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("domain.\(rawValue)", language: lang) }
    public var symbolName: String { switch self { case .research: "graduationcap"; case .academicAdmin: "building.columns"; case .points: "star.circle"; case .tooling: "wrench.and.screwdriver"; case .general: "sparkles" } }
    public var tintColor: Color { switch self { case .research: .indigo; case .academicAdmin: .teal; case .points: .orange; case .tooling: .purple; case .general: .blue } }
}

extension ModelSlotId {
    public func shortLabel(in lang: ShionLanguage) -> String {
        switch self {
        case .auto: ShionL10n.string("model.auto", language: lang)
        case .gptCodex: "GPT Codex"; case .gpt63Astra: "GPT-6.3 Astra"; case .claudeOpus: "Claude Opus"; case .claudeSonnet: "Claude Sonnet"
        case .geminiApi: "Gemini Neon API"
        case .geminiNeon: "Gemini Neon ACP"; case .geminiCarbon: "Gemini Carbon"; case .geminiHydrogen: "Gemini Hydrogen"
        case .azureTriage: ShionL10n.string("model.azure_triage", language: lang)
        }
    }
    public static var interactiveCases: [ModelSlotId] { [.auto, .claudeOpus, .claudeSonnet, .gptCodex, .gpt63Astra, .geminiApi, .geminiNeon, .geminiCarbon, .geminiHydrogen] }
    public static var comparableCases: [ModelSlotId] { [.claudeOpus, .claudeSonnet, .gptCodex, .gpt63Astra, .geminiApi, .geminiNeon, .geminiCarbon] }
}

extension ShionPresenceState {
    public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("presence.\(rawValue)", language: lang) }
    public var symbolName: String { switch self { case .idle: "sparkles"; case .working: "bolt.horizontal.circle.fill"; case .awaitingDecision: "hand.raised.circle.fill"; case .focusDnd: "moon.fill"; case .degraded: "exclamationmark.triangle.fill" } }
    public var statusColor: Color { switch self { case .idle: .green; case .working: .blue; case .awaitingDecision: .orange; case .focusDnd: .purple; case .degraded: .red } }
}

extension InsightItemKind {
    public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("insights.kind.\(rawValue)", language: lang) }
    public var symbolName: String { switch self { case .problemGap: "exclamationmark.bubble.fill"; case .researchIdea: "lightbulb.max.fill"; case .workflowSuggestion: "wand.and.stars" } }
    public var tintColor: Color { switch self { case .problemGap: .orange; case .researchIdea: .indigo; case .workflowSuggestion: .purple } }
}

extension InsightItemStatus { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("insights.status.\(rawValue)", language: lang) } }
extension LibraryFileItemMediaKind {
    public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("library.media.\(rawValue)", language: lang) }
    public var symbolName: String { switch self { case .pdf: "doc.richtext.fill"; case .audio: "waveform.circle.fill"; case .office: "tablecells.fill"; case .markdown: "doc.text.fill"; case .image: "photo.fill"; case .other: "doc.fill" } }
}
extension LibraryFileItemIndexStatus { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("library.status.\(rawValue)", language: lang) } }
extension EvidenceCiteSourceType {
    public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("evidence.source.\(rawValue)", language: lang) }
    public var symbolName: String { switch self { case .email: "envelope"; case .omnifocus: "checklist"; case .icloudCalendar: "calendar"; case .audioRecording: "waveform"; case .referenceShelf, .vpsLibrary: "books.vertical"; case .zotero: "book.closed"; case .notion: "doc.richtext"; case .skysight: "eye"; case .webResearch: "globe" } }
}
extension SilentAuditEntryTargetSystem {
    public func displayTitle(in lang: ShionLanguage) -> String {
        switch self {
        case .omnifocus: ShionL10n.string("audit.target.omnifocus", language: lang)
        case .icloudShionSubcalendar: ShionL10n.string("audit.target.icloud_subcalendar", language: lang)
        case .watchRegistry: ShionL10n.string("audit.target.watch_registry", language: lang)
        case .notion: ShionL10n.string("audit.target.notion", language: lang)
        case .vpsLibrary: ShionL10n.string("audit.target.vps_library", language: lang)
        case .extension: ShionL10n.string("audit.target.extension", language: lang)
        }
    }
}
extension LongHorizonWatchStatus { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("watches.status.\(rawValue)", language: lang) } }
extension WatchStageStatus { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("watches.stage_status.\(rawValue)", language: lang) } }
extension ShionCardKind { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("card.kind.\(rawValue)", language: lang) } }
extension ShionCardPriority { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("card.priority.\(rawValue)", language: lang) } }
extension ShionCardStatus { public func displayTitle(in lang: ShionLanguage) -> String { ShionL10n.string("card.status.\(rawValue)", language: lang) } }
extension ShionConnectionState {
    public func shortTitle(in lang: ShionLanguage, isConfigured: Bool = true) -> String {
        switch self {
        case .connected: ShionL10n.string("connection.short.online", language: lang)
        case .connecting: ShionL10n.string("connection.short.connecting", language: lang)
        case .reconnecting: ShionL10n.string("connection.short.reconnecting", language: lang)
        case .disconnected: ShionL10n.string(isConfigured ? "connection.short.offline" : "connection.short.setup_needed", language: lang)
        }
    }
    public func displayTitle(in lang: ShionLanguage, isConfigured: Bool = true) -> String {
        switch self {
        case .connected: ShionL10n.string("connection.long.connected", language: lang)
        case .connecting: ShionL10n.string("connection.long.connecting", language: lang)
        case .reconnecting: ShionL10n.string("connection.long.reconnecting", language: lang)
        case .disconnected: ShionL10n.string(isConfigured ? "connection.long.disconnected" : "connection.long.not_configured", language: lang)
        }
    }
}
