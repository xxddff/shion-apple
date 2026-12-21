import Foundation
import ShionProtocol

/// Stable component identities keep the reader's selection and view mode
/// when a second tool completes or the gateway supplies the final entry ID.
public enum ShionAnswerSegment: Sendable, Equatable, Identifiable {
    case markdown(after: String, text: String)
    case block(ShionUIBlock)

    public var id: String {
        switch self {
        case .markdown(let previous, _): "text/" + previous
        case .block(let block): "block/" + block.blockId
        }
    }
}

extension ShionModelStreamResponse {
    mutating func receiveLayout(_ parts: [ThreadAnswerPart]) {
        answerParts = parts
        trailingText = ""
        text = parts.compactMap { $0.kind == .text ? $0.text : nil }.joined(separator: "\n\n")
    }

    mutating func appendProse(_ delta: String) {
        text.append(delta)
        if answerParts != nil { trailingText.append(delta) }
    }

    /// The current prefix is authoritative. Only text received since its
    /// arrival belongs at the tail. A final snapshot also repairs lost deltas.
    public var orderedContent: [ShionAnswerSegment] {
        var seen = Set<String>()
        let distinct = uiBlocks.filter { seen.insert($0.blockId).inserted }
        func legacy() -> [ShionAnswerSegment] {
            var output: [ShionAnswerSegment] = text.isEmpty ? [] : [.markdown(after: "", text: text)]
            output.append(contentsOf: distinct.map(ShionAnswerSegment.block))
            return output
        }
        guard let answerParts, !answerParts.isEmpty else { return legacy() }
        var available = Dictionary(uniqueKeysWithValues: distinct.map { ($0.blockId, $0) })
        var sequence: [ShionAnswerSegment] = []
        var previous = "", pending = ""
        func flush() {
            if !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sequence.append(.markdown(after: previous, text: pending))
            }
            pending = ""
        }
        for item in answerParts {
            switch item.kind {
            case .text:
                guard let value = item.text, item.blockId == nil else { return legacy() }
                pending.append(value)
            case .block:
                guard let id = item.blockId, item.text == nil, let block = available.removeValue(forKey: id) else {
                    return legacy()
                }
                flush()
                sequence.append(.block(block))
                previous = id
            }
        }
        guard available.isEmpty else { return legacy() }
        if !pending.isEmpty && !trailingText.isEmpty { pending.append("\n\n") }
        pending.append(trailingText)
        flush()
        return sequence
    }
}
