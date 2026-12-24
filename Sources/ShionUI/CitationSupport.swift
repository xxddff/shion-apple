import Foundation
import Prose
import ShionKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Testable Original-File Open Environment Action

public typealias ShionOpenCitationFileHandler = @MainActor (Attached, URL) -> Void

private struct ShionOpenCitationFileActionKey: EnvironmentKey {
    static var defaultValue: ShionOpenCitationFileHandler? { nil }
}

extension EnvironmentValues {
    public var shionOpenCitationFileAction: ShionOpenCitationFileHandler? {
        get { self[ShionOpenCitationFileActionKey.self] }
        set { self[ShionOpenCitationFileActionKey.self] = newValue }
    }
}

// MARK: - Indexed Citation Source & Per-Answer Citation Numbering Plan

public struct IndexedCitationSource: Identifiable, Equatable, Sendable {
    public let number: Int
    public let source: Source

    public var id: Int { number }
    public var badgeText: String { source.cite.found ? "[\(number)]" : "[\(number)?]" }
    public var compactLabel: String { source.cite.found ? "\(number)" : "\(number)?" }

    public init(number: Int, source: Source) {
        self.number = number
        self.source = source
    }
}

public struct AnswerCitationPlan: Equatable, Sendable {
    public let displayedSources: [IndexedCitationSource]

    public init(blocks: [Block], phase: Phase, forceFinished: Bool = false) {
        self.init(blocks: blocks, phase: phase, forceFinished: forceFinished, carrier: nil)
    }

    internal init(answered: Answered, forceFinished: Bool = false) {
        TemplateAnsweredBox.shared.seed(answered)
        self.init(
            blocks: answered.blocks,
            phase: answered.phase,
            forceFinished: forceFinished,
            carrier: answered
        )
    }

    private init(
        blocks: [Block],
        phase: Phase,
        forceFinished: Bool,
        carrier: Answered?
    ) {
        guard !blocks.allSatisfy({ $0.cites.isEmpty }) else {
            self.displayedSources = []
            return
        }

        var shownMarksForCitedBlocks: [[String]] = []
        shownMarksForCitedBlocks.reserveCapacity(blocks.count)
        var shownCites: [Cite] = []

        for (index, block) in blocks.enumerated() where !block.cites.isEmpty {
            let marks: [String]
            if case .text(let text) = block.kind, !text.isEmpty {
                let finished = forceFinished
                    || !ConversationLineRow.isGrowingTextBlock(at: index, in: blocks, phase: phase)
                let declaredMarks = Set(block.cites.map(\.mark))
                let tree = Prose.parse(text, finished: finished, cites: declaredMarks)
                marks = Prose.marks(tree)
            } else {
                marks = []
            }

            shownMarksForCitedBlocks.append(marks)
            if !marks.isEmpty {
                let markSet = Set(marks)
                for cite in block.cites where markSet.contains(cite.mark) {
                    shownCites.append(cite)
                }
            }
        }

        guard !shownCites.isEmpty,
              var template = carrier ?? TemplateAnsweredBox.shared.templateAnswered()
        else {
            self.displayedSources = []
            return
        }

        template.blocks = blocks
        template.phase = phase

        var citedBlockCursor = 0
        let ordered = template.sources { _ in
            defer { citedBlockCursor += 1 }
            guard citedBlockCursor < shownMarksForCitedBlocks.count else { return [] }
            return shownMarksForCitedBlocks[citedBlockCursor]
        }

        let visible = ordered.filter { source in
            shownCites.contains { shownCite in
                Self.isSameCitationPlace(shownCite, source.cite)
            }
        }

        self.displayedSources = visible.enumerated().map { offset, source in
            IndexedCitationSource(number: offset + 1, source: source)
        }
    }

