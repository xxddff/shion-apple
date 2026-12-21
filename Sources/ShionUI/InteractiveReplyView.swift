import Foundation
import SwiftUI
import ShionKit
import ShionProtocol
import OpenUI
import OpenUIIntelligentUI
import OpenUILang

/// One opted-in assistant prose span. Legacy blocks and unselected Markdown
/// never pass through the OpenUI parser.
struct InteractiveReplyView: View {
    let store: ShionStore
    let thread: ThreadSummary
    let scope: String
    let model: ModelSlotId
    let after: String
    let text: String
    let streaming: Bool
    let interrupted: Bool
    let quick: Bool
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        ForEach(InteractiveSection.split(text, streaming: streaming, interrupted: interrupted)) { section in
            switch section.content {
            case .prose(let value):
                ShionMarkdownView(value).font(.system(size: quick ? 14 : 15)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .waiting:
                ProgressView(ShionL10n.string("reply.drawing", language: lang))
                    .controlSize(.small).foregroundStyle(.secondary)
            case .fallback(let source):
                ReplyFallback(source: source)
            case .program(let source):
                let key = ShionInteractiveEdits.Key(
                    branch: ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId),
                    turn: scope, model: model, after: after, index: section.id, program: source)
                ReplySurface(store: store, thread: thread, key: key, source: source, quick: quick)
                    .id(key)
            }
        }
    }
}

private struct ReplyFallback: View {
    let source: String
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        DisclosureGroup(ShionL10n.string("reply.unavailable", language: lang)) {
            Text(verbatim: source).font(.system(.caption, design: .monospaced))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout).foregroundStyle(.secondary)
        .accessibilityIdentifier("shion.interactive.fallback")
    }
}

struct ReplySurface: View {
    let store: ShionStore
    let thread: ThreadSummary
    let key: ShionInteractiveEdits.Key
    let source: String
    let quick: Bool
    var fallback: String? = nil

    @Environment(\.openURL) private var openURL
    @Environment(\.pauseAnswerFollow) private var pauseFollow
    @Environment(\.colorScheme) private var scheme
    @State private var supported: Bool?

    private static let parser = try? OpenUILang.Library(json: LangText(IntelligentUI.library.specJSON))

    private var state: Binding<OpenUIState> {
        Binding(get: {
            if let saved = store.interactiveEdits[key], let value = try? OpenUIState(json: saved) {
                return value
            }
            return OpenUIState([:])
        }, set: { edit in
            pauseFollow()
            store.interactiveEdits[key] = edit.json
        })
    }

    var body: some View {
        Group {
            switch supported {
            case true:
                // This display is complete and validated. Later paragraphs can
                // stream without disabling or reconstructing this instance.
                OpenUIView(source, isStreaming: false, state: state)
                    .openUILibrary(IntelligentUI.library)
                    .onOpenUIAction { event in handle(event) }
                    .onOpenUIError { errors in
                        if !errors.isEmpty { supported = false }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(quick ? 12 : 16)
                    .background(WorkspacePalette(scheme).tint, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shion.interactive.surface")
            case false:
                if let fallback, !fallback.isEmpty {
                    Text(verbatim: fallback).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    ReplyFallback(source: source)
                }
            case nil:
                ProgressView().controlSize(.small)
            }
        }
        .task {
            guard supported == nil else { return }
            supported = Self.parser.map { InteractiveSection.accepts(source, library: $0) } ?? false
        }
    }

    private func handle(_ event: OpenUIActionEvent) {
        switch event {
        case .continueConversation(let message, _, _):
            guard store.draftInteractiveFollowUp(message, for: thread, quick: quick) else { return }
            pauseFollow()
        case .openURL(let url, _):
            guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else { return }
            openURL(url)
        case .custom:
            break
        }
    }
}

extension ShionStore {
    /// Keep the user's existing text. Form data and action context are not
    /// forwarded to the gateway. Only pressing Send submits this draft.
    @discardableResult
    func draftInteractiveFollowUp(_ message: String, for thread: ThreadSummary, quick: Bool) -> Bool {
        let proposal = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proposal.isEmpty, proposal.utf8.count <= 4_096 else { return false }
        let draft = quick ? quickDraft : composerDraft(for: thread)
        draft.promptText = [draft.promptText, proposal].filter { !$0.isEmpty }.joined(separator: "\n")
        if quick { requestQuickAskFocus() } else { composerFocusRequest &+= 1 }
        return true
    }
}
