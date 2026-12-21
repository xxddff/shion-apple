import Foundation
import ShionProtocol

/// Stable component identities keep the reader's selection and view mode
/// when a second tool completes or the gateway supplies the final entry ID.
public enum ShionAnswerSegment: Sendable, Equatable, Identifiable {
    case markdown(after: String, text: String)
    case block(ShionUIBlock)
    case interactive(ShionInteractiveView, fallback: String)

    public var id: String {
        switch self {
        case .markdown(let previous, _): "text/" + previous
        case .block(let block): "block/" + block.blockId
        case .interactive(let view, _): "interactive/" + view.viewId
        }
    }
}

extension ShionModelStreamResponse {
    public var uiBlocks: [ShionUIBlock] {
        answerParts.compactMap { part in
            if case let .block(block) = part { return block }
            return nil
        }
    }

    mutating func receiveLayout(_ parts: [ThreadAnswerPart]) {
        answerParts = parts
        trailingText = ""
        text = parts.compactMap { part -> String? in
            if case let .text(value, view) = part { return view == nil ? value : value.trimmingCharacters(in: .newlines) }
            return nil
        }.joined(separator: "\n\n")
    }

    mutating func appendProse(_ delta: String) {
        text.append(delta)
        if !answerParts.isEmpty { trailingText.append(delta) }
    }

    mutating func interrupt() {
        wasInterrupted = true
        isStreaming = false
        for i in toolActivities.indices { toolActivities[i].isRunning = false }
    }

    /// The ordered snapshot includes the actual component at each insertion
    /// point. Only text received since the last snapshot belongs at the tail.
    public var orderedContent: [ShionAnswerSegment] {
        if answerParts.isEmpty { return text.isEmpty ? [] : [.markdown(after: "", text: text)] }
        var sequence: [ShionAnswerSegment] = []
        var previous = "", pending = ""
        func flush() {
            if !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sequence.append(.markdown(after: previous, text: pending))
            }
            pending = ""
        }
        var viewIDs = Set<String>()
        for item in answerParts {
            switch item {
            case .text(let value, let view):
                if !wasInterrupted, let view, view.version == 1, (1...128).contains(view.viewId.utf8.count),
                   (1...16_384).contains(view.source.utf8.count), viewIDs.count < 4,
                   viewIDs.insert(view.viewId).inserted {
                    flush()
                    sequence.append(.interactive(view, fallback: value.trimmingCharacters(in: .whitespacesAndNewlines)))
                    previous = "interactive/" + view.viewId
                } else {
                    pending.append(value)
                }
            case .block(let block):
                flush()
                sequence.append(.block(block))
                previous = block.blockId
            }
        }
        if !pending.isEmpty && !trailingText.isEmpty { pending.append("\n\n") }
        pending.append(trailingText)
        flush()
        return sequence
    }
}
