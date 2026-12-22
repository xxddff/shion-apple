import Foundation
import SwiftUI
import PDFKit
import QuickLook
import AVKit
import AVFoundation
import CoreMedia
import UniformTypeIdentifiers
import ShionProtocol
import ShionKit

/// View 3 — Unified VPS File Library & Citation Reader (`PDFKit`, `AVKit` HTTP `Range` audio streaming, `QuickLook`, TUS upload & collapsible `LongHorizonWatch` strip).
public struct LibraryWorkspaceView: View {
    public let store: ShionStore
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot

    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    @State private var selectedMediaFilter: LibraryFileItemMediaKind?
    @State private var showWatchesExpanded = false
    @State private var showFileImporter = false
    @State private var memo = false
    @State private var isUploading = false
    @State private var uploadFraction = 0.0
    @State private var quickLookURL: URL?

    public init(store: ShionStore, search: String = "") {
        self.store = store
        _searchText = State(initialValue: search)
    }
    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    private var filteredFiles: [LibraryFileItem] {
        store.libraryFiles.filter { item in
            if let m = selectedMediaFilter, item.mediaKind != m { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || item.filename.localizedCaseInsensitiveContains(q) || (item.summary?.localizedCaseInsensitiveContains(q) ?? false) || (item.transcriptMarkdown?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private var selectedFile: LibraryFileItem? {
        store.selectedLibraryFileId.flatMap { id in filteredFiles.first { $0.fileId == id } } ?? filteredFiles.first
    }

    public var body: some View {
        CollectionPage {
            libraryToolbarHeader
            if !store.activeWatches.isEmpty { Divider(); collapsibleWatchesStrip }
        } results: {
            if filteredFiles.isEmpty {
                if store.libraryFiles.isEmpty {
                    CollectionPlaceholder(symbol: "books.vertical", title: tr("library.empty_title"),
                        subtitle: tr("library.empty_desc"), actionTitle: tr("library.choose")) { showFileImporter = true }
                } else {
                    CollectionPlaceholder(symbol: "magnifyingglass", title: tr("collection.noMatches"),
                        subtitle: tr("collection.narrowed"), actionTitle: tr("collection.clear")) {
                            searchText = ""; selectedMediaFilter = nil
                        }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ShionScrollArea {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(filteredFiles, id: \.fileId) { f in
                                    Button { store.selectedLibraryFileId = f.fileId } label: { fileRow(f, isSelected: f.fileId == selectedFile?.fileId) }.buttonStyle(.plain)
                                }
                            }.padding(12)
                        }.frame(width: 270)
                        Divider()
                        if let file = selectedFile {
                            LibraryCitationReaderPane(file: file, store: store) { quickLookURL = $0 }.frame(minWidth: 340)
                        }
                    }
                    ShionScrollArea {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(filteredFiles, id: \.fileId) { f in
                                Button { store.selectedLibraryFileId = f.fileId } label: { fileRow(f, isSelected: f.fileId == selectedFile?.fileId) }.buttonStyle(.plain)
                            }
                            if let file = selectedFile { Divider(); LibraryCitationReaderPane(file: file, store: store) { quickLookURL = $0 } }
                        }.padding(14)
                    }
                }
            }
        }
        .navigationTitle(tr("workspace.section.library"))
        .sheet(isPresented: $memo) { VoiceMemoSheet(store: store, attachTo: nil) }
        .modifier(LibraryLiveSheetModifiers(isSnapshot: isSnapshot, quickLookURL: $quickLookURL, showFileImporter: $showFileImporter, onUpload: uploadToLibrary))
    }

    private var libraryToolbarHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                #if os(macOS)
                Text(tr("workspace.section.library")).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                #endif
                CollectionSearch(placeholder: tr("library.search_placeholder"), query: $searchText)
                    #if os(macOS)
                    .frame(maxWidth: 340)
                    #endif
                DeskIcon(tr("memo.title"), "waveform.badge.mic") { memo = true }
                    .accessibilityIdentifier("shion.library.memo")
                Button { showFileImporter = true } label: {
                    Label(tr("library.upload_button"), systemImage: "icloud.and.arrow.up")
                        #if os(iOS)
                        .labelStyle(.iconOnly)
                        #endif
                }.buttonStyle(.borderedProminent).tint(WorkspacePalette(scheme).accent)
                    .accessibilityIdentifier("shion.library.import")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            if isUploading {
                ProgressView(value: uploadFraction) { Text(ShionL10n.format("library.uploading_tus", Int(uploadFraction * 100), language: lang)).font(.caption2) }
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            CollectionFilters {
                CollectionFilter(title: tr("library.filter.all"), selected: selectedMediaFilter == nil) { selectedMediaFilter = nil }
                ForEach([LibraryFileItemMediaKind.pdf, .audio, .office, .markdown, .image], id: \.self) { kind in
                    CollectionFilter(title: kind.displayTitle(in: lang), symbol: kind.symbolName,
                                     selected: selectedMediaFilter == kind) { selectedMediaFilter = kind }
                }
            }
        }
    }

