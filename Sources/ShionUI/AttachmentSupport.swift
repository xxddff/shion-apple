import Combine
import Foundation
import ImageIO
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

/// Coordinates UI-initiated attachment preparation (async drag-and-drop URL resolution, `ThisMac` window/page/clipboard
/// capture, and multi-file `Talk.attach` batches) through `Task.immediate` + `Talk.preparing` and stores per-discussion
/// attachment errors keyed weakly by `Talk` identity.
///
/// This guarantees:
/// 1. `talk.attaching` increments synchronously via `Task.immediate { await talk.preparing { ... } }` before `onDrop`
///    or a capture button action returns, gating `Talk.send()`, Send/Steer buttons, and Return immediately AND keeping
///    `talk` active in `Shion` across discussion switches so re-opening by `shion.talk(id)` or relaunching the app
///    preserves every attached file.
/// 2. Switching discussions never leaks late files, preparing spinners, or capture/attach errors onto another talk.
/// 3. Error entries hold only a `weak` reference to `Talk` and verify object identity (`entry.talk === talk`) on every
///    read and write, so discussions released by `Shion.rest` are never strongly retained and recycled heap addresses
///    (`ObjectIdentifier` ABA reuse) can never inherit stale errors.
@MainActor
@Observable
public final class AttachmentStage {
    public static let shared = AttachmentStage()

    private struct Entry {
        weak var talk: Talk?
        var problem: Problem
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    public init() {}

    private func purgeDeadEntries() {
        let deadKeys = entries.compactMap { key, entry in
            entry.talk == nil ? key : nil
        }
        for key in deadKeys {
            entries.removeValue(forKey: key)
        }
    }

    private func validEntry(for talk: Talk) -> Entry? {
        let key = ObjectIdentifier(talk)
        guard let existing = entries[key] else { return nil }
        guard existing.talk === talk else {
            entries.removeValue(forKey: key)
            return nil
        }
        return existing
    }

    public func isPreparing(_ talk: Talk) -> Bool {
        talk.attaching > 0
    }

    public func problem(for talk: Talk) -> Problem? {
        validEntry(for: talk)?.problem
    }

    public func setProblem(_ problem: Problem?, for talk: Talk) {
        purgeDeadEntries()
        let key = ObjectIdentifier(talk)
        if let problem {
            entries[key] = Entry(talk: talk, problem: problem)
        } else if validEntry(for: talk) != nil {
            entries.removeValue(forKey: key)
        }
    }

    func rawEntryCountForTesting() -> Int {
        entries.count
    }

    func simulateStaleDeallocatedEntryForTesting(
        matching talk: Talk,
        problem: Problem
    ) {
        entries[ObjectIdentifier(talk)] = Entry(
            talk: nil,
            problem: problem
        )
    }

