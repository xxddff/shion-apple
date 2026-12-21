import Foundation
import ShionProtocol

extension ShionStore {
    public var availableModels: [ModelSlotStatus] {
        let options = (catalog?.models ?? models).filter { $0.available && $0.slotId != .azureTriage }
        if options.isEmpty { return [] }
        if options.contains(where: { $0.slotId == .auto }) { return options }
        return [ModelSlotStatus(slotId: .auto, displayName: "Auto", provider: options[0].provider, available: true)] + options
    }

    /// Keep a selected legacy alias checkmarked on its current provider's row.
    public func status(for model: ModelSlotId) -> ModelSlotStatus? {
        if let match = availableModels.first(where: { $0.slotId == model }) { return match }
        guard let old = models.first(where: { $0.slotId == model }) else { return nil }
        if let id = old.modelIdentifier, let provider = old.providerId,
           let same = availableModels.first(where: { $0.modelIdentifier == id && $0.providerId == provider }) { return same }
        return old
    }

    public func refreshModelCatalog(force: Bool = false) async {
        guard catalog != nil, !refreshingModels, !isDemoPreview, let client = makeRESTClient() else { return }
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
