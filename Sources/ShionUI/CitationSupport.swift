import Foundation
import Prose
import ShionKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Testable Original-File & Web-URL Open Environment Actions

public typealias ShionOpenCitationFileHandler = @MainActor (Attached, URL) -> Void
public typealias ShionOpenWebURLHandler = @MainActor (URL) -> Void

private struct ShionOpenCitationFileActionKey: EnvironmentKey {
    static var defaultValue: ShionOpenCitationFileHandler? { nil }
}

private struct ShionOpenWebURLActionKey: EnvironmentKey {
    static var defaultValue: ShionOpenWebURLHandler? { nil }
}

extension EnvironmentValues {
    public var shionOpenCitationFileAction: ShionOpenCitationFileHandler? {
        get { self[ShionOpenCitationFileActionKey.self] }
        set { self[ShionOpenCitationFileActionKey.self] = newValue }
    }

    public var shionOpenWebURLAction: ShionOpenWebURLHandler? {
        get { self[ShionOpenWebURLActionKey.self] }
        set { self[ShionOpenWebURLActionKey.self] = newValue }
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
        guard !blocks.allSatisfy({ $0.cites.isEmpty }) else {
            self.displayedSources = []
            return
        }

        var shownMarksForCitedBlocks: [[String]] = []
        shownMarksForCitedBlocks.reserveCapacity(blocks.count)
        var allShownMarks: Set<String> = []

        for (index, block) in blocks.enumerated() where !block.cites.isEmpty {
            let marks: [String]
            let declaredMarks = Set(block.cites.map(\.mark))
            if case .text(let text) = block.kind, !text.isEmpty {
                let finished = forceFinished
                    || !ConversationLineRow.isGrowingTextBlock(at: index, in: blocks, phase: phase)
                let tree = Prose.parse(text, finished: finished, cites: declaredMarks)
                marks = Prose.marks(tree)
            } else {
                marks = []
            }

            shownMarksForCitedBlocks.append(marks)
            for mark in marks where declaredMarks.contains(mark) {
                allShownMarks.insert(mark)
            }
        }

        guard !allShownMarks.isEmpty else {
            self.displayedSources = []
            return
        }

        var citedBlockCursor = 0
        let ordered = blocks.sources { _ in
            defer { citedBlockCursor += 1 }
            guard citedBlockCursor < shownMarksForCitedBlocks.count else { return [] }
            return shownMarksForCitedBlocks[citedBlockCursor]
        }

        let visible = ordered.filter { source in
            source.marks.contains(where: allShownMarks.contains)
        }

        self.displayedSources = visible.enumerated().map { offset, source in
            IndexedCitationSource(number: offset + 1, source: source)
        }
    }

    internal init(answered: Answered, forceFinished: Bool = false) {
        self.init(
            blocks: answered.blocks,
            phase: answered.phase,
            forceFinished: forceFinished
        )
    }

    public func badges(for block: Block) -> [String: IndexedCitationSource] {
        guard !displayedSources.isEmpty, !block.cites.isEmpty else {
            return [:]
        }
        let validMarks = Set(block.cites.map(\.mark))
        var mapped: [String: IndexedCitationSource] = [:]
        mapped.reserveCapacity(validMarks.count)
        for item in displayedSources {
            for mark in item.source.marks where validMarks.contains(mark) && mapped[mark] == nil {
                mapped[mark] = item
            }
        }
        return mapped
    }

    public func labels(for block: Block) -> [String: String] {
        badges(for: block).mapValues(\.badgeText)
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
            return ShionL10n.format("talk.cite.page", page, language: resolved)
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
            let metaHTML = footnoteHTMLMetadata(for: item.source.cite, language: resolved)
            let quote = normalizeQuoteLineEndings(item.source.cite.quote)
            if metaHTML.isEmpty {
                return "<li><strong>\(escapeHTML(item.badgeText))</strong> \(escapeHTML(quote))</li>"
            }
            return "<li><strong>\(escapeHTML(item.badgeText))</strong> \(metaHTML)\(escapeHTML(itemSeparator))\(escapeHTML(quote))</li>"
        }.joined()

