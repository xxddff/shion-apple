import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import ShionKit
import ShionMacSystem
#if os(macOS)
import AppKit
#endif

public typealias ShionOpenAttachmentHandler = @MainActor (Attached, URL) -> Void

private struct ShionOpenAttachmentActionKey: EnvironmentKey {
    static var defaultValue: ShionOpenAttachmentHandler? { nil }
}

extension EnvironmentValues {
    public var shionOpenAttachmentAction: ShionOpenAttachmentHandler? {
        get { self[ShionOpenAttachmentActionKey.self] }
        set { self[ShionOpenAttachmentActionKey.self] = newValue }
    }
}

/// Tracks UI-initiated attachment preparation (async drag-and-drop URL resolution, `ThisMac` window/page/clipboard
/// capture, and queued `Talk.attach` batches) and per-discussion attachment errors keyed by `Talk` identity.
///
/// This guarantees:
/// 1. Send, Return, and Steer/Queue controls are gated synchronously from the moment a drop or capture is accepted
///    until `Talk.attach` finishes (or the user cancels), closing the window where `talk.attaching` is still `0`.
/// 2. Switching discussions never leaks late files, preparing spinners, or capture/attach errors onto another talk.
@MainActor
@Observable
public final class AttachmentStage {
    public static let shared = AttachmentStage()

    private var preparingCounts: [ObjectIdentifier: Int] = [:]
    private var problems: [ObjectIdentifier: Problem] = [:]

    public init() {}

    public func beginPreparing(for talk: Talk) {
        let key = ObjectIdentifier(talk)
        preparingCounts[key, default: 0] += 1
    }

    public func endPreparing(for talk: Talk) {
        let key = ObjectIdentifier(talk)
        let next = (preparingCounts[key] ?? 0) - 1
        if next > 0 {
            preparingCounts[key] = next
        } else {
            preparingCounts.removeValue(forKey: key)
        }
    }

    public func isPreparing(_ talk: Talk) -> Bool {
        talk.attaching > 0 || (preparingCounts[ObjectIdentifier(talk)] ?? 0) > 0
    }

    public func problem(for talk: Talk) -> Problem? {
        problems[ObjectIdentifier(talk)]
    }

    public func setProblem(_ problem: Problem?, for talk: Talk) {
        let key = ObjectIdentifier(talk)
        if let problem {
            problems[key] = problem
        } else {
            problems.removeValue(forKey: key)
        }
    }

    public func attachURLs(
        _ urls: [URL],
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed, !urls.isEmpty else { return }
        setProblem(nil, for: talk)
        beginPreparing(for: talk)
        Task { @MainActor [weak self] in
            defer {
                self?.endPreparing(for: talk)
                onSettled?()
            }
            var firstProblem: Problem?
            for url in urls {
                guard !talk.removed else { return }
                if let problem = await talk.attach(url), firstProblem == nil {
                    firstProblem = problem
                }
            }
            if let firstProblem, !talk.removed {
                self?.setProblem(firstProblem, for: talk)
            }
        }
    }

    public func attachImageData(
        _ pngData: Data,
        name: String,
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed, !pngData.isEmpty else { return }
        setProblem(nil, for: talk)
        beginPreparing(for: talk)
        Task { @MainActor [weak self] in
            defer {
                self?.endPreparing(for: talk)
                onSettled?()
            }
            guard !talk.removed else { return }
            if let problem = await talk.attach(pngData, name: name, mediaType: "image/png"), !talk.removed {
                self?.setProblem(problem, for: talk)
            }
        }
    }

    public func attachTaken(
        _ taken: Taken,
        into talk: Talk,
        language: ShionLanguage,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed else { return }
        setProblem(nil, for: talk)
        beginPreparing(for: talk)
        Task { @MainActor [weak self] in
            defer {
                self?.endPreparing(for: talk)
                onSettled?()
            }
            guard !talk.removed else { return }
            if let problem = await AttachmentSupport.attachTaken(taken, to: talk, language: language), !talk.removed {
                self?.setProblem(problem, for: talk)
            }
        }
    }

