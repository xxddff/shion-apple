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

    final class Editor: NSTextView {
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
            if isFloating && event.keyCode == 53 && !hasMarkedText() {
                window?.performClose(nil)
                return
            }
            if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
                if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                    insertNewlineIgnoringFieldEditor(nil)
                } else { submit?() }
                return
            }
            super.keyDown(with: event)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var value: Binding<String>
        var storage: NSTextStorage?
        var focus: Int?
        init(_ value: Binding<String>) { self.value = value }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            value.wrappedValue = editor.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let box = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        box.widthTracksTextView = true
        box.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(box)
        let storage = NSTextStorage()
        context.coordinator.storage = storage
        storage.addLayoutManager(manager)
        let editor = Editor(frame: .zero, textContainer: box)
        editor.textContainerInset = NSSize(width: 0, height: 3)
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.allowsUndo = true
        editor.textColor = .labelColor
        editor.font = .systemFont(ofSize: compact ? 17 : 15)
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? Editor else { return }
        context.coordinator.value = $text
        editor.setAccessibilityLabel(placeholder)
        editor.isFloating = compact
        editor.submit = submit
        editor.isEditable = enabled
        if editor.string != text && !editor.hasMarkedText() {
            editor.string = text
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            editor.scrollRangeToVisible(editor.selectedRange())
            if text.isEmpty { editor.undoManager?.removeAllActions(withTarget: editor) }
        }
        if context.coordinator.focus != focus && enabled {
            let wantsFocus = focus > 0 || compact
            context.coordinator.focus = focus
            if wantsFocus { editor.requestFocus() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let font = NSFont.systemFont(ofSize: compact ? 17 : 15)
        let size = (text + " ").boundingRect(with: NSSize(width: max(1, width - 8), height: 172),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return CGSize(width: width, height: min(154, max(compact ? 31 : 33, ceil(size.height) + 10)))
    }
}
#endif
