#if os(macOS)
import AppKit
import SwiftUI

/// A plain native editor. The input method owns Return while composing Chinese
/// or Japanese. Shift-Return inserts a newline, Return sends the edited draft.
struct MacMessageInput: NSViewRepresentable {
    var talkID: String = ""
    @Binding var text: String
    let placeholder: String
    let compact: Bool
    let enabled: Bool
    let focus: Int
    let submit: () -> Void
    var onAttachURLs: (([URL]) -> Void)? = nil
    var onAttachImageData: ((Data) -> Void)? = nil
    var pendingText: String = ""
    var onEscapeIntercept: (() -> Bool)? = nil

    static let minimumHeight: CGFloat = 33
    static let maximumHeight: CGFloat = 154
    static let padding: CGFloat = 4

    /// A separate TextKit layout stack lets SwiftUI ask for ideal sizes at several
    /// widths without touching the actual editor, its undo stack, or its marked text.
    @MainActor final class Measurements {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let box = NSTextContainer(size: .zero)
        private var font: NSFont?

        init() {
            box.lineFragmentPadding = 0
            manager.addTextContainer(box)
            storage.addLayoutManager(manager)
        }

        func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
            if storage.string != text || font != self.font {
                self.font = font
                storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            }
            box.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            return MacMessageInput.laidOutHeight(manager, box, font)
        }
    }

    private static func laidOutHeight(_ manager: NSLayoutManager, _ box: NSTextContainer, _ font: NSFont) -> CGFloat {
        manager.ensureLayout(for: box)
        let actual = manager.usedRect(for: box).maxY
        let extra = manager.extraLineFragmentTextContainer == box ? manager.extraLineFragmentRect.maxY : 0
        return ceil(max(manager.defaultLineHeight(for: font), actual, extra))
    }

    /// The clip view is exactly the height SwiftUI gave the field. AppKit must
    /// not reserve space for window chrome or grow the document on its own.
    final class InputScroll: NSScrollView {
        private var arranging = false
        private var restoredEnd: Int?
        private var pendingTailReveal = false

        func requestPendingTailReveal() {
            pendingTailReveal = true
            arrangeEditor()
        }

        func restore(_ value: String, in editor: Editor) {
            let end = value.utf16.count
            editor.string = value
            editor.setSelectedRange(NSRange(location: end, length: 0))
            restoredEnd = end
            arrangeEditor()
            needsLayout = true
        }

        /// 听写接上来的一段，加在最后，能用 ⌘Z 撤掉。光标不在末尾就别动它：用户正在改前面的字。
        func add(_ words: String, to editor: Editor, keepCaretAt pinnedCaret: NSRange? = nil) {
            let end = NSRange(location: editor.string.utf16.count, length: 0), caret = pinnedCaret ?? editor.selectedRange()
            editor.breakUndoCoalescing()
            editor.insertText(words, replacementRange: end)
            editor.breakUndoCoalescing()
            if pinnedCaret == nil, caret == end {
                restoredEnd = editor.string.utf16.count
            } else {
                let limit = editor.string.utf16.count
                let loc = min(caret.location, limit)
                editor.setSelectedRange(NSRange(location: loc, length: min(caret.length, limit - loc)))
            }
            arrangeEditor()
            needsLayout = true
        }

        override func layout() {
            super.layout()
            arrangeEditor()
        }

        func arrangeEditor() {
            guard !arranging, let editor = documentView as? Editor,
                  let container = editor.textContainer, let manager = editor.layoutManager,
                  let font = editor.font, contentSize.width > 0, contentSize.height > 0 else { return }
            arranging = true
            defer { arranging = false }
            let viewport = contentSize
            // Scroll only after the editor has grown to its full multiline limit.
            let size = NSSize(width: viewport.width, height: CGFloat.greatestFiniteMagnitude)
            if container.containerSize != size { container.containerSize = size }
            let glyphs: CGFloat
            if editor.pendingText.isEmpty {
                glyphs = MacMessageInput.laidOutHeight(manager, container, font)
            } else {
                editor.syncPhantomOverlay(containerSize: size, font: font)
                glyphs = max(
                    MacMessageInput.laidOutHeight(manager, container, font),
                    MacMessageInput.laidOutHeight(editor.phantomManager, editor.phantomContainer, font)
                )
            }
            let required = glyphs + 2 * MacMessageInput.padding
            let overflow = required > MacMessageInput.maximumHeight && viewport.height >= MacMessageInput.maximumHeight - 1
            if hasVerticalScroller != overflow { hasVerticalScroller = overflow }
            let inset = max(0, floor((viewport.height - glyphs) / 2))
            let pad = NSSize(width: 0, height: max(MacMessageInput.padding, inset))
            if editor.textContainerInset != pad { editor.textContainerInset = pad }
            let frame = NSRect(x: 0, y: 0, width: viewport.width, height: max(viewport.height, required))
            if editor.frame != frame { editor.frame = frame }
            if !overflow, contentView.bounds.origin != .zero {
                contentView.scroll(to: .zero)
                reflectScrolledClipView(contentView)
            }
            if pendingTailReveal {
                let end = (editor.string as NSString).length
                if editor.pendingText.isEmpty
                    || required <= MacMessageInput.maximumHeight
                    || editor.hasMarkedText()
                    || editor.selectedRange() != NSRange(location: end, length: 0) {
                    pendingTailReveal = false
                } else if overflow {
                    if contentSize == viewport {
                        pendingTailReveal = false
                        let bottom = max(0, editor.frame.maxY - contentView.bounds.height)
                        contentView.scroll(to: NSPoint(x: 0, y: bottom))
                        reflectScrolledClipView(contentView)
                    } else {
                        needsLayout = true
                        return
                    }
                }
            }
            // SwiftUI can replace a draft while this is still the old one-line
            // viewport. Reveal the insertion point once, after resizing and
            // any scroller width change. Normal user scrolling stays untouched.
            guard let end = restoredEnd else { return }
            guard required > MacMessageInput.maximumHeight, !editor.hasMarkedText(),
                  editor.selectedRange() == NSRange(location: end, length: 0) else {
                restoredEnd = nil
                return
            }
            guard overflow else { return }
            guard contentSize == viewport else { needsLayout = true; return }
            restoredEnd = nil
            let bottom = max(0, editor.frame.maxY - contentView.bounds.height)
            contentView.scroll(to: NSPoint(x: 0, y: bottom))
            reflectScrolledClipView(contentView)
        }
    }

    final class Editor: NSTextView {
        let phantomStorage = NSTextStorage()
        let phantomManager = NSLayoutManager()
        let phantomContainer: NSTextContainer = {
            let box = NSTextContainer(size: .zero)
            box.widthTracksTextView = false
            box.heightTracksTextView = false
            box.lineFragmentPadding = 0
            return box
        }()
        private var phantomWired = false
        private var cachedPhantomBase: String?
        private var cachedPhantomPending: String?
        private var cachedPhantomFont: NSFont?

        var hint = "" { didSet { if hint != oldValue { needsDisplay = true } } }

        var pendingText = "" {
            didSet {
                guard pendingText != oldValue else { return }
                needsDisplay = true
                if let scroll = enclosingScrollView as? InputScroll {
                    let end = (string as NSString).length
                    if !pendingText.isEmpty,
                       !hasMarkedText(),
                       selectedRange() == NSRange(location: end, length: 0) {
                        scroll.requestPendingTailReveal()
                    } else {
                        scroll.arrangeEditor()
                    }
                }
            }
        }

        var displayedPreviewString: String { string + pendingText }

        var showsHint: Bool { string.isEmpty && pendingText.isEmpty && !hasMarkedText() && !hint.isEmpty }

        func syncPhantomOverlay(containerSize: NSSize, font: NSFont) {
            if !phantomWired {
                phantomWired = true
                phantomContainer.lineFragmentPadding = 0
                phantomManager.addTextContainer(phantomContainer)
                phantomStorage.addLayoutManager(phantomManager)
            }
            if phantomContainer.containerSize != containerSize {
                phantomContainer.containerSize = containerSize
            }
            let currentBase = string
            if cachedPhantomBase != currentBase
                || cachedPhantomPending != pendingText
                || cachedPhantomFont != font {
                cachedPhantomBase = currentBase
                cachedPhantomPending = pendingText
                cachedPhantomFont = font
                let combined = NSMutableAttributedString(
                    string: currentBase,
                    attributes: [.font: font, .foregroundColor: NSColor.clear]
                )
                if !pendingText.isEmpty {
                    combined.append(
                        NSAttributedString(
                            string: pendingText,
                            attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
                        )
                    )
                }
                phantomStorage.setAttributedString(combined)
            }
            phantomManager.ensureLayout(for: phantomContainer)
        }

        fileprivate var isInsertingText = false

        override func insertText(_ string: Any, replacementRange: NSRange) {
            isInsertingText = true
            super.insertText(string, replacementRange: replacementRange)
            isInsertingText = false
            if !hasMarkedText() {
                (delegate as? Coordinator)?.finishEditing(self)
            }
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            needsDisplay = true
            (enclosingScrollView as? InputScroll)?.arrangeEditor()
            if !isInsertingText, !hasMarkedText() {
                (delegate as? Coordinator)?.finishEditing(self)
            }
        }

        override func unmarkText() {
            super.unmarkText()
            needsDisplay = true
            if !isInsertingText, !hasMarkedText() {
                (delegate as? Coordinator)?.finishEditing(self)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if showsHint, let font {
                let point = textContainerOrigin
                (hint as NSString).draw(
                    in: NSRect(x: point.x, y: point.y, width: bounds.width, height: bounds.height - point.y),
                    withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor]
                )
            } else if !pendingText.isEmpty, let font, let realContainer = textContainer {
                syncPhantomOverlay(containerSize: realContainer.containerSize, font: font)
                let baseUTF16 = (string as NSString).length
                let pendingUTF16 = (pendingText as NSString).length
                let charRange = NSRange(location: baseUTF16, length: pendingUTF16)
                let glyphRange = phantomManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
                if glyphRange.length > 0 {
                    phantomManager.drawGlyphs(forGlyphRange: glyphRange, at: textContainerOrigin)
                }
            }
        }
        var submit: (() -> Void)?
        var onAttachURLs: (([URL]) -> Void)?
        var onAttachImageData: ((Data) -> Void)?
        var onEscapeIntercept: (() -> Bool)?
        var pendingFocus = false
        var isFloating = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if pendingFocus { requestFocus() }
        }
        func requestFocus() {
            pendingFocus = true
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, self.isEditable, let window, self.window === window else { return }
                self.pendingFocus = false
                window.makeFirstResponder(self)
            }
        }

        private func extractFileURLs(from board: NSPasteboard) -> [URL] {
            guard board.types?.contains(.fileURL) == true else { return [] }
            return (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL])?
                .compactMap(\.filePathURL) ?? []
        }

        private func extractImagePNGData(from board: NSPasteboard) -> Data? {
            guard board.types?.contains(.string) != true else { return nil }
            if let png = board.data(forType: .png), !png.isEmpty {
                return png
            }
            guard let tiff = NSImage(pasteboard: board)?.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]),
                  !png.isEmpty else {
                return nil
            }
            return png
        }

        private func canAcceptAttachmentDrop(from board: NSPasteboard) -> Bool {
            guard isEditable else { return false }
            if onAttachURLs != nil && !extractFileURLs(from: board).isEmpty {
                return true
            }
            if onAttachImageData != nil && board.types?.contains(.string) != true {
                if board.types?.contains(.png) == true
                    || board.canReadObject(forClasses: [NSImage.self], options: nil) {
                    return true
                }
            }
            return false
        }

        /// 剪贴板里只有图的时候，纯文字的输入框会把“粘贴”变灰，⌘V 也就没反应。
        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(paste(_:)), canAcceptAttachmentDrop(from: .general) { return true }
            return super.validateUserInterfaceItem(item)
        }

        override func paste(_ sender: Any?) {
            guard isEditable else {
                super.paste(sender)
                return
            }
            let board = NSPasteboard.general
            if let onAttachURLs {
                let urls = extractFileURLs(from: board)
                if !urls.isEmpty {
                    onAttachURLs(urls)
                    return
                }
            }
            if let onAttachImageData, let pngData = extractImagePNGData(from: board) {
                onAttachImageData(pngData)
                return
            }
            super.paste(sender)
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            if canAcceptAttachmentDrop(from: sender.draggingPasteboard) {
                return .copy
            }
            return super.draggingEntered(sender)
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            if canAcceptAttachmentDrop(from: sender.draggingPasteboard) {
                return .copy
            }
            return super.draggingUpdated(sender)
        }

        override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            if canAcceptAttachmentDrop(from: sender.draggingPasteboard) {
                return true
            }
            return super.prepareForDragOperation(sender)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            if isEditable {
                let board = sender.draggingPasteboard
                if let onAttachURLs {
                    let urls = extractFileURLs(from: board)
                    if !urls.isEmpty {
                        onAttachURLs(urls)
                        return true
                    }
                }
                if let onAttachImageData, let pngData = extractImagePNGData(from: board) {
                    onAttachImageData(pngData)
                    return true
                }
            }
            return super.performDragOperation(sender)
        }

        override func keyDown(with event: NSEvent) {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            if event.keyCode == 53, let onEscapeIntercept, onEscapeIntercept() {
                return
            }
            if isFloating && event.keyCode == 53 {
                window?.performClose(nil)
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                    insertNewlineIgnoringFieldEditor(nil)
                } else { submit?() }
                return
            }
            super.keyDown(with: event)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let measurements = Measurements()
        let undoManager = UndoManager()
        var talkID: String
        var value: Binding<String>
        var storage: NSTextStorage?
        var focus: Int?
        /// 输入框和草稿上一次对得上时的字。
        var agreed: String
        var adding = false
        init(talkID: String, value: Binding<String>) {
            self.talkID = talkID
            self.value = value
            self.agreed = value.wrappedValue
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func clearUndoStack(for editor: Editor) {
            editor.breakUndoCoalescing()
            undoManager.removeAllActions()
            editor.undoManager?.removeAllActions(withTarget: editor)
        }

        func finishEditing(_ editor: Editor) {
            guard !adding, !editor.hasMarkedText() else { return }
            // 拼字的时候听写又定了几句，先记在草稿里了。选好字（或取消拼音）以后接在末尾，光标留在输入法落字处
            let draft = value.wrappedValue
            var late = draft.hasPrefix(agreed) ? String(draft.dropFirst(agreed.count)) : ""
            if late.first == " ",
               DictationSupport.needsInterWordSpace(after: agreed, before: String(late.dropFirst())) {
                late.removeFirst()
            }
            let suffix = late.isEmpty ? "" : DictationSupport.pendingSuffix(for: late, after: editor.string)
            if !suffix.isEmpty, let scroll = editor.enclosingScrollView as? InputScroll {
                let imeCaret = editor.selectedRange()
                adding = true
                scroll.add(suffix, to: editor, keepCaretAt: imeCaret)
                adding = false
            }
            agreed = editor.string
            if value.wrappedValue != agreed {
                value.wrappedValue = agreed
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            (editor.enclosingScrollView as? InputScroll)?.arrangeEditor()
            editor.needsDisplay = true
            if !editor.hasMarkedText(), let ed = editor as? Editor {
                finishEditing(ed)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(talkID: talkID, value: $text) }

    func makeNSView(context: Context) -> InputScroll {
        let scroll = InputScroll(frame: NSRect(x: 0, y: 0, width: 240, height: Self.minimumHeight))
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        let box = NSTextContainer(size: NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude))
        box.widthTracksTextView = false
        box.heightTracksTextView = false
        box.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(box)
        let storage = NSTextStorage()
        context.coordinator.storage = storage
        storage.addLayoutManager(manager)
        let editor = Editor(frame: scroll.contentView.bounds, textContainer: box)
        editor.textContainerInset = NSSize(width: 0, height: Self.padding)
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = []
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.allowsUndo = true
        editor.textColor = .labelColor
        editor.font = .systemFont(ofSize: compact ? 17 : 15)
        editor.delegate = context.coordinator
        editor.registerForDraggedTypes(
            Array(Set(editor.registeredDraggedTypes + [.fileURL, .png, .tiff, .string]))
        )
        editor.onAttachURLs = onAttachURLs
        editor.onAttachImageData = onAttachImageData
        editor.onEscapeIntercept = onEscapeIntercept
        editor.pendingText = pendingText
        scroll.documentView = editor
        scroll.arrangeEditor()
        return scroll
    }

    func updateNSView(_ scroll: InputScroll, context: Context) {
        guard let editor = scroll.documentView as? Editor else { return }
        editor.hint = placeholder
        editor.setAccessibilityLabel(placeholder)
        editor.isFloating = compact
        editor.submit = submit
        editor.onAttachURLs = onAttachURLs
        editor.onAttachImageData = onAttachImageData
        editor.onEscapeIntercept = onEscapeIntercept
        editor.isEditable = enabled
        if context.coordinator.talkID != talkID {
            context.coordinator.adding = true
            editor.inputContext?.discardMarkedText()
            editor.unmarkText()
            context.coordinator.talkID = talkID
            context.coordinator.value = $text
            context.coordinator.agreed = text
            if editor.pendingText != pendingText {
                editor.pendingText = pendingText
            }
            scroll.restore(text, in: editor)
            context.coordinator.adding = false
            editor.needsDisplay = true
            context.coordinator.clearUndoStack(for: editor)
        } else {
            context.coordinator.value = $text
            if !editor.hasMarkedText() {
                let shown = editor.string
                context.coordinator.agreed = text
                if !shown.isEmpty, shown != text, text.hasPrefix(shown) {
                    context.coordinator.adding = true
                    scroll.add(String(text.dropFirst(shown.count)), to: editor)
                    context.coordinator.adding = false
                } else if shown != text {
                    context.coordinator.adding = true
                    scroll.restore(text, in: editor)
                    context.coordinator.adding = false
                    editor.needsDisplay = true
                    if text.isEmpty { context.coordinator.clearUndoStack(for: editor) }
                }
            } else if text.isEmpty && !context.coordinator.agreed.isEmpty {
                context.coordinator.adding = true
                editor.inputContext?.discardMarkedText()
                editor.unmarkText()
                scroll.restore("", in: editor)
                context.coordinator.adding = false
                context.coordinator.agreed = ""
                editor.needsDisplay = true
                context.coordinator.clearUndoStack(for: editor)
            }
            if editor.pendingText != pendingText {
                editor.pendingText = pendingText
            }
        }
        scroll.needsLayout = true
        if context.coordinator.focus != focus && enabled {
            let wantsFocus = focus > 0 || compact
            context.coordinator.focus = focus
            if wantsFocus { editor.requestFocus() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InputScroll, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let font = NSFont.systemFont(ofSize: compact ? 17 : 15)
        let editor = nsView.documentView as? Editor
        let liveText = (context.coordinator.talkID == talkID && editor?.hasMarkedText() == true)
            ? (editor?.string ?? text)
            : text
        let height = context.coordinator.measurements.height(of: liveText + pendingText, font: font, width: max(1, width))
        return CGSize(width: width, height: min(Self.maximumHeight, max(Self.minimumHeight, height + Self.padding * 2)))
    }
}
#endif