    private var collapsibleWatchesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showWatchesExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "binoculars.fill").foregroundStyle(.teal)
                    Text(ShionL10n.format("watches.strip_title", store.activeWatches.count, language: lang)).font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: showWatchesExpanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain)

            if showWatchesExpanded {
                ForEach(store.activeWatches, id: \.watchId) { w in
                    HStack(spacing: 10) {
                        Text(w.title).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(w.status.displayTitle(in: lang)).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).shionGlassPill()
                        Spacer()
                        Menu {
                            Button(tr("watches.check_now")) { Task { try? await store.controlWatch(watchId: w.watchId, operation: .checkNow) } }
                            Button(w.status == .paused ? tr("watches.resume") : tr("watches.pause")) {
                                Task { try? await store.controlWatch(watchId: w.watchId, operation: w.status == .paused ? .resume : .pause) }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func fileRow(_ file: LibraryFileItem, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: file.mediaKind.symbolName).foregroundStyle(WorkspacePalette(scheme).ink)
                Text(file.filename).font(.subheadline.weight(.semibold)).foregroundStyle(isSelected ? WorkspacePalette(scheme).ink : Color.primary).lineLimit(1)
                Spacer()
                Text(file.indexStatus.displayTitle(in: lang)).font(.caption2).foregroundStyle(Color.secondary)
            }
            if let s = file.summary, !s.isEmpty { Text(s).font(.caption).foregroundStyle(Color.secondary).lineLimit(2) }
            HStack(spacing: 8) {
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.sizeBytes), countStyle: .file))
                if let p = file.pageCount { Text("\(p)p") }
                if let ins = file.extractedInsightsCount, ins > 0 { Text(ShionL10n.format("library.insights_extracted", ins, language: lang)) }
                if let tasks = file.omnifocusTasksCount, tasks > 0 { Text(ShionL10n.format("library.omnifocus_routed", tasks, language: lang)) }
            }.font(.caption2).foregroundStyle(Color.secondary)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? WorkspacePalette(scheme).mist : Color.clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private func uploadToLibrary(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        isUploading = true; uploadFraction = 0
        Task {
            defer { if accessed { url.stopAccessingSecurityScopedResource() }; isUploading = false }
            do { _ = try await store.uploadAttachment(fileURL: url, sourceHint: .vpsLibrary) { p in Task { @MainActor in uploadFraction = p.fractionCompleted } } }
            catch { store.recordClientError(error) }
        }
    }
}

private struct LibraryLiveSheetModifiers: ViewModifier {
    let isSnapshot: Bool
    @Binding var quickLookURL: URL?
    @Binding var showFileImporter: Bool
    let onUpload: (URL) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if isSnapshot {
            content
        } else {
            content
                .quickLookPreview($quickLookURL)
                .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { if case .success(let u) = $0 { onUpload(u) } }
                .dropDestination(for: URL.self) { urls, _ in guard let u = urls.first else { return false }; onUpload(u); return true }
        }
    }
}

public struct LibraryCitationReaderPane: View {
    public let file: LibraryFileItem, store: ShionStore, onOpenQuickLook: @MainActor (URL) -> Void
    @Environment(\.shionLanguage) private var lang
    @Environment(\.shionSnapshotRendering) private var isSnapshot

    @State private var localCachedURL: URL?
    @State private var isLoading = false
    @State private var player: AVPlayer?
    @State private var playerFileId: String?

    public init(file: LibraryFileItem, store: ShionStore, onOpenQuickLook: @escaping @MainActor (URL) -> Void) {
        self.file = file; self.store = store; self.onOpenQuickLook = onOpenQuickLook
    }

