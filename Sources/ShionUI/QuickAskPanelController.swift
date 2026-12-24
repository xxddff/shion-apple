#if os(macOS)
import AppKit
import Observation
import SwiftUI
import ShionKit

// MARK: - Quick Ask State & Floating Bar View

@MainActor
@Observable
public final class QuickAskState {
    static func makeDetachedScratchTalk() -> Talk {
        (try! Shion.replay()).newTalk(in: .quick)
    }

    fileprivate var boundTalk: Talk?
    fileprivate var boundServerAddress: URL?
    fileprivate var isPanelHidden: Bool = false
    fileprivate var hasEverPaired: Bool = false
    fileprivate var unpairedScratchTalk: Talk
    fileprivate var pendingFirstPairCarryText: String = ""
    private var fallbackPromptText: String = ""

    public var promptText: String {
        get { boundTalk?.draft.text ?? unpairedScratchTalk.draft.text }
        set {
            fallbackPromptText = newValue
            if let boundTalk {
                if boundTalk.draft.text != newValue {
                    boundTalk.draft.text = newValue
                }
            } else if unpairedScratchTalk.draft.text != newValue {
                unpairedScratchTalk.draft.text = newValue
            }
        }
    }

    public var focusTrigger: Int = 0
    public var colorSchemeOverride: ColorScheme?

    public init(promptText: String = "") {
        let scratch = Self.makeDetachedScratchTalk()
        if !promptText.isEmpty {
            scratch.draft.text = promptText
        }
        self.unpairedScratchTalk = scratch
        self.fallbackPromptText = promptText
    }

    fileprivate func bind(_ talk: Talk, serverAddress: URL? = nil) {
        if !hasEverPaired, boundTalk == nil, !fallbackPromptText.isEmpty, talk.lines.isEmpty, talk.draft.isEmpty {
            talk.draft.text = fallbackPromptText
        }
        boundTalk = talk
        boundServerAddress = serverAddress
        fallbackPromptText = talk.draft.text
    }

    fileprivate func evictPairedTalk(discardUnpairedDraft: Bool) {
        boundTalk = nil
        boundServerAddress = nil
        if discardUnpairedDraft {
            unpairedScratchTalk = Self.makeDetachedScratchTalk()
            pendingFirstPairCarryText = ""
            fallbackPromptText = ""
        }
    }
}

public struct QuickAskFloatingBarView: View {
    public let shion: Shion
    public let state: QuickAskState
    private let onSubmit: (@MainActor () -> Void)?
    private let onOpenWorkspace: (@MainActor () -> Void)?
    private let onRequestPairing: (@MainActor () -> Void)?
    private let onClosePanel: (@MainActor () -> Void)?
    private let onHeightChange: (@MainActor (CGFloat) -> Void)?
    private let onActiveTalkChanged: (@MainActor (Talk) -> Void)?

    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var environmentColorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var fallbackTalk: Talk
    @State private var showSendNotice: Bool = false
    @State private var linesContentHeight: CGFloat = 64
    @State private var isHostWindowKey: Bool = false
    @State private var isTailVisibleInViewport: Bool = false
    @State private var isQuickPinnedToBottom: Bool = true

    private struct QuickScrollMetrics: Equatable {
        let distanceFromBottom: CGFloat
        let isTailInViewport: Bool
    }

