import SwiftUI
import ShionKit
import ShionProtocol
import UniformTypeIdentifiers

struct MessageComposer: View {
    let store: ShionStore
    let thread: ThreadSummary?
    let draft: ShionComposerDraft
    let dictation: ShionDictation
    var quick = false
    var onClose: (() -> Void)?
    @Environment(\.shionLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shionSnapshotRendering) private var snapshot
    @Environment(\.scenePhase) private var scene
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    @AppStorage("Shion.DictationLocale") private var dictationLocale = ""
    @State private var importFile = false
    @State private var choosingModel = false
    @State private var choosingComparison = false
    @State private var memo = false
    @State private var sending = false
    @FocusState private var focused: Bool
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var initial: Bool { quick && thread == nil }
    private var streaming: Bool {
        guard let thread else { return false }
        return store.isThreadStreaming(thread.threadId, branchId: thread.activeBranchId)
    }
    private var busy: Bool { sending || draft.resolvingRoute || draft.routeQuestion != nil }
    private var modelIssue: ShionModelIssue? { store.modelIssue(in: draft) }
    private var enabled: Bool {
        !busy && !draft.isUploading && !dictation.isActive && !streaming && !store.isDemoPreview && modelIssue == nil &&
        (!draft.showCompareBar || draft.compareSelection.count > 1) &&
        (!draft.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draft.stagedAttachments.isEmpty)
    }
    private var placeholder: String {
        tr(initial ? "quickask.placeholder" : quick ? "quickask.again" : "threads.composer_placeholder")
    }
    private var focusSignal: Int { quick ? store.quickAskFocusTrigger : store.composerFocusRequest }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    @ViewBuilder var body: some View {
        if snapshot { layout }
        else { live }
    }

