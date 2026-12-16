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