    @MainActor
    public init(
        shion: Shion,
        state: QuickAskState,
        onSubmit: (@MainActor () -> Void)? = nil,
        onOpenWorkspace: (@MainActor () -> Void)? = nil,
        onRequestPairing: (@MainActor () -> Void)? = nil,
        onClosePanel: (@MainActor () -> Void)? = nil,
        onHeightChange: (@MainActor (CGFloat) -> Void)? = nil,
        onActiveTalkChanged: (@MainActor (Talk) -> Void)? = nil
    ) {
        self.shion = shion
        self.state = state
        self.onSubmit = onSubmit
        self.onOpenWorkspace = onOpenWorkspace
        self.onRequestPairing = onRequestPairing
        self.onClosePanel = onClosePanel
        self.onHeightChange = onHeightChange
        self.onActiveTalkChanged = onActiveTalkChanged

        let isUnpaired: Bool = {
            if case .unpaired = shion.link { return true }
            return false
        }()
        let isCleanNeverPaired: Bool = {
            if case .unpaired(nil) = shion.link { return true }
            return false
        }()
        if !isCleanNeverPaired || shion.serverAddress != nil {
            state.hasEverPaired = true
        }
        if isUnpaired {
            if state.boundTalk != nil || state.boundServerAddress != nil {
                state.hasEverPaired = true
                state.evictPairedTalk(discardUnpairedDraft: true)
            }
            self._fallbackTalk = State(initialValue: state.unpairedScratchTalk)
        } else {
            let matchingBoundTalk: Talk? = (state.boundServerAddress == nil || state.boundServerAddress == shion.serverAddress)
                ? state.boundTalk
                : nil
            let initialTalk = shion.shown(in: .quick) ?? matchingBoundTalk ?? shion.quickTalk()
            self._fallbackTalk = State(initialValue: initialTalk)
        }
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

    internal var currentTalk: Talk {
        if case .unpaired = shion.link {
            return state.unpairedScratchTalk
        }
        if let shown = shion.shown(in: .quick) {
            return shown
        }
        if state.isPanelHidden {
            if let bound = state.boundTalk, state.boundServerAddress == shion.serverAddress {
                return bound
            }
            return state.unpairedScratchTalk
        }
        if let boundAddr = state.boundServerAddress, boundAddr != shion.serverAddress {
            return state.unpairedScratchTalk
        }
        return fallbackTalk
    }

    public var body: some View {
        let talk = currentTalk
        @Bindable var bindableTalk = talk
        let p = palette
        let placeholder = tr("quickask.placeholder")
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0
        let seenGate = TalkSeenGate.make(
            shion: shion,
            talk: talk,
            isHostWindowFrontmostKey: isHostWindowKey && !state.isPanelHidden,
            isTailVisibleInViewport: !talk.lines.isEmpty && isTailVisibleInViewport
        )
        let hasText = !talk.draft.isEmpty
        let isUnpaired: Bool = if case .unpaired = shion.link { true } else { false }
        let activeSendProblem = talk.sendProblem
        let shouldShowNotice = showSendNotice && (isUnpaired || activeSendProblem != nil)

        VStack(alignment: .leading, spacing: 0) {
            // P210: Zero status/context chrome above the ⌥Space input row.
            HStack(alignment: .center, spacing: 10) {
                ShionMark(size: 26)

                MacMessageInput(
                    text: $bindableTalk.draft.text,
                    placeholder: placeholder,
                    compact: true,
                    enabled: !talk.removed,
                    focus: state.focusTrigger,
                    submit: { handleSend(talk: talk) }
                )
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("shion.quick.input")

                if !talk.lines.isEmpty {
                    Button {
                        startFreshQuickTalk()
                    } label: {
                        Image(systemName: "plus.bubble")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.inkSecondary)
                            .frame(width: 28, height: 28)
                            .background(p.userBubble, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("quickask.new_talk"))
                    .accessibilityLabel(tr("quickask.new_talk"))
                    .accessibilityIdentifier("shion.quick.newTalk")
                }

                Button {
                    handleOpenDesk(talk: talk)
                } label: {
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

                if let stopId = talk.stopTarget, talk.draft.isEmpty {
                    Button {
                        talk.stop(stopId)
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.onAccent)
                            .frame(width: 31, height: 31)
                            .background(p.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("desk.composer.stop"))
                    .accessibilityLabel(tr("desk.composer.stop"))
                    .accessibilityIdentifier("shion.quick.stop")
                } else {
                    let isSteering = talk.stopTarget != nil
                    Button {
                        handleSend(talk: talk)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(p.onAccent.opacity(hasText ? 1.0 : 0.94))
                            .frame(width: 31, height: 31)
                            .background(p.accent.opacity(hasText ? 1.0 : 0.84), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr(isSteering ? "desk.composer.steer_help" : "desk.composer.send"))
                    .accessibilityLabel(tr(isSteering ? "desk.composer.steer" : "desk.composer.send"))
                    .accessibilityIdentifier("shion.quick.send")
                }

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

            if shouldShowNotice {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Image(systemName: isUnpaired ? "link.badge.plus" : "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)

                    Text(
                        isUnpaired
                            ? tr("desk.unpaired_banner")
                            : (activeSendProblem?.localizedDescription(in: activeLanguage) ?? "")
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)

                    Spacer(minLength: 6)

                    if isUnpaired {
                        Button(tr("quickask.pair_first")) {
                            handlePairFirst(talk: talk)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("shion.quick.pairFirst")
                    } else {
                        Button(tr("quickask.open_desk")) {
                            handleOpenDesk(talk: talk)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .accessibilityIdentifier("shion.quick.notice")
            }

            if !talk.lines.isEmpty {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(talk.lines) { line in
                                ConversationLineRow(
                                    shion: shion,
                                    talk: talk,
                                    line: line,
                                    compact: true
                                )
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("shion.quick.streamBottom")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { geo in
                            geo.size.height
                        } action: { oldHeight, measured in
                            linesContentHeight = measured
                            if isQuickPinnedToBottom && (talk.stopTarget != nil || measured > oldHeight) {
                                proxy.scrollTo("shion.quick.streamBottom", anchor: .bottom)
                            }
                        }
                    }
                    .onScrollGeometryChange(for: QuickScrollMetrics.self) { geometry in
                        let distance = max(0, geometry.contentSize.height - geometry.visibleRect.maxY)
                        let tailVisible = geometry.contentSize.height > 0
                            && geometry.visibleRect.height > 0
                            && distance <= 4.0
                        return QuickScrollMetrics(
                            distanceFromBottom: round(distance),
                            isTailInViewport: tailVisible
                        )
                    } action: { _, metrics in
                        isQuickPinnedToBottom = metrics.distanceFromBottom <= 40
                        if isTailVisibleInViewport != metrics.isTailInViewport {
                            isTailVisibleInViewport = metrics.isTailInViewport
                        }
                    }
                    .frame(height: min(max(linesContentHeight, 44), 280))
                    .accessibilityIdentifier("shion.quick.lines")
                    .onChange(of: talk.lines.count) { oldCount, newCount in
                        if newCount > oldCount && isQuickPinnedToBottom {
                            proxy.scrollTo("shion.quick.streamBottom", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(
            HostWindowKeyProbe(isFrontmostKeyWindow: $isHostWindowKey)
                .frame(width: 0, height: 0)
        )
        .clipShape(outerShape)
        .background(p.composerCard, in: outerShape)
        .overlay(outerShape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
        .tint(p.accent)
        .environment(\.colorScheme, effectiveColorScheme)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            syncActiveTalk()
            if seenGate.shouldMarkSeen {
                talk.seen()
            }
        }
        .onChange(of: seenGate) { _, newGate in
            if newGate.shouldMarkSeen {
                talk.seen()
            }
        }
        .onChange(of: talk.id) { _, _ in
            isTailVisibleInViewport = false
            isQuickPinnedToBottom = true
        }
        .onChange(of: talk.lines.isEmpty) { _, empty in
            if empty {
                isTailVisibleInViewport = false
                isQuickPinnedToBottom = true
            }
        }
        .onChange(of: shion.shown(in: .quick)?.id) { _, _ in
            syncActiveTalk()
        }
        .onChange(of: shion.link) { _, newLink in
            syncActiveTalk()
            if case .online = newLink, currentTalk.sendProblem == nil {
                showSendNotice = false
            }
        }
        .onChange(of: shion.serverAddress) { _, _ in
            syncActiveTalk()
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            onHeightChange?(height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    internal func syncActiveTalk() {
        let isUnpaired: Bool = {
            if case .unpaired = shion.link { return true }
            return false
        }()
        let hasProblemUnpair: Bool = {
            if case .unpaired(let p) = shion.link { return p != nil }
            return false
        }()

        if isUnpaired {
            let hadPairedBinding = (state.boundTalk != nil || state.boundServerAddress != nil)
            let cameFromPaired = (hadPairedBinding || hasProblemUnpair || state.hasEverPaired)
            if hadPairedBinding || fallbackTalk !== state.unpairedScratchTalk {
                let shouldDiscard = hadPairedBinding || (!state.hasEverPaired && hasProblemUnpair)
                if cameFromPaired {
                    state.hasEverPaired = true
                }
                state.evictPairedTalk(discardUnpairedDraft: shouldDiscard)
                fallbackTalk = state.unpairedScratchTalk
                linesContentHeight = 44
                showSendNotice = false
                onActiveTalkChanged?(state.unpairedScratchTalk)
                onHeightChange?(QuickAskPanelController.minimumBarHeight)
            } else if cameFromPaired && !state.hasEverPaired {
                state.hasEverPaired = true
            }
            return
        }

        let carryText: String
        if !state.hasEverPaired && !state.unpairedScratchTalk.draft.isEmpty {
            carryText = state.unpairedScratchTalk.draft.text
        } else if !state.pendingFirstPairCarryText.isEmpty && state.boundServerAddress == shion.serverAddress {
            carryText = state.pendingFirstPairCarryText
        } else {
            carryText = ""
        }

        if let shown = shion.shown(in: .quick) {
            if !carryText.isEmpty,
               shown.lines.isEmpty,
               shown.draft.isEmpty,
               !shion.talks.contains(where: { $0.id == shown.id }) {
                shown.draft.text = carryText
            }
            state.hasEverPaired = true
            state.pendingFirstPairCarryText = ""
            if !state.unpairedScratchTalk.draft.isEmpty {
                state.unpairedScratchTalk = QuickAskState.makeDetachedScratchTalk()
            }
            state.bind(shown, serverAddress: shion.serverAddress)
            if fallbackTalk !== shown {
                fallbackTalk = shown
            }
            if shown.lines.isEmpty {
                linesContentHeight = 44
            }
            onActiveTalkChanged?(shown)
        } else if state.isPanelHidden {
            if !state.hasEverPaired && !state.unpairedScratchTalk.draft.isEmpty {
                state.pendingFirstPairCarryText = state.unpairedScratchTalk.draft.text
                state.unpairedScratchTalk = QuickAskState.makeDetachedScratchTalk()
                state.boundServerAddress = shion.serverAddress
            } else if (state.boundTalk != nil || state.boundServerAddress != nil),
                      state.boundServerAddress != shion.serverAddress {
                state.evictPairedTalk(discardUnpairedDraft: true)
                fallbackTalk = state.unpairedScratchTalk
                linesContentHeight = 44
                showSendNotice = false
                onActiveTalkChanged?(state.unpairedScratchTalk)
            }
            state.hasEverPaired = true
        } else {
            let fresh = shion.quickTalk()
            shion.show(fresh, in: .quick)
            if !carryText.isEmpty,
               fresh.lines.isEmpty,
               fresh.draft.isEmpty,
               !shion.talks.contains(where: { $0.id == fresh.id }) {
                fresh.draft.text = carryText
            }
            state.hasEverPaired = true
            state.pendingFirstPairCarryText = ""
            state.unpairedScratchTalk = QuickAskState.makeDetachedScratchTalk()
            state.bind(fresh, serverAddress: shion.serverAddress)
            fallbackTalk = fresh
            if fresh.lines.isEmpty {
                linesContentHeight = 44
                if fresh.draft.isEmpty {
                    onHeightChange?(QuickAskPanelController.minimumBarHeight)
                }
            }
            onActiveTalkChanged?(fresh)
        }
    }

    private func startFreshQuickTalk() {
        if case .unpaired = shion.link {
            state.unpairedScratchTalk = QuickAskState.makeDetachedScratchTalk()
            fallbackTalk = state.unpairedScratchTalk
            onActiveTalkChanged?(state.unpairedScratchTalk)
            showSendNotice = false
            linesContentHeight = 44
            state.focusTrigger &+= 1
            return
        }
        let fresh = shion.newTalk(in: .quick)
        shion.show(fresh, in: .quick)
        fallbackTalk = fresh
        state.bind(fresh, serverAddress: shion.serverAddress)
        onActiveTalkChanged?(fresh)
        showSendNotice = false
        linesContentHeight = 44
        state.focusTrigger &+= 1
    }

    private func handleSend(talk: Talk) {
        let trimmed = talk.draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            state.focusTrigger &+= 1
            return
        }
        if case .unpaired = shion.link {
            showSendNotice = true
            return
        }
        if talk.sendProblem != nil {
            showSendNotice = true
            return
        }
        showSendNotice = false
        talk.send(steering: talk.stopTarget != nil)
        onSubmit?()
    }

    private func handleOpenDesk(talk: Talk) {
        let isUnpaired: Bool = {
            if case .unpaired = shion.link { return true }
            return false
        }()
        if !isUnpaired {
            shion.show(talk, in: .main)
        }
        onOpenWorkspace?()
    }

    private func handlePairFirst(talk: Talk) {
        let isUnpaired: Bool = {
            if case .unpaired = shion.link { return true }
            return false
        }()
        if !isUnpaired {
            shion.show(talk, in: .main)
        }
        if let onRequestPairing {
            onRequestPairing()
        } else {
            onOpenWorkspace?()
        }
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
    public private(set) var activeTalk: Talk?

    private var preferredHeight: CGFloat = 66
    private var openWorkspaceHandler: (@MainActor () -> Void)?
    private var requestPairingHandler: (@MainActor () -> Void)?
    private var submitHandler: (@MainActor (String) -> Void)?
    private(set) var panel: QuickAskVibrancyPanel?

    public static let minimumBarHeight: CGFloat = 64
    public static let maximumBarHeight: CGFloat = 420

    public init(
        shion: Shion,
        onOpenWorkspace: (@MainActor () -> Void)? = nil,
        onRequestPairing: (@MainActor () -> Void)? = nil,
        onSubmit: (@MainActor (String) -> Void)? = nil
    ) {
        self.shion = shion
        self.openWorkspaceHandler = onOpenWorkspace
        self.requestPairingHandler = onRequestPairing
        self.submitHandler = onSubmit
    }

    public func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) {
        self.openWorkspaceHandler = handler
    }

    public func setRequestPairingHandler(_ handler: @escaping @MainActor () -> Void) {
        self.requestPairingHandler = handler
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
        state.isPanelHidden = true
        shion.show(nil, in: .quick)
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
        state.isPanelHidden = false
        let talk: Talk
        if case .unpaired = shion.link {
            let hasProblemUnpair: Bool = {
                if case .unpaired(let p) = shion.link { return p != nil }
                return false
            }()
            if state.boundTalk != nil || state.boundServerAddress != nil || hasProblemUnpair {
                state.hasEverPaired = true
                state.evictPairedTalk(discardUnpairedDraft: true)
            }
            talk = state.unpairedScratchTalk
            activeTalk = talk
        } else {
            talk = resolveTalkForShow()
            shion.show(talk, in: .quick)
            activeTalk = talk
            state.hasEverPaired = true
            state.bind(talk, serverAddress: shion.serverAddress)
        }

        let p = ensurePanel()
        if talk.draft.isEmpty && talk.lines.isEmpty {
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

    private func resolveTalkForShow() -> Talk {
        if let shown = shion.shown(in: .quick) {
            return shown
        }
        if let prev = state.boundTalk ?? activeTalk,
           state.boundServerAddress == shion.serverAddress,
           prev.lines.isEmpty,
           !prev.draft.isEmpty,
           !prev.removed {
            shion.show(prev, in: .quick)
            if let accepted = shion.shown(in: .quick), accepted === prev {
                return accepted
            }
        }
        let fresh = shion.quickTalk()
        let carryText: String
        if !state.hasEverPaired && !state.unpairedScratchTalk.draft.isEmpty {
            carryText = state.unpairedScratchTalk.draft.text
        } else if !state.pendingFirstPairCarryText.isEmpty && state.boundServerAddress == shion.serverAddress {
            carryText = state.pendingFirstPairCarryText
        } else {
            carryText = ""
        }
        if !carryText.isEmpty,
           fresh.lines.isEmpty,
           fresh.draft.isEmpty,
           !shion.talks.contains(where: { $0.id == fresh.id }) {
            fresh.draft.text = carryText
            state.unpairedScratchTalk = QuickAskState.makeDetachedScratchTalk()
            state.pendingFirstPairCarryText = ""
        }
        return fresh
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
                if let lastAsked = self.activeTalk?.lines.last,
                   case .asked(let asked) = lastAsked.content {
                    self.submitHandler?(asked.text)
                }
            },
            onOpenWorkspace: { [weak self] in
                guard let self else { return }
                let isUnpaired: Bool = {
                    if case .unpaired = self.shion.link { return true }
                    return false
                }()
                if !isUnpaired, let talk = self.shion.shown(in: .quick) ?? self.activeTalk {
                    self.shion.show(talk, in: .main)
                }
                self.openWorkspaceHandler?()
                self.hidePanel()
                NSApp.activate(ignoringOtherApps: true)
            },
            onRequestPairing: { [weak self] in
                guard let self else { return }
                let isUnpaired: Bool = {
                    if case .unpaired = self.shion.link { return true }
                    return false
                }()
                if !isUnpaired, let talk = self.shion.shown(in: .quick) ?? self.activeTalk {
                    self.shion.show(talk, in: .main)
                }
                if let requestPairingHandler = self.requestPairingHandler {
                    requestPairingHandler()
                } else {
                    self.openWorkspaceHandler?()
                }
                self.hidePanel()
                NSApp.activate(ignoringOtherApps: true)
            },
            onClosePanel: { [weak self] in
                self?.hidePanel()
            },
            onHeightChange: { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.fitContent(value)
                }
            },
            onActiveTalkChanged: { [weak self] talk in
                self?.activeTalk = talk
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
