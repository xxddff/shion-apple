import Foundation
import SwiftUI
import ShionKit
#if os(macOS)
import AppKit
#endif

// MARK: - Structured Markdown Block Model & Streaming-Safe Parser

enum EditorialMarkdownBlock: Equatable, Sendable {
    struct UnorderedItem: Equatable, Sendable {
        let indentLevel: Int
        let text: String
    }

    struct OrderedItem: Equatable, Sendable {
        let indentLevel: Int
        let marker: String
        let text: String
    }

    case heading(level: Int, text: String)
    case paragraph(String)
    case codeBlock(language: String?, code: String, isClosed: Bool)
    case blockquote([EditorialMarkdownBlock])
    case unorderedList([UnorderedItem])
    case orderedList([OrderedItem])
    case thematicBreak
}

enum EditorialMarkdownParser {
    private static let maxBlockquoteDepth = 3

    static func parse(_ raw: String, depth: Int = 0) -> [EditorialMarkdownBlock] {
        guard !raw.isEmpty else { return [] }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [EditorialMarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]

            if isBlank(line) {
                index += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~, including unclosed trailing fence while streaming)
            if let fence = parseOpeningFence(line) {
                index += 1
                var codeLines: [String] = []
                var closed = false
                while index < lines.count {
                    let candidate = lines[index]
                    if isClosingFence(candidate, marker: fence.marker, minCount: fence.count) {
                        closed = true
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                blocks.append(
                    .codeBlock(
                        language: fence.language,
                        code: codeLines.joined(separator: "\n"),
                        isClosed: closed
                    )
                )
                continue
            }

            // 2. Thematic break (---, ***, ___)
            if isThematicBreak(line) {
                blocks.append(.thematicBreak)
                index += 1
                continue
            }

            // 3. ATX Heading (# ... ######)
            if let heading = parseATXHeading(line) {
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            // 4. Blockquote (> ...)
            if let firstQuoted = stripBlockquotePrefix(line) {
                var quotedLines: [String] = [firstQuoted]
                index += 1
                while index < lines.count, let nextQuoted = stripBlockquotePrefix(lines[index]) {
                    quotedLines.append(nextQuoted)
                    index += 1
                }
                let innerSource = quotedLines.joined(separator: "\n")
                if depth < maxBlockquoteDepth {
                    let nested = parse(innerSource, depth: depth + 1)
                    if !nested.isEmpty {
                        blocks.append(.blockquote(nested))
                    }
                } else {
                    let fallbackText = innerSource.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fallbackText.isEmpty {
                        blocks.append(.blockquote([.paragraph(fallbackText)]))
                    }
                }
                continue
            }

            // 5. Unordered list (- , * , + , • )
            if let firstBullet = parseUnorderedItem(line) {
                var items: [EditorialMarkdownBlock.UnorderedItem] = [firstBullet]
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if isBlank(candidate) || startsNonListBlock(candidate) || parseOrderedItem(candidate) != nil {
                        break
                    }
                    if let nextItem = parseUnorderedItem(candidate) {
                        items.append(nextItem)
                        index += 1
                    } else if leadingSpaceCount(candidate) >= 2, let last = items.popLast() {
                        let continuation = candidate.trimmingCharacters(in: .whitespaces)
                        items.append(
                            EditorialMarkdownBlock.UnorderedItem(
                                indentLevel: last.indentLevel,
                                text: last.text + "\n" + continuation
                            )
                        )
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.unorderedList(items))
                continue
            }

            // 6. Ordered list (1. , 2. , 1) )
            if let firstOrdered = parseOrderedItem(line) {
                var items: [EditorialMarkdownBlock.OrderedItem] = [firstOrdered]
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if isBlank(candidate) || startsNonListBlock(candidate) || parseUnorderedItem(candidate) != nil {
                        break
                    }
                    if let nextItem = parseOrderedItem(candidate) {
                        items.append(nextItem)
                        index += 1
                    } else if leadingSpaceCount(candidate) >= 2, let last = items.popLast() {
                        let continuation = candidate.trimmingCharacters(in: .whitespaces)
                        items.append(
                            EditorialMarkdownBlock.OrderedItem(
                                indentLevel: last.indentLevel,
                                marker: last.marker,
                                text: last.text + "\n" + continuation
                            )
                        )
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items))
                continue
            }

            // 7. Editorial prose paragraph
            var paragraphLines: [String] = [line]
            index += 1
            while index < lines.count {
                let candidate = lines[index]
                if isBlank(candidate) || startsBlockConstruct(candidate) {
                    break
                }
                paragraphLines.append(candidate)
                index += 1
            }
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.allSatisfy(\.isWhitespace) {
                blocks.append(.paragraph(joined))
            }
        }

        return blocks
    }

    // MARK: - Line Matchers

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func leadingSpaceCount(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " {
                count += 1
            } else if ch == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }

    private static func dropUpToThreeLeadingSpaces(_ line: String) -> Substring? {
        var spaces = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " {
            spaces += 1
            if spaces > 3 { return nil }
            idx = line.index(after: idx)
        }
        return line[idx...]
    }

    private static func startsNonListBlock(_ line: String) -> Bool {
        parseOpeningFence(line) != nil
            || isThematicBreak(line)
            || parseATXHeading(line) != nil
            || stripBlockquotePrefix(line) != nil
    }

    private static func startsBlockConstruct(_ line: String) -> Bool {
        startsNonListBlock(line)
            || parseUnorderedItem(line) != nil
            || parseOrderedItem(line) != nil
    }

    private static func parseOpeningFence(_ line: String) -> (marker: Character, count: Int, language: String?)? {
        guard let trimmedLead = dropUpToThreeLeadingSpaces(line),
              let first = trimmedLead.first,
              first == "`" || first == "~"
        else {
            return nil
        }
        var idx = trimmedLead.startIndex
        var count = 0
        while idx < trimmedLead.endIndex, trimmedLead[idx] == first {
            count += 1
            idx = trimmedLead.index(after: idx)
        }
        guard count >= 3 else { return nil }
        let remainder = trimmedLead[idx...]
        // Backtick code fence info strings cannot contain backticks (prevents matching inline ```code```)
        if first == "`", remainder.contains("`") {
            return nil
        }
        let info = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = info.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (first, count, (language?.isEmpty == false) ? language : nil)
    }

    private static func isClosingFence(_ line: String, marker: Character, minCount: Int) -> Bool {
        guard let trimmedLead = dropUpToThreeLeadingSpaces(line),
              trimmedLead.first == marker
        else {
            return false
        }
        var idx = trimmedLead.startIndex
        var count = 0
        while idx < trimmedLead.endIndex, trimmedLead[idx] == marker {
            count += 1
            idx = trimmedLead.index(after: idx)
        }
        guard count >= minCount else { return false }
        return trimmedLead[idx...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        guard let trimmedLead = dropUpToThreeLeadingSpaces(line),
              let first = trimmedLead.first,
              first == "-" || first == "*" || first == "_"
        else {
            return false
        }
        var count = 0
        for ch in trimmedLead {
            if ch == first {
                count += 1
            } else if ch == " " || ch == "\t" {
                continue
            } else {
                return false
            }
        }
        return count >= 3
    }

    private static func parseATXHeading(_ line: String) -> (level: Int, text: String)? {
        guard let trimmedLead = dropUpToThreeLeadingSpaces(line),
              trimmedLead.first == "#"
        else {
            return nil
        }
        var idx = trimmedLead.startIndex
        var level = 0
        while idx < trimmedLead.endIndex, trimmedLead[idx] == "#" {
            level += 1
            if level > 6 { return nil }
            idx = trimmedLead.index(after: idx)
        }
        guard idx == trimmedLead.endIndex || trimmedLead[idx] == " " || trimmedLead[idx] == "\t" else {
            return nil
        }
        var body = String(trimmedLead[idx...]).trimmingCharacters(in: .whitespaces)
        // Strip optional closing ` ###` sequence when preceded by whitespace
        if let spaceHashRange = body.range(of: #"\s+#+\s*$"#, options: .regularExpression) {
            body.removeSubrange(spaceHashRange)
        } else if body.allSatisfy({ $0 == "#" }) {
            body = ""
        }
        return (level, body)
    }

    private static func stripBlockquotePrefix(_ line: String) -> String? {
        guard let trimmedLead = dropUpToThreeLeadingSpaces(line),
              trimmedLead.first == ">"
        else {
            return nil
        }
        var after = trimmedLead.dropFirst()
        if after.first == " " || after.first == "\t" {
            after = after.dropFirst()
        }
        return String(after)
    }

    private static func parseUnorderedItem(_ line: String) -> EditorialMarkdownBlock.UnorderedItem? {
        let indentSpaces = leadingSpaceCount(line)
        let stripped = line.drop { $0 == " " || $0 == "\t" }
        guard let marker = stripped.first,
              marker == "-" || marker == "*" || marker == "+" || marker == "•"
        else {
            return nil
        }
        let afterMarker = stripped.dropFirst()
        guard let sep = afterMarker.first, sep == " " || sep == "\t" else {
            return nil
        }
        let content = String(afterMarker.dropFirst()).trimmingCharacters(in: .whitespaces)
        let indentLevel = min(3, max(0, indentSpaces / 2))
        return EditorialMarkdownBlock.UnorderedItem(indentLevel: indentLevel, text: content)
    }

    private static func parseOrderedItem(_ line: String) -> EditorialMarkdownBlock.OrderedItem? {
        let indentSpaces = leadingSpaceCount(line)
        let stripped = line.drop { $0 == " " || $0 == "\t" }
        var idx = stripped.startIndex
        var digitCount = 0
        while idx < stripped.endIndex, stripped[idx].isASCII, stripped[idx].isNumber {
            digitCount += 1
            if digitCount > 9 { return nil }
            idx = stripped.index(after: idx)
        }
        guard digitCount >= 1, idx < stripped.endIndex else { return nil }
        let delimiter = stripped[idx]
        guard delimiter == "." || delimiter == ")" else { return nil }
        let afterDelimiter = stripped[stripped.index(after: idx)...]
        guard let sep = afterDelimiter.first, sep == " " || sep == "\t" else {
            return nil
        }
        let marker = String(stripped[..<stripped.index(after: idx)])
        let content = String(afterDelimiter.dropFirst()).trimmingCharacters(in: .whitespaces)
        let indentLevel = min(3, max(0, indentSpaces / 2))
        return EditorialMarkdownBlock.OrderedItem(
            indentLevel: indentLevel,
            marker: marker,
            text: content
        )
    }
}

