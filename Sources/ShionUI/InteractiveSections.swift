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

    static func split(_ text: String, streaming: Bool, interrupted: Bool = false) -> [Self] {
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
                    let usable = !interrupted && !source.isEmpty && source.utf8.count <= maxBytes && ordinal < 4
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
        guard let root = result.root, library.componentNames.contains(root.typeName), !result.meta.incomplete,
              result.meta.errors.isEmpty, result.meta.unresolved.isEmpty,
              result.meta.orphaned.isEmpty, result.meta.statementCount <= 128,
              result.queryStatements.isEmpty, result.mutationStatements.isEmpty else { return false }
        if case .array(let rows)? = root.props["children"]?.kind, rows.count == 0 { return false }
        return acceptsTree(root)
    }

    /// Walk the unevaluated tree, including the branches of expressions. An
    /// automatic photo request must have a fixed source before any user input.
    /// Limit expanded references too, since many children may share a statement.
    private static func acceptsTree(_ root: ElementNode) -> Bool {
        var remaining = 4096, elements = 128, photos = 8
        func check(_ value: PropValue, depth: Int) -> Bool {
            remaining -= 1
            guard remaining >= 0, depth <= 48 else { return false }
            switch value.kind {
            case .element(let node):
                elements -= 1
                guard elements >= 0 else { return false }
                if node.typeName == "Image" {
                    photos -= 1
                    guard photos >= 0, case .string(let src)? = node.props["src"]?.kind,
                          acceptsPhoto(src.string) else { return false }
                }
                return node.props.entries.allSatisfy { check($0.value, depth: depth + 1) }
            case .array(let values):
                return values.items.allSatisfy { check($0, depth: depth + 1) }
            case .object(let object):
                // OpenUILang 1.3 exposes a deferred component as a Comp object.
                // Images in an expression could select a new URL after an edit.
                if object["k"] == .string("Comp"), object["name"] == .string("Image") { return false }
                if object["type"] == .string("element"), object["typeName"] == .string("Image") { return false }
                return object.entries.allSatisfy { check($0.value, depth: depth + 1) }
            default:
                return true
            }
        }
        return check(PropValue(.element(root)), depth: 0)
    }

    private static func acceptsPhoto(_ source: String) -> Bool {
        if source.lowercased().hasPrefix("data:image/") { return true }
        guard let url = URL(string: source), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return false }
        return true
    }
}