    private var activeTarget: ShionCitationTarget? {
        guard let t = store.activeCitationTarget, t.fileId == file.fileId else { return nil }
        return t
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: file.mediaKind.symbolName).font(.title3).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.filename).font(.headline)
                    Text(file.relativePath).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                if let page = activeTarget?.pageNumber {
                    Text(ShionL10n.format("library.page_badge", page, language: lang)).font(.caption.monospaced().weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).shionGlassPill(isActive: true)
                }
                if let seek = activeTarget?.seekSeconds {
                    Text(ShionL10n.format("library.seek_badge", String(format: "%02d:%02d", Int(seek) / 60, Int(seek) % 60), language: lang)).font(.caption.monospaced().weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).shionGlassPill(isActive: true)
                }
                Spacer()
                if let url = localCachedURL {
                    Button { onOpenQuickLook(url) } label: { Label(ShionL10n.string("library.open_quicklook", language: lang), systemImage: "eye") }.buttonStyle(.bordered).controlSize(.small)
                }
                Button(role: .destructive) { Task { try? await store.deleteLibraryFile(fileId: file.fileId) } } label: { Image(systemName: "trash") }.buttonStyle(.bordered).controlSize(.small)
            }

            DocumentDiscussionActions(store: store, file: file)
            if let summary = file.summary, !summary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ShionL10n.string("library.summary_header", language: lang)).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Text(summary).font(.callout)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).shionCardChrome(cornerRadius: 10)
            }

            switch file.mediaKind {
            case .pdf:
                if !isSnapshot, let url = localCachedURL {
                    NativePDFCitationView(fileURL: url, citationTarget: activeTarget).frame(minHeight: 380).clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.richtext").font(.largeTitle).foregroundStyle(.secondary)
                        Text(file.filename).font(.subheadline.weight(.semibold))
                        if isLoading { ProgressView().controlSize(.small) }
                    }.frame(maxWidth: .infinity, minHeight: 240).shionCardChrome(cornerRadius: 12)
                }
            case .audio:
                if !isSnapshot, let player { VideoPlayer(player: player).frame(height: 110).clipShape(RoundedRectangle(cornerRadius: 12)) }
                if let transcript = file.transcriptMarkdown, !transcript.isEmpty {
                    ShionScrollArea {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ShionL10n.string("library.transcript_header", language: lang)).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            ShionMarkdownView(transcript)
                        }.padding(12)
                    }.shionCardChrome(cornerRadius: 12)
                }
            default:
                if isLoading { ProgressView(ShionL10n.string("library.loading_file", language: lang)) }
                if let transcript = file.transcriptMarkdown, !transcript.isEmpty {
                    ShionScrollArea { ShionMarkdownView(transcript).padding(12) }.shionCardChrome(cornerRadius: 12)
                } else if let url = localCachedURL {
                    Button { onOpenQuickLook(url) } label: { Label(ShionL10n.string("library.open_quicklook", language: lang), systemImage: "doc.viewfinder") }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { player?.pause() }
        .task(id: "\(file.fileId)::\(activeTarget?.id.uuidString ?? "none")") {
            guard !isSnapshot, let config = store.endpointConfig else { return }
            if file.mediaKind == .audio {
                localCachedURL = nil
                if player == nil || playerFileId != file.fileId {
                    player?.pause()
                    let asset = AVURLAsset(url: config.libraryFileContentURL(for: file), options: ShionLibraryCache.audioStreamAssetOptions(config: config))
                    player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    playerFileId = file.fileId
                }
                if let seek = activeTarget?.seekSeconds, let player {
                    await player.seek(to: CMTime(seconds: seek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    player.play()
                }
            } else {
                player?.pause(); player = nil; playerFileId = nil
                isLoading = true; defer { isLoading = false }
                localCachedURL = try? await ShionLibraryCache.shared.localFileURL(for: file, config: config)
            }
        }
    }
}

@MainActor
final class NativePDFCitationCoordinator {
    var tracker = ShionPDFCitationJumpTracker()
    private var lastPhrase: String?
    func highlight(in view: PDFView, _ phrase: String?) {
        guard lastPhrase != phrase else { return }
        lastPhrase = phrase
        view.highlightedSelections = nil
        guard let phrase, phrase.count >= 2, let document = view.document else { return }
        for term in ShionReadingHighlight.searchTerms(phrase) {
            if let first = document.findString(term, withOptions: [.caseInsensitive, .widthInsensitive]).first {
                view.highlightedSelections = [first]
                view.go(to: first)
                break
            }
        }
    }

    func apply(to pdfView: PDFView, fileURL: URL, citationTarget: ShionCitationTarget?) {
        if tracker.checkDocumentReload(fileURL: fileURL) || pdfView.document == nil {
            pdfView.document = PDFDocument(url: fileURL)
            lastPhrase = nil
        }
        guard let doc = pdfView.document,
              let pageNumber = tracker.pageToJump(for: citationTarget, documentPageCount: doc.pageCount),
              let page = doc.page(at: pageNumber - 1) else {
            return
        }
        pdfView.go(to: page)
    }
}

#if os(macOS)
struct NativePDFCitationView: NSViewRepresentable {
    let fileURL: URL
    let citationTarget: ShionCitationTarget?
    var reader: ReaderSelection? = nil
    var phrase: String? = nil

    func makeCoordinator() -> NativePDFCitationCoordinator { NativePDFCitationCoordinator() }
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        reader?.pdf = v
        context.coordinator.apply(to: v, fileURL: fileURL, citationTarget: citationTarget)
        context.coordinator.highlight(in: v, phrase)
    }
}
#else
struct NativePDFCitationView: UIViewRepresentable {
    let fileURL: URL
    let citationTarget: ShionCitationTarget?
    var reader: ReaderSelection? = nil
    var phrase: String? = nil

    func makeCoordinator() -> NativePDFCitationCoordinator { NativePDFCitationCoordinator() }
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {
        reader?.pdf = v
        context.coordinator.apply(to: v, fileURL: fileURL, citationTarget: citationTarget)
        context.coordinator.highlight(in: v, phrase)
    }
}
#endif
