import Foundation
import SwiftUI
@_spi(Textual) import SwiftUIMath

/// Textual expands math after Foundation parses Markdown. Protect punctuation
/// inside a formula so subscripts do not split the math into italic text runs.
enum ConversationText {
    private static let spans = try! NSRegularExpression(
        pattern: #"(?s)(\x60{3,}|~{3,}).*?(?:\1|\z)|(\x60{1,2})[^\n]*?(?:\2|\n|\z)|(?<!\\)(?:\$\$(.+?)\$\$|\$(?!\$|\s)((?:\\\$|[^$\n])+?)(?<!\s)\$|\\\((.+?)\\\)|\\\[(.+?)\\\])"#
    )

    static func markdown(_ input: String) -> String { prepare(input).source }

    static func prepare(_ input: String) -> (source: String, hasMath: Bool) {
        guard input.contains("$") || input.contains(#"\("#) || input.contains(#"\["#) else { return (input, false) }
        var result = ""
        var hasMath = false
        var start = input.startIndex
        for match in spans.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let body = (3...6).first(where: { match.range(at: $0).location != NSNotFound }),
                  let range = Range(match.range, in: input),
                  let latex = Range(match.range(at: body), in: input) else { continue }
            result += input[start..<range.lowerBound]
            let delimiter = body == 3 || body == 6 ? "$$" : "$"
            // SwiftUIMath supports bm and frac. A failed parse has zero
            // bounds, which TextKit otherwise draws as an empty file icon.
            let expression = String(input[latex])
                .replacingOccurrences(of: #"\\boldsymbol\b"#, with: #"\\bm"#, options: .regularExpression)
                .replacingOccurrences(of: #"\\[dt]frac\b"#, with: #"\\frac"#, options: .regularExpression)
            let bounds = SwiftUIMath.Math.typographicBounds(
                for: expression, fitting: .unspecified,
                font: .init(name: .latinModern, size: 16),
                style: delimiter == "$$" ? .display : .text
            )
            guard bounds.width.isFinite, bounds.width > 0, bounds.ascent + bounds.descent > 0 else {
                let raw = String(input[range])
                let fence = String(repeating: "\u{60}", count: (raw.split(whereSeparator: { $0 != "\u{60}" }).map(\.count).max() ?? 0) + 1)
                result += fence + " " + raw + " " + fence
                start = range.upperBound
                continue
            }
            hasMath = true
            result += delimiter
            for char in expression {
                if #"\\_*[]{}<>#~|&"#.contains(char) { result.append("\\") }
                if char.isNewline { result.append(" ") } else { result.append(char) }
            }
            result += delimiter
            start = range.upperBound
        }
        result += input[start...]
        return (result, hasMath)
    }
}
