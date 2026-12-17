import Foundation
import SwiftUI
import ShionProtocol
import ShionKit

/// Primary top-level workspace sections shared between macOS/iPadOS NavigationSplitView and iOS TabView.
public enum ShionWorkspaceSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case inboxCards = "inbox_cards"
    case threads = "threads"
    case watchesAndShelf = "watches_and_shelf"

    public var id: Self { self }

    public var title: String {
        title(in: ShionL10n.currentLanguage)
    }

    public func title(in language: ShionLanguage) -> String {
        switch self {
        case .inboxCards:
            return ShionL10n.string("workspace.section.inbox_cards", language: language)
        case .threads:
            return ShionL10n.string("workspace.section.threads", language: language)
        case .watchesAndShelf:
            return ShionL10n.string("workspace.section.watches_shelf", language: language)
        }
    }

    public func subtitle(in language: ShionLanguage) -> String {
        switch self {
        case .inboxCards:
            return ShionL10n.string("workspace.subtitle.inbox_cards", language: language)
        case .threads:
            return ShionL10n.string("workspace.subtitle.threads", language: language)
        case .watchesAndShelf:
            return ShionL10n.string("workspace.subtitle.watches_shelf", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .inboxCards: return "tray.full"
        case .threads: return "bubble.left.and.bubble.right"
        case .watchesAndShelf: return "binoculars"
        }
    }
}

extension ShionStore {
    /// Typed SwiftUI wrapper over `activeWorkspaceSectionId` for reactive cross-surface section switching.
    public var activeWorkspaceSection: ShionWorkspaceSection {
        get { ShionWorkspaceSection(rawValue: activeWorkspaceSectionId) ?? .inboxCards }
        set { activeWorkspaceSectionId = newValue.rawValue }
    }
}

/// Layout adaptation mode for deterministic headless SwiftUI `ImageRenderer` snapshots across macOS & iOS viewports.
public enum ShionSnapshotLayoutMode: String, Sendable, Equatable {
    case adaptive
    case desktopSplit
    case compactIOS
}

private struct ShionSnapshotRenderingKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct ShionSnapshotLayoutModeKey: EnvironmentKey {
    static let defaultValue: ShionSnapshotLayoutMode = .adaptive
}

private struct ShionLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue: ShionLanguage = .system
}

private struct ShionLanguageOverrideEnvironmentKey: EnvironmentKey {
    static let defaultValue: ShionLanguage? = nil
}

extension EnvironmentValues {
    /// Enables pure-SwiftUI offscreen vector rendering for `ImageRenderer` (avoiding AppKit `NSViewRepresentable` placeholders).
    public var shionSnapshotRendering: Bool {
        get { self[ShionSnapshotRenderingKey.self] }
        set { self[ShionSnapshotRenderingKey.self] = newValue }
    }

    /// Selects desktop 3-pane split layout vs iPhone compact 3-tab layout during deterministic snapshot rendering.
    public var shionSnapshotLayoutMode: ShionSnapshotLayoutMode {
        get { self[ShionSnapshotLayoutModeKey.self] }
        set { self[ShionSnapshotLayoutModeKey.self] = newValue }
    }

    /// Active UI language propagated reactively across all Shion SwiftUI views.
    public var shionLanguage: ShionLanguage {
        get { self[ShionLanguageEnvironmentKey.self] }
        set { self[ShionLanguageEnvironmentKey.self] = newValue }
    }

    /// Optional deterministic language override used by headless `ImageRenderer` snapshots and SwiftUI previews.
    public var shionLanguageOverride: ShionLanguage? {
        get { self[ShionLanguageOverrideEnvironmentKey.self] }
        set { self[ShionLanguageOverrideEnvironmentKey.self] = newValue }
    }
}

/// Observes `ShionLocaleManager` and injects `.shionLanguage` + `.locale` reactively into a SwiftUI subtree.
private struct ShionLocaleScopeModifier: ViewModifier {
    let localeManager: ShionLocaleManager
    @Environment(\.shionLanguageOverride) private var languageOverride