    public func capture(
        into talk: Talk,
        language: ShionLanguage,
        take: @escaping @MainActor () async throws(TakeError) -> Taken?,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed else { return }
        setProblem(nil, for: talk)
        beginPreparing(for: talk)
        Task { @MainActor [weak self] in
            defer {
                self?.endPreparing(for: talk)
                onSettled?()
            }
            do throws(TakeError) {
                guard let taken = try await take() else { return }
                guard !talk.removed else { return }
                if let problem = await AttachmentSupport.attachTaken(taken, to: talk, language: language), !talk.removed {
                    self?.setProblem(problem, for: talk)
                }
            } catch {
                if !talk.removed {
                    self?.setProblem(error.problem, for: talk)
                }
            }
        }
    }

    @discardableResult
    func acceptDroppedLoaders(
        count: Int,
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil,
        load: (Int, @escaping @Sendable (URL?) -> Void) -> Void
    ) -> Bool {
        guard !talk.removed, count > 0 else { return false }
        setProblem(nil, for: talk)
        beginPreparing(for: talk)
        let stream = AttachmentSupport.startOrderedDroppedFileURLLoads(count: count, load: load)
        Task { @MainActor [weak self] in
            defer {
                self?.endPreparing(for: talk)
                onSettled?()
            }
            let urls = await AttachmentSupport.awaitOrderedDroppedFileURLs(count: count, from: stream)
            guard !talk.removed, !urls.isEmpty else { return }
            var firstProblem: Problem?
            for url in urls {
                guard !talk.removed else { return }
                if let problem = await talk.attach(url), firstProblem == nil {
                    firstProblem = problem
                }
            }
            if let firstProblem, !talk.removed {
                self?.setProblem(firstProblem, for: talk)
            }
        }
        return true
    }

    @discardableResult
    public func acceptDroppedProviders(
        _ providers: [NSItemProvider],
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil
    ) -> Bool {
        let typeID = UTType.fileURL.identifier
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(typeID) }
        return acceptDroppedLoaders(count: matching.count, into: talk, onSettled: onSettled) { index, report in
            matching[index].loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
                let resolved: URL? = data
                    .flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    .map { ($0 as NSURL).filePathURL ?? $0 }
                    .flatMap { $0.isFileURL ? $0 : nil }
                report(resolved)
            }
        }
    }
}

public enum AttachmentSupport {
    private static let textExtensions: Set<String> = [
        "md", "txt", "json", "jsonl", "yaml", "yml",
        "swift", "py", "ts", "js", "html", "css", "sh", "csv"
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "7z"
    ]

    public static func isImageMediaType(_ mediaType: String) -> Bool {
        mediaType
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("image/")
    }

    public static func symbolName(for mediaType: String, fileName: String) -> String {
        let normalizedType = String(mediaType.prefix { $0 != ";" })
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let ext = (fileName.trimmingCharacters(in: .whitespacesAndNewlines) as NSString)
            .pathExtension
            .lowercased()

        if normalizedType.hasPrefix("image/") {
            return "photo"
        }
        if normalizedType.hasPrefix("audio/") {
            return "waveform"
        }
        if normalizedType.hasPrefix("video/") {
            return "film"
        }
        if normalizedType == "application/pdf" || ext == "pdf" {
            return "doc.richtext"
        }
        if normalizedType.hasPrefix("text/") || textExtensions.contains(ext) {
            return "doc.text"
        }
        if archiveExtensions.contains(ext) {
            return "doc.zipper"
        }
        return "doc"
    }