        return "<hr><p><strong>\(escapeHTML(heading))</strong></p><ul>\(itemsHTML)</ul>"
    }

    @MainActor
    internal static func openCitationFile(
        _ attached: Attached,
        at url: URL,
        customHandler: ShionOpenCitationFileHandler?
    ) {
        if let customHandler {
            customHandler(attached, url)
        } else {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
        }
    }

    @MainActor
    internal static func openWebURL(
        _ url: URL,
        customHandler: ShionOpenWebURLHandler?
    ) {
        if let customHandler {
            customHandler(url)
        } else {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
        }
    }

    internal static func badgeAccessibilityLabel(
        for item: IndexedCitationSource,
        language: ShionLanguage
    ) -> String {
        let resolved = language.resolved()
        let cite = item.source.cite
        let location = formatLocation(for: cite, language: resolved)
        let hostPart: String? = if cite.url != nil,
                                   let host = cite.link?.host(),
                                   !host.isEmpty,
                                   host != cite.name {
            host
        } else {
            nil
        }
        let targetParts = [cite.name.isEmpty ? nil : cite.name, hostPart, location].compactMap { $0 }
        let targetSummary = targetParts.isEmpty ? item.badgeText : targetParts.joined(separator: " · ")
        return ShionL10n.format(
            cite.found ? "talk.cite.badge_accessibility" : "talk.cite.badge_unverified_accessibility",
            item.number,
            targetSummary,
            language: resolved
        )
    }

    // MARK: - Private Formatting Helpers

    private static func footnoteMetadata(for cite: Cite, language: ShionLanguage) -> String {
        let namePart: String? = cite.name.isEmpty ? nil : cite.name
        let linkPart: String? = cite.link?.absoluteString
        let locationPart = formatLocation(for: cite, language: language)
        let verificationPart: String? = cite.found
            ? nil
            : ShionL10n.string("talk.cite.unverified", language: language)
        return [namePart, linkPart, locationPart, verificationPart].compactMap { $0 }.joined(separator: " · ")
    }

    private static func footnoteHTMLMetadata(for cite: Cite, language: ShionLanguage) -> String {
        guard let link = cite.link else {
            return escapeHTML(footnoteMetadata(for: cite, language: language))
        }
        let namePart: String? = cite.name.isEmpty ? nil : escapeHTML(cite.name)
        let escapedURL = escapeHTML(link.absoluteString)
        let linkPart = "<a href=\"\(escapedURL)\">\(escapedURL)</a>"
        let locationPart = formatLocation(for: cite, language: language).map(escapeHTML)
        let verificationPart: String? = cite.found
            ? nil
            : escapeHTML(ShionL10n.string("talk.cite.unverified", language: language))
        return [namePart, linkPart, locationPart, verificationPart].compactMap { $0 }.joined(separator: " · ")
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
    @Environment(\.shionOpenWebURLAction) private var openWebURLAction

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
                verticalSpacing: compact ? 6 : 7,
                widestItem: compact ? 240 : 300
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
                .inPopover(opening: openCitationFileAction, openingWebURL: openWebURLAction)
            }
        }
    }
}

// MARK: - Citation Detail Popover & Compact Inline Card View

extension CitationDetailPopoverView {
    /// 浮层是另一扇窗：语言、深浅色、打开原件与原网址的动作一起带过去，按 Esc 收起。
    func inPopover(
        opening action: ShionOpenCitationFileHandler?,
        openingWebURL webAction: ShionOpenWebURLHandler? = nil
    ) -> some View {
        environment(\.shionOpenCitationFileAction, action)
            .environment(\.shionOpenWebURLAction, webAction)
            .environment(\.shionLanguage, language)
            .environment(\.shionLanguageOverride, language)
            .environment(\.locale, language.locale)
            .environment(\.colorScheme, palette.colorScheme)
            .preferredColorScheme(palette.colorScheme)
            .modifier(ClosesOnEscape { onDismiss?() })
    }
}

private struct ClosesOnEscape: ViewModifier {
    let close: @MainActor () -> Void
    #if os(macOS)
    @State private var watching: Any?
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onAppear {
                watching = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53 else { return event }
                    close()
                    return nil
                }
            }
            .onDisappear {
                if let watching { NSEvent.removeMonitor(watching) }
                watching = nil
            }
        #else
        content
        #endif
    }
}

/// 正文里的小标点在哪，说明就从哪弹出来。长回答里，底下那排早就不在眼前了。
///
/// 回答在窗口里的位置滚一下就变，所以记在这里，不放进会引起重画的状态。
@MainActor
final class CitationClick {
    var origin = CGPoint.zero