    func body(content: Content) -> some View {
        let effective = (languageOverride ?? localeManager.resolvedLanguage).resolved()
        content
            .environment(\.shionLanguage, effective)
            .environment(\.locale, effective.locale)
    }
}

extension View {
    /// Binds a root view hierarchy to `ShionLocaleManager` for zero-restart live language switching and CJK locale shaping.
    @MainActor
    public func shionLocaleScope(_ localeManager: ShionLocaleManager = .shared) -> some View {
        modifier(ShionLocaleScopeModifier(localeManager: localeManager))
    }
}

/// Cross-platform semantic control size used by `shionActionButton`.
public enum ShionButtonSize: Sendable, Equatable {
    case mini
    case small
    case regular
}

/// Cross-platform semantic colors and presentation metadata for ShionProtocol models.
public enum ShionTheme {
    public static var cardSurface: Color {
        Color.primary.opacity(0.045)
    }

    public static var subtleBorder: Color {
        Color.primary.opacity(0.10)
    }

    public static var codeBlockBackground: Color {
        Color.primary.opacity(0.065)
    }

    public static func windowBackground(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return Color(.sRGB, red: 0.094, green: 0.098, blue: 0.118, opacity: 1.0)
        default:
            return Color(.sRGB, red: 0.953, green: 0.957, blue: 0.973, opacity: 1.0)
        }
    }

    public static func sidebarBackground(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return Color(.sRGB, red: 0.067, green: 0.071, blue: 0.088, opacity: 1.0)
        default:
            return Color(.sRGB, red: 0.914, green: 0.922, blue: 0.945, opacity: 1.0)
        }
    }

    public static func chromeBarBackground(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return Color(.sRGB, red: 0.118, green: 0.124, blue: 0.149, opacity: 1.0)
        default:
            return Color(.sRGB, red: 0.976, green: 0.980, blue: 0.990, opacity: 1.0)
        }
    }

    public static func elevatedCardFill(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return Color(.sRGB, red: 0.145, green: 0.153, blue: 0.182, opacity: 1.0)
        default:
            return Color(.sRGB, red: 1.0, green: 1.0, blue: 1.0, opacity: 1.0)
        }
    }

    public static func elevatedCardBorder(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return Color.white.opacity(0.12)
        default:
            return Color.black.opacity(0.09)
        }
    }

    /// Parses inline Markdown (`**bold**`, `` `code` ``) while preserving single line breaks for chat & card prose.
    public static func inlineMarkdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

/// Pure-SwiftUI button style mirroring macOS/iOS `.bordered` and `.borderedProminent` inside `ImageRenderer`.
public struct ShionSnapshotButtonStyle: ButtonStyle {
    public let prominent: Bool
    public let destructive: Bool
    public let size: ShionButtonSize
    public let colorScheme: ColorScheme

    public init(
        prominent: Bool = false,
        destructive: Bool = false,
        size: ShionButtonSize = .regular,
        colorScheme: ColorScheme = .dark
    ) {
        self.prominent = prominent
        self.destructive = destructive
        self.size = size
        self.colorScheme = colorScheme
    }

    public func makeBody(configuration: Configuration) -> some View {
        let horizontalPad: CGFloat = {
            switch size {
            case .mini: return 7
            case .small: return 10
            case .regular: return 13
            }
        }()
        let verticalPad: CGFloat = {
            switch size {
            case .mini: return 3
            case .small: return 5
            case .regular: return 7
            }
        }()
        let cornerRadius: CGFloat = {
            switch size {
            case .mini: return 6
            case .small: return 7
            case .regular: return 8
            }
        }()

        let fillColor: Color = {
            if prominent {
                return destructive ? Color.red : Color.accentColor
            }
            if destructive {
                return Color.red.opacity(colorScheme == .dark ? 0.15 : 0.10)
            }
            return colorScheme == .dark
                ? Color.white.opacity(0.09)
                : Color.black.opacity(0.055)
        }()

        let strokeColor: Color = {
            if prominent {
                return Color.white.opacity(0.18)
            }
            if destructive {
                return Color.red.opacity(0.35)
            }
            return colorScheme == .dark
                ? Color.white.opacity(0.16)
                : Color.black.opacity(0.14)
        }()

        let fgColor: Color = {
            if prominent {
                return .white
            }
            if destructive {
                return .red
            }
            return .primary
        }()

        return configuration.label
            .foregroundStyle(fgColor)
            .padding(.horizontal, horizontalPad)
            .padding(.vertical, verticalPad)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.82 : 1.0)
    }
}