    public static func formatByteCount(_ bytes: Int) -> String {
        if bytes <= 0 {
            return ""
        }
        if bytes < 1024 {
            return "\(bytes) B"
        }
        if bytes < 1024 * 1024 {
            return bytes % 1024 == 0
                ? "\(bytes / 1024) KB"
                : String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    public static func suggestedFileName(for taken: Taken, language: ShionLanguage) -> String {
        let titleStem = sanitizeStem(taken.title)
        let hostStem = sanitizeStem(taken.address?.host())
        let appStem = sanitizeStem(taken.app)

        switch taken.content {
        case .image:
            let joined = [appStem, titleStem].compactMap { $0 }.joined(separator: " · ")
            let base = joined.isEmpty
                ? ShionL10n.string("desk.capture.name.screenshot", language: language)
                : joined
            return base.lowercased().hasSuffix(".png") ? base : base + ".png"

        case .page:
            let base = titleStem
                ?? hostStem
                ?? appStem
                ?? ShionL10n.string("desk.capture.name.webpage", language: language)
            let lower = base.lowercased()
            return (lower.hasSuffix(".txt") || lower.hasSuffix(".md")) ? base : base + ".txt"

        case .selection:
            let base = titleStem
                ?? appStem
                ?? ShionL10n.string("desk.capture.name.selection", language: language)
            return base.lowercased().hasSuffix(".txt") ? base : base + ".txt"

        case .address:
            let base = titleStem
                ?? hostStem
                ?? appStem
                ?? ShionL10n.string("desk.capture.name.link", language: language)
            return base.lowercased().hasSuffix(".txt") ? base : base + ".txt"

        case .text:
            return ShionL10n.string("desk.capture.name.clipboard_text", language: language) + ".txt"

        case .files(let urls):
            let first = urls.first?.lastPathComponent ?? ""
            return first.isEmpty ? "file" : first
        }
    }

    private static func sanitizeStem(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let replaced = String(raw.map { ch in
            if ch == "/" || ch == ":" || ch == "\\" || ch == "\0" {
                return "-"
            }
            return ch
        })
        var collapsed = replaced
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        while collapsed.hasPrefix(".") {
            collapsed.removeFirst()
        }
        collapsed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count > 40 {
            collapsed = String(collapsed.prefix(40))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return collapsed.isEmpty ? nil : collapsed
    }

    @MainActor
    public static func attachTaken(_ taken: Taken, to talk: Talk, language: ShionLanguage) async -> Problem? {
        if case .files(let urls) = taken.content {
            var firstProblem: Problem?
            for url in urls {
                if let problem = await talk.attach(url), firstProblem == nil {
                    firstProblem = problem
                }
            }
            return firstProblem
        }
        guard let data = taken.data else { return nil }
        return await talk.attach(
            data,
            name: suggestedFileName(for: taken, language: language),
            mediaType: taken.mediaType
        )
    }

    @MainActor
    @discardableResult
    public static func openAttachment(
        _ file: Attached,
        using shion: Shion,
        customHandler: ShionOpenAttachmentHandler? = nil
    ) async throws(ServerError) -> URL {
        let url = try await shion.file(file)
        if let customHandler {
            customHandler(file, url)
        } else {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
        }
        return url
    }

    #if os(macOS)
    @MainActor
    public static func localThumbnail(for file: Attached, in shion: Shion) -> NSImage? {
        guard isImageMediaType(file.mediaType), let url = shion.local(file) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    @MainActor
    static func presentFilePicker(
        on window: NSWindow? = NSApp.keyWindow,
        perform: @escaping @MainActor ([URL]) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        Task { @MainActor in
            let response: NSApplication.ModalResponse
            if let window {
                response = await panel.beginSheetModal(for: window)
            } else {
                response = await panel.begin()
            }
            guard response == .OK, !panel.urls.isEmpty else { return }
            perform(panel.urls)
        }
    }
    #endif

    @MainActor
    static func startOrderedDroppedFileURLLoads(
        count: Int,
        load: (Int, @escaping @Sendable (URL?) -> Void) -> Void
    ) -> AsyncStream<(Int, URL?)> {
        let (stream, continuation) = AsyncStream.makeStream(of: (Int, URL?).self)
        guard count > 0 else {
            continuation.finish()
            return stream
        }
        for index in 0..<count {
            load(index) { resolved in
                continuation.yield((index, resolved))
            }
        }
        return stream
    }

    @MainActor
    static func awaitOrderedDroppedFileURLs(
        count: Int,
        from stream: AsyncStream<(Int, URL?)>
    ) async -> [URL] {
        guard count > 0 else { return [] }
        var slots = [URL?](repeating: nil, count: count)
        var completedIndices = Set<Int>()
        for await (index, maybeURL) in stream {
            guard slots.indices.contains(index), completedIndices.insert(index).inserted else {
                continue
            }
            slots[index] = maybeURL
            if completedIndices.count >= count {
                break
            }
        }
        return slots.compactMap { $0 }
    }

    @MainActor
    static func collectOrderedDroppedFileURLs(
        count: Int,
        load: (Int, @escaping @Sendable (URL?) -> Void) -> Void
    ) async -> [URL] {
        let stream = startOrderedDroppedFileURLLoads(count: count, load: load)
        return await awaitOrderedDroppedFileURLs(count: count, from: stream)
    }
}