    private var layout: some View {
        VStack(alignment: .leading, spacing: quick ? 7 : 10) {
            RouteChoiceView(store: store, draft: draft)
            if let issue = modelIssue, draft.routeQuestion == nil {
                Button {
                    if issue == .comparison { choosingComparison = true } else { choosingModel = true }
                } label: {
                    Label(tr(issue.rawValue), systemImage: "exclamationmark.triangle")
                        .font(.callout).multilineTextAlignment(.leading).foregroundStyle(p.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("shion.models.reselect")
            }
            if let issue = dictation.issue {
                HStack {
                    Text(issue).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    DeskIcon(tr("workspace.dismiss"), "xmark") { dictation.dismissIssue() }
                }.foregroundStyle(.secondary)
            }
            if dictation.isActive { dictationStrip }
            if draft.isUploading { ProgressView(value: draft.uploadFraction).controlSize(.small) }
            if draft.showCompareBar { comparisons }
            if draft.pills.contains(where: { !ShionInteractiveReply.matches($0) }) {
                ComposerContextPillBar(store: store, draft: draft)
            }
            if hasAttachments { chips }
            if quick { quickRow } else { desktopEntry }
        }
        .buttonStyle(.plain)
    }

    private var live: some View {
        layout
        .onChange(of: focusSignal) { _, _ in focused = true }
        .onChange(of: dictation.phase) { _, phase in
            if phase == .idle {
                if quick { store.requestQuickAskFocus() } else { store.composerFocusRequest &+= 1 }
            }
        }
        .onAppear { if quick && !store.isDemoPreview { focused = true } }
        .onChange(of: store.endpointGeneration) { _, _ in dictation.cancel(discard: true) }
        .onChange(of: scene) { _, value in if value == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
        .popover(isPresented: $choosingModel, arrowEdge: .bottom) {
            ModelChooser(store: store, draft: draft)
        }
        .popover(isPresented: $choosingComparison, arrowEdge: .bottom) {
            ModelChooser(store: store, draft: draft, comparison: true)
        }
        .sheet(isPresented: $memo) {
            VoiceMemoSheet(store: store, attachTo: draft)
                #if os(macOS)
                .frame(minWidth: 375, minHeight: 265)
                #endif
        }
        .fileImporter(isPresented: $importFile, allowedContentTypes: [.item]) {
            if case .success(let url) = $0 { upload(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !store.isDemoPreview else { return false }
            let files = urls.filter(\.isFileURL)
            for url in files.prefix(12) { upload(url) }
            return !files.isEmpty
        }
    }

    private var desktopEntry: some View {
        @Bindable var draft = draft
        return VStack(alignment: .leading, spacing: 9) {
            editor
            HStack(spacing: 5) {
                #if os(iOS)
                ContextChooser(store: store, thread: thread, next: $draft.references, adding: widthClass != .compact, compact: true)
                #else
                ContextChooser(store: store, thread: thread, next: $draft.references, adding: true)
                #endif
                menu
                if draft.resolvingRoute { ProgressView().controlSize(.small) }
                Spacer(minLength: 3)
                modelMenu
                microphone
                sendButton
            }.foregroundStyle(.secondary)
        }.padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 10)
            .background(p.field, in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(p.ink.opacity(0.34), lineWidth: 1))
            .shadow(color: p.ink.opacity(0.07), radius: 7, y: 3)
    }

    private var quickRow: some View {
        @Bindable var draft = draft
        return HStack(spacing: 6) {
            if initial { ShionMark(size: 28) }
            editor
            if draft.resolvingRoute { ProgressView().controlSize(.small) }
            ContextChooser(store: store, thread: thread, next: $draft.references, adding: true, compact: true)
            menu
            microphone
            sendButton
            if initial, let onClose {
                DeskIcon(tr("quickask.close"), "xmark", action: onClose)
                    .accessibilityIdentifier("shion.quick.close")
            }
        }.foregroundStyle(.secondary)
    }

    @ViewBuilder private var editor: some View {
        @Bindable var draft = draft
        if snapshot {
            Text(draft.promptText.isEmpty ? placeholder : draft.promptText)
                .foregroundStyle(draft.promptText.isEmpty ? Color.secondary : Color.primary)
                .font(.system(size: initial ? 18 : 15))
                .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
        } else {
            #if os(macOS)
            MacMessageInput(text: $draft.promptText, placeholder: placeholder, compact: quick,
                            enabled: !busy && !dictation.isActive, focus: focusSignal, submit: submit)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(quick ? "shion.quick.input" : "shion.discussion.input")
            #else
            Group {
                if quick {
                    TextField(placeholder, text: $draft.promptText)
                } else {
                    TextField(placeholder, text: $draft.promptText, axis: .vertical).lineLimit(1...6)
                }
            }
            .font(.body).foregroundStyle(.primary).textFieldStyle(.plain)
            .disabled(busy || dictation.isActive).focused($focused)
            .submitLabel(.send).onSubmit(submit)
            .accessibilityIdentifier(quick ? "shion.quick.input" : "shion.discussion.input")
            #endif
        }
    }

    private var interactiveFormat: ContextAttachment? { draft.pills.first(where: ShionInteractiveReply.matches) }

    private var hasAttachments: Bool {
        interactiveFormat != nil || !draft.references.isEmpty || !draft.stagedAttachments.isEmpty || draft.choice != nil ||
        draft.destination != .automatic || (quick && store.startFreshQuickAsk)
    }

    @ViewBuilder private func chip(_ title: String, icon: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(title).lineLimit(1)
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }.accessibilityLabel(tr("context.remove_next"))
        }.font(.caption).padding(.horizontal, 9).padding(.vertical, 6)
            .foregroundStyle(p.ink).background(p.tint, in: Capsule())
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let format = interactiveFormat {
                    Button { draft.togglePill(format) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                            Text(tr("reply.interactive") + " · " + tr("desk.onlyOnce")).lineLimit(1)
                            Image(systemName: "xmark.circle.fill")
                        }.font(.caption).padding(.horizontal, 9).padding(.vertical, 6)
                            .foregroundStyle(p.ink).background(p.tint, in: Capsule())
                    }
                    .accessibilityLabel(tr("context.remove_next") + " " + tr("reply.interactive"))
                    .accessibilityIdentifier("shion.composer.interactive.remove")
                }
                if case .discussion(let location) = draft.destination {
                    chip(store.threads.first(where: { $0.threadId == location.threadId })?.title ?? tr("desk.target"), icon: "bubble.left") {
                        draft.destination = .automatic
                    }
                } else if draft.destination != .automatic || (quick && store.startFreshQuickAsk) {
                    chip(tr(draft.destination == .aside ? "desk.aside" : "quickask.independent"), icon: "arrow.triangle.branch") {
                        draft.destination = .automatic
                        if quick { store.automaticQuickAsk() }
                    }
                }
                if let title = draft.choiceLabel { chip(title, icon: "hand.tap") { draft.clearChoice() } }
                ForEach(draft.stagedAttachments, id: \.attachmentId) { attachment in
                    chip(attachment.filename, icon: "paperclip") { draft.stagedAttachments.removeAll { $0 == attachment } }
                }
                ForEach(draft.references.indices, id: \.self) { i in
                    let ref = draft.references[i]
                    chip(referenceTitle(ref.source) + " · " + tr("desk.onlyOnce"), icon: "quote.opening") {
                        draft.references.removeAll { $0.source == ref.source }
                    }
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func referenceTitle(_ src: ContextSource) -> String {
        switch src.kind {
        case .library: store.libraryFiles.first { $0.fileId == src.sourceId }?.filename ?? tr("desk.files")
        case .thread: store.threads.first { $0.threadId == src.sourceId }?.title ?? tr("desk.active")
        case .insight: store.insights.first { $0.insightId == src.sourceId }?.title ?? tr("desk.sources")
        default: tr("memory.title")
        }
    }

    @ViewBuilder private var menu: some View {
        if snapshot { Image(systemName: "ellipsis").frame(width: 26, height: 28) }
        else { liveMenu }
    }

    private var liveMenu: some View {
        let format = interactiveFormat
        return Menu {
            Button { importFile = true } label: { Label(tr("desk.addfile"), systemImage: "paperclip") }
            Button { draft.togglePill(format ?? ShionInteractiveReply.attachment(language: lang)) } label: {
                Label(tr("reply.interactive"), systemImage: format == nil ? "slider.horizontal.3" : "checkmark")
            }
            .accessibilityIdentifier("shion.composer.interactive")
            Button { memo = true } label: { Label(tr("memo.title"), systemImage: "waveform") }
                .disabled(dictation.isActive).accessibilityIdentifier("shion.memo.open")
            Menu(tr("dictation.language")) {
                Picker(tr("dictation.language"), selection: $dictationLocale) {
                    Text(tr("dictation.default")).tag("")
                    Text("中文（普通话）").tag("zh-CN")
                    Text("日本語").tag("ja-JP")
                    Text("English").tag("en-US")
                }
            }
            if !store.availableContextPills.isEmpty {
                Section(tr("ext.slot2.context_label")) {
                    ForEach(store.availableContextPills, id: \.pillId) { pill in
                        Button { draft.togglePill(pill) } label: {
                            Label(pill.label, systemImage: draft.pills.contains(pill) ? "checkmark" : "plus")
                        }
                    }
                }
            }
            Divider()
            Menu(tr("desk.target")) { destinations }
            if quick {
                Button { choosingModel = true } label: { Label(tr("model.choose") + " · " + modelLabel, systemImage: "cpu") }
            }
            Button { choosingComparison = true } label: {
                Label(tr("threads.compare_models"), systemImage: draft.showCompareBar ? "checkmark" : "rectangle.split.3x1")
            }
        } label: { Image(systemName: "ellipsis").frame(width: 26, height: 28).contentShape(Rectangle()) }
            .deskMenu().accessibilityLabel(tr("desk.tools")).accessibilityIdentifier("shion.composer.more")
            .disabled(busy)
    }

    private var destinations: some View {
        Group {
            Button(tr("context.auto")) {
                draft.destination = .automatic
                if quick { store.automaticQuickAsk() }
            }
            Button(tr("quickask.independent")) {
                if quick { store.resetScratchThread() }
                else { draft.destination = .independent; draft.clearChoice() }
            }
            if thread != nil {
                Button(tr("desk.asideNew")) { draft.destination = .aside; draft.clearChoice() }
            }
            Divider()
            ForEach(store.threads.filter { !$0.threadId.hasPrefix("pending-") }.prefix(24), id: \.threadId) { t in
                Button(t.title) {
                    if quick { store.resumeQuickAsk(t.location) }
                    else { draft.destination = .discussion(t.location); draft.clearChoice() }
                }
            }
        }
    }

    private var modelLabel: String {
        let status = store.status(for: draft.primaryModel)
        let label = status?.concise(lang) ?? draft.primaryModel.shortLabel(in: lang)
        guard let level = draft.thinkingLevel, level != "auto" else { return label }
        return label + " · " + tr("effort." + level)
    }

    private var modelMenu: some View {
        Button { choosingModel = true } label: {
            HStack(spacing: 5) {
                Text(modelLabel).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(tr("model.choose")).accessibilityValue(modelLabel)
        .help(modelLabel).accessibilityIdentifier("shion.model.choose")
        .disabled(busy)
    }

    private var comparisons: some View {
        HStack(spacing: 8) {
            Button { choosingComparison = true } label: {
                Label(ShionL10n.format("threads.comparing_count", draft.compareSelection.count, language: lang),
                      systemImage: "rectangle.split.3x1")
            }.fixedSize()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(draft.compareSelection, id: \.self) { slot in
                        let label = store.status(for: slot)?.concise(lang) ?? slot.shortLabel(in: lang)
                        let effort = draft.thinkingByModel[slot] ?? "auto"
                        chip(label + (effort == "auto" ? "" : " · " + tr("effort." + effort)), icon: "checkmark") {
                            draft.compareSelection.removeAll { $0 == slot }
                            draft.showCompareBar = !draft.compareSelection.isEmpty
                        }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
            DeskIcon(tr("threads.cancel"), "xmark") { draft.showCompareBar = false; draft.compareSelection = [] }
        }.font(.caption).foregroundStyle(p.ink)
    }

    private var language: Locale {
        if !dictationLocale.isEmpty { return Locale(identifier: dictationLocale) }
        switch lang.resolved() {
        case .zhHans: return Locale(identifier: "zh-CN")
        case .ja: return Locale(identifier: "ja-JP")
        default: return Locale(identifier: "en-US")
        }
    }

    private var dictationStrip: some View {
        HStack(spacing: 7) {
            Image(systemName: "waveform").foregroundStyle(p.ink)
            Text(tr("dictation." + String(describing: dictation.phase))).font(.callout)
            if dictation.phase != .listening { ProgressView().controlSize(.small) }
            Spacer()
            Button(tr("threads.cancel")) { dictation.cancel(discard: true) }
        }.font(.caption)
    }

    private var microphone: some View {
        let on = dictation.isActive
        return DeskIcon(tr(on ? "dictation.stop" : "dictation.start"), on ? "stop.circle.fill" : "mic") {
            if on { dictation.stop() } else { dictation.start(into: draft, locale: language) }
        }.disabled(busy || dictation.phase == .finalizing)
            .foregroundStyle(on ? Color.red : Color.secondary).accessibilityIdentifier("shion.dictate")
    }

    private var sendButton: some View {
        Button {
            if streaming, let thread {
                Task { do { try await store.abortThread(threadId: thread.threadId) } catch { store.recordClientError(error) } }
            } else { submit() }
        } label: {
            Image(systemName: streaming ? "stop.fill" : "arrow.up")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(p.buttonText)
                .frame(width: 33, height: 33).background(p.accent.opacity(streaming || enabled ? 1 : 0.39), in: Circle())
        }.disabled(!streaming && !enabled)
            .accessibilityLabel(tr(streaming ? "threads.abort" : "threads.send"))
            .accessibilityIdentifier("shion.composer.send")
    }

    private func submit() {
        guard enabled else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await store.submitDraft(draft, thread: thread, quick: quick)
                #if os(macOS)
                if draft.routeQuestion == nil {
                    if quick { store.requestQuickAskFocus() } else { store.composerFocusRequest &+= 1 }
                }
                #endif
            }
            catch is CancellationError {} catch { store.recordClientError(error) }
        }
    }

    private func upload(_ url: URL) {
        guard !store.isDemoPreview else { return }
        let generation = store.endpointGeneration
        let accessed = url.startAccessingSecurityScopedResource()
        draft.beginUpload()
        Task {
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
                draft.finishUpload()
            }
            do {
                guard store.endpointGeneration == generation else { return }
                let ref = try await store.uploadAttachment(fileURL: url, sourceHint: .dragDrop) { value in
                    Task { @MainActor in draft.uploadFraction = value.fractionCompleted }
                }
                guard store.endpointGeneration == generation else { return }
                draft.stagedAttachments.append(ref)
            } catch {
                if generation == store.endpointGeneration { store.recordClientError(error) }
            }
        }
    }
}