private struct ShionCardChromeModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSnapshotRendering {
            content
                .background(
                    ShionTheme.elevatedCardFill(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(ShionTheme.elevatedCardBorder(for: colorScheme), lineWidth: 1)
                )
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(ShionTheme.subtleBorder, lineWidth: 1)
                )
        }
    }
}

private struct ShionBarChromeModifier: ViewModifier {
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSnapshotRendering {
            content.background(ShionTheme.chromeBarBackground(for: colorScheme))
        } else {
            content.background(.bar)
        }
    }
}

private struct ShionActionButtonModifier: ViewModifier {
    let prominent: Bool
    let destructive: Bool
    let size: ShionButtonSize
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.colorScheme) private var colorScheme

    private var nativeControlSize: ControlSize {
        switch size {
        case .mini: return .mini
        case .small: return .small
        case .regular: return .regular
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSnapshotRendering {
            content.buttonStyle(
                ShionSnapshotButtonStyle(
                    prominent: prominent,
                    destructive: destructive,
                    size: size,
                    colorScheme: colorScheme
                )
            )
        } else if prominent {
            content
                .buttonStyle(.borderedProminent)
                .controlSize(nativeControlSize)
        } else {
            content
                .buttonStyle(.bordered)
                .controlSize(nativeControlSize)
        }
    }
}

extension View {
    public func shionCardChrome(cornerRadius: CGFloat = 14) -> some View {
        modifier(ShionCardChromeModifier(cornerRadius: cornerRadius))
    }

    public func shionBarChrome() -> some View {
        modifier(ShionBarChromeModifier())
    }

    public func shionActionButton(
        prominent: Bool = false,
        destructive: Bool = false,
        size: ShionButtonSize = .regular
    ) -> some View {
        modifier(ShionActionButtonModifier(prominent: prominent, destructive: destructive, size: size))
    }
}

extension DomainTag {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .research: return ShionL10n.string("domain.research", language: language)
        case .academicAdmin: return ShionL10n.string("domain.academic_admin", language: language)
        case .points: return ShionL10n.string("domain.points", language: language)
        case .tooling: return ShionL10n.string("domain.tooling", language: language)
        case .general: return ShionL10n.string("domain.general", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .research: return "graduationcap"
        case .academicAdmin: return "building.columns"
        case .points: return "star.circle"
        case .tooling: return "wrench.and.screwdriver"
        case .general: return "sparkles"
        }
    }

    public var tintColor: Color {
        switch self {
        case .research: return .indigo
        case .academicAdmin: return .teal
        case .points: return .orange
        case .tooling: return .purple
        case .general: return .blue
        }
    }
}

extension ModelSlotId {
    public var shortLabel: String {
        shortLabel(in: ShionL10n.currentLanguage)
    }

    public func shortLabel(in language: ShionLanguage) -> String {
        switch self {
        case .auto: return ShionL10n.string("model.auto", language: language)
        case .gptCodex: return "GPT Codex"
        case .gpt63Astra: return "GPT-6.3 Astra"
        case .claudeOpus: return "Claude Opus"
        case .claudeSonnet: return "Claude Sonnet"
        case .geminiNeon: return "Gemini Neon"
        case .geminiCarbon: return "Gemini Carbon"
        case .geminiHydrogen: return "Gemini Hydrogen"
        case .azureTriage: return ShionL10n.string("model.azure_triage", language: language)
        }
    }

    /// Interactive frontier model slots suitable for user-directed prompts & multi-model comparisons.
    public static var interactiveCases: [ModelSlotId] {
        [.auto, .gptCodex, .gpt63Astra, .claudeOpus, .claudeSonnet, .geminiNeon, .geminiCarbon, .geminiHydrogen]
    }

