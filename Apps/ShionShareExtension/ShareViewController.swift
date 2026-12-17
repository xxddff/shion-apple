#if os(iOS)
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import Observation
import ShionProtocol
import ShionKit

/// Observable model driving the Share Extension SwiftUI sheet.
@MainActor
@Observable
final class ShareExtensionViewModel {
    var items: [ShionClassifiedShareItem] = []
    var userNote: String = ""
    var isExtracting: Bool = true
    var isUploading: Bool = false
    var uploadFraction: Double = 0.0
    var errorMessage: String?

    private var pendingProviderCount: Int = 0
    private let uploadQueue = ShionShareUploadQueue()
    private let keychainStore = ShionKeychainStore(accessGroup: ShionEndpointConfig.defaultAppGroupIdentifier)

    func beginExtraction(providerCount: Int) {
        pendingProviderCount = providerCount
        if providerCount <= 0 {
            isExtracting = false
        }
    }

    func recordProviderResult(_ item: ShionClassifiedShareItem?) {
        if let item {
            items.append(item)
        }
        pendingProviderCount -= 1
        if pendingProviderCount <= 0 {
            isExtracting = false
        }
    }

    func submitAll(onComplete: @escaping @MainActor @Sendable () -> Void) {
        guard !items.isEmpty, !isUploading else { return }
        isUploading = true
        errorMessage = nil
        uploadFraction = 0.0

        let itemsSnapshot = items
        let trimmedNote = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeLanguage = ShionLocaleManager.shared.resolvedLanguage
        let queue = uploadQueue
        let keychain = keychainStore

        Task {
            do {
                for item in itemsSnapshot {
                    _ = await queue.enqueue(item)
                }
                if !trimmedNote.isEmpty {
                    let noteItem = ShionShareClassifier.classify(
                        text: trimmedNote,
                        title: ShionL10n.string("share.sheet_note_title", language: activeLanguage),
                        sourceHint: .shareSheet,
                        language: activeLanguage
                    )
                    _ = await queue.enqueue(noteItem)
                }

                _ = try await queue.processAll(using: keychain) { _, progress in
                    Task { @MainActor [weak self] in
                        self?.uploadFraction = progress.fractionCompleted
                    }
                }
                isUploading = false
                onComplete()
            } catch {
                isUploading = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// System Share Extension principal controller (`NSExtensionPrincipalClass = $(PRODUCT_MODULE_NAME).ShareViewController`).
@MainActor
public final class ShareViewController: UIViewController {
    private let viewModel = ShareExtensionViewModel()

    override public func viewDidLoad() {
        super.viewDidLoad()

        let rootView = ShareExtensionSheetView(
            viewModel: viewModel,
            onCancel: { [weak self] in
                let cancelError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
                self?.extensionContext?.cancelRequest(withError: cancelError)
            },
            onCompleted: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )

        let hosting = UIHostingController(rootView: rootView)
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)

        extractSharedItems()
    }

    private func extractSharedItems() {
        guard let extensionItems = extensionContext?.inputItems as? [NSExtensionItem],
              !extensionItems.isEmpty else {
            viewModel.beginExtraction(providerCount: 0)
            return
        }

        var providers: [NSItemProvider] = []
        for extItem in extensionItems {
            if let attachments = extItem.attachments {
                providers.append(contentsOf: attachments)
            }
        }

        viewModel.beginExtraction(providerCount: providers.count)
        guard !providers.isEmpty else { return }

        for provider in providers {
            extractSingleProvider(provider) { [weak self] classified in
                self?.viewModel.recordProviderResult(classified)
            }
        }
    }

    private func extractSingleProvider(
        _ provider: NSItemProvider,
        completion: @escaping @MainActor @Sendable (ShionClassifiedShareItem?) -> Void
    ) {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            let targetType: String
            if provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) {
                targetType = UTType.audio.identifier
            } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                targetType = UTType.pdf.identifier
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                targetType = UTType.image.identifier
            } else {
                targetType = UTType.item.identifier
            }

            provider.loadFileRepresentation(forTypeIdentifier: targetType) { tempURL, _ in
                var classifiedItem: ShionClassifiedShareItem?
                if let tempURL {
                    let stagingDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("shion-share-\(UUID().uuidString.lowercased())", isDirectory: true)
                    try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                    let destination = stagingDir.appendingPathComponent(tempURL.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: tempURL, to: destination)) != nil {
                        classifiedItem = ShionShareClassifier.classify(fileURL: destination)
                    }
                }
                let result = classifiedItem
                Task { @MainActor in
                    completion(result)
                }
            }
            return
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { data, _ in
                let classifiedItem = Self.decodeURLItem(from: data)
                Task { @MainActor in
                    completion(classifiedItem)
                }
            }
            return
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
                var classifiedItem: ShionClassifiedShareItem?
                if let data, let text = String(data: data, encoding: .utf8), !text.isEmpty {
                    classifiedItem = ShionShareClassifier.classify(text: text)
                }
                let result = classifiedItem
                Task { @MainActor in
                    completion(result)
                }
            }
            return
        }

        completion(nil)
    }

    nonisolated private static func decodeURLItem(from data: Data?) -> ShionClassifiedShareItem? {
        guard let data else { return nil }
        if let string = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: string),
           url.scheme != nil {
            if url.isFileURL {
                return ShionShareClassifier.classify(fileURL: url)
            }
            return ShionShareClassifier.classify(webURL: url)
        }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any],
           let firstString = plist.first as? String,
           let url = URL(string: firstString) {
            return ShionShareClassifier.classify(webURL: url)
        }
        return nil
    }
}