    /// 这一下鼠标点在回答的哪里。键盘、读屏点的没有位置。
    var spot: CGRect? {
        #if os(macOS)
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown,
              let content = event.window?.contentView else { return nil }
        var point = content.convert(event.locationInWindow, from: nil)
        if !content.isFlipped { point.y = content.bounds.height - point.y }
        return CGRect(x: point.x - origin.x - 8, y: point.y - origin.y - 9, width: 16, height: 18)
        #else
        return nil
        #endif
    }
}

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
    @Environment(\.shionOpenWebURLAction) private var openWebURLAction
    @State private var isOpening = false
    @State private var openErrorMessage: String?
    @State private var openTask: Task<Void, Never>?
    @State private var openToken = UUID()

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

    private var isWebCitation: Bool {
        cite.url != nil
    }

    private var webDomainHost: String? {
        guard isWebCitation, let host = cite.link?.host(), !host.isEmpty else {
            return nil
        }
        return host
    }

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private var detailID: String {
        "shion.talk.sourceDetail.\(answerID).\(item.number)"
    }

    private var domainID: String {
        "shion.talk.sourceDomain.\(answerID).\(item.number)"
    }

    private var quoteID: String {
        "shion.talk.sourceQuote.\(answerID).\(item.number)"
    }

    private var openButtonID: String {
        "shion.talk.sourceOpen.\(answerID).\(item.number)"
    }

    private var linkButtonID: String {
        "shion.talk.sourceLink.\(answerID).\(item.number)"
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
            // Header row: badge pill + filename (+ subtle domain for web citations) + optional page / timestamp location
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

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(verbatim: cite.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)

                    if let host = webDomainHost {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 10.5, weight: .regular))
                                .foregroundStyle(palette.inkMuted)
                                .accessibilityHidden(true)

                            Text(verbatim: host)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .shionDebugFrameProbe(domainID)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(host)
                        .accessibilityIdentifier(domainID)
                    }
                }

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

            // Footer action row: Open Original / Open Snapshot + optional Open Web Page
            CitationPillFlowLayout(
                horizontalSpacing: 8,
                verticalSpacing: 6,
                widestItem: 312
            ) {
                openOriginalButton
                if let link = cite.link {
                    openWebPageButton(for: link)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
                    openToken = UUID()
                    isOpening = false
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
                    openToken = UUID()
                    isOpening = false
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
        let buttonTitle: String = if isOpening {
            ShionL10n.string(
                isWebCitation ? "talk.cite.opening_snapshot" : "talk.cite.opening_original",
                language: language
            )
        } else {
            ShionL10n.string(
                isWebCitation ? "talk.cite.open_snapshot" : "talk.cite.open_original",
                language: language
            )
        }
        let symbolName = isWebCitation ? "doc.text" : "arrow.up.forward.app"

        return Button {
            triggerOpenOriginal()
        } label: {
            HStack(spacing: 5.5) {
                if isOpening {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .accessibilityHidden(true)
                }

                Text(buttonTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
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

    private func openWebPageButton(for link: URL) -> some View {
        let buttonTitle = ShionL10n.string("talk.cite.open_web_page", language: language)

        return Button {
            CitationSupport.openWebURL(link, customHandler: openWebURLAction)
        } label: {
            HStack(spacing: 5.5) {
                Image(systemName: "globe")
                    .font(.system(size: 11.5, weight: .medium))
                    .accessibilityHidden(true)

                Text(buttonTitle)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(palette.composerCard, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    palette.hairline,
                    lineWidth: borderWidth
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(link.absoluteString)
        .shionDebugFrameProbe(linkButtonID)
        .accessibilityLabel(buttonTitle)
        .accessibilityIdentifier(linkButtonID)
    }

    private func triggerOpenOriginal() {
        guard !cite.fileId.isEmpty, !isOpening else { return }
        let attached = Attached(cite)
        let token = UUID()

        isOpening = true
        openErrorMessage = nil
        openTask?.cancel()
        openToken = token
        openTask = Task { @MainActor in
            defer {
                if openToken == token {
                    isOpening = false
                    openTask = nil
                }
            }
            do throws(ServerError) {
                let url = try await shion.file(attached)
                guard !Task.isCancelled, openToken == token else { return }
                CitationSupport.openCitationFile(attached, at: url, customHandler: openCitationFileAction)
            } catch {
                guard !Task.isCancelled, openToken == token else { return }
                openErrorMessage = error.problem.localizedDescription(in: language, models: shion.models)
            }
        }
    }
}

// MARK: - Wrapping Horizontal Pill Flow Layout

private struct CitationPillFlowLayout: SwiftUI.Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat
    let widestItem: CGFloat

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
        // 系统会拿 0 来问最窄能到多窄。当成不限宽来答，窗口小的时候整个界面都会被撑出去。
        let limit = maxWidth ?? .infinity
        var placements: [Placement] = []
        placements.reserveCapacity(subviews.count)

        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let natural = subview.sizeThatFits(ProposedViewSize(width: min(limit, widestItem), height: nil))
            let itemWidth = min(limit, ceil(natural.width))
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
