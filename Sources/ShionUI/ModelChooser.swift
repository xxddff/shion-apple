import SwiftUI
import ShionKit
import ShionProtocol

extension ModelSlotStatus {
    var serviceName: String {
        switch providerId {
        case "antigravity-acp-cli", "antigravity-acp": "Antigravity · ACP"
        case "openai-codex": "Codex · OpenAI"
        case "google": "Gemini API"
        case "claude-code": "Claude Code"
        case "anthropic": "Anthropic API"
        case "azure": "Azure OpenAI"
        default: providerId ?? provider.rawValue.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    func matchesModelSearch(_ query: String, language: ShionLanguage) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let agy = providerId == "antigravity-acp-cli" || providerId == "antigravity-acp"
        let source = agy ? "反重力 アンチグラビティ agy" : ""
        let text = [displayName, serviceName, modelIdentifier ?? "", title(language), source].joined(separator: " ")
        return terms.allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
    }

    var efforts: [String] {
        let levels = thinkingLevels ?? []
        return levels == ["off"] ? [] : levels
    }

    func title(_ lang: ShionLanguage) -> String {
        if slotId == .auto { return slotId.shortLabel(in: lang) }
        return displayName.isEmpty ? slotId.shortLabel(in: lang) : displayName
    }

    func concise(_ lang: ShionLanguage) -> String {
        if slotId == .auto || providerId == nil { return slotId.shortLabel(in: lang) }
        let via: String
        switch providerId {
        case "antigravity-acp", "antigravity-acp-cli": via = " ACP"
        case "google", "anthropic": via = " API"
        case "claude-code": via = " Code"
        default: via = ""
        }
        let base = displayName.components(separatedBy: " (").first ?? title(lang)
        return (base.isEmpty ? title(lang) : base) + via
    }
}

struct ModelChooser: View {
    let store: ShionStore
    let draft: ShionComposerDraft
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var comparison = false
    init(store: ShionStore, draft: ShionComposerDraft, comparison: Bool = false) {
        self.store = store; self.draft = draft
        _comparison = State(initialValue: comparison)
    }
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var current: ModelSlotStatus? { store.status(for: draft.primaryModel) }
    private var filtered: [ModelSlotStatus] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.availableModels.filter { status in
            (!comparison || status.slotId != .auto) && status.matchesModelSearch(search, language: lang)
        }
    }
    private var missingChoices: [ModelSlotId] {
        let chosen = comparison ? draft.compareSelection : [draft.primaryModel]
        let available = Set(store.availableModels.map(\.slotId))
        return chosen.filter { !available.contains(store.status(for: $0)?.slotId ?? $0) }
    }

    private func showsEffort(_ id: ModelSlotId, status: ModelSlotStatus) -> Bool {
        !status.efforts.isEmpty || (draft.thinkingByModel[id].map { $0 != "auto" && $0 != "off" } ?? false)
    }

