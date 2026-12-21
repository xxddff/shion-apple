import Foundation
import OpenUILang

/// The gateway already transports Markdown in ordered, per-model spans. Only
/// a turn with the format attachment can use the dedicated shion-ui fence.
/// Every other fence, including examples inside a larger fence, is literal.
struct InteractiveSection: Identifiable, Equatable {
    enum Content: Equatable {
        case prose(String)
        case waiting
        case program(String)
        case fallback(String)
    }

    let id: Int
    let content: Content
    static let maxBytes = 16_384

    static func split(_ text: String, streaming: Bool) -> [Self] {
        let plain = [Self(id: 0, content: .prose(text))]
        guard text.contains("```shion-ui"), text.utf8.count <= 256 * 1024 else { return plain }
        var result: [Self] = []
        var fence: (marker: Character, width: Int, program: Bool)?
        var cursor = text.startIndex, proseStart = cursor, codeStart = cursor
        var ordinal = 0

        func prose(until end: String.Index) {
            let span = text[proseStart..<end]
            if !span.allSatisfy(\.isWhitespace) {
                result.append(Self(id: 2 * ordinal, content: .prose(String(span))))
            }
        }

        while cursor < text.endIndex {
            let start = cursor
            let end = text[cursor...].firstIndex(where: \.isNewline) ?? text.endIndex
            let hasNewline = end != text.endIndex
            cursor = hasNewline ? text.index(after: end) : end
            let raw = text[start..<end]
            let line = raw.drop(while: { $0 == " " })
            guard raw.distance(from: start, to: line.startIndex) <= 3,
                  let marker = line.first, marker == "`" || marker == "~" else { continue }
            let width = line.prefix(while: { $0 == marker }).count
            guard width >= 3 else { continue }
            let info = line.dropFirst(width).trimmingCharacters(in: .whitespaces)
            if let open = fence {
                guard marker == open.marker, width >= open.width, info.isEmpty,
                      hasNewline || !streaming else { continue }
                fence = nil
                if open.program {
                    let source = text[codeStart..<start].trimmingCharacters(in: .whitespacesAndNewlines)
                    let usable = !source.isEmpty && source.utf8.count <= maxBytes && ordinal < 4
                    let part: Content = usable ? .program(source) : .fallback(source)
                    result.append(Self(id: 2 * ordinal + 1, content: part))
                    ordinal += 1
                    proseStart = cursor
                }
            } else {
                let active = marker == "`" && width == 3 && info == "shion-ui"
                fence = (marker, width, active)
                if active {
                    prose(until: start)
                    codeStart = cursor
                }
            }
        }
        if fence?.program == true {
            let part: Content = streaming ? .waiting : .fallback(String(text[codeStart...]))
            result.append(Self(id: 2 * ordinal + 1, content: part))
        } else {
            if result.isEmpty { return plain }
            prose(until: text.endIndex)
        }
        return result
    }

    /// Reject incomplete or unsupported programs as one unit. No tool provider
    /// is attached, even for programs that pass this check.
    static func accepts(_ source: String, library: Library) -> Bool {
        guard !source.isEmpty, source.utf8.count <= maxBytes else { return false }
        let result = library.parse(LangText(source))
        return result.root?.typeName == "Col" && !result.meta.incomplete &&
            result.meta.errors.isEmpty && result.meta.unresolved.isEmpty &&
            result.meta.orphaned.isEmpty && result.meta.statementCount <= 128 &&
            result.queryStatements.isEmpty && result.mutationStatements.isEmpty
    }
}