private struct ShareExtensionSheetView: View {
    @Bindable var viewModel: ShareExtensionViewModel
    let onCancel: @MainActor @Sendable () -> Void
    let onCompleted: @MainActor @Sendable () -> Void

    private var lang: ShionLanguage {
        ShionLocaleManager.shared.resolvedLanguage
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: lang)
    }

    private func trf(_ key: String, _ arg: CustomStringConvertible) -> String {
        ShionL10n.string(key, language: lang).replacingOccurrences(of: "{0}", with: arg.description)
    }

    var body: some View {
        let activeLang = lang
        NavigationStack {
            Form {
                Section(tr("share.items_section")) {
                    if viewModel.isExtracting {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(tr("share.inspecting"))
                                .foregroundStyle(.secondary)
                        }
                    } else if viewModel.items.isEmpty {
                        Text(tr("share.unsupported_empty"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.items) { item in
                            HStack(spacing: 10) {
                                Image(systemName: iconName(for: item.kind))
                                    .foregroundStyle(.indigo)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title ?? item.suggestedFilename)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(item.mimeType) · \(ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section(tr("share.note_section")) {
                    TextField(tr("share.note_placeholder"), text: $viewModel.userNote, axis: .vertical)
                        .lineLimit(2...5)
                }

                if viewModel.isUploading {
                    Section {
                        ProgressView(value: viewModel.uploadFraction) {
                            Text(trf("share.uploading_chunks", Int(viewModel.uploadFraction * 100)))
                                .font(.caption)
                        }
                    }
                }

                if let error = viewModel.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(tr("share.nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("share.cancel")) {
                        onCancel()
                    }
                    .disabled(viewModel.isUploading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("share.send")) {
                        viewModel.submitAll(onComplete: onCompleted)
                    }
                    .disabled(viewModel.isExtracting || viewModel.items.isEmpty || viewModel.isUploading)
                }
            }
        }
        .environment(\.locale, activeLang.locale)
    }

    private func iconName(for kind: ShionSharedMediaKind) -> String {
        switch kind {
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .webLink: return "link"
        case .document: return "doc.text"
        case .binary: return "doc"
        }
    }
}
#endif