    public func badges(for block: Block) -> [String: IndexedCitationSource] {
        guard !displayedSources.isEmpty, !block.cites.isEmpty else {
            return [:]
        }
        var mapped: [String: IndexedCitationSource] = [:]
        mapped.reserveCapacity(block.cites.count)
        for cite in block.cites where mapped[cite.mark] == nil {
            if let hit = displayedSources.first(where: { Self.isSameCitationPlace($0.source.cite, cite) }) {
                mapped[cite.mark] = hit
            }
        }
        return mapped
    }

    public func labels(for block: Block) -> [String: String] {
        badges(for: block).mapValues(\.badgeText)
    }

    internal static func isSameCitationPlace(_ lhs: Cite, _ rhs: Cite) -> Bool {
        var adjusted = rhs
        adjusted.mark = lhs.mark
        return lhs == adjusted
    }
}

/// Thread-safe holder caching an empty `Answered` value constructed via `Shion.replay` so `AnswerCitationPlan`
/// delegates reading-order deduplication directly to `Answered.sources(shown:)` without `@MainActor` lock-in.
private final class TemplateAnsweredBox: @unchecked Sendable {
    static let shared = TemplateAnsweredBox()

    private let lock = NSLock()
    private var cached: Answered?

    func seed(_ answered: Answered) {
        lock.withLock {
            guard cached == nil else { return }
            var empty = answered
            empty.blocks = []
            empty.problem = nil
            cached = empty
        }
    }

    func templateAnswered() -> Answered? {
        if let existing = lock.withLock({ cached }) {
            return existing
        }
        let created: Answered?
        if Thread.isMainThread {
            created = MainActor.assumeIsolated {
                Self.makeViaReplay()
            }
        } else {
            created = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    Self.makeViaReplay()
                }
            }
        }
        if let created {
            lock.withLock {
                if cached == nil {
                    cached = created
                }
            }
        }
        return lock.withLock { cached }
    }

    @MainActor
    private static func makeViaReplay() -> Answered? {
        let jsonl = """
        {"step":"send","frame":{"type":"subscribe","sub":"s","scope":"session","sessionId":"t"}}
        {"step":"receive","frame":{"type":"snapshot","sub":"s","n":0,"value":{"type":"session","summary":{"type":"summary","sessionId":"t","activeBranchId":"b","origin":"user","modelId":"m","state":"idle","unread":false,"needsAction":false,"updatedAt":"2026-01-01T00:00:00Z"},"hasOlder":false,"lines":[{"type":"answer","answerId":"a","runId":"r","inputIds":[],"modelId":"m","phase":"done","at":"2026-01-01T00:00:00Z","blocks":[]}]}}}
        """
        guard let shion = try? Shion.replay(jsonl) else { return nil }
        defer { shion.stop() }
        guard let line = shion.shown(in: .main)?.lines.first,
              case .answered(let answered) = line.content else {
            return nil
        }
        return answered
    }
}

// MARK: - Citation URL, Location Formatting, File Resolution & Footnote Export Helpers

public enum CitationSupport: Sendable {
    public static func inlineCitationURL(number: Int) -> URL {
        URL(string: "shion-cite://cite/\(number)")!
    }

    public static func parseInlineCitationNumber(from url: URL) -> Int? {
        guard url.scheme?.lowercased() == "shion-cite" else {
            return nil
        }
        guard let number = Int(url.lastPathComponent), number > 0 else {
            return nil
        }
        return number
    }

    public static func formatMediaTimestamp(_ ms: Int) -> String {
        let clampedMs = max(0, ms)
        let totalSeconds = clampedMs / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", totalSeconds / 60, seconds)
    }

    public static func formatLocation(for cite: Cite, language: ShionLanguage) -> String? {
        let resolved = language.resolved()
        if let page = cite.page, page > 0 {
            let formatted = ShionL10n.format("talk.cite.page", Int64(page), language: resolved)
            if formatted.contains("%lld") {
                return formatted.replacingOccurrences(of: "%lld", with: String(page))
            }
            if formatted.contains("%d") {
                return formatted.replacingOccurrences(of: "%d", with: String(page))
            }
            return formatted
        } else if let startMs = cite.startMs, startMs >= 0 {
            if let endMs = cite.endMs, endMs > startMs {
                return "\(formatMediaTimestamp(startMs))–\(formatMediaTimestamp(endMs))"
            }
            return formatMediaTimestamp(startMs)
        }
        return nil
    }

