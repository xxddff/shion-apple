import Foundation
import ShionProtocol

public enum ShionModelIssue: String, LocalizedError, Sendable {
    case unavailable = "model.removed"
    case effort = "model.effort_removed"
    case comparison = "model.comparison_removed"

    public var errorDescription: String? { ShionL10n.string(rawValue) }
}

extension ShionStore {
    public var availableModels: [ModelSlotStatus] {
        catalog?.models.filter(\.available) ?? []
    }

    public func status(for model: ModelSlotId) -> ModelSlotStatus? {
        availableModels.first { $0.slotId == model }
    }

    /// An explicit choice is never silently downgraded after a catalog change.
    public func modelIssue(in draft: ShionComposerDraft) -> ShionModelIssue? {
        guard catalog != nil else { return nil }
        func issue(for id: ModelSlotId) -> ShionModelIssue? {
            guard let item = status(for: id), item.available else { return .unavailable }
            if let level = draft.thinkingByModel[id], level != "auto",
               !item.thinkingLevels.contains(level) { return .effort }
            return nil
        }
        if let issue = issue(for: draft.primaryModel) { return issue }
        if draft.showCompareBar && draft.compareSelection.contains(where: { issue(for: $0) != nil }) { return .comparison }
        return nil
    }

    public func refreshModelCatalog(force: Bool = false) async {
        guard !refreshingModels, !isDemoPreview, let client = makeRESTClient() else { return }
        let generation = endpointGeneration
        refreshingModels = true
        defer { if endpointGeneration == generation { refreshingModels = false } }
        do {
            let result = try await client.fetchModelCatalog(force: force)
            guard endpointGeneration == generation else { return }
            catalog = result
            catalogFailed = false
        } catch {
            if endpointGeneration == generation && !Task.isCancelled { catalogFailed = true }
        }
    }
}