    public func attachURLs(
        _ urls: [URL],
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed, !urls.isEmpty else { return }
        setProblem(nil, for: talk)
        Task.immediate { @MainActor [weak self] in
            defer { onSettled?() }
            await talk.preparing {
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
    }

    public func attachImageData(
        _ pngData: Data,
        name: String,
        into talk: Talk,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed, !pngData.isEmpty else { return }
        setProblem(nil, for: talk)
        Task.immediate { @MainActor [weak self] in
            defer { onSettled?() }
            await talk.preparing {
                guard !talk.removed else { return }
                if let problem = await talk.attach(pngData, name: name, mediaType: "image/png"), !talk.removed {
                    self?.setProblem(problem, for: talk)
                }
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
        Task.immediate { @MainActor [weak self] in
            defer { onSettled?() }
            await talk.preparing {
                guard !talk.removed else { return }
                if let problem = await AttachmentSupport.attachTaken(taken, to: talk, language: language), !talk.removed {
                    self?.setProblem(problem, for: talk)
                }
            }
        }
    }

    public func capture(
        into talk: Talk,
        language: ShionLanguage,
        take: @escaping @MainActor () async throws -> Taken?,
        onSettled: (@MainActor () -> Void)? = nil
    ) {
        guard !talk.removed else { return }
        setProblem(nil, for: talk)
        Task.immediate { @MainActor [weak self] in
            defer { onSettled?() }
            await talk.preparing {
                do {
                    guard let taken = try await take() else { return }
                    guard !talk.removed else { return }
                    if let problem = await AttachmentSupport.attachTaken(taken, to: talk, language: language), !talk.removed {
                        self?.setProblem(problem, for: talk)
                    }
                } catch let error as TakeError {
                    if !talk.removed {
                        self?.setProblem(error.problem, for: talk)
                    }
                } catch {
                    if !talk.removed {
                        self?.setProblem(
                            Problem(code: TakeError.Reason.windowFailed.rawValue, params: [:]),
                            for: talk
                        )
                    }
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
        let stream = AttachmentSupport.startOrderedDroppedFileURLLoads(count: count, load: load)
        Task.immediate { @MainActor [weak self] in
            defer { onSettled?() }
            await talk.preparing {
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
        guard isImageMediaType(file.mediaType), let url = shion.local(file) else { return nil }
        if let made = thumbnails.object(forKey: file.hash as NSString) { return made }
        // 画多小就解多小：原图可能有几千万像素
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 256
              ] as CFDictionary) else { return nil }
        let made = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(made, forKey: file.hash as NSString)
        return made
    }

    /// 按内容的编号存着。同一份只读一遍，不然每打一个字都要重读、重解一遍原图。
    @MainActor private static let thumbnails = NSCache<NSString, NSImage>()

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

enum ShionPopupMenuItem {
    case action(
        title: String,
        systemImage: String? = nil,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        handler: @MainActor () -> Void
    )
    case label(String)
    case separator
}

#if os(macOS)
@MainActor
private final class MacPopupMenuActionBox: NSObject {
    let handler: @MainActor () -> Void

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
        handler()
    }
}

@MainActor
private final class MacTrackingRunLoopActionBox: NSObject {
    let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func run() {
        action()
    }
}

/// Native AppKit `NSControl` popup-menu trigger overlaying SwiftUI capsule/circle menu labels.
///
/// When `MacMessageInput.Editor` (`NSTextView`) owns `window.firstResponder` (active blinking caret),
/// SwiftUI `Menu` with `.buttonStyle(.plain)` renders as an internal `NSHostingView` gesture rather
/// than a standalone AppKit control and fails to open on mouse click. By backing 100% of the visual
/// capsule/circle with an `NSControl` returning `acceptsFirstResponder == false` and `acceptsFirstMouse == true`,
/// `NSWindow.sendEvent(.leftMouseDown)` dispatches `mouseDown(with:)` directly on the first click across
/// the full capsule geometry while keeping the editor's active caret, selection, and draft untouched.
@MainActor
final class MacMenuTriggerControl: NSControl, NSMenuDelegate {
    static var testMenuWillOpenObserver: (@MainActor (String, NSMenu) -> Void)?

    static func scheduleOnTrackingRunLoop(_ action: @escaping @MainActor () -> Void) {
        let box = MacTrackingRunLoopActionBox(action: action)
        RunLoop.main.perform(
            #selector(MacTrackingRunLoopActionBox.run),
            target: box,
            argument: nil,
            order: 0,
            modes: [.eventTracking, .modalPanel, .default, .common]
        )
    }

    var triggerID: String = ""
    var buildItems: (@MainActor () -> [ShionPopupMenuItem])?
    private var activeActionBoxes: [MacPopupMenuActionBox] = []

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override var acceptsFirstResponder: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        openPopupMenu()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        return openPopupMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        Self.testMenuWillOpenObserver?(triggerID, menu)
    }

    @discardableResult
    func openPopupMenu() -> Bool {
        guard isEnabled, let items = buildItems?(), !items.isEmpty else {
            return false
        }
        var boxes: [MacPopupMenuActionBox] = []
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = effectiveAppearance
        menu.delegate = self

        for descriptor in items {
            switch descriptor {
            case .action(let title, let systemImage, let isSelected, let itemEnabled, let handler):
                let box = MacPopupMenuActionBox(handler: handler)
                boxes.append(box)
                let menuItem = NSMenuItem(
                    title: title,
                    action: #selector(MacPopupMenuActionBox.invoke(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = box
                menuItem.representedObject = box
                menuItem.isEnabled = itemEnabled
                menuItem.state = isSelected ? .on : .off
                if let systemImage,
                   let symbol = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil) {
                    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
                    menuItem.image = symbol.withSymbolConfiguration(config) ?? symbol
                }
                menu.addItem(menuItem)

            case .label(let text):
                let menuItem = NSMenuItem(title: text, action: nil, keyEquivalent: "")
                menuItem.isEnabled = false
                menu.addItem(menuItem)

            case .separator:
                menu.addItem(.separator())
            }
        }

        activeActionBoxes = boxes
        defer { activeActionBoxes = [] }

        let anchor = NSPoint(x: 0, y: isFlipped ? bounds.height + 4 : -4)
        menu.popUp(positioning: nil, at: anchor, in: self)
        return true
    }
}

private struct MacCapsuleMenuTriggerRepresentable: NSViewRepresentable {
    let id: String
    let accessibilityLabel: String
    let accessibilityValue: String
    let toolTip: String
    let isEnabled: Bool
    let buildItems: @MainActor () -> [ShionPopupMenuItem]

    func makeNSView(context: Context) -> MacMenuTriggerControl {
        let control = MacMenuTriggerControl(frame: .zero)
        configure(control)
        return control
    }

    func updateNSView(_ nsView: MacMenuTriggerControl, context: Context) {
        configure(nsView)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: MacMenuTriggerControl,
        context: Context
    ) -> CGSize? {
        let w = (proposal.width?.isFinite == true) ? max(0, proposal.width ?? 0) : 0
        let h = (proposal.height?.isFinite == true) ? max(0, proposal.height ?? 0) : 0
        return CGSize(width: w, height: h)
    }

    private func configure(_ control: MacMenuTriggerControl) {
        control.triggerID = id
        let itemID = NSUserInterfaceItemIdentifier(id)
        if control.identifier != itemID {
            control.identifier = itemID
        }
        control.isEnabled = isEnabled
        control.toolTip = toolTip.isEmpty ? nil : toolTip
        control.buildItems = buildItems
        control.setAccessibilityElement(true)
        control.setAccessibilityRole(.popUpButton)
        control.setAccessibilityIdentifier(id)
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityTitle(accessibilityValue.isEmpty ? accessibilityLabel : accessibilityValue)
        control.setAccessibilityHelp(toolTip.isEmpty ? nil : toolTip)
        control.setAccessibilityEnabled(isEnabled)
    }
}
#endif

struct ShionPopupMenuTrigger<LabelContent: View>: View {
    let id: String
    let accessibilityLabel: String
    var accessibilityValue: String = ""
    let help: String
    var isEnabled: Bool = true
    let buildItems: @MainActor () -> [ShionPopupMenuItem]
    @ViewBuilder let label: () -> LabelContent

    var body: some View {
        #if os(macOS)
        label()
            .accessibilityHidden(true)
            .overlay {
                MacCapsuleMenuTriggerRepresentable(
                    id: id,
                    accessibilityLabel: accessibilityLabel,
                    accessibilityValue: accessibilityValue,
                    toolTip: help,
                    isEnabled: isEnabled,
                    buildItems: buildItems
                )
            }
            .shionDebugFrameProbe(id)
            .help(help)
        #else
        Menu {
            let resolved = buildItems()
            ForEach(Array(resolved.enumerated()), id: \.offset) { _, item in
                switch item {
                case .action(let title, let systemImage, let isSelected, let itemEnabled, let handler):
                    Button(action: handler) {
                        if isSelected {
                            Label(title, systemImage: "checkmark")
                        } else if let systemImage {
                            Label(title, systemImage: systemImage)
                        } else {
                            Text(verbatim: title)
                        }
                    }
                    .disabled(!itemEnabled)
                case .label(let text):
                    Text(verbatim: text)
                case .separator:
                    Divider()
                }
            }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(id)
        #endif
    }
}

#if os(macOS)
/// 主窗和速问共用的加号菜单。
///
/// 最前面的浏览器、剪贴板里是哪一种，要问系统才知道，变了也没有通知。
/// 每次用户真正点开菜单时现场问一次，不在 `body` 里问，所以打字时不会每敲一个字都去数窗口。
struct AttachMenu<Title: View>: View {
    let id: String
    let language: ShionLanguage
    var isEnabled: Bool = true
    let choose: @MainActor () -> Void
    let capture: @MainActor (ThisMac.Source) -> Void
    @ViewBuilder let title: () -> Title

    @Environment(\.shionRecordingCoordinator) private var recordingCoordinator

    var body: some View {
        let attachLabel = tr("desk.composer.attach")
        ShionPopupMenuTrigger(
            id: id,
            accessibilityLabel: attachLabel,
            accessibilityValue: attachLabel,
            help: attachLabel,
            isEnabled: isEnabled,
            buildItems: {
                let browser = ThisMac.browser
                let clip = ThisMac.clipboard
                let pageLabel = browser.map {
                    ShionL10n.format("desk.capture.page_in", $0, language: language)
                } ?? tr("desk.capture.page")
                let clipLabel: String = switch clip {
                case .files: tr("desk.capture.clipboard_files")
                case .image: tr("desk.capture.clipboard_image")
                case .text: tr("desk.capture.clipboard_text")
                case nil: tr("desk.capture.clipboard")
                }
                var items: [ShionPopupMenuItem] = [
                    .action(
                        title: tr("desk.composer.attach_files"),
                        systemImage: "doc.badge.plus",
                        handler: choose
                    ),
                    .separator,
                    .action(
                        title: tr("desk.capture.window"),
                        systemImage: "macwindow",
                        handler: { capture(.window) }
                    ),
                    .action(
                        title: pageLabel,
                        systemImage: "globe",
                        handler: { capture(.page) }
                    ),
                    .action(
                        title: clipLabel,
                        systemImage: "doc.on.clipboard",
                        isEnabled: clip != nil,
                        handler: { capture(.clipboard) }
                    )
                ]
                if let recordingCoordinator {
                    items.append(.separator)
                    if recordingCoordinator.isRecording {
                        let clock = ShionRecordingCoordinator.formatElapsedSeconds(recordingCoordinator.recorder.seconds)
                        items.append(.action(title: ShionL10n.format("desk.record.menu_active", clock, language: language), systemImage: "waveform.circle.fill", isEnabled: false, handler: {}))
                    } else {
                        items.append(.action(title: tr("desk.record.menu_start"), systemImage: "waveform.circle", handler: { recordingCoordinator.requestStartRecording() }))
                    }
                }
                items.append(.separator)
                items.append(.label(tr("desk.capture.region_hint")))
                return items
            }
        ) {
            title()
        }
    }

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: language) }
}
#endif
