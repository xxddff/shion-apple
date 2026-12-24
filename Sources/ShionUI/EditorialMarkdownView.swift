import Foundation
import Prose
import ShionKit
import SwiftUI
@_spi(Textual) import SwiftUIMath
#if os(macOS)
import AppKit
#endif

// MARK: - Editorial Math Normalization & SwiftUIMath Bounds Support

internal enum EditorialMathSupport {
    private static let textScopeCommands: Set<String> = [
        "text",
        "mathrm",
        "textbf",
        "textrm",
        "textit",
        "textsf",
        "texttt"
    ]

    /// Normalizes common LaTeX macro aliases unsupported by `SwiftUIMath` 0.1.0 (`\boldsymbol` -> `\bm`,
    /// `\dfrac` / `\tfrac` -> `\frac`) and wraps bare CJK / Kana / Hangul scalar runs outside `\text{...}`
    /// (or `\mathrm{...}` / `\textbf{...}`) into `\text{...}` so `SwiftUIMath`'s parser preserves them.
    static func normalizeTeX(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        let aliased = normalizeCommandAliases(in: raw)
        return wrapBareCJKRuns(in: aliased)
    }

    static func isValidBounds(_ bounds: SwiftUIMath.Math.TypographicBounds) -> Bool {
        bounds.width.isFinite
            && bounds.width > 0
            && bounds.ascent.isFinite
            && bounds.descent.isFinite
            && (bounds.ascent + bounds.descent) > 0
    }

    static func typographicBounds(
        for rawTeX: String,
        fontSize: CGFloat = 17.0,
        style: SwiftUIMath.Math.TypesettingStyle = .display
    ) -> SwiftUIMath.Math.TypographicBounds {
        let normalized = normalizeTeX(rawTeX)
        let font = SwiftUIMath.Math.Font(name: .latinModern, size: fontSize)
        return SwiftUIMath.Math.typographicBounds(
            for: normalized,
            fitting: .unspecified,
            font: font,
            style: style
        )
    }

    static func canTypeset(
        _ rawTeX: String,
        fontSize: CGFloat = 17.0,
        style: SwiftUIMath.Math.TypesettingStyle = .display
    ) -> Bool {
        guard !rawTeX.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return isValidBounds(typographicBounds(for: rawTeX, fontSize: fontSize, style: style))
    }

    // MARK: - Private TeX Lexing Helpers

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x41 && scalar.value <= 0x5A)
            || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    private static func normalizeCommandAliases(in source: String) -> String {
        let scalars = Array(source.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count)

        var i = 0
        while i < scalars.count {
            let current = scalars[i]
            guard current == "\\" else {
                out.append(current)
                i += 1
                continue
            }

            guard i + 1 < scalars.count else {
                out.append(current)
                i += 1
                continue
            }

            let next = scalars[i + 1]
            if isASCIILetter(next) {
                var j = i + 1
                var command = ""
                while j < scalars.count, isASCIILetter(scalars[j]) {
                    command.unicodeScalars.append(scalars[j])
                    j += 1
                }
                let mapped: String
                switch command {
                case "boldsymbol":
                    mapped = "bm"
                case "dfrac", "tfrac":
                    mapped = "frac"
                default:
                    mapped = command
                }
                out.append("\\")
                out.append(contentsOf: mapped.unicodeScalars)
                i = j
            } else {
                // Escaped single-character command (such as `\\`, `\{`, `\}`, `\,`): consume as a pair.
                out.append(current)
                out.append(next)
                i += 2
            }
        }

        return String(out)
    }

    private static func wrapBareCJKRuns(in source: String) -> String {
        let scalars = Array(source.unicodeScalars)
        let hasCJK = scalars.contains(where: isCJKKanaHangulScalar)
        guard hasCJK else { return source }

        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count + 16)

        var cjkRun = String.UnicodeScalarView()
        var braceStack: [Bool] = []
        var pendingTextCommand = false

        func flushCJKRun() {
            guard !cjkRun.isEmpty else { return }
            out.append(contentsOf: "\\text{".unicodeScalars)
            out.append(contentsOf: cjkRun)
            out.append("}")
            cjkRun.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            let inTextScope = (braceStack.last == true)

            if pendingTextCommand, scalar != "{", scalar != " ", scalar != "\t" {
                pendingTextCommand = false
            }

            if !inTextScope, isCJKKanaHangulScalar(scalar) {
                cjkRun.append(scalar)
                i += 1
                continue
            }

            flushCJKRun()

            if scalar == "\\" {
                pendingTextCommand = false
                guard i + 1 < scalars.count else {
                    out.append(scalar)
                    i += 1
                    continue
                }
                let next = scalars[i + 1]
                if isASCIILetter(next) {
                    var j = i + 1
                    var command = ""
                    while j < scalars.count, isASCIILetter(scalars[j]) {
                        command.unicodeScalars.append(scalars[j])
                        j += 1
                    }
                    out.append("\\")
                    out.append(contentsOf: command.unicodeScalars)
                    pendingTextCommand = textScopeCommands.contains(command)
                    i = j
                } else {
                    // Escaped symbol (`\\`, `\{`, `\}`): keep verbatim and do not alter brace depth.
                    out.append(scalar)
                    out.append(next)
                    i += 2
                }
            } else if scalar == "{" {
                braceStack.append(inTextScope || pendingTextCommand)
                pendingTextCommand = false
                out.append(scalar)
                i += 1
            } else if scalar == "}" {
                pendingTextCommand = false
                if !braceStack.isEmpty {
                    _ = braceStack.removeLast()
                }
                out.append(scalar)
                i += 1
            } else {
                out.append(scalar)
                i += 1
            }
        }

        flushCJKRun()
        return String(out)
    }

    static func isCJKKanaHangulScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF,   // Hangul Jamo
             0x2E80...0x2FDF,   // CJK Radicals Supplement & Kangxi Radicals
             0x3000...0x303F,   // CJK Symbols and Punctuation (includes 々, 、, 。, 「, 」)
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0x3100...0x312F,   // Bopomofo
             0x3130...0x318F,   // Hangul Compatibility Jamo
             0x31A0...0x31EF,   // Bopomofo Extended & CJK Strokes
             0x31F0...0x31FF,   // Katakana Phonetic Extensions
             0x3400...0x4DBF,   // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xA960...0xA97F,   // Hangul Jamo Extended-A
             0xAC00...0xD7AF,   // Hangul Syllables
             0xD7B0...0xD7FF,   // Hangul Jamo Extended-B
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0xFE30...0xFE4F,   // CJK Compatibility Forms
             0xFF01...0xFF60,   // Fullwidth ASCII Punctuation & Alphanumerics
             0xFF65...0xFF9F,   // Halfwidth Katakana
             0x20000...0x2FA1F, // CJK Unified Ideographs Extensions B–F, I & Compatibility Supplement
             0x30000...0x323AF: // CJK Unified Ideographs Extensions G–H
            return true
        default:
            return false
        }
    }
}

