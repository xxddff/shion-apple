import Foundation
import Observation
import ShionProtocol

/// A draft belongs to the branch that started the edit or upload. It lives in
/// memory only. Navigating away never transfers selected sources to a new topic.
@MainActor @Observable
public final class ShionComposerDraft {
    public internal(set) var routeQuestion: ShionRouteQuestion?
    public internal(set) var resolvingRoute = false
    public var promptText = ""
    public var steerText = ""
    public var primaryModel: ModelSlotId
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

    init(primaryModel: ModelSlotId = .auto) { self.primaryModel = primaryModel }

    public func editPendingQuestion() {
        guard let question = routeQuestion, !resolvingRoute else { return }
        routeQuestion = nil
        pills = question.pills
        primaryModel = question.model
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
