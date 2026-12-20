import Foundation

/// Textual expands math after Foundation parses Markdown. Protect punctuation
/// inside a formula so subscripts do not split the math into italic text runs.
enum ConversationText {
    private static let spans = try! NSRegularExpression(
        pattern: #"(?s)(\x60{3,}|~{3,}).*?(?:\1|\z)|(\x60{1,2})[^\n]*?(?:\2|\n|\z)|(?<!\\)(?:\$\$(.+?)\$\$|\$(?!\$|\s)((?:\\\$|[^$\n])+?)(?<!\s)\$|\\\((.+?)\\\)|\\\[(.+?)\\\])"#
    )

    static func markdown(_ input: String) -> String {
        guard input.contains("$") || input.contains(#"\("#) || input.contains(#"\["#) else { return input }
        var result = ""
        var start = input.startIndex
        for match in spans.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let body = (3...6).first(where: { match.range(at: $0).location != NSNotFound }),
                  let range = Range(match.range, in: input),
                  let latex = Range(match.range(at: body), in: input) else { continue }
            result += input[start..<range.lowerBound]
            let delimiter = body == 3 || body == 6 ? "$$" : "$"
            result += delimiter
            for char in input[latex] {
                if #"\\_*[]{}<>#~|&"#.contains(char) { result.append("\\") }
                if char.isNewline { result.append(" ") } else { result.append(char) }
            }
            result += delimiter
            start = range.upperBound
        }
        result += input[start...]
        return result
    }
}
