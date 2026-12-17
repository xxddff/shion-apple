import Foundation
import SwiftUI
import ShionProtocol

/// Primary top-level workspace sections shared between macOS/iPadOS NavigationSplitView and iOS TabView.
public enum ShionWorkspaceSection: String, CaseIterable, Identifiable, Sendable {
    case inboxCards = "inbox_cards"
    case threads = "threads"
    case watchesAndShelf = "watches_and_shelf"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inboxCards: return "Inbox Cards"
        case .threads: return "Threads"
        case .watchesAndShelf: return "Watches & Shelf"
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
        switch self {
        case .research: return "Research"
        case .academicAdmin: return "Academic Admin"
        case .points: return "Points & Rewards"
        case .tooling: return "Tooling"
        case .general: return "General"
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
        switch self {
        case .auto: return "Auto"
        case .gptCodex: return "GPT Codex"
        case .gpt63Astra: return "GPT-6.3 Astra"
        case .claudeOpus: return "Claude Opus"
        case .claudeSonnet: return "Claude Sonnet"
        case .geminiNeon: return "Gemini Neon"
        case .geminiCarbon: return "Gemini Carbon"
        case .geminiHydrogen: return "Gemini Hydrogen"
        case .azureTriage: return "Azure Triage"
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
        switch self {
        case .idle: return "Idle"
        case .working: return "Working"
        case .awaitingDecision: return "Awaiting Decision"
        case .focusDnd: return "Focus (DND)"
        case .degraded: return "Degraded"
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
        switch self {
        case .microAsk: return "Quick Decision"
        case .proposal: return "Research Proposal"
        case .discussionInvite: return "Discussion Invite"
        case .extensionApproval: return "Extension Approval"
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
        switch self {
        case .normal: return "Normal"
        case .high: return "High"
        case .timeSensitive: return "Time Sensitive"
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

extension EvidenceCiteSourceType {
    public var displayTitle: String {
        switch self {
        case .email: return "Email"
        case .omnifocus: return "OmniFocus"
        case .icloudCalendar: return "iCloud Calendar"
        case .audioRecording: return "Audio"
        case .referenceShelf: return "Reference Shelf"
        case .zotero: return "Zotero"
        case .notion: return "Notion"
        case .webResearch: return "Web"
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
        switch self {
        case .omnifocus: return "OmniFocus"
        case .icloudShionSubcalendar: return "Shion Suggested Calendar"
        case .watchRegistry: return "Watch Registry"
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
        switch self {
        case .watching: return "Watching"
        case .actionNeeded: return "Action Needed"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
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

extension ReferenceDocumentCategory {
    public var displayTitle: String {
        switch self {
        case .universityHandbook: return "University Handbook"
        case .courseTimetable: return "Course Timetable"
        case .societyTemplate: return "Academic Society Template"
        case .pointCardProfile: return "Point & Card Profile"
        case .otherAnchor: return "Reference Anchor"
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
        switch self {
        case .universityHandbook: return "University Handbook"
        case .courseTimetable: return "Course Timetable"
        case .societyTemplate: return "Academic Society Template"
        case .pointCardProfile: return "Point & Card Profile"
        case .otherAnchor: return "Reference Anchor"
        }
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