// MARK: - Editorial Markdown & Prose AST Renderer

public struct EditorialMarkdownView: View {
    public let markdown: String
    public var finished: Bool
    public var compact: Bool
    public var cites: Set<String>
    public var citationBadges: [String: IndexedCitationSource]
    public var onSelectCitation: (@MainActor (Int) -> Void)?

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        _ markdown: String,
        finished: Bool = true,
        compact: Bool = false,
        cites: Set<String> = [],
        citationBadges: [String: IndexedCitationSource] = [:],
        onSelectCitation: (@MainActor (Int) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.finished = finished
        self.compact = compact
        self.cites = cites
        self.citationBadges = citationBadges
        self.onSelectCitation = onSelectCitation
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
        let blocks = Prose.parse(markdown, finished: finished, cites: cites)

        EditorialBlockStackView(
            blocks: blocks,
            compact: compact,
            language: lang,
            palette: p,
            contrast: colorSchemeContrast,
            listDepth: 0,
            citationBadges: citationBadges,
            hasCitationAction: onSelectCitation != nil
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(
            \.openURL,
            OpenURLAction { url in
                if let citationNumber = CitationSupport.parseInlineCitationNumber(from: url) {
                    onSelectCitation?(citationNumber)
                    return .handled
                }
                guard let safe = Prose.address(url.absoluteString) else {
                    return .discarded
                }
                return .systemAction(safe)
            }
        )
    }
}

// MARK: - Recursive Block Stack & Individual Block Views

private struct EditorialBlockStackView: View {
    let blocks: [Prose.Block]
    let compact: Bool
    let language: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast
    let listDepth: Int
    var spacingOverride: CGFloat? = nil
    var citationBadges: [String: IndexedCitationSource] = [:]
    var hasCitationAction: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacingOverride ?? (compact ? 10 : 13)) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                EditorialProseBlockView(
                    block: block,
                    compact: compact,
                    language: language,
                    palette: palette,
                    contrast: contrast,
                    listDepth: listDepth,
                    citationBadges: citationBadges,
                    hasCitationAction: hasCitationAction
                )
            }
        }
    }
}

private struct EditorialProseBlockView: View {
    let block: Prose.Block
    let compact: Bool
    let language: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast
    let listDepth: Int
    var citationBadges: [String: IndexedCitationSource] = [:]
    var hasCitationAction: Bool = false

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
        case .heading(let level, let inlines):
            let size = headingSize(for: level)
            EditorialInlineTextView(
                inlines: inlines,
                baseFontSize: size,
                baseWeight: .semibold,
                baseColor: palette.inkPrimary,
                baseColorHex: palette.inkPrimaryRGB.hexValue,
                language: language,
                palette: palette,
                citationBadges: citationBadges,
                hasCitationAction: hasCitationAction
            )
            .shionEditorialSerif(size: size, weight: .semibold, language: language)
            .foregroundStyle(palette.inkPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, level <= 2 ? (compact ? 2 : 4) : 1)

