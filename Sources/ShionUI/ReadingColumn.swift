import Foundation
import SwiftUI
import PDFKit
import QuickLook
import AVKit
import ShionKit
import ShionProtocol

@MainActor final class ReaderSelection {
    weak var pdf: PDFView?
}

struct DocumentDiscussionActions: View {
    let store: ShionStore
    let file: LibraryFileItem
    var alongside = false
    @Environment(\.shionSnapshotRendering) private var snapshot
    @Environment(\.shionLanguage) private var lang
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }
    private var links: [ThreadLocation] {
        store.linkedDiscussions(for: ContextSource(kind: .library, sourceId: file.fileId))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if snapshot && alongside {
                    Label(tr("context.related") + " · \(links.count)", systemImage: "link")
                } else if alongside, !links.isEmpty {
                    Menu {
                        ForEach(links.indices, id: \.self) { i in choice(links[i]) }
                    } label: { Label(tr("context.related") + " · \(links.count)", systemImage: "link").lineLimit(1) }.deskMenu()
                } else if !alongside, store.selectedThread != nil {
                    Button { store.readBesideConversation(file.fileId) } label: {
                        Label(tr("desk.read"), systemImage: "rectangle.split.2x1")
                    }.accessibilityIdentifier("shion.library.read")
                }
                DeskIcon(tr("graph.title"), "point.3.connected.trianglepath.dotted") {
                    store.graphRoot = .file(file.fileId)
                }.accessibilityIdentifier("shion.graph.file")
                Spacer(minLength: 0)
                Button { store.beginDiscussion(about: file) } label: {
                    Label(tr("desk.newFrom"), systemImage: "square.and.pencil").lineLimit(1)
                }.accessibilityIdentifier("shion.library.newDiscussion")
            }
            if !alongside {
                ForEach(links.indices, id: \.self) { i in choice(links[i]) }
            }
        }.buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.system(size: 13, weight: .medium))
    }

    @ViewBuilder private func choice(_ location: ThreadLocation) -> some View {
        if let thread = store.threads.first(where: { $0.threadId == location.threadId }) {
            let branch = thread.branches?.first(where: { $0.branchId == location.branchId })
            Button { store.readBesideConversation(file.fileId, location: location) } label: {
                Label(thread.title + ((thread.branches?.count ?? 0) > 1 ? " · " + (branch?.label ?? location.branchId) : ""), systemImage: "bubble.left")
                    .lineLimit(1)
            }.accessibilityIdentifier("shion.library.discussion." + location.threadId)
        }
    }
}

