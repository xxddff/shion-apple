import ShionProtocol

enum ModelFixtures {
    static let api = ModelSlotId(rawValue: "pi/google/gemini-4-neon")
    static let opus = ModelSlotId(rawValue: "pi/antigravity-acp-cli/claude-opus-5-5")
    static let codex = ModelSlotId(rawValue: "pi/openai-codex/gpt-6.3-astra")
    static let future = ModelSlotId(rawValue: "pi/antigravity-acp-cli/test-future-model")

    static func catalog(_ ids: [ModelSlotId] = [.auto, api, opus, codex, future]) -> ModelCatalog {
        ModelCatalog(models: ids.map { id in
            let parts = id.rawValue.split(separator: "/")
            let provider = id == .auto ? "auto" : String(parts[1])
            let name = String(parts.last!)
            return ModelSlotStatus(slotId: id, displayName: name, available: true, providerId: provider,
                                   modelIdentifier: name, thinkingLevels: ["low", "medium", "high"], defaultThinking: "medium")
        }, staleSources: [])
    }
}
