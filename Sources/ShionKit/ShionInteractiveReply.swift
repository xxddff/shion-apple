import Foundation
import Observation
import ShionProtocol

/// A format reference explicitly selected in the composer for one question.
/// The existing gateway records its identity in context receipts. The example
/// is transient and never substituted for the user's question.
public enum ShionInteractiveReply {
    private static let source = "shion.openui"
    private static let format = "reply-v1"

    public static func attachment(language: ShionLanguage) -> ContextAttachment {
        ContextAttachment(sourceExtId: source, pillId: format,
            label: ShionL10n.string("reply.interactive", language: language),
            iconSymbol: "slider.horizontal.3", snapshotId: "1", untrusted: true, contentText: reference)
    }

    public static func matches(_ item: ContextAttachment) -> Bool {
        item.sourceExtId == source && item.pillId == format
    }

    /// Only the v2 gateway that echoed our original snapshot ID needs fence
    /// parsing. On a native gateway, even a literal example stays Markdown.
    /// The receipt's turn ID survives the live-to-history change of the local turn ID.
    public static func scope(for turn: ShionConversationTurn, model: ModelSlotId) -> String? {
        if let receipt = turn.contextReceipts.first(where: { $0.modelId == model }) {
            let enabled = receipt.items.contains {
                $0.reference.source.kind == .snapshot && $0.reference.source.sourceId == source + ":" + format &&
                $0.version == "1" && $0.origin == .user && $0.lifetime == .turn &&
                ($0.state == .sent || $0.state == .truncated)
            }
            return enabled ? receipt.turnId : nil
        }
        return turn.contextAttachments.contains(where: matches) ? turn.turnId : nil
    }

    private static let reference = """
    Shion interactive answer format v1 (OpenUI Lang 1.3). The user's selected output format is short prose in the user's language plus one or more standalone fenced shion-ui blocks when useful. Each block contains a complete local interactive view. Assign one component to root. Group multiple controls with Col(children,3). One declaration per line. $variables start with literal defaults. Bind inputs to them and derive the visible values with expressions (+ - * / and condition ? yes : no). No scripts, network tools or mutations.
    Available: Col(children), Row(children), Title(text), Text(text), Caption(text), Slider($value,min,max,step,label,unit), SegmentedControl($choice,options), Checkbox($checked,label), Table(columns,rows), Chart("bar"|"line"|"area"|"scatter"|"pie"|"donut",data,xKey,seriesKeys), Image(src,alt). Use only fixed, supplied HTTPS image addresses outside expressions. Every block has its own state.
    Example answer for a reading goal, with a fully closed block:
    ```shion-ui
    root = Col([rate, progress])
    $pages = 20
    rate = Slider($pages, 5, 80, 5, "Pages per day", "")
    progress = Text("In 7 days: " + ($pages * 7) + " pages")
    ```
    """
}

/// Only edited controls consume memory. Never part of the prompt, attachment,
/// transcript or disk cache. A new program cannot inherit a different binding.
@MainActor @Observable
public final class ShionInteractiveEdits {
    public struct Key: Hashable, Sendable {
        let branch: ShionBranchKey
        let turn: String
        let model: ModelSlotId
        let after: String
        let index: Int
        let program: String

        public init(branch: ShionBranchKey, turn: String, model: ModelSlotId, after: String, index: Int, program: String) {
            self.branch = branch; self.turn = turn; self.model = model
            self.after = after; self.index = index; self.program = program
        }
    }

    private var values: [Key: String] = [:]
    @ObservationIgnored private var order: [Key] = []

    public subscript(key: Key) -> String? {
        get { values[key] }
        set {
            guard values[key] != newValue else { return }
            order.removeAll { $0 == key }
            if let newValue, newValue.utf8.count <= 64 * 1024 {
                if order.count >= 48 { values.removeValue(forKey: order.removeFirst()) }
                values[key] = newValue
                order.append(key)
            } else {
                values.removeValue(forKey: key)
            }
        }
    }

    func clear() {
        order.removeAll()
        values.removeAll()
    }
}
