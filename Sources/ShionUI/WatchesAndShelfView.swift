import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ShionProtocol
import ShionKit

/// Unified workspace view for `LongHorizonWatch` durable sagas and `ReferenceDocument` Set-Diff anchors.
public struct WatchesAndShelfView: View {
    public let store: ShionStore
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @Environment(\.shionSnapshotLayoutMode) private var snapshotLayoutMode
    @State private var showUploadDrawer: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    public var body: some View {
        Group {
            if isSnapshotRendering {
                VStack(alignment: .leading, spacing: 18) {
                    watchesSection

                    Divider()

                    referenceShelfSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        watchesSection

                        Divider()

                        referenceShelfSection
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("Watches & Shelf")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation(.snappy) {
                        showUploadDrawer.toggle()
                    }
                } label: {
                    Label("Add Reference Anchor", systemImage: "doc.badge.plus")
                }
            }
        }
    }

    // MARK: - 1. Long-Horizon Watches (`pi-durable` Sagas)

    private var watchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Long-Horizon Watches", systemImage: "binoculars.fill")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text("\(store.activeWatches.count) active")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.14), in: Capsule())
                    .foregroundStyle(.blue)
            }

            Text("Zero-token sleeping durable state machines woken by inbound email triggers or fallback deadline alarms.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if store.watches.isEmpty {
                ContentUnavailableView(
                    "No Active Watches",
                    systemImage: "binoculars",
                    description: Text("Journal submission reviews and monthly point tiers register here automatically.")
                )
                .padding(.vertical, 18)
            } else if isSnapshotRendering && snapshotLayoutMode != .compactIOS && store.watches.count >= 2 {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(store.watches.prefix(2), id: \.watchId) { watch in
                        LongHorizonWatchCardView(watch: watch, store: store)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.watches, id: \.watchId) { watch in
                        LongHorizonWatchCardView(watch: watch, store: store)
                    }
                }
            }
        }
    }

    // MARK: - 2. Reference Shelf (`Set-Diff Reconciler` Anchors)

    private var referenceShelfSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Reference Shelf", systemImage: "books.vertical.fill")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        showUploadDrawer.toggle()
                    }
                } label: {
                    Label(
                        showUploadDrawer ? "Hide Upload Drawer" : "Upload Document",
                        systemImage: showUploadDrawer ? "chevron.up" : "plus.circle.fill"
                    )
                    .font(.caption.weight(.semibold))
                }
                .shionActionButton(size: .small)
            }

            Text("Explicitly uploaded handbooks, course timetables, academic society templates, and point profiles used for 30-day Set-Diff deadline reconciliation.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if isSnapshotRendering {
                snapshotCompactDropzoneBar
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.referenceShelf, id: \.docId) { doc in
                        ReferenceDocumentRowView(document: doc)
                    }
                }
            } else {
                if showUploadDrawer || store.referenceShelf.isEmpty {
                    ReferenceShelfUploadDrawerView(store: store)
                }

                if !store.referenceShelf.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(store.referenceShelf, id: \.docId) { doc in
                            ReferenceDocumentRowView(document: doc)
                        }
                    }
                }
            }
        }
    }

    private var snapshotCompactDropzoneBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.doc.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Drop Handbook, Timetable, Society Template, or Point Profile (`16 MB` SHA-256 Chunked Upload)")
                    .font(.caption.weight(.semibold))
                Text("Automatically indexes structured deadline & rule anchors for 30-day Set-Diff Reconciliation.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
            } label: {
                Label("Choose File…", systemImage: "folder")
                    .font(.caption.weight(.semibold))
            }
            .shionActionButton(size: .small)
        }
        .padding(12)
        .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ShionTheme.subtleBorder, style: StrokeStyle(lineWidth: 1.3, dash: [6, 4]))
        )
    }
}

/// Master list column for macOS/iPadOS 3-column `NavigationSplitView` when `Watches & Shelf` is selected.
public struct WatchesAndShelfListColumnView: View {
    public enum SelectionItem: Hashable, Sendable {
        case watch(String)
        case uploadDrawer
        case document(String)
    }