    /// Concrete model slots eligible for parallel side-by-side comparison (excludes `.auto` and `.azureTriage`).
    public static var comparableCases: [ModelSlotId] {
        [.gptCodex, .gpt63Astra, .claudeOpus, .claudeSonnet, .geminiNeon, .geminiCarbon]
    }
}

extension ShionPresenceState {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .idle: return ShionL10n.string("presence.idle", language: language)
        case .working: return ShionL10n.string("presence.working", language: language)
        case .awaitingDecision: return ShionL10n.string("presence.awaiting_decision", language: language)
        case .focusDnd: return ShionL10n.string("presence.focus_dnd", language: language)
        case .degraded: return ShionL10n.string("presence.degraded", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .idle: return "sparkles"
        case .working: return "bolt.horizontal.circle.fill"
        case .awaitingDecision: return "bell.badge.fill"
        case .focusDnd: return "moon.fill"
        case .degraded: return "exclamationmark.triangle.fill"
        }
    }

    public var statusColor: Color {
        switch self {
        case .idle: return .green
        case .working: return .blue
        case .awaitingDecision: return .orange
        case .focusDnd: return .purple
        case .degraded: return .red
        }
    }
}

extension ShionCardKind {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .microAsk: return ShionL10n.string("card.kind.micro_ask", language: language)
        case .proposal: return ShionL10n.string("card.kind.proposal", language: language)
        case .discussionInvite: return ShionL10n.string("card.kind.discussion_invite", language: language)
        case .extensionApproval: return ShionL10n.string("card.kind.extension_approval", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .microAsk: return "hand.tap"
        case .proposal: return "lightbulb.max"
        case .discussionInvite: return "waveform.and.mic"
        case .extensionApproval: return "puzzlepiece.extension"
        }
    }

    public var badgeColor: Color {
        switch self {
        case .microAsk: return .blue
        case .proposal: return .indigo
        case .discussionInvite: return .teal
        case .extensionApproval: return .purple
        }
    }
}

extension ShionCardPriority {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .normal: return ShionL10n.string("card.priority.normal", language: language)
        case .high: return ShionL10n.string("card.priority.high", language: language)
        case .timeSensitive: return ShionL10n.string("card.priority.time_sensitive", language: language)
        }
    }

    public var badgeColor: Color {
        switch self {
        case .normal: return .secondary
        case .high: return .orange
        case .timeSensitive: return .red
        }
    }
}

extension ShionCardStatus {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .pending: return ShionL10n.string("card.status.pending", language: language)
        case .resolved: return ShionL10n.string("card.status.resolved", language: language)
        case .snoozed: return ShionL10n.string("card.status.snoozed", language: language)
        case .expired: return ShionL10n.string("card.status.expired", language: language)
        case .upgradedToThread: return ShionL10n.string("card.status.upgraded_to_thread", language: language)
        }
    }
}

extension EvidenceCiteSourceType {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .email: return ShionL10n.string("evidence.source.email", language: language)
        case .omnifocus: return ShionL10n.string("evidence.source.omnifocus", language: language)
        case .icloudCalendar: return ShionL10n.string("evidence.source.icloud_calendar", language: language)
        case .audioRecording: return ShionL10n.string("evidence.source.audio_recording", language: language)
        case .referenceShelf: return ShionL10n.string("evidence.source.reference_shelf", language: language)
        case .zotero: return ShionL10n.string("evidence.source.zotero", language: language)
        case .notion: return ShionL10n.string("evidence.source.notion", language: language)
        case .webResearch: return ShionL10n.string("evidence.source.web_research", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .email: return "envelope"
        case .omnifocus: return "checklist"
        case .icloudCalendar: return "calendar"
        case .audioRecording: return "waveform"
        case .referenceShelf: return "books.vertical"
        case .zotero: return "book.closed"
        case .notion: return "doc.richtext"
        case .webResearch: return "globe"
        }
    }
}

extension SilentAuditEntryTargetSystem {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .omnifocus: return ShionL10n.string("audit.target.omnifocus", language: language)
        case .icloudShionSubcalendar: return ShionL10n.string("audit.target.icloud_subcalendar", language: language)
        case .watchRegistry: return ShionL10n.string("audit.target.watch_registry", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .omnifocus: return "checklist"
        case .icloudShionSubcalendar: return "calendar.badge.plus"
        case .watchRegistry: return "binoculars"
        }
    }
}