// MARK: - Editorial Markdown & Fenced Code Renderer

public struct EditorialMarkdownView: View {
    public let markdown: String
    public var compact: Bool

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(_ markdown: String, compact: Bool = false) {
        self.markdown = markdown
        self.compact = compact
    }

    private var activeLanguage: ShionLanguage {
        if let languageOverride {
            return languageOverride.resolved()
        }
        if environmentLanguage != .system {
            return environmentLanguage.resolved()
        }
        return ShionLocaleManager.shared.resolvedLanguage
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette
        let blocks = EditorialMarkdownParser.parse(markdown)

        VStack(alignment: .leading, spacing: compact ? 10 : 13) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                EditorialMarkdownBlockView(
                    block: block,
                    compact: compact,
                    language: lang,
                    palette: p,
                    contrast: colorSchemeContrast
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EditorialMarkdownBlockView: View {
    let block: EditorialMarkdownBlock
    let compact: Bool
    let language: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast

    private var bodyFontSize: CGFloat {
        compact ? 14.5 : 15.5
    }

    private func headingSize(for level: Int) -> CGFloat {
        switch level {
        case 1:
            return compact ? 19.5 : 22.0
        case 2:
            return compact ? 17.5 : 19.5
        case 3:
            return compact ? 16.0 : 17.5
        default:
            return compact ? 15.0 : 16.0
        }
    }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            ShionTheme.inlineMarkdownText(text, language: language)
                .shionEditorialSerif(size: headingSize(for: level), weight: .semibold, language: language)
                .foregroundStyle(palette.inkPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 2 ? (compact ? 2 : 4) : 1)

        case .paragraph(let text):
            ShionTheme.inlineMarkdownText(text, language: language)
                .shionEditorialSerif(size: bodyFontSize, weight: .regular, language: language)
                .foregroundStyle(palette.inkPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case .codeBlock(let codeLanguage, let code, _):
            EditorialCodeBlockView(
                codeLanguage: codeLanguage,
                code: code,
                compact: compact,
                uiLanguage: language,
                palette: palette,
                contrast: contrast
            )

        case .blockquote(let innerBlocks):
            HStack(alignment: .top, spacing: compact ? 10 : 13) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(palette.accent.opacity(0.55))
                    .frame(width: 2.5)

                VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                    ForEach(Array(innerBlocks.enumerated()), id: \.offset) { _, nested in
                        EditorialMarkdownBlockView(
                            block: nested,
                            compact: compact,
                            language: language,
                            palette: palette,
                            contrast: contrast
                        )
                    }
                }
                .opacity(0.94)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)

        case .unorderedList(let items):
            VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5.5, height: 5.5)
                            .offset(y: -2)
                            .accessibilityHidden(true)

                        ShionTheme.inlineMarkdownText(item.text, language: language)
                            .shionEditorialSerif(size: bodyFontSize, weight: .regular, language: language)
                            .foregroundStyle(palette.inkPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 4 + CGFloat(item.indentLevel) * 16)
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(verbatim: item.marker)
                            .font(.system(size: compact ? 13.5 : 14.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                            .frame(minWidth: 18, alignment: .trailing)

                        ShionTheme.inlineMarkdownText(item.text, language: language)
                            .shionEditorialSerif(size: bodyFontSize, weight: .regular, language: language)
                            .foregroundStyle(palette.inkPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 2 + CGFloat(item.indentLevel) * 16)
                }
            }

        case .thematicBreak:
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)
                .padding(.vertical, compact ? 4 : 6)
                .accessibilityHidden(true)
        }
    }
}

