#if os(iOS)
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import Observation
import ShionProtocol
import ShionKit

@MainActor
@Observable
final class ShareExtensionViewModel {
    var items: [ShionClassifiedShareItem] = []
    var userNote = ""
    var isExtracting = true
    var isUploading = false
    var uploadFraction = 0.0
    var errorMessage: String?

    private var pendingCount = 0
    private let uploadQueue = ShionShareUploadQueue()
    private let keychainStore = ShionKeychainStore()

    func beginExtraction(providerCount: Int) { pendingCount = providerCount; if providerCount <= 0 { isExtracting = false } }
    func recordResult(_ item: ShionClassifiedShareItem?) { if let item { items.append(item) }; pendingCount -= 1; if pendingCount <= 0 { isExtracting = false } }

    func submitAll(onComplete: @escaping @MainActor @Sendable () -> Void) {
        guard !items.isEmpty, !isUploading else { return }
        isUploading = true; errorMessage = nil; uploadFraction = 0
        let snapshot = items, note = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = ShionLocaleManager.shared.resolvedLanguage, queue = uploadQueue, keychain = keychainStore
        Task {
            do {
                for item in snapshot { _ = await queue.enqueue(item) }
                if !note.isEmpty { _ = await queue.enqueue(ShionShareClassifier.classify(text: note, title: ShionL10n.string("share.sheet_note_title", language: lang), language: lang)) }
                _ = try await queue.processAll(using: keychain) { _, p in Task { @MainActor [weak self] in self?.uploadFraction = p.fractionCompleted } }
                isUploading = false; onComplete()
            } catch { isUploading = false; errorMessage = error.localizedDescription }
        }
    }
}

@MainActor
public final class ShareViewController: UIViewController {
    private let viewModel = ShareExtensionViewModel()

    override public func viewDidLoad() {
        super.viewDidLoad()
        let hosting = UIHostingController(rootView: ShareExtensionSheetView(
            viewModel: viewModel,
            onCancel: { [weak self] in self?.extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)) },
            onCompleted: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        ))
        addChild(hosting); hosting.view.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)
        let providers = ((extensionContext?.inputItems as? [NSExtensionItem]) ?? []).flatMap { $0.attachments ?? [] }
        viewModel.beginExtraction(providerCount: providers.count)
        for p in providers { extractSingle(p) { [weak self] in self?.viewModel.recordResult($0) } }
    }

    private func extractSingle(_ provider: NSItemProvider, completion: @escaping @MainActor @Sendable (ShionClassifiedShareItem?) -> Void) {
        if let matched = [UTType.audio, .pdf, .image, .fileURL].first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
            provider.loadFileRepresentation(forTypeIdentifier: matched == .fileURL ? UTType.item.identifier : matched.identifier) { tempURL, _ in
                var item: ShionClassifiedShareItem?
                if let tempURL {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shion-share-\(UUID().uuidString.lowercased())", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let dst = dir.appendingPathComponent(tempURL.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: tempURL, to: dst)) != nil { item = ShionShareClassifier.classify(fileURL: dst) }
                }
                let out = item; Task { @MainActor in completion(out) }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { data, _ in
                let str = data.flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                let item = str.flatMap(URL.init(string:)).map { $0.isFileURL ? ShionShareClassifier.classify(fileURL: $0) : ShionShareClassifier.classify(webURL: $0) }
                Task { @MainActor in completion(item) }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
                let item = data.flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : ShionShareClassifier.classify(text: $0) }
                Task { @MainActor in completion(item) }
            }
        } else { completion(nil) }
    }
}

private struct ShareExtensionSheetView: View {
    @Bindable var viewModel: ShareExtensionViewModel
    let onCancel: @MainActor @Sendable () -> Void
    let onCompleted: @MainActor @Sendable () -> Void
    private var lang: ShionLanguage { ShionLocaleManager.shared.resolvedLanguage }
    private func tr(_ k: String) -> String { ShionL10n.string(k, language: lang) }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("share.items_section")) {
                    if viewModel.isExtracting { HStack { ProgressView(); Text(tr("share.inspecting")).foregroundStyle(.secondary) } }
                    else if viewModel.items.isEmpty { Text(tr("share.unsupported_empty")).foregroundStyle(.secondary) }
                    else {
                        ForEach(viewModel.items) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title ?? item.suggestedFilename).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(item.mimeType).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section(tr("share.note_section")) { TextField(tr("share.note_placeholder"), text: $viewModel.userNote, axis: .vertical).lineLimit(2...4) }
                if viewModel.isUploading {
                    ProgressView(value: viewModel.uploadFraction) { Text(ShionL10n.format("share.uploading_tus", Int(viewModel.uploadFraction * 100), language: lang)).font(.caption) }
                }
                if let err = viewModel.errorMessage { Text(err).font(.caption).foregroundStyle(.red) }
            }
            .navigationTitle(tr("share.nav_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("share.cancel")) { onCancel() }.disabled(viewModel.isUploading) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("share.send")) { viewModel.submitAll(onComplete: onCompleted) }
                        .disabled(viewModel.isExtracting || viewModel.items.isEmpty || viewModel.isUploading)
                }
            }
        }.environment(\.locale, lang.locale)
    }
}
#endif
