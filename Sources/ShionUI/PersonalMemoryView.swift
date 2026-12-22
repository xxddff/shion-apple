import Foundation
import ShionKit
import ShionProtocol
import SwiftUI

struct PersonalMemoryView: View {
    let store: ShionStore
    let selectedSource: ContextSource?
    @Environment(\.shionLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var records: [PersonalFact] = []
    @State private var failure: String?
    @State private var editing: FactDraft?
    @State private var deleting: PersonalFact?
    @State private var excludeRemote = false
    @State private var busy = true

    private var selectedExternal: String? {
        guard let id = selectedSource?.sourceId, !id.hasPrefix("fact_") else { return nil }
        return id
    }

    var body: some View {
        NavigationStack {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                if let selectedExternal {
                    Section {
                        Button(tr("memory.correct")) { editing = FactDraft(replacing: selectedExternal) }
                        Button(tr("memory.suppress"), role: .destructive) { excludeRemote = true }
                    } footer: { Text(tr("memory.external_note")) }
                }
                Section {
                    Button { editing = FactDraft() } label: { Label(tr("memory.add"), systemImage: "plus") }
                        .accessibilityIdentifier("shion.memory.add")
                    if busy { ProgressView() }
                    ForEach(records, id: \.factId) { fact in
                        DisclosureGroup {
                            ForEach(fact.versions.reversed(), id: \.revision) { version in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(version.value).textSelection(.enabled)
                                    Text([tr("memory." + version.kind.rawValue), version.startsOn,
                                          version.endsOn].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let source = version.source,
                                       store.threads.contains(where: { $0.threadId == source.threadId }) {
                                        Button(tr("memory.source")) { store.navigate(to: source); dismiss() }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button(tr("memory.update")) { editing = FactDraft(record: fact) }
                            Button(tr("memory.delete"), role: .destructive) { deleting = fact }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(fact.subject).font(.headline)
                                Text(fact.effective?.value ?? tr("memory.inactive")).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                } footer: { Text(tr("memory.note")) }
            }
            .navigationTitle(tr("memory.title"))
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(tr("context.done")) { dismiss() }.accessibilityIdentifier("shion.memory.done")
            } }
            .task { await reload() }
            .sheet(item: $editing) { draft in
                FactEditor(store: store, draft: draft) {
                    if draft.replacing != nil { dismiss() }
                    else { Task { await reload() } }
                }
            }
            .alert(tr("memory.confirm_delete"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { fact in
                Button(tr("memory.cancel"), role: .cancel) {}
                Button(tr("memory.delete"), role: .destructive) {
                    Task {
                        do { try await client().removeFact(fact); await reload() }
                        catch { failure = tr("memory.retry") }
                    }
                }
            } message: { _ in Text(tr("memory.delete_note")) }
            .alert(tr("memory.suppress"), isPresented: $excludeRemote) {
                Button(tr("memory.cancel"), role: .cancel) {}
                Button(tr("memory.suppress"), role: .destructive) {
                    guard let selectedExternal else { return }
                    Task {
                        do { try await client().excludeMemory(selectedExternal); dismiss() }
                        catch { failure = tr("memory.retry") }
                    }
                }
            } message: { Text(tr("memory.external_note")) }
        }
        #if os(macOS)
        .frame(minWidth: 470, minHeight: 450)
        #endif
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    private func client() throws -> ShionRESTClient {
        guard let client = store.makeRESTClient() else { throw ShionRESTError.invalidResponse }
        return client
    }

    private func reload() async {
        guard store.requiresLiveConnection || store.isConfigured else { return }
        busy = true
        defer { busy = false }
        do {
            let all = try await client().facts()
            records = all.filter { $0.factId == selectedSource?.sourceId } + all.filter { $0.factId != selectedSource?.sourceId }
            failure = nil
        } catch { failure = tr("memory.retry") }
    }
}

private struct FactDraft: Identifiable {
    let id = UUID()
    let record: PersonalFact?
    let replacing: String?
    init(record: PersonalFact? = nil, replacing: String? = nil) {
        self.record = record
        self.replacing = replacing
    }
}

private struct FactEditor: View {
    let store: ShionStore
    let draft: FactDraft
    let saved: @MainActor () -> Void
    @Environment(\.shionLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var subject = ""
    @State private var value = ""
    @State private var kind = FactKind.standing
    @State private var start = Date()
    @State private var end = Date()
    @State private var failure: String?
    @State private var saving = false
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("memory.subject"), text: $subject)
                    .accessibilityIdentifier("shion.memory.subject")
                    .disabled(draft.record != nil)
                Picker(tr("memory.type"), selection: $kind) {
                    ForEach(FactKind.allCases, id: \.self) { k in Text(tr("memory." + k.rawValue)).tag(k) }
                }
                TextField(tr("memory.value"), text: $value, axis: .vertical).lineLimit(2...8)
                DatePicker(tr("memory.from"), selection: $start, displayedComponents: .date)
                if kind == .exception {
                    DatePicker(tr("memory.through"), selection: $end, in: start..., displayedComponents: .date)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .onAppear { subject = draft.record?.subject ?? "" }
            .onChange(of: start) { _, date in if end < date { end = date } }
            .navigationTitle(tr(draft.record == nil ? "memory.add" : "memory.update"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("memory.cancel")) { dismiss() }.accessibilityIdentifier("shion.memory.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("memory.save")) { save() }
                        .accessibilityIdentifier("shion.memory.save")
                        .disabled(saving || subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 350)
        #endif
    }

    private func save() {
        guard let client = store.makeRESTClient() else { failure = tr("memory.retry"); return }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let update = FactUpdate(subject: subject, value: value, kind: kind, expectedRevision: draft.record?.revision ?? 0,
            startsOn: date.string(from: start), endsOn: kind == .exception ? date.string(from: end) : nil,
            replacesMemoryId: draft.replacing)
        saving = true
        Task {
            defer { saving = false }
            do { _ = try await client.saveFact(update); dismiss(); saved() }
            catch ShionRESTError.httpStatus(409, _) { failure = tr("memory.conflict") }
            catch { failure = tr("memory.retry") }
        }
    }
}