struct ReadingColumn: View {
    let store: ShionStore
    let file: LibraryFileItem
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var snapshot
    @State private var reader = ReaderSelection()
    @State private var content = ""
    @State private var local: URL?
    @State private var preview: URL?
    @State private var player: AVPlayer?
    @State private var loading = false
    @State private var warning: String?
    private var p: WorkspacePalette { WorkspacePalette(scheme) }
    private var draft: ShionComposerDraft { store.composerDraft(for: store.selectedThread) }
    private var source: ContextSource { ContextSource(kind: .library, sourceId: file.fileId) }
    private var blocked: Bool { store.selectedThread?.activeBindings.contains { $0.source == source && $0.blocked == true } == true }
    private var phrase: String? {
        guard store.readingHighlight?.fileId == file.fileId, !blocked else { return nil }
        return store.readingHighlight?.phrase
    }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                #if os(macOS)
                if !snapshot { Color.clear.frame(width: 65, height: 1) }
                #endif
                DeskIcon(tr("desk.files"), "books.vertical") { store.focusLibrary(file.fileId) }
                Text(file.filename).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(file.filename)
                Spacer(minLength: 0)
                if compact {
                    DeskIcon(tr("graph.title"), "point.3.connected.trianglepath.dotted") {
                        store.graphRoot = .file(file.fileId)
                    }.accessibilityIdentifier("shion.graph.file")
                }
                if let local {
                    DeskIcon(tr("library.open_quicklook"), "eye") { preview = local }
                }
                Button { quote() } label: { Image(systemName: "quote.opening").frame(width: 21, height: 25) }
                    .buttonStyle(WorkspaceButtonStyle(inset: 4)).help(tr("desk.quote")).disabled(blocked)
                    .accessibilityLabel(tr("desk.quote")).accessibilityIdentifier("shion.reader.quote")
                DeskIcon(tr("desk.closeReader"), "rectangle.righthalf.inset.filled") { store.endReading() }
                    .accessibilityIdentifier("shion.reader.close")
            }.padding(.horizontal, compact ? 7 : 12).frame(minHeight: compact ? 40 : 55)
            Divider()
            if let warning {
                HStack { Text(warning).font(.caption).lineLimit(2); Spacer()
                    DeskIcon(tr("workspace.dismiss"), "xmark") { self.warning = nil }
                }.padding(.horizontal, 12)
            }
            if let player { VideoPlayer(player: player).frame(height: compact ? 57 : 110) }
            readerBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: Color.black.opacity(0.06), radius: 5, y: 2)
                .layoutPriority(1)
                .padding(.horizontal, compact ? 10 : 18).padding(.top, compact ? 5 : 17)
            if !compact {
                DocumentDiscussionActions(store: store, file: file, alongside: true)
                    .padding(.horizontal, 20).padding(.vertical, 16)
            }
        }
        .background(p.desk.ignoresSafeArea()).quickLookPreview($preview)
        .onAppear { store.readerSelection = { [weak reader] in reader?.pdf?.currentSelection?.string } }
        .onDisappear {
            player?.pause()
            if store.readingFileId == file.fileId { store.readerSelection = nil }
        }
        .task(id: file.fileId + "/" + (file.etag ?? file.updatedAt)) { await load() }
    }

    @ViewBuilder private var readerBody: some View {
        if file.mediaKind == .pdf, let local, !snapshot {
            NativePDFCitationView(fileURL: local,
                                  citationTarget: store.activeCitationTarget?.fileId == file.fileId ? store.activeCitationTarget : nil,
                                  reader: reader, phrase: phrase)
        } else if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let material = content.isEmpty ? file.transcriptMarkdown ?? file.summary ?? file.filename : content
            let lines = material.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            ShionScrollArea {
                VStack(alignment: .leading, spacing: compact ? 8 : 15) {
                    if !compact {
                        Text(file.mediaKind.displayTitle(in: lang)).font(.caption).tracking(1).foregroundStyle(.secondary)
                        Divider()
                        Text(file.filename).font(.system(size: 21, weight: .semibold, design: .serif))
                    }
                    ForEach(lines.indices, id: \.self) { i in
                        let line = lines[i]
                        Text(highlighted(line))
                            .font(.system(size: compact ? 13 : 15, design: .serif)).lineSpacing(6)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            .contextMenu { Button(tr("desk.quote")) { quote(line) }.disabled(blocked) }
                        if i == (lines.count > 1 ? 1 : 0) && !compact {
                            Button { quote(line) } label: { Label(tr("desk.quote"), systemImage: "quote.opening") }
                                .buttonStyle(.plain).foregroundStyle(p.ink).font(.caption).disabled(blocked)
                        }
                    }
                }.padding(compact ? 11 : 26).frame(maxWidth: .infinity, alignment: .leading)
            }.background(p.sheet)
        }
    }

    private func highlighted(_ line: String) -> AttributedString {
        var result = AttributedString(line)
        for term in ShionReadingHighlight.searchTerms(phrase ?? "") {
            if let range = result.range(of: term, options: [.caseInsensitive, .widthInsensitive]) {
                result[range].backgroundColor = p.marker
                result[range].font = .body.bold()
                break
            }
        }
        return result
    }

    private func quote(_ supplied: String? = nil) {
        guard !blocked else { return }
        let text = supplied ?? reader.pdf?.currentSelection?.string
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.quoteReading(file, text: text, into: draft)
        } else if file.mediaKind == .pdf {
            warning = tr("desk.noText"); return
        } else if !draft.references.contains(where: { $0.source == source }), draft.references.count < 12 {
            draft.references.append(ContextReference(source: source, level: .excerpt))
        }
        warning = nil
        store.composerFocusRequest &+= 1
    }

    private func load() async {
        player?.pause(); player = nil; local = nil; content = ""; warning = nil
        guard !snapshot, !store.isDemoPreview, let config = store.endpointConfig else { return }
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        if file.mediaKind == .audio {
            let asset = AVURLAsset(url: config.libraryFileContentURL(for: file), options: ShionLibraryCache.audioStreamAssetOptions(config: config))
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            return
        }
        do {
            let url = try await ShionLibraryCache.shared.localFileURL(for: file, config: config)
            try Task.checkCancellation()
            local = url
            if file.mediaKind == .markdown || file.mimeType.hasPrefix("text/") {
                let text = try await Task.detached(priority: .userInitiated) {
                    let stream = try FileHandle(forReadingFrom: url)
                    defer { try? stream.close() }
                    return String(decoding: try stream.read(upToCount: 512_000) ?? Data(), as: UTF8.self)
                }.value
                try Task.checkCancellation()
                content = text
            } else if file.mediaKind != .pdf, let thread = store.selectedThread, !blocked, let api = store.makeRESTClient() {
                let item = try await api.readContext(in: thread.location, reference: ContextReference(source: source, level: .excerpt))
                try Task.checkCancellation()
                content = item.body
            }
        } catch { if !Task.isCancelled { warning = error.localizedDescription } }
    }
}
