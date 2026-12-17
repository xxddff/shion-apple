#if os(macOS)
import AppKit
import SwiftUI
import ShionProtocol
import ShionKit
import ShionUI

/// Borderless floating vibrancy `NSPanel` allowing key focus for Spotlight-style quick-ask input without stealing main app activation.
@MainActor
final class QuickAskVibrancyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

/// Manages the macOS `Option+Space` floating vibrancy `NSPanel` hosting `QuickAskFloatingView`.
@MainActor
public final class QuickAskPanelController {
    private let store: ShionStore
    private let onNavigateToPinnedThread: @MainActor @Sendable (String) -> Void
    private var panel: QuickAskVibrancyPanel?
    private var localKeyMonitor: Any?

    public private(set) var isVisible: Bool = false

    public init(
        store: ShionStore,
        onNavigateToPinnedThread: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) {
        self.store = store
        self.onNavigateToPinnedThread = onNavigateToPinnedThread
        installLocalShortcutMonitor()
    }

    public func togglePanel() {
        if let panel, panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    public func showPanel() {
        let targetPanel = ensurePanel()
        refreshPanelLocalization()
        centerInUpperScreen(targetPanel)
        targetPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        isVisible = true
    }

    public func hidePanel() {
        panel?.orderOut(nil)
        isVisible = false
    }

    public func refreshPanelLocalization() {
        let lang = ShionLocaleManager.shared.resolvedLanguage
        panel?.title = ShionL10n.string("mac.quickask.panel_title", language: lang)
    }

    private func ensurePanel() -> QuickAskVibrancyPanel {
        if let existing = panel {
            return existing
        }

        let contentRect = NSRect(x: 0, y: 0, width: 660, height: 440)
        let created = QuickAskVibrancyPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        created.title = ShionL10n.string(
            "mac.quickask.panel_title",
            language: ShionLocaleManager.shared.resolvedLanguage
        )
        created.level = .floating
        created.isFloatingPanel = true
        created.hidesOnDeactivate = false
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.isMovableByWindowBackground = true
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let visualEffect = NSVisualEffectView(frame: contentRect)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 16
        visualEffect.layer?.masksToBounds = true

        let quickAskView = QuickAskFloatingView(
            store: store,
            onPinnedToWorkspace: { [weak self] threadId in
                guard let self else { return }
                self.hidePanel()
                self.onNavigateToPinnedThread(threadId)
            },
            onClosePanel: { [weak self] in
                self?.hidePanel()
            }
        )

        let hostingView = NSHostingView(rootView: quickAskView)
        hostingView.frame = visualEffect.bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        created.contentView = visualEffect
        self.panel = created
        return created
    }

    private func centerInUpperScreen(_ targetPanel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        let panelSize = targetPanel.frame.size
        let originX = visibleFrame.midX - (panelSize.width / 2.0)
        let originY = visibleFrame.minY + (visibleFrame.height * 0.62) - (panelSize.height / 2.0)
        targetPanel.setFrameOrigin(NSPoint(x: originX, y: max(visibleFrame.minY + 40, originY)))
    }

    private func installLocalShortcutMonitor() {
        guard localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Option + Space (virtual keyCode 49 = Space)
            if event.keyCode == 49 && flags == [.option] {
                Task { @MainActor [weak self] in
                    self?.togglePanel()
                }
                return nil
            }
            return event
        }
    }
}
#endif
