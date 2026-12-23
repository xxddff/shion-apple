#if os(macOS)
import AppKit
import SwiftUI

/// A plain native editor. The input method owns Return while composing Chinese
/// or Japanese. Shift-Return inserts a newline, Return sends the edited draft.
struct MacMessageInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let compact: Bool
    let enabled: Bool
    let focus: Int
    let submit: () -> Void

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

        func restore(_ value: String, in editor: Editor) {
            let end = value.utf16.count
            editor.string = value
            editor.setSelectedRange(NSRange(location: end, length: 0))
            restoredEnd = end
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
            let glyphs = MacMessageInput.laidOutHeight(manager, container, font)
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
        var hint = "" { didSet { if hint != oldValue { needsDisplay = true } } }

        var showsHint: Bool { string.isEmpty && !hasMarkedText() && !hint.isEmpty }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            needsDisplay = true
            (enclosingScrollView as? InputScroll)?.arrangeEditor()
        }

        override func unmarkText() {
            super.unmarkText()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard showsHint, let font else { return }
            let point = textContainerOrigin
            (hint as NSString).draw(in: NSRect(x: point.x, y: point.y, width: bounds.width, height: bounds.height - point.y),
                                    withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
        }
        var submit: (() -> Void)?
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
        override func keyDown(with event: NSEvent) {
            if hasMarkedText() {
                super.keyDown(with: event)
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
        var value: Binding<String>
        var storage: NSTextStorage?
        var focus: Int?
        init(_ value: Binding<String>) { self.value = value }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            (editor.enclosingScrollView as? InputScroll)?.arrangeEditor()
            editor.needsDisplay = true
            if !editor.hasMarkedText() { value.wrappedValue = editor.string }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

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
        scroll.documentView = editor
        scroll.arrangeEditor()
        return scroll
    }

    func updateNSView(_ scroll: InputScroll, context: Context) {
        guard let editor = scroll.documentView as? Editor else { return }
        context.coordinator.value = $text
        editor.hint = placeholder
        editor.setAccessibilityLabel(placeholder)
        editor.isFloating = compact
        editor.submit = submit
        editor.isEditable = enabled
        if editor.string != text && !editor.hasMarkedText() {
            scroll.restore(text, in: editor)
            editor.needsDisplay = true
            if text.isEmpty { editor.undoManager?.removeAllActions(withTarget: editor) }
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
        let liveText = editor?.hasMarkedText() == true ? editor?.string ?? text : text
        let height = context.coordinator.measurements.height(of: liveText, font: font, width: max(1, width))
        return CGSize(width: width, height: min(Self.maximumHeight, max(Self.minimumHeight, height + Self.padding * 2)))
    }
}
#endif
