#if os(macOS)
import AppKit
import SwiftUI
import ShionProtocol
import ShionKit
import ShionUI

/// Titled full-size vibrancy `NSPanel` with hidden window chrome so macOS Chinese/Japanese IME candidate popups,
/// `@FocusState` auto-focus, and standard `Cmd+V` / `Cmd+A` Responder Chain editing work reliably.
@MainActor
final class QuickAskVibrancyPanel: NSPanel {
    var onRequestHide: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if let onRequestHide {
            onRequestHide()
        } else {
            orderOut(nil)
        }
    }

    override func performClose(_ sender: Any?) {
        if let onRequestHide {
            onRequestHide()
        } else {
            orderOut(nil)
        }
    }

    override func close() {
        if let onRequestHide {
            onRequestHide()
        } else {
            orderOut(nil)
        }
    }
}

/// Manages the macOS `Option+Space` floating vibrancy `NSPanel` hosting `QuickAskFloatingView`.
@MainActor
public final class QuickAskPanelController {
    private let store: ShionStore
    private let onNavigateToPinnedThread: @MainActor @Sendable (String) -> Void
    private var openWorkspaceWindowHandler: (@MainActor () -> Void)?
    private var panel: QuickAskVibrancyPanel?
    nonisolated(unsafe) private var localKeyMonitor: Any?
    private var lastShortcutToggleUptime: TimeInterval = -10.0

    public private(set) var isVisible: Bool = false

    public init(
        store: ShionStore,
        onNavigateToPinnedThread: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) {
        self.store = store
        self.onNavigateToPinnedThread = onNavigateToPinnedThread
        installLocalShortcutMonitor()
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Registers the SwiftUI `OpenWindowAction` bridge so Quick Ask can reopen the main workspace window even after `Cmd+W`.
    public func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) {
        self.openWorkspaceWindowHandler = handler
    }

    public func togglePanel() {
        if let panel, panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func togglePanelFromShortcut() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastShortcutToggleUptime >= 0.12 else { return }
        lastShortcutToggleUptime = now
        togglePanel()
    }

    public func showPanel() {
        let targetPanel = ensurePanel()
        refreshPanelLocalization()
        if !targetPanel.isVisible {
            centerInUpperScreen(targetPanel)
        }
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
        isVisible = true
        store.requestQuickAskFocus()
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
            styleMask: [.titled, .closable, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        created.isReleasedWhenClosed = false
        created.title = ShionL10n.string(
            "mac.quickask.panel_title",
            language: ShionLocaleManager.shared.resolvedLanguage
        )
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.standardWindowButton(.closeButton)?.isHidden = true
        created.standardWindowButton(.miniaturizeButton)?.isHidden = true
        created.standardWindowButton(.zoomButton)?.isHidden = true
        created.level = .floating
        created.isFloatingPanel = true
        created.hidesOnDeactivate = false
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.isMovableByWindowBackground = true
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.onRequestHide = { [weak self] in
            self?.hidePanel()
        }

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
                self.store.focusThread(threadId)
                self.openWorkspaceWindowHandler?()
                self.onNavigateToPinnedThread(threadId)
                NSApp.activate(ignoringOtherApps: true)
            },
            onClosePanel: { [weak self] in
                self?.hidePanel()
            },
            onOpenSettings: { [weak self] in
                guard let self else { return }
                self.hidePanel()
                self.store.requestOpenSettings()
                self.openWorkspaceWindowHandler?()
                NSApp.activate(ignoringOtherApps: true)
            }
        )
        .shionLocaleScope()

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
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Option + Space (virtual keyCode 49 = Space), ignoring Caps Lock / Function / NumPad flags.
            if event.keyCode == 49 && modifiers == [.option] {
                if !event.isARepeat {
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            self?.togglePanelFromShortcut()
                        }
                    } else {
                        Task { @MainActor [weak self] in
                            self?.togglePanelFromShortcut()
                        }
                    }
                }
                return nil
            }
            return event
        }
    }
}
#endif
