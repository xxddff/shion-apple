import Foundation
import SwiftUI
import ShionKit
import ShionMacSystem

public typealias ShionMakeDictationHandler = @MainActor () -> Dictation

private struct ShionMakeDictationKey: EnvironmentKey {
    static var defaultValue: ShionMakeDictationHandler { { Dictation() } }
}

public extension EnvironmentValues {
    var shionMakeDictation: ShionMakeDictationHandler {
        get { self[ShionMakeDictationKey.self] }
        set { self[ShionMakeDictationKey.self] = newValue }
    }
}

public enum DictationSupport {
    /// Returns the 3 supported on-device dictation locales (`zh-Hans`, `ja`, `en`),
    /// placing `language.resolved()`'s matching locale first so volatile words
    /// render in the user's active UI language before the first settled stretch.
    public static func preferredLocales(for language: ShionLanguage) -> [Locale] {
        let zh = Locale(identifier: "zh-Hans")
        let ja = Locale(identifier: "ja")
        let en = Locale(identifier: "en")
        switch language.resolved() {
        case .zhHans:
            return [zh, ja, en]
        case .ja:
            return [ja, zh, en]
        case .en, .system:
            return [en, zh, ja]
        }
    }

    /// Returns `true` only when `existing` ends with a non-whitespace ASCII alphanumeric
    /// or ASCII closing/sentence punctuation character and `segment` starts with an ASCII
    /// alphanumeric character. Never inserts spaces between CJK characters or before leading
    /// commas/punctuation (`Settling` already inserts `，` / `、` / `, ` within a session).
    public static func needsInterWordSpace(after existing: String, before segment: String) -> Bool {
        guard let prev = existing.last, let next = segment.first else { return false }
        guard !prev.isWhitespace, !prev.isNewline else { return false }
        guard isASCIIAlphanumeric(next) else { return false }
        return isASCIIAlphanumeric(prev) || isASCIIClosingOrSentencePunctuation(prev)
    }

    public static func appendSegment(_ segment: String, to existing: String) -> String {
        if segment.isEmpty { return existing }
        if existing.isEmpty { return segment }
        if needsInterWordSpace(after: existing, before: segment) {
            return existing + " " + segment
        }
        return existing + segment
    }

    public static func pendingSuffix(for pending: String, after existing: String) -> String {
        if pending.isEmpty { return "" }
        if !existing.isEmpty && needsInterWordSpace(after: existing, before: pending) {
            return " " + pending
        }
        return pending
    }

    public static func stateAccessibilityValue(_ state: Dictation.State) -> String {
        switch state {
        case .off:
            return "off"
        case .preparing:
            return "preparing"
        case .downloading:
            return "downloading"
        case .listening:
            return "listening"
        case .finishing:
            return "finishing"
        }
    }

    private static func isASCIIAlphanumeric(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
            return false
        }
        switch scalar.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            return true
        default:
            return false
        }
    }

    private static func isASCIIClosingOrSentencePunctuation(_ ch: Character) -> Bool {
        switch ch {
        case ".", ",", "!", "?", ":", ";", ")", "]", "\"":
            return true
        default:
            return false
        }
    }
}

// MARK: - Editorial Dictation Microphone Button

public struct DictationMicButton: View {
    public let state: Dictation.State
    public let palette: RebornPalette
    public let language: ShionLanguage
    public var compact: Bool
    public let identifier: String
    public let action: @MainActor () -> Void

    public init(
        state: Dictation.State,
        palette: RebornPalette,
        language: ShionLanguage,
        compact: Bool = false,
        identifier: String,
        action: @escaping @MainActor () -> Void
    ) {
        self.state = state
        self.palette = palette
        self.language = language
        self.compact = compact
        self.identifier = identifier
        self.action = action
    }

    private var diameter: CGFloat { compact ? 28 : 32 }
    private var iconSize: CGFloat { compact ? 12 : 13 }
    private var hairlineWidth: CGFloat { palette.contrast == .increased ? 1.5 : 1.0 }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: language)
    }

    private var accessibilityLabelText: String {
        switch state {
        case .off:
            return tr("desk.dictate.start")
        case .preparing:
            return tr("desk.dictate.preparing")
        case .downloading:
            return tr("desk.dictate.downloading")
        case .listening:
            return tr("desk.dictate.stop")
        case .finishing:
            return tr("desk.dictate.finishing")
        }
    }

    private var helpText: String {
        switch state {
        case .off:
            return tr("desk.dictate.start_help")
        case .preparing:
            return tr("desk.dictate.preparing")
        case .downloading:
            return tr("desk.dictate.cancel_download")
        case .listening:
            return tr("desk.dictate.stop_help")
        case .finishing:
            return tr("desk.dictate.finishing")
        }
    }

    @ViewBuilder
    private var buttonGlyph: some View {
        switch state {
        case .off:
            Image(systemName: "mic")
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(palette.inkSecondary)
        case .preparing, .finishing:
            ProgressView()
                .controlSize(.mini)
                .tint(palette.accent)
        case .downloading:
            Image(systemName: "arrow.down.circle")
                .font(.system(size: iconSize + 0.5, weight: .medium))
                .foregroundStyle(palette.accent)
        case .listening:
            Image(systemName: "waveform")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(palette.accent)
        }
    }

    private var fillStyle: Color {
        switch state {
        case .off:
            return compact ? palette.userBubble : palette.paper
        case .preparing, .downloading, .finishing:
            return palette.accent.opacity(0.14)
        case .listening:
            return palette.accent.opacity(0.16)
        }
    }

    @ViewBuilder
    private var strokeOverlay: some View {
        switch state {
        case .off:
            if !compact {
                Circle().strokeBorder(palette.hairline, lineWidth: hairlineWidth)
            }
        case .preparing, .finishing:
            Circle().strokeBorder(palette.accent.opacity(0.5), lineWidth: hairlineWidth)
        case .downloading:
            Circle().strokeBorder(palette.accent.opacity(0.65), lineWidth: max(1.25, hairlineWidth))
        case .listening:
            Circle().strokeBorder(palette.accent, lineWidth: 1.5)
        }
    }

    public var body: some View {
        Button(action: action) {
            buttonGlyph
                .frame(width: diameter, height: diameter)
                .background(fillStyle, in: Circle())
                .overlay { strokeOverlay }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .shionDebugFrameProbe(identifier)
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(DictationSupport.stateAccessibilityValue(state))
        .accessibilityIdentifier(identifier)
    }
}
