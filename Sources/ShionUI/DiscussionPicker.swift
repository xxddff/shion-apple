import SwiftUI
import ShionKit
import ShionProtocol

/// The navigation picker searches the whole workspace. In-branch citation
/// search separately respects that branch's context exclusions.
struct DiscussionPicker: View {
    let store: ShionStore
    let close: () -> Void
    @Environment(\.shionLanguage) private var lang
    @State private var search = ""
    @State private var results: [ContextPreview] = []
    @State private var searching = false

    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var local: [ThreadSummary] {
        store.threads.filter { thread in
            guard !thread.threadId.hasPrefix("pending-") else { return false }
            return (term.isEmpty || thread.title.localizedCaseInsensitiveContains(term)) &&
                !results.contains { $0.reference.source.sourceId == thread.threadId }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(results.indices, id: \.self) { index in
                    let match = results[index]
                    let source = match.reference.source
                    if source.kind == .thread, let branch = source.branchId,
                       let thread = store.threads.first(where: { $0.threadId == source.sourceId }) {
                        choice(thread, branch: branch, preview: match.body)
                    }
                }
                ForEach(local, id: \.threadId) { thread in choice(thread, branch: thread.activeBranchId) }
                if searching { ProgressView().controlSize(.small) }
            }
            .navigationTitle(ShionL10n.string("threads.topics_header", language: lang))
            .searchable(text: $search, prompt: Text(ShionL10n.string("threads.search", language: lang)))
            .task(id: term) {
                results = []
                searching = false
                guard term.count >= 2, store.requiresLiveConnection, let client = store.makeRESTClient() else { return }
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    searching = true
                    defer { if !Task.isCancelled { searching = false } }
                    let list = try await client.discover(query: String(term.prefix(512)), discussionsOnly: true)
                    if !Task.isCancelled { results = list }
                } catch {
                    if !Task.isCancelled { store.recordClientError(error) }
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(ShionL10n.string("context.done", language: lang)) { close() }
                    .accessibilityIdentifier("shion.discussions.done")
            } }
        }
    }

    private func choice(_ thread: ThreadSummary, branch: String, preview: String? = nil) -> some View {
        Button {
            store.endReading()
            store.navigate(to: ThreadLocation(threadId: thread.threadId, branchId: branch))
            close()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(thread.title, systemImage: thread.threadId == store.selectedThreadId ? "checkmark" : "text.bubble")
                    .lineLimit(2)
                if let preview, preview != thread.title {
                    Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if let name = thread.branches?.first(where: { $0.branchId == branch })?.label, (thread.branches?.count ?? 0) > 1 {
                    Label(name, systemImage: "arrow.triangle.branch").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.accessibilityIdentifier("shion.discussion." + thread.threadId)
    }
}