        case .paragraph(let inlines):
            EditorialInlineTextView(
                inlines: inlines,
                baseFontSize: bodyFontSize,
                baseWeight: .regular,
                baseColor: palette.inkPrimary,
                baseColorHex: palette.inkPrimaryRGB.hexValue,
                language: language,
                palette: palette,
                citationBadges: citationBadges,
                hasCitationAction: hasCitationAction
            )
            .shionEditorialSerif(size: bodyFontSize, weight: .regular, language: language)
            .foregroundStyle(palette.inkPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)

        case .code(let codeLanguage, let code, _):
            EditorialCodeBlockView(
                codeLanguage: codeLanguage,
                code: code,
                compact: compact,
                uiLanguage: language,
                palette: palette,
                contrast: contrast
            )

        case .quote(let innerBlocks):
            HStack(alignment: .top, spacing: compact ? 10 : 13) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(palette.accent.opacity(0.55))
                    .frame(width: 2.5)

                EditorialBlockStackView(
                    blocks: innerBlocks,
                    compact: compact,
                    language: language,
                    palette: palette,
                    contrast: contrast,
                    listDepth: listDepth,
                    spacingOverride: compact ? 8 : 10,
                    citationBadges: citationBadges,
                    hasCitationAction: hasCitationAction
                )
                .opacity(0.94)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)

        case .list(let start, let items):
            EditorialListView(
                start: start,
                items: items,
                compact: compact,
                language: language,
                palette: palette,
                contrast: contrast,
                listDepth: listDepth,
                citationBadges: citationBadges,
                hasCitationAction: hasCitationAction
            )

        case .table(let table):
            EditorialTableBlockView(
                table: table,
                compact: compact,
                language: language,
                palette: palette,
                contrast: contrast,
                citationBadges: citationBadges,
                hasCitationAction: hasCitationAction
            )

        case .math(let tex, let closed):
            EditorialDisplayMathBlockView(
                tex: tex,
                closed: closed,
                compact: compact,
                palette: palette,
                contrast: contrast
            )

        case .rule:
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)
                .padding(.vertical, compact ? 4 : 6)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Editorial List View (Ordered, Unordered, Checkboxes & Nested Blocks)

private struct EditorialListView: View {
    let start: Int?
    let items: [Prose.Item]
    let compact: Bool
    let language: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast
    let listDepth: Int
    var citationBadges: [String: IndexedCitationSource] = [:]
    var hasCitationAction: Bool = false

    private var leadingIndent: CGFloat {
        if listDepth > 0 {
            return 4
        }
        return start == nil ? 4 : 2
    }