extension LongHorizonWatchStatus {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .watching: return ShionL10n.string("watches.status.watching", language: language)
        case .actionNeeded: return ShionL10n.string("watches.status.action_needed", language: language)
        case .paused: return ShionL10n.string("watches.status.paused", language: language)
        case .completed: return ShionL10n.string("watches.status.completed", language: language)
        case .cancelled: return ShionL10n.string("watches.status.cancelled", language: language)
        }
    }

    public var badgeColor: Color {
        switch self {
        case .watching: return .blue
        case .actionNeeded: return .orange
        case .paused: return .secondary
        case .completed: return .green
        case .cancelled: return .red
        }
    }
}

extension WatchStageStatus {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .completed: return ShionL10n.string("watches.stage_status.completed", language: language)
        case .active: return ShionL10n.string("watches.stage_status.active", language: language)
        case .upcoming: return ShionL10n.string("watches.stage_status.upcoming", language: language)
        case .skipped: return ShionL10n.string("watches.stage_status.skipped", language: language)
        }
    }
}

extension ReferenceDocumentCategory {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .universityHandbook: return ShionL10n.string("shelf.category.university_handbook", language: language)
        case .courseTimetable: return ShionL10n.string("shelf.category.course_timetable", language: language)
        case .societyTemplate: return ShionL10n.string("shelf.category.society_template", language: language)
        case .pointCardProfile: return ShionL10n.string("shelf.category.point_card_profile", language: language)
        case .otherAnchor: return ShionL10n.string("shelf.category.other_anchor", language: language)
        }
    }

    public var symbolName: String {
        switch self {
        case .universityHandbook: return "building.columns"
        case .courseTimetable: return "calendar"
        case .societyTemplate: return "doc.badge.gearshape"
        case .pointCardProfile: return "creditcard"
        case .otherAnchor: return "doc.text"
        }
    }
}

extension ShelfRegisterPayloadCategory {
    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }

    public func displayTitle(in language: ShionLanguage) -> String {
        switch self {
        case .universityHandbook: return ShionL10n.string("shelf.category.university_handbook", language: language)
        case .courseTimetable: return ShionL10n.string("shelf.category.course_timetable", language: language)
        case .societyTemplate: return ShionL10n.string("shelf.category.society_template", language: language)
        case .pointCardProfile: return ShionL10n.string("shelf.category.point_card_profile", language: language)
        case .otherAnchor: return ShionL10n.string("shelf.category.other_anchor", language: language)
        }
    }
}

extension ShionConnectionState {
    public func shortTitle(in language: ShionLanguage, isConfigured: Bool = true) -> String {
        switch self {
        case .connected:
            return ShionL10n.string("connection.short.online", language: language)
        case .connecting:
            return ShionL10n.string("connection.short.connecting", language: language)
        case .reconnecting:
            return ShionL10n.string("connection.short.reconnecting", language: language)
        case .disconnected:
            return ShionL10n.string(
                isConfigured ? "connection.short.offline" : "connection.short.setup_needed",
                language: language
            )
        }
    }

    public func displayTitle(in language: ShionLanguage, isConfigured: Bool = true) -> String {
        switch self {
        case .connected:
            return ShionL10n.string("connection.long.connected", language: language)
        case .connecting:
            return ShionL10n.string("connection.long.connecting", language: language)
        case .reconnecting:
            return ShionL10n.string("connection.long.reconnecting", language: language)
        case .disconnected:
            return ShionL10n.string(
                isConfigured ? "connection.long.disconnected" : "connection.long.not_configured",
                language: language
            )
        }
    }

    public var displayTitle: String {
        displayTitle(in: ShionL10n.currentLanguage)
    }
}

extension View {
    /// Cross-platform URL/token text field modifiers avoiding iOS-only symbols on macOS.
    public func shionTechnicalFieldStyle() -> some View {
        #if os(iOS)
        self
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
        #else
        self
            .autocorrectionDisabled(true)
        #endif
    }
}
