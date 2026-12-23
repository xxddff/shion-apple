#if os(macOS)
import AppKit
import Observation
import SwiftUI
import ShionProtocol
import ShionKit

// MARK: - Quick Ask State & Floating Bar View

@MainActor
@Observable
public final class QuickAskState {
    public var promptText: String = ""
    public var focusTrigger: Int = 0
    public var colorSchemeOverride: ColorScheme?

    public init(promptText: String = "") {
        self.promptText = promptText
    }
}

public struct QuickAskFloatingBarView: View {
    public let shion: Shion
    public let state: QuickAskState
    private let onSubmit: (@MainActor () -> Void)?
    private let onOpenWorkspace: (@MainActor () -> Void)?
    private let onClosePanel: (@MainActor () -> Void)?
    private let onHeightChange: (@MainActor (CGFloat) -> Void)?

    @Environment(\.shionSnapshotRendering) private var isSnapshot
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var environmentColorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        shion: Shion,
        state: QuickAskState,
        onSubmit: (@MainActor () -> Void)? = nil,
        onOpenWorkspace: (@MainActor () -> Void)? = nil,
        onClosePanel: (@MainActor () -> Void)? = nil,
        onHeightChange: (@MainActor (CGFloat) -> Void)? = nil
    ) {
        self.shion = shion
        self.state = state
        self.onSubmit = onSubmit
        self.onOpenWorkspace = onOpenWorkspace
        self.onClosePanel = onClosePanel
        self.onHeightChange = onHeightChange
    }

    private var effectiveColorScheme: ColorScheme {
        state.colorSchemeOverride ?? environmentColorScheme
    }

    private var activeLanguage: ShionLanguage {
        (languageOverride ?? ShionLocaleManager.shared.resolvedLanguage).resolved()
    }

    private var palette: RebornPalette {
        RebornPalette(effectiveColorScheme, contrast: colorSchemeContrast)
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    private var hasText: Bool {
        !state.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        @Bindable var bindableState = state
        let p = palette
        let placeholder = tr("quickask.placeholder")
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0

        HStack(alignment: .center, spacing: 10) {
            ShionMark(size: 26)

            if isSnapshot {
                Text(state.promptText.isEmpty ? placeholder : state.promptText)
                    .font(.system(size: 16.5, weight: .regular))
                    .foregroundStyle(state.promptText.isEmpty ? p.inkMuted : p.inkPrimary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: MacMessageInput.minimumHeight, alignment: .leading)
            } else {
                MacMessageInput(
                    text: $bindableState.promptText,
                    placeholder: placeholder,
                    compact: true,
                    enabled: true,
                    focus: state.focusTrigger,
                    submit: { handleSend() }
                )
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("shion.quick.input")
            }

            if let onOpenWorkspace {
                Button(action: onOpenWorkspace) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 28, height: 28)
                        .background(p.userBubble, in: Circle())
                }
                .buttonStyle(.plain)
                .help(tr("quickask.open_desk"))
                .accessibilityLabel(tr("quickask.open_desk"))
                .accessibilityIdentifier("shion.quick.openDesk")
            }

            Button(action: handleSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.onAccent.opacity(hasText ? 1.0 : 0.94))
                    .frame(width: 31, height: 31)
                    .background(p.accent.opacity(hasText ? 1.0 : 0.84), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("desk.composer.send"))
            .accessibilityIdentifier("shion.quick.send")

            if let onClosePanel {
                Button(action: onClosePanel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.inkMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tr("quickask.close"))
                .accessibilityLabel(tr("quickask.close"))
                .accessibilityIdentifier("shion.quick.close")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(p.composerCard, in: outerShape)
        .overlay(outerShape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
        .tint(p.accent)
        .environment(\.colorScheme, effectiveColorScheme)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            if !isSnapshot {
                onHeightChange?(height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private func handleSend() {
        onSubmit?()
    }
}

// MARK: - Floating NSPanel & Controller (Single-Layer Concentric Surface, Zero Glass-on-Glass)

@MainActor
final class QuickAskVibrancyPanel: NSPanel {
    var onRequestHide: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if let onRequestHide { onRequestHide() } else { orderOut(nil) }
    }

    override func performClose(_ sender: Any?) {
        if let onRequestHide { onRequestHide() } else { orderOut(nil) }
    }

    override func close() {
        if let onRequestHide { onRequestHide() } else { orderOut(nil) }
    }
}

/// Floating quick-ask bar toggled globally by `⌥Space`.
@MainActor
public final class QuickAskPanelController {
    public let shion: Shion
    public let state = QuickAskState()
    public private(set) var isVisible = false

    private var preferredHeight: CGFloat = 66
    private var openWorkspaceHandler: (@MainActor () -> Void)?
    private var submitHandler: (@MainActor (String) -> Void)?
    private(set) var panel: QuickAskVibrancyPanel?

    public static let minimumBarHeight: CGFloat = 64
    public static let maximumBarHeight: CGFloat = 216

    public init(
        shion: Shion,
        onOpenWorkspace: (@MainActor () -> Void)? = nil,
        onSubmit: (@MainActor (String) -> Void)? = nil
    ) {
        self.shion = shion
        self.openWorkspaceHandler = onOpenWorkspace
        self.submitHandler = onSubmit
    }

    public func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) {
        self.openWorkspaceHandler = handler
    }

    public func setAppearanceOverride(_ scheme: ColorScheme?) {
        state.colorSchemeOverride = scheme
        if let scheme {
            panel?.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        } else {
            panel?.appearance = nil
        }
    }

    public func togglePanel() {
        if panel?.isVisible == true {
            hidePanel()
        } else {
            showPanel()
        }
    }

    public func hidePanel() {
        guard panel?.attachedSheet == nil else {
            panel?.attachedSheet?.makeKeyAndOrderFront(nil)
            return
        }
        panel?.orderOut(nil)
        isVisible = false
    }

    public func refreshPanelLocalization() {
        panel?.title = ShionL10n.string(
            "mac.quickask.panel_title",
            language: ShionLocaleManager.shared.resolvedLanguage
        )
    }

    public func showPanel() {
        let p = ensurePanel()
        if state.promptText.isEmpty {
            fitContent(Self.minimumBarHeight)
        }
        refreshPanelLocalization()

        let activeScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if !p.isVisible, let visibleFrame = activeScreen?.visibleFrame {
            let width = min(visibleFrame.width - 32, 628)
            p.setContentSize(NSSize(width: width, height: p.frame.height))
            let originX = visibleFrame.midX - width / 2
            let topY = visibleFrame.minY + visibleFrame.height * 0.74
            p.setFrameOrigin(
                NSPoint(
                    x: min(visibleFrame.maxX - width - 12, max(visibleFrame.minX + 12, originX)),
                    y: max(visibleFrame.minY + 24, min(visibleFrame.maxY - 18, topY) - p.frame.height)
                )
            )
        }

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        isVisible = true
        state.focusTrigger &+= 1
    }

    private func fitContent(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        preferredHeight = ceil(height)
        guard let panel else { return }
        let area = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let maxAllowed = area.map { min(Self.maximumBarHeight, $0.height - 32) } ?? Self.maximumBarHeight
        let actual = min(max(preferredHeight, Self.minimumBarHeight), maxAllowed)
        var frame = panel.frame
        guard abs(frame.height - actual) >= 1 else { return }
        if let area {
            frame.origin.y = min(max(frame.maxY - actual, area.minY + 12), area.maxY - actual - 12)
        } else {
            frame.origin.y = frame.maxY - actual
        }
        frame.size.height = actual
        panel.setFrame(frame, display: true, animate: false)
    }

    private func ensurePanel() -> QuickAskVibrancyPanel {
        if let panel { return panel }

        let rect = NSRect(x: 0, y: 0, width: 628, height: Self.minimumBarHeight)
        let p = QuickAskVibrancyPanel(
            contentRect: rect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isReleasedWhenClosed = false
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        for buttonKind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            p.standardWindowButton(buttonKind)?.isHidden = true
        }
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let overrideScheme = state.colorSchemeOverride {
            p.appearance = NSAppearance(named: overrideScheme == .dark ? .darkAqua : .aqua)
        }
        p.onRequestHide = { [weak self] in
            self?.hidePanel()
        }

        let root = QuickAskFloatingBarView(
            shion: shion,
            state: state,
            onSubmit: { [weak self] in
                guard let self else { return }
                let trimmed = self.state.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                self.submitHandler?(trimmed)
                self.openWorkspaceHandler?()
                self.hidePanel()
            },
            onOpenWorkspace: { [weak self] in
                guard let self else { return }
                self.hidePanel()
                self.openWorkspaceHandler?()
                NSApp.activate(ignoringOtherApps: true)
            },
            onClosePanel: { [weak self] in
                self?.hidePanel()
            },
            onHeightChange: { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.fitContent(value)
                }
            }
        )
        .shionLocaleScope()

        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = rect
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
        return p
    }
}
#endif