    private func startsWithTextBaseline(_ blocks: [Prose.Block]) -> Bool {
        guard let first = blocks.first else { return true }
        switch first {
        case .paragraph, .heading:
            return true
        default:
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let useBaseline = startsWithTextBaseline(item.blocks)
                HStack(
                    alignment: useBaseline ? .firstTextBaseline : .top,
                    spacing: start == nil ? 10 : 9
                ) {
                    itemMarker(index: index, checked: item.checked)
                        .padding(.top, useBaseline ? 0 : 4)

                    if item.blocks.isEmpty {
                        Text(verbatim: " ")
                            .shionEditorialSerif(size: compact ? 14.5 : 15.5, weight: .regular, language: language)
                            .accessibilityHidden(true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        EditorialBlockStackView(
                            blocks: item.blocks,
                            compact: compact,
                            language: language,
                            palette: palette,
                            contrast: contrast,
                            listDepth: listDepth + 1,
                            spacingOverride: compact ? 7 : 9,
                            citationBadges: citationBadges,
                            hasCitationAction: hasCitationAction
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.leading, leadingIndent)
    }

    @ViewBuilder
    private func itemMarker(index: Int, checked: Bool?) -> some View {
        if let start {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(start + index).")
                    .font(.system(size: compact ? 13.5 : 14.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
                    .frame(minWidth: 18, alignment: .trailing)

                if let checked {
                    checkboxGlyph(checked: checked)
                }
            }
        } else if let checked {
            checkboxGlyph(checked: checked)
        } else {
            Circle()
                .fill(palette.accent)
                .frame(width: 5.5, height: 5.5)
                .offset(y: -2)
                .accessibilityHidden(true)
        }
    }

    private func checkboxGlyph(checked: Bool) -> some View {
        Image(systemName: checked ? "checkmark.square.fill" : "square")
            .font(.system(size: compact ? 13.0 : 14.0, weight: .medium))
            .foregroundStyle(checked ? palette.accent : palette.inkMuted)
            .accessibilityHidden(true)
    }
}

// MARK: - Editorial GFM Table Card View

private struct EditorialTableBlockView: View {
    let table: Prose.Table
    let compact: Bool
    let language: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast
    var citationBadges: [String: IndexedCitationSource] = [:]
    var hasCitationAction: Bool = false

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private var cellFontSize: CGFloat {
        compact ? 13.5 : 14.0
    }

    var body: some View {
        if !table.columns.isEmpty {
            // Try wrapping cells inside the available width first; fall back to horizontal scrolling
            // only when shrinking every column to minColumnWidth still cannot fit.
            ViewThatFits(in: .horizontal) {
                tableCard(shrinks: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    tableCard(shrinks: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tableCard(shrinks: Bool) -> some View {
        let colCount = table.columns.count
        let rowCount = 1 + table.rows.count
        let hDividerCount = max(0, rowCount - 1)
        let vDividerCount = max(0, colCount - 1)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return EditorialTableGridLayout(
            columns: table.columns,
            rowCount: rowCount,
            minColumnWidth: compact ? 56 : 68,
            maxColumnIdealWidth: compact ? 210 : 280,
            shrinks: shrinks
        ) {
            Rectangle()
                .fill(palette.codeBlock)
                .accessibilityHidden(true)

            ForEach(0..<hDividerCount, id: \.self) { _ in
                Rectangle()
                    .fill(palette.hairline)
                    .accessibilityHidden(true)
            }

            ForEach(0..<vDividerCount, id: \.self) { _ in
                Rectangle()
                    .fill(palette.hairline)
                    .accessibilityHidden(true)
            }

            ForEach(0..<colCount, id: \.self) { colIndex in
                let cell = colIndex < table.header.count ? table.header[colIndex] : []
                tableCellView(
                    inlines: cell,
                    alignment: table.columns[colIndex],
                    isHeader: true
                )
            }

            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                ForEach(0..<colCount, id: \.self) { colIndex in
                    let cell = colIndex < row.count ? row[colIndex] : []
                    tableCellView(
                        inlines: cell,
                        alignment: table.columns[colIndex],
                        isHeader: false
                    )
                }
            }
        }
        .textSelection(.enabled)
        .background(palette.composerCard)
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.hairline, lineWidth: borderWidth))
    }

    private func tableCellView(
        inlines: Prose.Table.Cell,
        alignment: Prose.Table.Alignment,
        isHeader: Bool
    ) -> some View {
        let weight: SwiftUI.Font.Weight = isHeader ? .semibold : .regular
        let textAlignment: SwiftUI.TextAlignment = switch alignment {
        case .leading:
            .leading
        case .center:
            .center
        case .trailing:
            .trailing
        }

        return EditorialInlineTextView(
            inlines: inlines,
            baseFontSize: cellFontSize,
            baseWeight: weight,
            baseColor: palette.inkPrimary,
            baseColorHex: palette.inkPrimaryRGB.hexValue,
            language: language,
            palette: palette,
            citationBadges: citationBadges,
            hasCitationAction: hasCitationAction
        )
        .shionEditorialSerif(size: cellFontSize, weight: weight, language: language)
        .foregroundStyle(palette.inkPrimary)
        .multilineTextAlignment(textAlignment)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, compact ? 10 : 13)
        .padding(.vertical, compact ? 7 : 9)
    }
}

private struct EditorialTableGridLayout: SwiftUI.Layout {
    let columns: [Prose.Table.Alignment]
    let rowCount: Int
    let minColumnWidth: CGFloat
    let maxColumnIdealWidth: CGFloat
    /// When `true`, reports the minimum viable table width to `ViewThatFits(in: .horizontal)` (`proposal.width == nil`)
    /// so tables wrap cells instead of immediately scrolling horizontally whenever `available >= minTotal`.
    let shrinks: Bool

    private var colCount: Int { columns.count }
    private var hDividerCount: Int { max(0, rowCount - 1) }
    private var vDividerCount: Int { max(0, colCount - 1) }
    private var cellsOffset: Int { 1 + hDividerCount + vDividerCount }
    private var expectedSubviewCount: Int { cellsOffset + rowCount * colCount }

    private struct Metrics {
        var colWidths: [CGFloat]
        var rowHeights: [CGFloat]
        var cellSizes: [[CGSize]]
        var totalSize: CGSize
    }

    private func measure(proposal: ProposedViewSize, subviews: Subviews) -> Metrics? {
        guard colCount > 0, rowCount > 0, subviews.count == expectedSubviewCount else {
            return nil
        }

        var colWidths = Array(repeating: minColumnWidth, count: colCount)
        for r in 0..<rowCount {
            for c in 0..<colCount {
                let subview = subviews[cellsOffset + r * colCount + c]
                let natural = subview.sizeThatFits(.unspecified)
                let clamped = min(maxColumnIdealWidth, max(minColumnWidth, ceil(natural.width)))
                if clamped > colWidths[c] {
                    colWidths[c] = clamped
                }
            }
        }

        let dividersWidth = CGFloat(vDividerCount)
        if let available = proposal.width, available.isFinite {
            let idealTotal = colWidths.reduce(0, +) + dividersWidth
            let minTotal = CGFloat(colCount) * minColumnWidth + dividersWidth
            if idealTotal > available, available >= minTotal {
                let budget = available - dividersWidth
                let expandableIdeal = colWidths.reduce(CGFloat(0)) { $0 + max(0, $1 - minColumnWidth) }
                if expandableIdeal > 0 {
                    let shrinkRatio = max(0, (budget - CGFloat(colCount) * minColumnWidth) / expandableIdeal)
                    for c in 0..<colCount {
                        let extra = max(0, colWidths[c] - minColumnWidth)
                        colWidths[c] = floor(minColumnWidth + extra * shrinkRatio)
                    }
                    if let last = colWidths.indices.last {
                        let rest = budget - colWidths.reduce(0, +)
                        if rest > 0, rest <= CGFloat(colCount) {
                            colWidths[last] += rest
                        }
                    }
                }
            }
        }

        var rowHeights = Array(repeating: CGFloat(0), count: rowCount)
        var cellSizes = Array(
            repeating: Array(repeating: CGSize.zero, count: colCount),
            count: rowCount
        )

        for r in 0..<rowCount {
            var maxRowH: CGFloat = 0
            for c in 0..<colCount {
                let subview = subviews[cellsOffset + r * colCount + c]
                let size = subview.sizeThatFits(ProposedViewSize(width: colWidths[c], height: nil))
                let w = min(colWidths[c], ceil(size.width))
                let h = ceil(size.height)
                cellSizes[r][c] = CGSize(width: w, height: h)
                if h > maxRowH {
                    maxRowH = h
                }
            }
            rowHeights[r] = max(maxRowH, 24)
        }

        let totalWidth = colWidths.reduce(0, +) + dividersWidth
        let totalHeight = rowHeights.reduce(0, +) + CGFloat(hDividerCount)

        return Metrics(
            colWidths: colWidths,
            rowHeights: rowHeights,
            cellSizes: cellSizes,
            totalSize: CGSize(width: totalWidth, height: totalHeight)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = measure(proposal: proposal, subviews: subviews)?.totalSize ?? .zero
        guard shrinks, proposal.width == nil else { return size }
        return CGSize(
            width: min(size.width, CGFloat(colCount) * minColumnWidth + CGFloat(vDividerCount)),
            height: size.height
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let metrics = measure(
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
            subviews: subviews
        ) else {
            return
        }

        let totalW = metrics.totalSize.width
        let totalH = metrics.totalSize.height

        // 0: Header row background
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: totalW, height: metrics.rowHeights[0])
        )

        // Compute row Y offsets & place horizontal 1pt dividers
        var rowOffsets = Array(repeating: CGFloat(0), count: rowCount)
        var cursorY = bounds.minY
        for r in 0..<rowCount {
            rowOffsets[r] = cursorY
            cursorY += metrics.rowHeights[r]
            if r < hDividerCount {
                subviews[1 + r].place(
                    at: CGPoint(x: bounds.minX, y: cursorY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: totalW, height: 1)
                )
                cursorY += 1
            }
        }

        // Compute column X offsets & place vertical 1pt dividers
        var colOffsets = Array(repeating: CGFloat(0), count: colCount)
        var cursorX = bounds.minX
        for c in 0..<colCount {
            colOffsets[c] = cursorX
            cursorX += metrics.colWidths[c]
            if c < vDividerCount {
                subviews[1 + hDividerCount + c].place(
                    at: CGPoint(x: cursorX, y: bounds.minY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: 1, height: totalH)
                )
                cursorX += 1
            }
        }

        // Place individual cells respecting column horizontal alignment
        for r in 0..<rowCount {
            for c in 0..<colCount {
                let subview = subviews[cellsOffset + r * colCount + c]
                let cellSize = metrics.cellSizes[r][c]
                let colWidth = metrics.colWidths[c]
                let cellX: CGFloat = switch columns[c] {
                case .leading:
                    colOffsets[c]
                case .center:
                    colOffsets[c] + max(0, (colWidth - cellSize.width) * 0.5)
                case .trailing:
                    colOffsets[c] + max(0, colWidth - cellSize.width)
                }

                subview.place(
                    at: CGPoint(x: cellX, y: rowOffsets[r]),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: cellSize.width, height: cellSize.height)
                )
            }
        }
    }
}

// MARK: - Editorial Display Math Block View

private struct EditorialDisplayMathBlockView: View {
    let tex: String
    let closed: Bool
    let compact: Bool
    let palette: RebornPalette
    let contrast: ColorSchemeContrast

    private var mathFontSize: CGFloat {
        compact ? 15.5 : 17.0
    }

    var body: some View {
        if closed {
            let trimmed = tex.trimmingCharacters(in: .whitespacesAndNewlines)
            // SwiftUIMath 0.1.0 re-typesets with constrained width on fractional width mismatches, which hits a
            // Typesetter bug that drops subscripts/superscripts on accented atoms (\hat{y}_i). Wrapping in `gather`
            // places the equation in an unconstrained cell; expressions with bare `&` fall back to `plain`.
            let plain = EditorialMathSupport.normalizeTeX(tex)
            let gathered = "\\begin{gather}\(plain)\\end{gather}"
            let font = SwiftUIMath.Math.Font(name: .latinModern, size: mathFontSize)
            let gatheredBounds = SwiftUIMath.Math.typographicBounds(
                for: gathered,
                fitting: .unspecified,
                font: font,
                style: .display
            )
            let useGathered = EditorialMathSupport.isValidBounds(gatheredBounds)
            let normalized = useGathered ? gathered : plain
            let bounds = useGathered
                ? gatheredBounds
                : SwiftUIMath.Math.typographicBounds(
                    for: plain,
                    fitting: .unspecified,
                    font: font,
                    style: .display
                )

            if !trimmed.isEmpty, EditorialMathSupport.isValidBounds(bounds) {
                let mathView = SwiftUIMath.Math(normalized)
                    .mathTypesettingStyle(.display)
                    .mathFont(font)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)

                ViewThatFits(in: .horizontal) {
                    mathView
                    ScrollView(.horizontal, showsIndicators: false) {
                        mathView
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tex)
            } else {
                fallbackTeXCard
            }
        } else {
            fallbackTeXCard
        }
    }

    private var fallbackTeXCard: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let borderWidth: CGFloat = contrast == .increased ? 1.5 : 1.0

        return ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: tex)
                .font(.system(size: compact ? 12.5 : 13.0, weight: .regular, design: .monospaced))
                .lineSpacing(3.5)
                .foregroundStyle(palette.inkPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, compact ? 11 : 13)
                .padding(.vertical, compact ? 8 : 10)
                .frame(minHeight: compact ? 24 : 28, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.codeBlock, in: shape)
        .overlay(shape.strokeBorder(palette.hairline, lineWidth: borderWidth))
    }
}

// MARK: - Editorial Inline Prose & Inline Math Renderer

#if os(macOS)
@MainActor
private enum EditorialInlineMathCache {
    final class Entry {
        let image: NSImage
        let descent: CGFloat

        init(image: NSImage, descent: CGFloat) {
            self.image = image
            self.descent = descent
        }
    }

    private static let storage = NSCache<NSString, Entry>()

    static func render(
        normalizedTeX: String,
        rawTeX: String,
        font: SwiftUIMath.Math.Font,
        descent: CGFloat,
        inkColor: SwiftUI.Color,
        inkHex: UInt32,
        scale: CGFloat
    ) -> Entry? {
        // Always rasterize inline math at >= 2x so 1x non-Retina displays never hit whole-point width rounding
        // mismatches that trigger SwiftUIMath's constrained-width accent/subscript bug.
        let effectiveScale = max(scale, 2.0)
        let sizeKey = Int((font.size * 100).rounded())
        let scaleKey = Int((effectiveScale * 100).rounded())
        let key = "\(normalizedTeX)|\(sizeKey)|\(scaleKey)|\(String(inkHex, radix: 16))" as NSString

        if let cached = storage.object(forKey: key) {
            return cached
        }

        let content = SwiftUIMath.Math(normalizedTeX)
            .mathTypesettingStyle(.text)
            .mathFont(font)
            .foregroundStyle(inkColor)
            .padding(.horizontal, 0.5)
        let renderer = ImageRenderer(content: content)
        renderer.scale = effectiveScale

        guard let nsImage = renderer.nsImage,
              nsImage.size.width > 0,
              nsImage.size.height > 0
        else {
            return nil
        }

        nsImage.accessibilityDescription = rawTeX
        let entry = Entry(image: nsImage, descent: descent)
        storage.setObject(entry, forKey: key)
        return entry
    }
}
#endif

private struct EditorialInlineTextView: View {
    let inlines: [Prose.Inline]
    let baseFontSize: CGFloat
    let baseWeight: SwiftUI.Font.Weight
    let baseColor: SwiftUI.Color
    let baseColorHex: UInt32
    let language: ShionLanguage
    let palette: RebornPalette
    var citationBadges: [String: IndexedCitationSource] = [:]
    var hasCitationAction: Bool = false

    @Environment(\.displayScale) private var displayScale

    private struct StyleContext {
        var isStrong = false
        var isEmphasis = false
        var isStrikethrough = false
        var linkState: LinkState = .none

        enum LinkState: Equatable {
            case none
            case valid(URL)
            case pendingStreaming
        }
    }

    var body: some View {
        buildCombinedText()
    }

    private func buildCombinedText() -> Text {
        var segments: [Text] = []
        var currentAttributed = AttributedString()

        func flushAttributed() {
            guard !currentAttributed.characters.isEmpty else { return }
            segments.append(Text(currentAttributed))
            currentAttributed = AttributedString()
        }

        func append(_ nodes: [Prose.Inline], style: StyleContext) {
            for node in nodes {
                switch node {
                case .text(let string):
                    guard !string.isEmpty else { continue }
                    currentAttributed.append(styledRun(string, style: style, isCode: false))

                case .lineBreak:
                    currentAttributed.append(styledRun("\n", style: style, isCode: false))

                case .strong(let children):
                    var next = style
                    next.isStrong = true
                    append(children, style: next)

                case .emphasis(let children):
                    var next = style
                    next.isEmphasis = true
                    append(children, style: next)

                case .strikethrough(let children):
                    var next = style
                    next.isStrikethrough = true
                    append(children, style: next)

                case .code(let code):
                    guard !code.isEmpty else { continue }
                    currentAttributed.append(styledRun(code, style: style, isCode: true))

                case .link(let children, let url, _):
                    if let rawURL = url {
                        if let safeURL = Prose.address(rawURL) {
                            var next = style
                            if next.linkState == .none {
                                next.linkState = .valid(safeURL)
                            }
                            if children.isEmpty {
                                currentAttributed.append(
                                    styledRun(safeURL.absoluteString, style: next, isCode: false)
                                )
                            } else {
                                append(children, style: next)
                            }
                        } else {
                            // Unsafe or relative URL (`javascript:`, `file:///`, `README.md`, `https:/rel`):
                            // render inner text as plain non-clickable ink, matching `Prose.html`.
                            append(children, style: style)
                        }
                    } else {
                        // Streaming unclosed link (`url == nil`): style like an active link in progress, non-clickable.
                        var next = style
                        if next.linkState == .none {
                            next.linkState = .pendingStreaming
                        }
                        append(children, style: next)
                    }

                case .image(let altChildren, let url, _):
                    // Checklist F6: never auto-fetch external image URLs.
                    let altText = Self.plainText(from: altChildren)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let label = altText.isEmpty
                        ? ShionL10n.string("markdown.external_image_blocked", language: language)
                        : ShionL10n.format("markdown.external_image_blocked_named", altText, language: language)

                    switch style.linkState {
                    case .valid, .pendingStreaming:
                        currentAttributed.append(styledRun(label, style: style, isCode: false))
                    case .none:
                        if let safeImageURL = url.flatMap(Prose.address) {
                            var linkedStyle = style
                            linkedStyle.linkState = .valid(safeImageURL)
                            currentAttributed.append(styledRun(label, style: linkedStyle, isCode: false))
                        } else {
                            currentAttributed.append(
                                styledRun(
                                    label,
                                    style: style,
                                    isCode: false,
                                    foregroundOverride: palette.inkMuted
                                )
                            )
                        }
                    }

                case .math(let tex):
                    if let inlineMathText = renderInlineMath(tex, style: style) {
                        flushAttributed()
                        segments.append(inlineMathText)
                    } else if !tex.isEmpty {
                        currentAttributed.append(styledRun(tex, style: style, isCode: true))
                    }

                case .cite(let mark):
                    guard !mark.isEmpty else { continue }
                    if let item = citationBadges[mark] {
                        let isFound = item.source.cite.found
                        let badgeSize = max(10.5, (baseFontSize * 0.74).rounded(.toNearestOrAwayFromZero))
                        var attr = AttributedString(item.badgeText)
                        attr.font = SwiftUI.Font.system(size: badgeSize, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                        attr.baselineOffset = 2.5
                        attr.foregroundColor = isFound ? palette.accent : palette.inkSecondary
                        attr.backgroundColor = isFound ? palette.accent.opacity(0.14) : palette.codeBlock
                        attr.underlineStyle = nil
                        if style.linkState == .none, hasCitationAction {
                            attr.link = CitationSupport.inlineCitationURL(number: item.number)
                        }
                        currentAttributed.append(attr)
                    } else {
                        currentAttributed.append(
                            styledRun(
                                "[^\(mark)]",
                                style: style,
                                isCode: false,
                                foregroundOverride: palette.inkMuted
                            )
                        )
                    }
                }
            }
        }

        append(inlines, style: StyleContext())
        flushAttributed()

        guard var combined = segments.first else {
            return Text(verbatim: "")
        }
        for segment in segments.dropFirst() {
            combined = Text("\(combined)\(segment)")
        }
        return combined
    }

    private func renderInlineMath(_ tex: String, style: StyleContext) -> Text? {
        guard !tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let normalized = EditorialMathSupport.normalizeTeX(tex)
        let font = SwiftUIMath.Math.Font(name: .latinModern, size: baseFontSize)
        let bounds = SwiftUIMath.Math.typographicBounds(
            for: normalized,
            fitting: .unspecified,
            font: font,
            style: .text
        )
        guard EditorialMathSupport.isValidBounds(bounds) else {
            return nil
        }

        #if os(macOS)
        let (inkColor, inkHex): (SwiftUI.Color, UInt32) = switch style.linkState {
        case .valid, .pendingStreaming:
            (palette.accent, palette.accentRGB.hexValue)
        case .none:
            (baseColor, baseColorHex)
        }

        guard let entry = EditorialInlineMathCache.render(
            normalizedTeX: normalized,
            rawTeX: tex,
            font: font,
            descent: bounds.descent,
            inkColor: inkColor,
            inkHex: inkHex,
            scale: displayScale
        ) else {
            return nil
        }
        return Text(Image(nsImage: entry.image)).baselineOffset(-entry.descent)
        #else
        return nil
        #endif
    }

    private func styledRun(
        _ string: String,
        style: StyleContext,
        isCode: Bool,
        foregroundOverride: SwiftUI.Color? = nil
    ) -> AttributedString {
        var attr = AttributedString(string)

        if isCode {
            let codeSize = max(11.5, (baseFontSize * 0.88).rounded(.toNearestOrAwayFromZero))
            let codeWeight: SwiftUI.Font.Weight = (style.isStrong || baseWeight == .semibold) ? .semibold : .regular
            var font = SwiftUI.Font.system(size: codeSize, weight: codeWeight, design: .monospaced)
            if style.isEmphasis {
                font = font.italic()
            }
            attr.font = font
            attr.backgroundColor = palette.codeBlock
        } else {
            let weight: SwiftUI.Font.Weight = style.isStrong ? .bold : baseWeight
            var font = ShionTheme.editorialSerifFont(size: baseFontSize, weight: weight, language: language)
            if style.isEmphasis {
                font = font.italic()
            }
            attr.font = font
        }

        var intents: InlinePresentationIntent = []
        if style.isStrong { intents.insert(.stronglyEmphasized) }
        if style.isEmphasis { intents.insert(.emphasized) }
        if style.isStrikethrough { intents.insert(.strikethrough) }
        if isCode { intents.insert(.code) }
        if !intents.isEmpty {
            attr.inlinePresentationIntent = intents
        }

        if style.isStrikethrough {
            attr.strikethroughStyle = Text.LineStyle.single
        }

        if let foregroundOverride {
            attr.foregroundColor = foregroundOverride
        } else {
            switch style.linkState {
            case .valid(let safeURL):
                attr.link = safeURL
                attr.foregroundColor = palette.accent
                attr.underlineStyle = Text.LineStyle.single
            case .pendingStreaming:
                attr.foregroundColor = palette.accent.opacity(0.75)
                attr.underlineStyle = Text.LineStyle.single
            case .none:
                attr.foregroundColor = baseColor
            }
        }

        return attr
    }

    private static func plainText(from inlines: [Prose.Inline]) -> String {
        var result = ""
        for inline in inlines {
            switch inline {
            case .text(let s), .code(let s), .math(let s):
                result += s
            case .cite(let mark):
                result += "[^\(mark)]"
            case .lineBreak:
                result += " "
            case .strong(let inner),
                 .emphasis(let inner),
                 .strikethrough(let inner),
                 .link(let inner, _, _),
                 .image(let inner, _, _):
                result += plainText(from: inner)
            }
        }
        return result
    }
}

// MARK: - Editorial Fenced Code Block View

private struct EditorialCodeBlockView: View {
    let codeLanguage: String?
    let code: String
    let compact: Bool
    let uiLanguage: ShionLanguage
    let palette: RebornPalette
    let contrast: ColorSchemeContrast

    @Environment(\.shionPasteboardName) private var shionPasteboardName
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    private var borderWidth: CGFloat {
        contrast == .increased ? 1.5 : 1.0
    }

    private var headerTitle: String {
        if let raw = codeLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
           let firstWord = raw.split(whereSeparator: \.isWhitespace).first,
           !firstWord.isEmpty {
            return String(firstWord)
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
        let pasteboard: NSPasteboard = if let customName = shionPasteboardName {
            NSPasteboard(name: NSPasteboard.Name(customName))
        } else {
            .general
        }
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
        .shionDebugFrameProbe("shion.talk.inertBlock")
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shion.talk.inertBlock")
    }
}