private struct EditorialCodeBlockView: View {
    let codeLanguage: String?
    let code: String
    let compact: Bool
    let uiLanguage: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast

    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private var headerTitle: String {
        if let raw = codeLanguage?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        return ShionL10n.string("markdown.code_label", language: uiLanguage)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let copyLabel = didCopy
            ? ShionL10n.string("markdown.copied_code", language: uiLanguage)
            : ShionL10n.string("markdown.copy_code", language: uiLanguage)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: headerTitle)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button(action: copyToPasteboard) {
                    HStack(spacing: 4) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(copyLabel)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(didCopy ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(
                    RebornQuietButtonStyle(
                        cornerRadius: 6,
                        horizontalPadding: 7,
                        verticalPadding: 3.5
                    )
                )
                .accessibilityLabel(copyLabel)
            }
            .padding(.horizontal, compact ? 11 : 13)
            .padding(.vertical, compact ? 6 : 7)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(size: compact ? 12.5 : 13.0, weight: .regular, design: .monospaced))
                    .lineSpacing(3.5)
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, compact ? 12 : 14)
                    .padding(.vertical, compact ? 10 : 12)
                    .frame(minHeight: compact ? 28 : 32, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.codeBlock, in: shape)
        .overlay(shape.strokeBorder(palette.hairline, lineWidth: borderWidth))
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func copyToPasteboard() {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)
        #endif
        didCopy = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }
}

// MARK: - Inert Unknown Extension Block View (C12 / C13 — Zero Interactive Controls)

/// Renders unrecognized future `Block.Kind.unknown(type:fallback:)` blocks strictly as inert plain text
/// with zero buttons, links, or tap gestures.
public struct InertExtensionBlockView: View {
    public let type: String?
    public let fallback: String
    public var compact: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(type: String? = nil, fallback: String, compact: Bool = false) {
        self.type = type
        self.fallback = fallback
        self.compact = compact
    }

    public var body: some View {
        let p = RebornPalette(colorScheme, contrast: colorSchemeContrast)
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "info.circle")
                .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .accessibilityHidden(true)

            Text(verbatim: fallback)
                .font(.system(size: compact ? 13.0 : 13.5, weight: .regular))
                .lineSpacing(4)
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, compact ? 11 : 13)
        .padding(.vertical, compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.codeBlock, in: shape)
        .overlay(shape.strokeBorder(p.hairline, lineWidth: borderWidth))
        .shionTestAnchor("shion.talk.inertBlock", text: fallback)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shion.talk.inertBlock")
    }
}