    public let store: ShionStore
    @Binding public var selection: SelectionItem?

    public init(store: ShionStore, selection: Binding<SelectionItem?>) {
        self.store = store
        self._selection = selection
    }

    public var body: some View {
        List(selection: $selection) {
            Section("Long-Horizon Watches (\(store.watches.count))") {
                if store.watches.isEmpty {
                    Text("No active watches")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.watches, id: \.watchId) { watch in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(watch.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(watch.status.displayTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(watch.status.badgeColor)
                            }
                            let completedCount = watch.stages.filter { $0.status == .completed }.count
                            Text("\(completedCount)/\(max(1, watch.stages.count)) stages · \(watch.domain.displayTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(SelectionItem.watch(watch.watchId))
                    }
                }
            }

            Section("Reference Shelf (\(store.referenceShelf.count))") {
                Label("Upload Reference Document…", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .tag(SelectionItem.uploadDrawer)

                ForEach(store.referenceShelf, id: \.docId) { doc in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(doc.title, systemImage: doc.category.symbolName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("\(doc.extractedAnchorsCount) anchors · \(doc.category.displayTitle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(SelectionItem.document(doc.docId))
                }
            }
        }
        .navigationTitle("Watches & Shelf")
    }
}

/// Visual multi-stage progress tracker card for a `LongHorizonWatch` saga.
public struct LongHorizonWatchCardView: View {
    public let watch: LongHorizonWatch
    public let store: ShionStore
    @Environment(\.shionSnapshotRendering) private var isSnapshotRendering
    @State private var isControlling: Bool = false

    public init(watch: LongHorizonWatch, store: ShionStore) {
        self.watch = watch
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label(watch.domain.displayTitle, systemImage: watch.domain.symbolName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(watch.domain.tintColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(watch.domain.tintColor)

                Text(watch.status.displayTitle)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(watch.status.badgeColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(watch.status.badgeColor)

                Spacer()

                if let nextCheck = watch.nextFallbackCheckAt {
                    Label("Fallback: \(String(nextCheck.prefix(10)))", systemImage: "alarm")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(watch.title)
                .font(.headline)

            // Multi-Stage Timeline Dots & Connector Track
            if isSnapshotRendering {
                stagesTimelineTrack
            } else {
                ViewThatFits(in: .horizontal) {
                    stagesTimelineTrack
                    ScrollView(.horizontal, showsIndicators: false) {
                        stagesTimelineTrack
                    }
                }
            }

            if !watch.wakeConditions.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Wake Conditions")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(watch.wakeConditions, id: \.self) { condition in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "bolt.badge.clock")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                                .padding(.top, 2)
                            Text(condition)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ShionTheme.cardSurface, in: RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 10) {
                Button {
                    dispatchControl(.checkNow)
                } label: {
                    Label("Check Now", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .shionActionButton(prominent: true, size: .small)
                .disabled(isControlling)

                if watch.status == .paused {
                    Button {
                        dispatchControl(.resume)
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(size: .small)
                    .disabled(isControlling)
                } else if watch.status == .watching || watch.status == .actionNeeded {
                    Button {
                        dispatchControl(.pause)
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(size: .small)
                    .disabled(isControlling)
                }

                if isSnapshotRendering {
                    Button {
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .shionActionButton(size: .small)
                } else {
                    Menu {
                        Button {
                            dispatchControl(.advanceStage)
                        } label: {
                            Label("Advance to Next Stage", systemImage: "forward.end.fill")
                        }

                        ForEach(watch.stages, id: \.stageId) { stage in
                            Button("Jump to: \(stage.label)") {
                                dispatchControl(.advanceStage, targetStageId: stage.stageId)
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            dispatchControl(.cancel)
                        } label: {
                            Label("Cancel Watch", systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isControlling)
                }

                Spacer()

                if let ofTask = watch.linkedOmnifocusTaskId {
                    Label("OF: \(ofTask)", systemImage: "checklist")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .shionCardChrome(cornerRadius: 14)
    }

    private var stagesTimelineTrack: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(watch.stages.enumerated()), id: \.element.stageId) { index, stage in
                HStack(alignment: .center, spacing: 0) {
                    VStack(alignment: .center, spacing: 6) {
                        stageDot(for: stage.status)

                        Text(stage.label)
                            .font(.caption.weight(stage.status == .active ? .bold : .medium))
                            .foregroundStyle(stage.status == .upcoming ? .secondary : .primary)
                            .multilineTextAlignment(.center)
                            .frame(width: 112)

                        if let completedAt = stage.completedAt {
                            Text(String(completedAt.prefix(10)))
                                .font(.caption2)
                                .foregroundStyle(.green)
                        } else if let expected = stage.expectedDate {
                            Text("Est. \(String(expected.prefix(10)))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if index < watch.stages.count - 1 {
                        Rectangle()
                            .fill(stage.status == .completed ? Color.green.opacity(0.6) : ShionTheme.subtleBorder)
                            .frame(width: 28, height: 2)
                            .padding(.bottom, 32)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func stageDot(for status: WatchStageStatus) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
        case .active:
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.22))
                    .frame(width: 24, height: 24)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 12, height: 12)
            }
        case .upcoming:
            Circle()
                .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 2)
                .frame(width: 18, height: 18)
                .padding(3)
        case .skipped:
            Image(systemName: "minus.circle")
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }

    private func dispatchControl(_ operation: WatchControlPayloadOperation, targetStageId: String? = nil) {
        isControlling = true
        Task {
            defer { isControlling = false }
            try? await store.controlWatch(
                watchId: watch.watchId,
                operation: operation,
                targetStageId: targetStageId
            )
        }
    }
}

/// Drag-and-drop + `fileImporter` upload drawer for `ReferenceDocument` anchors with category & `validFrom`/`validUntil` pickers.
public struct ReferenceShelfUploadDrawerView: View {
    public let store: ShionStore

    @State private var selectedFileURL: URL?
    @State private var documentTitle: String = ""
    @State private var category: ShelfRegisterPayloadCategory = .universityHandbook
    @State private var includeValidFrom: Bool = false
    @State private var validFromDate: Date = Date()
    @State private var includeValidUntil: Bool = false
    @State private var validUntilDate: Date = Date().addingTimeInterval(180 * 24 * 3600)
    @State private var notes: String = ""

    @State private var isDropTargeted: Bool = false
    @State private var showFileImporter: Bool = false
    @State private var uploadFraction: Double?
    @State private var statusMessage: String?
    @State private var isErrorMessage: Bool = false

    public init(store: ShionStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Drag & Drop + File Importer Dropzone
            VStack(spacing: 8) {
                Image(systemName: selectedFileURL == nil ? "arrow.up.doc" : "doc.badge.checkmark")
                    .font(.title2)
                    .foregroundStyle(selectedFileURL == nil ? Color.accentColor : Color.green)

                if let selectedFileURL {
                    Text(selectedFileURL.lastPathComponent)
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text("Drop Handbook, Timetable, Society Template, or Point Profile here")
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                }

                Button {
                    showFileImporter = true
                } label: {
                    Label(
                        selectedFileURL == nil ? "Choose File…" : "Choose Different File…",
                        systemImage: "folder"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(18)
            .background(
                isDropTargeted ? Color.accentColor.opacity(0.14) : ShionTheme.cardSurface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : ShionTheme.subtleBorder,
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
            )
            .dropDestination(for: URL.self) { urls, _ in
                guard let first = urls.first else { return false }
                adoptFileURL(first)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }

            // Metadata & Validity Window Pickers
            VStack(alignment: .leading, spacing: 10) {
                TextField("Document Title (e.g. '2027 Spring Course Registration Guide')", text: $documentTitle)
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 12) {
                    Text("Category")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Picker("Category", selection: $category) {
                        ForEach(ShelfRegisterPayloadCategory.allCases, id: \.rawValue) { cat in
                            Text(cat.displayTitle).tag(cat)
                        }
                    }
                    .labelsHidden()
                }

                HStack(spacing: 16) {
                    Toggle("Valid From", isOn: $includeValidFrom)
                        .font(.caption.weight(.medium))
                    if includeValidFrom {
                        DatePicker("", selection: $validFromDate, displayedComponents: .date)
                            .labelsHidden()
                    }
                    Spacer()
                }

                HStack(spacing: 16) {
                    Toggle("Valid Until", isOn: $includeValidUntil)
                        .font(.caption.weight(.medium))
                    if includeValidUntil {
                        DatePicker("", selection: $validUntilDate, displayedComponents: .date)
                            .labelsHidden()
                    }
                    Spacer()
                }

                TextField("Optional Notes or Section Focus…", text: $notes)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }

            if let uploadFraction {
                ProgressView(value: uploadFraction) {
                    Text("Streaming 16 MB SHA-256 verified chunks (\(Int(uploadFraction * 100))%)…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let statusMessage {
                Label(
                    statusMessage,
                    systemImage: isErrorMessage ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(isErrorMessage ? Color.red : Color.green)
            }

            HStack {
                Spacer()
                Button {
                    uploadAndRegister()
                } label: {
                    Label("Upload & Index Anchor", systemImage: "tray.and.arrow.up.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canUpload)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShionTheme.subtleBorder, lineWidth: 1)
        )
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .plainText, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    adoptFileURL(first)
                }
            case .failure(let error):
                statusMessage = error.localizedDescription
                isErrorMessage = true
            }
        }
    }

    private var canUpload: Bool {
        selectedFileURL != nil
            && !documentTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && uploadFraction == nil
    }

    private func adoptFileURL(_ url: URL) {
        selectedFileURL = url
        if documentTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            documentTitle = url.deletingPathExtension().lastPathComponent
        }
        statusMessage = nil
    }

    private static func isoDateDayString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }

    private func uploadAndRegister() {
        guard let fileURL = selectedFileURL else { return }
        let trimmedTitle = documentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        let validFromStr = includeValidFrom ? Self.isoDateDayString(from: validFromDate) : nil
        let validUntilStr = includeValidUntil ? Self.isoDateDayString(from: validUntilDate) : nil
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        statusMessage = nil
        uploadFraction = 0.0

        Task {
            let didAccess = fileURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess { fileURL.stopAccessingSecurityScopedResource() }
            }
            do {
                _ = try await store.uploadAndRegisterShelfDocument(
                    fileURL: fileURL,
                    title: trimmedTitle,
                    category: category,
                    validFrom: validFromStr,
                    validUntil: validUntilStr,
                    notes: trimmedNotes.isEmpty ? nil : trimmedNotes
                ) { progress in
                    Task { @MainActor in
                        uploadFraction = progress.fractionCompleted
                    }
                }
                uploadFraction = nil
                selectedFileURL = nil
                documentTitle = ""
                notes = ""
                isErrorMessage = false
                statusMessage = "Uploaded and queued '\(trimmedTitle)' for Set-Diff anchor extraction."
            } catch {
                uploadFraction = nil
                isErrorMessage = true
                statusMessage = error.localizedDescription
            }
        }
    }
}

/// Displays an indexed `ReferenceDocument` anchor entry in the Reference Shelf.
public struct ReferenceDocumentRowView: View {
    public let document: ReferenceDocument

    public init(document: ReferenceDocument) {
        self.document = document
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: document.category.symbolName)
                .font(.title3)
                .foregroundStyle(.indigo)
                .frame(width: 34, height: 34)
                .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(document.title)
                    .font(.subheadline.weight(.semibold))

                HStack(spacing: 8) {
                    Text(document.category.displayTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if document.validFrom != nil || document.validUntil != nil {
                        let start = document.validFrom ?? "…"
                        let end = document.validUntil ?? "…"
                        Label("\(start) → \(end)", systemImage: "calendar")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(document.extractedAnchorsCount) anchors")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.teal.opacity(0.14), in: Capsule())
                    .foregroundStyle(.teal)

                Text("Indexed \(String(document.indexedAt.prefix(10)))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .shionCardChrome(cornerRadius: 12)
    }
}

#Preview {
    NavigationStack {
        WatchesAndShelfView(store: ShionStore.previewStore())
    }
}