    private var services: [String] {
        var seen = Set<String>()
        return filtered.filter { $0.slotId != .auto }.map(\.serviceName).filter { seen.insert($0).inserted }
    }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(tr(comparison ? "threads.compare_models" : "model.choose")).font(.headline)
                Spacer()
                if store.refreshingModels { ProgressView().controlSize(.small) }
                else if store.catalog != nil {
                    DeskIcon(tr("model.refresh"), "arrow.clockwise") {
                        Task { await store.refreshModelCatalog(force: true) }
                    }.accessibilityIdentifier("shion.models.refresh").disabled(store.isDemoPreview)
                }
                Button(tr("context.done")) { dismiss() }.buttonStyle(.plain)
                    .foregroundStyle(p.ink).fontWeight(.medium).accessibilityIdentifier("shion.models.done")
            }
            if store.catalogFailed || store.catalog?.staleSources.isEmpty == false {
                Label(tr("model.cached"), systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(missingChoices, id: \.self) { id in
                HStack {
                    Label(id.shortLabel(in: lang), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if comparison {
                        Button(tr("model.remove_unavailable")) {
                            draft.compareSelection.removeAll { $0 == id }
                            draft.showCompareBar = !draft.compareSelection.isEmpty
                        }.buttonStyle(.plain).foregroundStyle(p.ink)
                    }
                }.font(.callout)
            }
            if !comparison, let current, missingChoices.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(current.title(lang)).fontWeight(.medium).lineLimit(2)
                        Spacer()
                        if current.slotId != .auto { Text(current.serviceName).foregroundStyle(.secondary).font(.caption) }
                    }
                    if !showsEffort(draft.primaryModel, status: current) { Text(tr("model.fixed")).font(.caption).foregroundStyle(.secondary) }
                    else { effortBar(draft.primaryModel, status: current) }
                }.padding(12).background(p.tint, in: RoundedRectangle(cornerRadius: 13))
            }
            if comparison {
                Text(ShionL10n.format("threads.comparing_count", draft.compareSelection.count, language: lang)).font(.callout)
            }
            CollectionSearch(placeholder: tr("model.search"), query: $query)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if filtered.isEmpty { Text(tr("model.unavailable")).padding().foregroundStyle(.secondary) }
                    if let auto = filtered.first(where: { $0.slotId == .auto }) { option(auto) }
                    ForEach(services, id: \.self) { service in
                        Text(service).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 7).padding(.top, 13).padding(.bottom, 4)
                        ForEach(filtered.filter { $0.slotId != .auto && $0.serviceName == service }, id: \.slotId) { item in
                            option(item)
                        }
                    }
                }
            }
        }
        .padding(16).background(p.field)
        #if os(macOS)
        .frame(width: 384, height: 520)
        #else
        .frame(idealWidth: 384, idealHeight: 540)
        .presentationDetents([.large])
        #endif
        .task { await store.refreshModelCatalog() }
    }

    private func option(_ status: ModelSlotStatus) -> some View {
        let id = status.slotId
        let enabled = comparison ? draft.compareSelection.contains(id) : current?.slotId == id
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                if comparison {
                    draft.compareSelection = ShionCompareModelSelection.toggle(id, in: draft.compareSelection)
                    draft.showCompareBar = !draft.compareSelection.isEmpty
                } else {
                    if let level = draft.thinkingLevel, current?.slotId == id && draft.primaryModel != id {
                        draft.setThinking(level, for: id)
                    }
                    draft.chooseModel(id)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(status.title(lang)).lineLimit(2).fontWeight(enabled ? .medium : .regular)
                    Spacer(minLength: 0)
                    if enabled { Image(systemName: "checkmark").fontWeight(.semibold) }
                    else if comparison { Image(systemName: "plus") }
                }.contentShape(Rectangle()).frame(minHeight: 21)
            }.buttonStyle(WorkspaceButtonStyle(selected: enabled, inset: 7))
                .foregroundStyle(enabled ? p.ink : Color.primary)
                .disabled(comparison && !enabled && draft.compareSelection.count >= 3)
                .accessibilityAddTraits(enabled ? .isSelected : [])
                .accessibilityIdentifier("shion.models.choose." + id.rawValue)
            if comparison && enabled && showsEffort(id, status: status) { effortBar(id, status: status).padding(.horizontal, 6) }
        }
    }

    private func effortBar(_ id: ModelSlotId, status: ModelSlotStatus) -> some View {
        let selected = draft.thinkingByModel[id] ?? "auto"
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(tr("model.thinking")).font(.caption.weight(.medium))
                if let level = status.defaultThinking, selected == "auto" {
                    Text(tr("effort." + level)).font(.caption).foregroundStyle(.secondary)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    ForEach(["auto"] + status.efforts, id: \.self) { level in
                        Button {
                            draft.setThinking(level, for: id)
                        } label: {
                            Text(tr("effort." + level)).font(.system(size: 12, weight: .medium)).fixedSize()
                                .padding(.horizontal, 3)
                        }
                        .buttonStyle(WorkspaceButtonStyle(selected: selected == level))
                        .foregroundStyle(selected == level ? p.ink : Color.secondary)
                        .accessibilityAddTraits(selected == level ? .isSelected : [])
                        .accessibilityIdentifier("shion.models.level." + level)
                    }
                }.fixedSize()
                Picker(tr("model.thinking"), selection: Binding(
                    get: { selected }, set: { draft.setThinking($0, for: id) }
                )) {
                    ForEach(["auto"] + status.efforts, id: \.self) { Text(tr("effort." + $0)).tag($0) }
                }.labelsHidden().pickerStyle(.menu)
            }
        }.padding(.bottom, 3)
    }
}