    public static func plainFootnoteSection(
        for sources: [IndexedCitationSource],
        language: ShionLanguage
    ) -> String {
        guard !sources.isEmpty else { return "" }
        let resolved = language.resolved()
        let heading = ShionL10n.string("talk.cite.sources_heading", language: resolved)
        let headingColon = (resolved == .en) ? ":" : "："
        let itemSeparator = (resolved == .en) ? ": " : "："

        var lines: [String] = ["\(heading)\(headingColon)"]
        lines.reserveCapacity(sources.count + 1)

        for item in sources {
            let meta = footnoteMetadata(for: item.source.cite, language: resolved)
            let quote = normalizeQuoteLineEndings(item.source.cite.quote)
            if meta.isEmpty {
                lines.append("\(item.badgeText) \(quote)")
            } else {
                lines.append("\(item.badgeText) \(meta)\(itemSeparator)\(quote)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func htmlFootnoteSection(
        for sources: [IndexedCitationSource],
        language: ShionLanguage
    ) -> String {
        guard !sources.isEmpty else { return "" }
        let resolved = language.resolved()
        let heading = ShionL10n.string("talk.cite.sources_heading", language: resolved)
        let itemSeparator = (resolved == .en) ? ": " : "："

        let itemsHTML = sources.map { item -> String in
            let meta = footnoteMetadata(for: item.source.cite, language: resolved)
            let quote = normalizeQuoteLineEndings(item.source.cite.quote)
            if meta.isEmpty {
                return "<li><strong>\(escapeHTML(item.badgeText))</strong> \(escapeHTML(quote))</li>"
            }
            return "<li><strong>\(escapeHTML(item.badgeText))</strong> \(escapeHTML(meta))\(escapeHTML(itemSeparator))\(escapeHTML(quote))</li>"
        }.joined()

        return "<hr><p><strong>\(escapeHTML(heading))</strong></p><ul>\(itemsHTML)</ul>"
    }

    @MainActor
    internal static func resolveAttachedFile(for cite: Cite, in talk: Talk) -> Attached? {
        guard !cite.fileId.isEmpty else { return nil }
        var hashFallback: Attached?
        for line in talk.lines {
            if case .asked(let asked) = line.content {
                for file in asked.files {
                    if file.hash == cite.fileId && file.name == cite.name {
                        return file
                    }
                    if hashFallback == nil && file.hash == cite.fileId {
                        hashFallback = file
                    }
                }
            }
        }
        if let hashFallback {
            return hashFallback
        }
        return decodeSyntheticAttached(hash: cite.fileId, name: cite.name)
    }

    internal static func badgeAccessibilityLabel(
        for item: IndexedCitationSource,
        language: ShionLanguage
    ) -> String {
        let resolved = language.resolved()
        let cite = item.source.cite
        let location = formatLocation(for: cite, language: resolved)
        let targetParts = [cite.name.isEmpty ? nil : cite.name, location].compactMap { $0 }
        let targetSummary = targetParts.isEmpty ? item.badgeText : targetParts.joined(separator: " · ")
        let numberString = String(item.number)

        if cite.found {
            let formatted = ShionL10n.format(
                "talk.cite.badge_accessibility",
                numberString,
                targetSummary,
                language: resolved
            )
            return replacePercentAtIfNeeded(
                formatted,
                hasBracedTokens: ShionL10n.catalog(for: resolved)["talk.cite.badge_accessibility"]?.contains("{0}") == true,
                first: numberString,
                second: targetSummary
            )
        } else {
            let formatted = ShionL10n.format(
                "talk.cite.badge_unverified_accessibility",
                numberString,
                targetSummary,
                language: resolved
            )
            return replacePercentAtIfNeeded(
                formatted,
                hasBracedTokens: ShionL10n.catalog(for: resolved)["talk.cite.badge_unverified_accessibility"]?.contains("{0}") == true,
                first: numberString,
                second: targetSummary
            )
        }
    }

    // MARK: - Private Formatting Helpers

    private struct SyntheticAttachedPayload: Encodable {
        let hash: String
        let name: String
        let mediaType: String
        let size: Int
        let unread: Bool
    }

    private static func decodeSyntheticAttached(hash: String, name: String) -> Attached? {
        let payload = SyntheticAttachedPayload(
            hash: hash,
            name: name,
            mediaType: "application/octet-stream",
            size: 0,
            unread: false
        )
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        return try? JSONDecoder().decode(Attached.self, from: data)
    }

    private static func footnoteMetadata(for cite: Cite, language: ShionLanguage) -> String {
        let namePart: String? = cite.name.isEmpty ? nil : cite.name
        let locationPart = formatLocation(for: cite, language: language)
        let verificationPart: String? = cite.found
            ? nil
            : ShionL10n.string("talk.cite.unverified", language: language)
        return [namePart, locationPart, verificationPart].compactMap { $0 }.joined(separator: " · ")
    }

    private static func normalizeQuoteLineEndings(_ quote: String) -> String {
        quote
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func replacePercentAtIfNeeded(
        _ rawFormatted: String,
        hasBracedTokens: Bool,
        first: String,
        second: String
    ) -> String {
        guard !hasBracedTokens, rawFormatted.contains("%@") else {
            return rawFormatted
        }
        var output = ""
        var remaining = rawFormatted[...]
        let args = [first, second]
        var index = 0
        while index < args.count, let range = remaining.range(of: "%@") {
            output += remaining[..<range.lowerBound]
            output += args[index]
            remaining = remaining[range.upperBound...]
            index += 1
        }
        output += remaining
        return output
    }
}

// MARK: - Bottom Answer Citations Strip View

public struct AnswerCitationsStripView: View {
    public let answerID: String
    public let sources: [IndexedCitationSource]
    @Binding public var selectedNumber: Int?
    public let shion: Shion
    public let talk: Talk
    public var compact: Bool
    public var language: ShionLanguage
    public var palette: RebornPalette
    public var contrast: ColorSchemeContrast

    @Environment(\.shionOpenCitationFileAction) private var openCitationFileAction

    public init(
        answerID: String,
        sources: [IndexedCitationSource],
        selectedNumber: Binding<Int?>,
        shion: Shion,
        talk: Talk,
        compact: Bool = false,
        language: ShionLanguage = .zhHans,
        palette: RebornPalette = RebornPalette(.light),
        contrast: ColorSchemeContrast = .standard
    ) {
        self.answerID = answerID
        self.sources = sources
        self._selectedNumber = selectedNumber
        self.shion = shion
        self.talk = talk
        self.compact = compact
        self.language = language
        self.palette = palette
        self.contrast = contrast
    }

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private func isPresentedBinding(for number: Int) -> Binding<Bool> {
        Binding(
            get: { selectedNumber == number },
            set: { isPresented in
                if isPresented {
                    selectedNumber = number
                } else if selectedNumber == number {
                    selectedNumber = nil
                }
            }
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            CitationPillFlowLayout(
                horizontalSpacing: compact ? 6 : 7,
                verticalSpacing: compact ? 6 : 7
            ) {
                ForEach(sources) { item in
                    citationPillButton(for: item)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if compact,
               let activeNumber = selectedNumber,
               let activeItem = sources.first(where: { $0.number == activeNumber }) {
                CitationDetailPopoverView(
                    answerID: answerID,
                    item: activeItem,
                    shion: shion,
                    talk: talk,
                    compact: true,
                    language: language,
                    palette: palette,
                    contrast: contrast,
                    onDismiss: {
                        if selectedNumber == activeItem.number {
                            selectedNumber = nil
                        }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func citationPillButton(for item: IndexedCitationSource) -> some View {
        let isSelected = (selectedNumber == item.number)
        let isFound = item.source.cite.found
        let location = CitationSupport.formatLocation(for: item.source.cite, language: language)
        let pillID = "shion.talk.source.\(answerID).\(item.number)"
        let axLabel = CitationSupport.badgeAccessibilityLabel(for: item, language: language)
        let fill = isSelected ? palette.accent.opacity(0.14) : palette.codeBlock
        let stroke: Color = if isSelected {
            palette.accent
        } else if isFound {
            palette.hairline
        } else {
            palette.inkSecondary.opacity(0.42)
        }

        let button = Button {
            selectedNumber = (selectedNumber == item.number) ? nil : item.number
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: item.badgeText)
                    .font(.system(size: compact ? 11.0 : 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isFound ? palette.accent : palette.inkSecondary)
                    .layoutPriority(1)

                if !item.source.cite.name.isEmpty {
                    Text(verbatim: item.source.cite.name)
                        .font(.system(size: compact ? 11.5 : 12.0, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: compact ? 160 : 210, alignment: .leading)
                }

                if let location, !location.isEmpty {
                    Text(verbatim: "·")
                        .font(.system(size: compact ? 11.0 : 11.5, weight: .regular))
                        .foregroundStyle(palette.inkMuted)
                        .accessibilityHidden(true)
                        .layoutPriority(1)

                    Text(verbatim: location)
                        .font(.system(size: compact ? 11.0 : 11.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .padding(.horizontal, compact ? 9 : 10.5)
            .padding(.vertical, compact ? 4.5 : 5)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: borderWidth))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe(pillID)
        .accessibilityLabel(axLabel)
        .accessibilityIdentifier(pillID)

        if compact {
            button
        } else {
            button.popover(isPresented: isPresentedBinding(for: item.number), arrowEdge: .bottom) {
                CitationDetailPopoverView(
                    answerID: answerID,
                    item: item,
                    shion: shion,
                    talk: talk,
                    compact: false,
                    language: language,
                    palette: palette,
                    contrast: contrast,
                    onDismiss: {
                        if selectedNumber == item.number {
                            selectedNumber = nil
                        }
                    }
                )
                .environment(\.shionOpenCitationFileAction, openCitationFileAction)
                .environment(\.shionLanguage, language)
                .environment(\.shionLanguageOverride, language)
                .environment(\.locale, language.locale)
                .environment(\.colorScheme, palette.colorScheme)
                .preferredColorScheme(palette.colorScheme)
            }
        }
    }
}

// MARK: - Citation Detail Popover & Compact Inline Card View

public struct CitationDetailPopoverView: View {
    public let answerID: String
    public let item: IndexedCitationSource
    public let shion: Shion
    public let talk: Talk
    public var compact: Bool
    public var language: ShionLanguage
    public var palette: RebornPalette
    public var contrast: ColorSchemeContrast
    public var onDismiss: (@MainActor () -> Void)?

    @Environment(\.shionOpenCitationFileAction) private var openCitationFileAction
    @State private var isOpening = false
    @State private var openErrorMessage: String?
    @State private var openTask: Task<Void, Never>?

    public init(
        answerID: String,
        item: IndexedCitationSource,
        shion: Shion,
        talk: Talk,
        compact: Bool = false,
        language: ShionLanguage = .zhHans,
        palette: RebornPalette = RebornPalette(.light),
        contrast: ColorSchemeContrast = .standard,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        self.answerID = answerID
        self.item = item
        self.shion = shion
        self.talk = talk
        self.compact = compact
        self.language = language
        self.palette = palette
        self.contrast = contrast
        self.onDismiss = onDismiss
    }

    private var cite: Cite {
        item.source.cite
    }

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private var detailID: String {
        "shion.talk.sourceDetail.\(answerID).\(item.number)"
    }

    private var quoteID: String {
        "shion.talk.sourceQuote.\(answerID).\(item.number)"
    }

    private var openButtonID: String {
        "shion.talk.sourceOpen.\(answerID).\(item.number)"
    }

    private var errorID: String {
        "shion.talk.sourceError.\(answerID).\(item.number)"
    }

    private var needsScrollableQuote: Bool {
        cite.quote.count > 420 || cite.quote.reduce(into: 0) { count, ch in
            if ch == "\n" { count += 1 }
        } > 8
    }

    public var body: some View {
        let location = CitationSupport.formatLocation(for: cite, language: language)
        let cardShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        let content = VStack(alignment: .leading, spacing: 11) {
            // Header row: badge pill + filename + optional page / timestamp location
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: item.badgeText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(cite.found ? palette.accent : palette.inkSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        cite.found ? palette.accent.opacity(0.14) : palette.codeBlock,
                        in: Capsule()
                    )

                Text(verbatim: cite.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if let location, !location.isEmpty {
                    Text(verbatim: location)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }

            // Verification status row
            if cite.found {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)

                    Text(ShionL10n.string("talk.cite.verified", language: language))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.accent)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                            .accessibilityHidden(true)

                        Text(ShionL10n.string("talk.cite.unverified", language: language))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                    }

                    Text(ShionL10n.string("talk.cite.unverified_detail", language: language))
                        .font(.system(size: 11.5, weight: .regular))
                        .lineSpacing(2.5)
                        .foregroundStyle(palette.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Verbatim quote excerpt callout
            quoteCalloutView

            // Localized file fetch/open error banner (if any)
            if let openErrorMessage {
                let errorShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)

                    Text(verbatim: openErrorMessage)
                        .font(.system(size: 12, weight: .regular))
                        .lineSpacing(2.5)
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.codeBlock, in: errorShape)
                .overlay(errorShape.strokeBorder(palette.accent.opacity(0.38), lineWidth: 1))
                .shionDebugFrameProbe(errorID)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(openErrorMessage)
                .accessibilityIdentifier(errorID)
            }

            // Footer action row: Open Original button
            HStack {
                openOriginalButton
                Spacer(minLength: 0)
            }
        }
        .padding(compact ? 12 : 14)

        if compact {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.paper, in: cardShape)
                .overlay(cardShape.strokeBorder(palette.hairline, lineWidth: borderWidth))
                .shionDebugFrameProbe(detailID)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(detailID)
                .onDisappear {
                    openTask?.cancel()
                    openTask = nil
                }
        } else {
            content
                .frame(width: 340, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(palette.paper)
                .shionDebugFrameProbe(detailID)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(detailID)
                #if os(macOS)
                .onExitCommand {
                    onDismiss?()
                }
                #endif
                .onDisappear {
                    openTask?.cancel()
                    openTask = nil
                }
        }
    }

    @ViewBuilder
    private var quoteCalloutView: some View {
        let quoteShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let quoteBody = HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                .fill(cite.found ? palette.accent : palette.inkSecondary.opacity(0.65))
                .frame(width: 2.5)

            Text(verbatim: cite.quote)
                .font(ShionTheme.editorialSerifFont(size: 13.5, weight: .regular, language: language))
                .lineSpacing(ShionTheme.editorialLineSpacing(for: 13.5, language: language))
                .foregroundStyle(palette.inkPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .shionDebugFrameProbe(quoteID)
                .accessibilityIdentifier(quoteID)
        }
        .padding(10)

        if needsScrollableQuote {
            ScrollView(.vertical) {
                quoteBody
            }
            .frame(maxHeight: compact ? 160 : 220)
            .background(palette.codeBlock.opacity(0.7), in: quoteShape)
            .overlay(quoteShape.strokeBorder(palette.hairline, lineWidth: 1))
        } else {
            quoteBody
                .background(palette.codeBlock.opacity(0.7), in: quoteShape)
                .overlay(quoteShape.strokeBorder(palette.hairline, lineWidth: 1))
        }
    }

    private var openOriginalButton: some View {
        let isDisabled = cite.fileId.isEmpty || isOpening
        let buttonTitle = isOpening
            ? ShionL10n.string("talk.cite.opening_original", language: language)
            : ShionL10n.string("talk.cite.open_original", language: language)

        return Button {
            triggerOpenOriginal()
        } label: {
            HStack(spacing: 6) {
                if isOpening {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11.5, weight: .semibold))
                        .accessibilityHidden(true)
                }

                Text(buttonTitle)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(isDisabled ? palette.inkMuted : palette.accent)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(palette.composerCard, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isDisabled ? palette.hairline : palette.accent.opacity(0.38),
                    lineWidth: borderWidth
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .shionDebugFrameProbe(openButtonID)
        .accessibilityLabel(buttonTitle)
        .accessibilityIdentifier(openButtonID)
    }

    private func triggerOpenOriginal() {
        guard !cite.fileId.isEmpty, !isOpening else { return }
        guard let attached = CitationSupport.resolveAttachedFile(for: cite, in: talk) else {
            openErrorMessage = Problem(.fileUnreadable, ["name": cite.name])
                .localizedDescription(in: language, models: shion.models)
            return
        }

        isOpening = true
        openErrorMessage = nil
        openTask?.cancel()
        openTask = Task { @MainActor in
            defer { isOpening = false }
            do throws(ServerError) {
                let url = try await shion.file(attached)
                guard !Task.isCancelled else { return }
                if let openCitationFileAction {
                    openCitationFileAction(attached, url)
                } else {
                    #if os(macOS)
                    NSWorkspace.shared.open(url)
                    #endif
                }
            } catch {
                guard !Task.isCancelled else { return }
                let problem: Problem
                switch error {
                case .unreachable(let p), .unpaired(let p), .refused(_, let p):
                    problem = p
                }
                openErrorMessage = problem.localizedDescription(in: language, models: shion.models)
            }
        }
    }
}

// MARK: - Wrapping Horizontal Pill Flow Layout

private struct CitationPillFlowLayout: SwiftUI.Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    private struct Placement {
        let origin: CGPoint
        let size: CGSize
    }

    private func computeLayout(
        maxWidth: CGFloat?,
        subviews: Subviews
    ) -> (placements: [Placement], totalSize: CGSize) {
        guard !subviews.isEmpty else {
            return ([], .zero)
        }
        let limit = (maxWidth?.isFinite == true && (maxWidth ?? 0) > 0) ? maxWidth! : .infinity
        var placements: [Placement] = []
        placements.reserveCapacity(subviews.count)

        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let natural = subview.sizeThatFits(
                ProposedViewSize(width: limit.isFinite ? limit : nil, height: nil)
            )
            let itemWidth = limit.isFinite ? min(limit, ceil(natural.width)) : ceil(natural.width)
            let itemHeight = ceil(natural.height)

            if cursorX > 0 && cursorX + itemWidth > limit {
                cursorX = 0
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            }

            placements.append(
                Placement(
                    origin: CGPoint(x: cursorX, y: cursorY),
                    size: CGSize(width: itemWidth, height: itemHeight)
                )
            )
            usedWidth = max(usedWidth, cursorX + itemWidth)
            cursorX += itemWidth + horizontalSpacing
            rowHeight = max(rowHeight, itemHeight)
        }

        return (
            placements,
            CGSize(width: usedWidth, height: cursorY + rowHeight)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        computeLayout(maxWidth: proposal.width, subviews: subviews).totalSize
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = computeLayout(maxWidth: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() where index < result.placements.count {
            let item = result.placements[index]
            subview.place(
                at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
            )
        }
    }
}
