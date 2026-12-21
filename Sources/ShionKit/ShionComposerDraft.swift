import Foundation
import Observation
import ShionProtocol

/// A draft belongs to the branch that started the edit or upload. It lives in
/// memory only. Navigating away never transfers selected sources to a new topic.
@MainActor @Observable
public final class ShionComposerDraft {
    public internal(set) var routeQuestion: ShionRouteQuestion?
    enum Submission { case idle, resolving, sending }
    var submission: Submission = .idle
    public var isSubmitting: Bool { submission != .idle }
    public var resolvingRoute: Bool { submission == .resolving }
    public enum Destination: Equatable { case automatic, independent, aside, discussion(ThreadLocation) }
    public var destination: Destination = .automatic
    public var choice: AnswerSelection?
    public var choiceLabel: String?
    public var preview: AnswerSelection?
    public var promptText = ""
    public var hasContent: Bool {
        !promptText.isEmpty || !stagedAttachments.isEmpty || !references.isEmpty || !pills.isEmpty ||
        routeQuestion != nil || choice != nil || isSubmitting || isUploading || destination != .automatic
    }

    public func clearChoice() { choice = nil; choiceLabel = nil }

    func transfer(to other: ShionComposerDraft) {
        other.promptText = [other.promptText, promptText].filter { !$0.isEmpty }.joined(separator: "\n")
        if primaryModel != .auto || explicitModel {
            other.primaryModel = primaryModel; other.explicitModel = explicitModel
        }
        other.thinkingByModel.merge(thinkingByModel) { _, latest in latest }
        if !compareSelection.isEmpty { other.compareSelection = compareSelection; other.showCompareBar = showCompareBar }
        other.stagedAttachments.append(contentsOf: stagedAttachments.filter { !other.stagedAttachments.contains($0) })
        other.references.append(contentsOf: references.filter { !other.references.contains($0) })
        other.pills.append(contentsOf: pills.filter { !other.pills.contains($0) })
        if choice != nil { other.choice = choice; other.choiceLabel = choiceLabel }
        if preview != nil { other.preview = preview }
        if destination != .automatic { other.destination = destination }
    }
    public var steerText = ""
    public var primaryModel: ModelSlotId
    public private(set) var explicitModel = false
    public private(set) var thinkingByModel: [ModelSlotId: String] = [:]
    public var thinkingLevel: String? { thinkingByModel[primaryModel] }
    public func chooseModel(_ id: ModelSlotId) {
        primaryModel = id
        explicitModel = true
    }
    public func setThinking(_ level: String, for id: ModelSlotId) {
        thinkingByModel[id] = level
        if id == primaryModel { explicitModel = true }
    }
    public func inheritModel(_ model: ModelSlotId, thinking: String? = nil) {
        primaryModel = model
        explicitModel = false
        thinkingByModel[model] = thinking
    }
    public var showCompareBar = false
    public var compareSelection: [ModelSlotId] = []
    public var stagedAttachments: [AttachmentRef] = []
    public var references: [ContextReference] = []
    public private(set) var pills: [ContextAttachment] = []

    public func togglePill(_ pill: ContextAttachment) {
        if let index = pills.firstIndex(where: { $0.pillId == pill.pillId }) { pills.remove(at: index) }
        else { pills.append(pill) }
    }

    public func consume(_ selected: [ContextAttachment]) { pills.removeAll { selected.contains($0) } }

    public var uploadFraction = 0.0
    public private(set) var uploadCount = 0
    public var isUploading: Bool { uploadCount > 0 }

    init(primaryModel: ModelSlotId = .auto, thinking: String? = nil) {
        self.primaryModel = primaryModel
        thinkingByModel[primaryModel] = thinking
    }

    public func editPendingQuestion() {
        guard let question = routeQuestion, !isSubmitting else { return }
        routeQuestion = nil
        choice = question.selection; choiceLabel = question.choiceLabel
        pills = question.pills
        primaryModel = question.model; explicitModel = question.explicitModel
        thinkingByModel[primaryModel] = question.thinkingLevel
        compareSelection = question.comparison ?? []
        showCompareBar = !compareSelection.isEmpty
        restoreAfterFailure(content: question.content, attachments: question.attachments ?? [], selected: question.references ?? [])
    }

    public func beginUpload() {
        uploadCount += 1
        uploadFraction = 0
    }

    public func finishUpload() { uploadCount = max(0, uploadCount - 1) }

    public func restoreAfterFailure(content: String, attachments: [AttachmentRef], selected: [ContextReference]) {
        promptText = promptText.isEmpty ? content : content + "\n" + promptText
        stagedAttachments.insert(contentsOf: attachments.filter { !stagedAttachments.contains($0) }, at: 0)
        references.insert(contentsOf: selected.filter { !references.contains($0) }, at: 0)
    }
}
