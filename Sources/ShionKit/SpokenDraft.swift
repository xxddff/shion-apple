import Foundation

/// A volatile hypothesis replaces the previous hypothesis. A final result is committed once.
public struct SpokenDraft: Sendable {
    public let prefix: String
    private var committed = ""
    private var partial = ""
    public init(prefix: String = "") { self.prefix = prefix }

    public mutating func update(text: String, final: Bool) {
        if final { committed += text; partial = "" }
        else { partial = text }
    }

    public var hasWords: Bool { !(committed + partial).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var text: String {
        guard hasWords else { return prefix }
        let spoken = (committed + partial).trimmingCharacters(in: .whitespacesAndNewlines)
        let space = !prefix.isEmpty && prefix.last?.isWhitespace == false && prefix.last?.isASCII == true && spoken.first?.isASCII == true
        return prefix + (space ? " " : "") + spoken
    }
}
