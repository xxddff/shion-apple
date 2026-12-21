#if os(macOS)
import AppKit
import SwiftUI
import ShionProtocol
import ShionKit
import ShionUI

@MainActor
final class QuickAskVibrancyPanel: NSPanel {
    var onRequestHide: (@MainActor () -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { if let h = onRequestHide { h() } else { orderOut(nil) } }
    override func performClose(_ sender: Any?) { if let h = onRequestHide { h() } else { orderOut(nil) } }
    override func close() { if let h = onRequestHide { h() } else { orderOut(nil) } }
}

@MainActor
public final class QuickAskPanelController {
    private let store: ShionStore
    private let dictation = ShionDictation()
    private var preferredHeight: CGFloat = 66
    private let onNavigateToPinnedThread: @MainActor @Sendable (String) -> Void
    private var openWorkspaceHandler: (@MainActor () -> Void)?
    private var panel: QuickAskVibrancyPanel?
    public private(set) var isVisible = false

    public init(store: ShionStore, onNavigateToPinnedThread: @escaping @MainActor @Sendable (String) -> Void = { _ in }) {
        self.store = store
        self.onNavigateToPinnedThread = onNavigateToPinnedThread
    }

    public func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) { openWorkspaceHandler = handler }
    public func togglePanel() { panel?.isVisible == true ? hidePanel() : showPanel() }
    public func hidePanel() {
        // AppKit owns the sheet until it is dismissed, including a memo in review.
        guard panel?.attachedSheet == nil else { panel?.attachedSheet?.makeKeyAndOrderFront(nil); return }
        dictation.cancel()
        panel?.orderOut(nil); isVisible = false
    }

    private func fitContent(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        preferredHeight = ceil(height)
        guard let panel, let area = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        var frame = panel.frame
        let actual = min(max(preferredHeight, 66), max(180, area.height - 32))
        guard abs(frame.height - actual) >= 1 else { return }
        frame.origin.y = min(max(frame.maxY - actual, area.minY + 12), area.maxY - actual - 12)
        frame.size.height = actual
        panel.setFrame(frame, display: true, animate: false)
    }
    public func refreshPanelLocalization() { panel?.title = ShionL10n.string("mac.quickask.panel_title", language: ShionLocaleManager.shared.resolvedLanguage) }

    public func showPanel() {
        // Freeze extension-provided selections before Shion becomes frontmost.
        if !store.isDemoPreview { store.reloadContextPills(pluginPills: ShionPluginRegistry.shared.aggregatedContextPills()) }
        let beside = NSApp.isActive && store.readingFile != nil && NSApp.mainWindow?.isVisible == true ? NSApp.mainWindow : nil
        store.prepareQuickAsk(offerReading: beside != nil)
        let p = ensurePanel()
        if store.activeScratchThread == nil && !store.quickDraft.hasContent { fitContent(store.previousQuickThreadId == nil ? 66 : 96) }
        refreshPanelLocalization()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if !p.isVisible, let vf = (beside?.screen ?? screen)?.visibleFrame {
            let width = min(vf.width - 30, beside.map { max(435, min($0.frame.width * 0.48 - 30, 610)) } ?? 628)
            p.setContentSize(NSSize(width: width, height: p.frame.height))
            let left = beside.map { $0.frame.maxX - width - 18 } ?? (vf.midX - width / 2)
            let top = beside.map { $0.frame.maxY - 94 } ?? (vf.minY + vf.height * 0.74)
            p.setFrameOrigin(NSPoint(x: min(vf.maxX - width - 12, max(vf.minX + 12, left)),
                                     y: max(vf.minY + 24, min(vf.maxY - 18, top) - p.frame.height)))
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        isVisible = true
        store.requestQuickAskFocus()
    }

    private func ensurePanel() -> QuickAskVibrancyPanel {
        if let panel { return panel }
        let rect = NSRect(x: 0, y: 0, width: 628, height: 66)
        let p = QuickAskVibrancyPanel(contentRect: rect, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false; p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { p.standardWindowButton($0)?.isHidden = true }
        p.level = .floating; p.isFloatingPanel = true; p.hidesOnDeactivate = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.onRequestHide = { [weak self] in self?.hidePanel() }

        let ve = NSVisualEffectView(frame: rect)
        ve.autoresizingMask = [.width, .height]; ve.material = .hudWindow; ve.blendingMode = .behindWindow; ve.state = .active
        ve.wantsLayer = true; ve.layer?.cornerRadius = 18; ve.layer?.masksToBounds = true

        let root = QuickAskFloatingView(
            store: store, dictation: dictation,
            onExpand: { [weak self] tid in
                guard let self else { return }
                self.hidePanel(); self.store.focusThread(tid); self.openWorkspaceHandler?(); self.onNavigateToPinnedThread(tid)
                NSApp.activate(ignoringOtherApps: true)
            },
            onClosePanel: { [weak self] in self?.hidePanel() },
            onOpenSettings: { [weak self] in
                guard let self else { return }
                self.hidePanel(); self.store.requestOpenSettings(); self.openWorkspaceHandler?()
                NSApp.activate(ignoringOtherApps: true)
            },
            onHeight: { [weak self] value in
                DispatchQueue.main.async { [weak self] in self?.fitContent(value) }
            }
        ).shionLocaleScope()

        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = ve.bounds; host.autoresizingMask = [.width, .height]
        ve.addSubview(host); p.contentView = ve; panel = p
        return p
    }
}
#endif
