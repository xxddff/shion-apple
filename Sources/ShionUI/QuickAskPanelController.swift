#if os(macOS)
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import ShionKit
import ShionMacSystem

// MARK: - Quick Ask State & Floating Bar View

@MainActor
@Observable
public final class QuickAskState {
    fileprivate weak var activeTalk: Talk?
    fileprivate var isPanelHidden: Bool = false
    private var initialSeedText: String

    public var promptText: String {
        get { activeTalk?.draft.text ?? initialSeedText }
        set {
            initialSeedText = newValue
            if let activeTalk, activeTalk.draft.text != newValue {
                activeTalk.draft.text = newValue
            }
        }
    }

    public var focusTrigger: Int = 0
    public var colorSchemeOverride: ColorScheme?
    fileprivate var recordingCoordinator: ShionRecordingCoordinator?

    public init(promptText: String = "") {
        self.initialSeedText = promptText
    }

    fileprivate func applyInitialSeedIfNeeded(to talk: Talk) {
        guard !initialSeedText.isEmpty else { return }
        if talk.lines.isEmpty && talk.draft.isEmpty {
            talk.draft.text = initialSeedText
        }
        initialSeedText = ""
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
    private let onCaptureWindow: (@MainActor () async throws(TakeError) -> Taken?)?

    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.shionOpenAttachmentAction) private var openAttachmentAction
    @Environment(\.shionMakeDictation) private var makeDictation
    @Environment(\.shionRecordingCoordinator) private var environmentRecordingCoordinator
    @Environment(\.colorScheme) private var environmentColorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private struct PendingQuickRecordingDiscard: Equatable {
        let offset: Int
        let fileID: String
    }

    @State private var fallbackTalk: Talk
    @State private var showSendNotice: Bool = false
    @State private var linesContentHeight: CGFloat = 64
    @State private var dictation: Dictation?
    @State private var dismissedDictationProblem: Problem?
    @State private var dictationTargetTalk: Talk?
    @State private var pendingRecordingDiscard: PendingQuickRecordingDiscard?
    private let attachmentStage = AttachmentStage.shared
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
        onActiveTalkChanged: (@MainActor (Talk) -> Void)? = nil,
        onCaptureWindow: (@MainActor () async throws(TakeError) -> Taken?)? = nil
    ) {
        self.shion = shion
        self.state = state
        self.onSubmit = onSubmit
        self.onOpenWorkspace = onOpenWorkspace
        self.onRequestPairing = onRequestPairing
        self.onClosePanel = onClosePanel
        self.onHeightChange = onHeightChange
        self.onActiveTalkChanged = onActiveTalkChanged
        self.onCaptureWindow = onCaptureWindow

        let initialTalk: Talk
        if let shown = shion.shown(in: .quick) {
            initialTalk = shown
        } else {
            initialTalk = shion.quickTalk()
            if !state.isPanelHidden {
                shion.show(initialTalk, in: .quick)
            }
        }
        state.applyInitialSeedIfNeeded(to: initialTalk)
        state.activeTalk = initialTalk
        self._fallbackTalk = State(initialValue: initialTalk)
    }

    private var effectiveColorScheme: ColorScheme {
        state.colorSchemeOverride ?? environmentColorScheme
    }

    private var recordingCoordinator: ShionRecordingCoordinator? {
        environmentRecordingCoordinator ?? state.recordingCoordinator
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

    private func resolvedPendingRecordingDiscardIndex(in files: [Attached]) -> Int? {
        guard let pending = pendingRecordingDiscard else { return nil }
        if files.indices.contains(pending.offset),
           files[pending.offset].id == pending.fileID,
           files[pending.offset].recording != nil {
            return pending.offset
        }
        return files.firstIndex { $0.id == pending.fileID && $0.recording != nil }
    }

    internal var currentTalk: Talk {
        shion.shown(in: .quick) ?? fallbackTalk
    }

    @discardableResult
    private func ensureDictation() -> Dictation {
        if let dictation {
            return dictation
        }
        let created = makeDictation()
        dictation = created
        return created
    }

    private func isDictationTargeting(_ talk: Talk) -> Bool {
        dictationTargetTalk == nil || dictationTargetTalk === talk
    }

    private func toggleDictation(for talk: Talk) {
        guard !talk.removed else { return }
        let d = ensureDictation()
        if d.state == .off {
            dismissedDictationProblem = nil
            let targetTalk = talk
            dictationTargetTalk = targetTalk
            d.start(in: DictationSupport.preferredLocales(for: activeLanguage)) { chunk in
                guard !targetTalk.removed else { return }
                targetTalk.draft.text = DictationSupport.appendSegment(chunk, to: targetTalk.draft.text)
            }
        } else {
            d.stop()
        }
    }

    private func flushAndStopDictation() {
        guard let d = dictation, d.state != .off else { return }
        d.stop()
        if d.state == .finishing {
            d.stop()
        }
    }

    public var body: some View {
        let talk = currentTalk
        @Bindable var bindableTalk = talk
        let p = palette
        let isTargetingTalk = isDictationTargeting(talk)
        let dictState: Dictation.State = isTargetingTalk ? (dictation?.state ?? .off) : .off
        let rawPending: String = isTargetingTalk ? (dictation?.pending ?? "") : ""
        let pendingSuffix = DictationSupport.pendingSuffix(for: rawPending, after: talk.draft.text)
        let placeholder = (dictState == .listening && talk.draft.text.isEmpty && rawPending.isEmpty)
            ? tr("desk.dictate.listening_placeholder")
            : tr("quickask.placeholder")
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let borderWidth: CGFloat = colorSchemeContrast == .increased ? 1.5 : 1.0
        let seenGate = TalkSeenGate.make(
            shion: shion,
            talk: talk,
            isHostWindowFrontmostKey: isHostWindowKey && !state.isPanelHidden,
            isTailVisibleInViewport: !talk.lines.isEmpty && isTailVisibleInViewport
        )
        let isPreparing = attachmentStage.isPreparing(talk)
        let canSend = (!talk.draft.isEmpty || !rawPending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !isPreparing
        let isUnpaired: Bool = if case .unpaired = shion.link { true } else { false }
        let activeSendProblem = talk.sendProblem
        let shouldShowNotice = showSendNotice && (isUnpaired || activeSendProblem != nil)
        let activeAttachmentProblem = attachmentStage.problem(for: talk)
        let activeDictationProblem: Problem? = {
            guard isTargetingTalk,
                  let problem = dictation?.problem,
                  problem != dismissedDictationProblem else {
                return nil
            }
            return problem
        }()

        VStack(alignment: .leading, spacing: 0) {
            // P210: Zero status/context chrome above the ⌥Space input row.
            HStack(alignment: .center, spacing: 10) {
                ShionMark(size: 26)

                MacMessageInput(
                    talkID: talk.id,
                    text: $bindableTalk.draft.text,
                    placeholder: placeholder,
                    compact: true,
                    enabled: !talk.removed,
                    focus: state.focusTrigger,
                    submit: { handleSend(talk: talk) },
                    onAttachURLs: { urls in attachURLs(urls, to: talk) },
                    onAttachImageData: { pngData in attachImageData(pngData, to: talk) },
                    pendingText: pendingSuffix,
                    onEscapeIntercept: {
                        if let d = dictation, d.state != .off {
                            d.stop()
                            return true
                        }
                        return false
                    }
                )
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("shion.quick.input")

                quickAttachMenuButton(talk: talk, palette: p)

                DictationMicButton(
                    state: dictState,
                    palette: p,
                    language: activeLanguage,
                    compact: true,
                    identifier: "shion.quick.dictate"
                ) {
                    toggleDictation(for: talk)
                }
                .disabled(talk.removed)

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

                if let stopId = talk.stopTarget, !canSend, !isPreparing {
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
                            .foregroundStyle(p.onAccent.opacity(canSend ? 1.0 : 0.94))
                            .frame(width: 31, height: 31)
                            .background(p.accent.opacity(canSend ? 1.0 : 0.44), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(talk.removed || isPreparing)
                    .help(tr(isSteering ? "desk.composer.steer_help" : "desk.composer.send"))
                    .accessibilityLabel(tr(isSteering ? "desk.composer.steer" : "desk.composer.send"))
                    .accessibilityIdentifier("shion.quick.send")
                }

                if let onClosePanel {
                    Button {
                        flushAndStopDictation()
                        onClosePanel()
                    } label: {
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

            if let coordinator = recordingCoordinator, coordinator.hasVisibleBanner {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                RecordingWorkspaceBannerView(
                    coordinator: coordinator,
                    talk: talk,
                    compact: true
                )
            }

            if !talk.draft.files.isEmpty || isPreparing {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                quickDraftAttachmentStrip(talk: talk, isPreparing: isPreparing, palette: p)

                if resolvedPendingRecordingDiscardIndex(in: talk.draft.files) != nil {
                    Rectangle()
                        .fill(p.hairline)
                        .frame(height: 1)

                    quickDraftRecordingDiscardConfirmationRow(
                        talk: talk,
                        palette: p,
                        borderWidth: borderWidth
                    )
                }
            }

            if dictState == .downloading {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)

                    Text(tr("desk.dictate.downloading"))
                        .font(.system(size: 12))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    Button {
                        dictation?.stop()
                    } label: {
                        Text(tr("desk.dictate.cancel_download"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .shionDebugFrameProbe("shion.quick.dictationCancel")
                    .help(tr("desk.dictate.cancel_download"))
                    .accessibilityLabel(tr("desk.dictate.cancel_download"))
                    .accessibilityIdentifier("shion.quick.dictationCancel")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .shionDebugFrameProbe("shion.quick.dictationStatus")
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shion.quick.dictationStatus")
            }

            if let dictationProblem = activeDictationProblem {
                let dictationProblemText = dictationProblem.localizedDescription(in: activeLanguage, models: shion.models)
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)
                        .accessibilityHidden(true)

                    Text(dictationProblemText)
                        .font(.system(size: 12))
                        .foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 6)

                    Button {
                        dismissedDictationProblem = dictationProblem
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.inkMuted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .shionDebugFrameProbe("shion.quick.dictationProblemDismiss")
                    .help(tr("desk.dismiss"))
                    .accessibilityLabel(tr("desk.dismiss"))
                    .accessibilityIdentifier("shion.quick.dictationProblemDismiss")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .shionDebugFrameProbe("shion.quick.dictationProblem")
                .accessibilityElement(children: .contain)
                .accessibilityLabel(dictationProblemText)
                .accessibilityIdentifier("shion.quick.dictationProblem")
            }

            if let attachProblem = activeAttachmentProblem {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)

                    Text(attachProblem.localizedDescription(in: activeLanguage, models: shion.models))
                        .font(.system(size: 12))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    Button {
                        attachmentStage.setProblem(nil, for: talk)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.inkMuted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("desk.dismiss"))
                    .accessibilityLabel(tr("desk.dismiss"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .shionDebugFrameProbe("shion.quick.attachProblem")
                .accessibilityIdentifier("shion.quick.attachProblem")
            }

            if shouldShowNotice {
                Rectangle()
                    .fill(p.hairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Image(systemName: isUnpaired ? "link.badge.plus" : "exclamationmark.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.accent)

                    Text(
                        (activeSendProblem ?? Problem(.notPaired)).localizedDescription(in: activeLanguage, models: shion.models)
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
                            if isQuickPinnedToBottom && measured > oldHeight {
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
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            let targetTalk = talk
            return attachmentStage.acceptDroppedProviders(providers, into: targetTalk) {
                if self.currentTalk === targetTalk {
                    self.state.focusTrigger &+= 1
                }
            }
        }
        .onAppear {
            ensureDictation()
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
            flushAndStopDictation()
            dismissedDictationProblem = dictation?.problem
            dictationTargetTalk = talk
            isTailVisibleInViewport = false
            isQuickPinnedToBottom = true
            pendingRecordingDiscard = nil
        }
        .onChange(of: talk.draft.files) { _, newFiles in
            if pendingRecordingDiscard != nil,
               resolvedPendingRecordingDiscardIndex(in: newFiles) == nil {
                pendingRecordingDiscard = nil
            }
        }
        .onChange(of: talk.removed) { _, removed in
            if removed {
                flushAndStopDictation()
            }
        }
        .onChange(of: state.isPanelHidden) { _, isHidden in
            if isHidden {
                flushAndStopDictation()
            }
        }
        .onChange(of: dictation?.problem) { _, newProblem in
            if newProblem == nil {
                dismissedDictationProblem = nil
            }
        }
        .onDisappear {
            flushAndStopDictation()
            dictationTargetTalk = nil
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
        .onChange(of: recordingCoordinator?.recorder.trouble) { _, newTrouble in
            if newTrouble != nil, let coordinator = recordingCoordinator {
                Task { @MainActor in
                    await coordinator.recoverUnfinished()
                }
            }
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
        if let shown = shion.shown(in: .quick) {
            state.activeTalk = shown
            if fallbackTalk !== shown {
                fallbackTalk = shown
            }
            if shown.lines.isEmpty {
                linesContentHeight = 44
                if shown.draft.isEmpty && !(recordingCoordinator?.hasVisibleBanner ?? false) {
                    onHeightChange?(QuickAskPanelController.minimumBarHeight)
                }
            }
            onActiveTalkChanged?(shown)
            return
        }

        guard !state.isPanelHidden else { return }
        let fresh = shion.quickTalk()
        shion.show(fresh, in: .quick)
        state.activeTalk = fresh
        fallbackTalk = fresh
        if fresh.lines.isEmpty {
            linesContentHeight = 44
            showSendNotice = false
            if fresh.draft.isEmpty && !(recordingCoordinator?.hasVisibleBanner ?? false) {
                onHeightChange?(QuickAskPanelController.minimumBarHeight)
            }
        }
        onActiveTalkChanged?(fresh)
    }

    private func quickAttachMenuButton(talk: Talk, palette p: RebornPalette) -> some View {
        AttachMenu(
            id: "shion.quick.attach",
            language: activeLanguage,
            isEnabled: !talk.removed,
            choose: { presentAttachFilesPanel(for: talk) },
            capture: { captureFromMac($0, for: talk) }
        ) {
            Image(systemName: "plus")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(p.inkSecondary)
                .frame(width: 28, height: 28)
                .background(p.userBubble, in: Circle())
                .contentShape(Circle())
        }
        .fixedSize()
    }

    private func quickDraftAttachmentStrip(talk: Talk, isPreparing: Bool, palette p: RebornPalette) -> some View {
        let lang = activeLanguage
        let chipShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let thumbShape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let targetTalk = talk

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(talk.draft.files.enumerated()), id: \.offset) { offset, file in
                    let openHelp = ShionL10n.format("talk.file.open_help", file.name, language: lang)
                    let removeHelp = ShionL10n.format("desk.composer.remove_attachment", file.name, language: lang)
                    let byteText = AttachmentSupport.formatByteCount(file.size)

                    HStack(spacing: 4) {
                        Button {
                            Task { @MainActor in
                                do throws(ServerError) {
                                    _ = try await AttachmentSupport.openAttachment(
                                        file,
                                        using: shion,
                                        customHandler: openAttachmentAction
                                    )
                                } catch {
                                    attachmentStage.setProblem(error.problem, for: targetTalk)
                                }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                if let thumb = AttachmentSupport.localThumbnail(for: file, in: shion) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 24, height: 24)
                                        .clipShape(thumbShape)
                                } else {
                                    Image(systemName: AttachmentSupport.symbolName(for: file.mediaType, fileName: file.name))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.inkSecondary)
                                        .frame(width: 24, height: 24)
                                        .background(p.codeBlock, in: thumbShape)
                                }

                                VStack(alignment: .leading, spacing: 0.5) {
                                    Text(verbatim: file.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.inkPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .frame(maxWidth: 160, alignment: .leading)

                                    if !byteText.isEmpty {
                                        Text(verbatim: byteText)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(p.inkMuted)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .shionDebugFrameProbe("shion.quick.attachment.\(offset)")
                        .help(openHelp)
                        .accessibilityLabel(openHelp)
                        .accessibilityIdentifier("shion.quick.attachment.\(offset)")

                        Button {
                            guard talk.draft.files.indices.contains(offset) else { return }
                            let targetFile = talk.draft.files[offset]
                            if targetFile.recording != nil {
                                pendingRecordingDiscard = PendingQuickRecordingDiscard(
                                    offset: offset,
                                    fileID: targetFile.id
                                )
                            } else {
                                talk.draft.files.remove(at: offset)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(p.inkMuted)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(talk.removed)
                        .shionDebugFrameProbe("shion.quick.removeAttachment.\(offset)")
                        .help(removeHelp)
                        .accessibilityLabel(removeHelp)
                        .accessibilityIdentifier("shion.quick.removeAttachment.\(offset)")
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .background(p.userBubble, in: chipShape)
                    .overlay(
                        chipShape.strokeBorder(
                            resolvedPendingRecordingDiscardIndex(in: talk.draft.files) == offset
                                ? p.accent.opacity(0.65)
                                : p.hairline,
                            lineWidth: 1
                        )
                    )
                }

                if isPreparing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(tr("desk.composer.attaching"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.inkMuted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(p.userBubble, in: Capsule())
                    .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
                    .shionDebugFrameProbe("shion.quick.attaching")
                    .accessibilityIdentifier("shion.quick.attaching")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .shionDebugFrameProbe("shion.quick.attachments")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.quick.attachments")
    }

    private func quickDraftRecordingDiscardConfirmationRow(
        talk: Talk,
        palette p: RebornPalette,
        borderWidth: CGFloat
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.accent)
                .accessibilityHidden(true)

            Text(tr("desk.record.discard_confirm_prompt"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button {
                pendingRecordingDiscard = nil
            } label: {
                Text(tr("desk.record.consent_cancel"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4)
                    .background(p.paper, in: Capsule())
                    .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.quick.discardRecording.cancel")
            .accessibilityIdentifier("shion.quick.discardRecording.cancel")

            Button {
                if let index = resolvedPendingRecordingDiscardIndex(in: talk.draft.files) {
                    talk.draft.files.remove(at: index)
                }
                pendingRecordingDiscard = nil
            } label: {
                Text(tr("desk.record.discard_confirm_action"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4)
                    .background(p.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.quick.discardRecording.confirm")
            .accessibilityIdentifier("shion.quick.discardRecording.confirm")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .shionDebugFrameProbe("shion.quick.discardRecording")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.quick.discardRecording")
    }

    private func presentAttachFilesPanel(for talk: Talk) {
        let targetTalk = talk
        guard !targetTalk.removed else { return }
        AttachmentSupport.presentFilePicker { urls in
            attachURLs(urls, to: targetTalk)
        }
    }

    private func captureFromMac(_ source: ThisMac.Source, for talk: Talk) {
        let targetTalk = talk
        let lang = activeLanguage
        let windowCapturer = onCaptureWindow
        attachmentStage.capture(
            into: targetTalk,
            language: lang,
            take: {
                if source == .window, let windowCapturer {
                    return try await windowCapturer()
                } else {
                    return try await ThisMac.take(source)
                }
            },
            onSettled: {
                if self.currentTalk === targetTalk {
                    self.state.focusTrigger &+= 1
                }
            }
        )
    }

    private func attachURLs(_ urls: [URL], to talk: Talk) {
        let targetTalk = talk
        attachmentStage.attachURLs(urls, into: targetTalk) {
            if self.currentTalk === targetTalk {
                self.state.focusTrigger &+= 1
            }
        }
    }

    private func attachImageData(_ pngData: Data, to talk: Talk) {
        let targetTalk = talk
        let name = "\(tr("desk.capture.name.screenshot")).png"
        attachmentStage.attachImageData(pngData, name: name, into: targetTalk) {
            if self.currentTalk === targetTalk {
                self.state.focusTrigger &+= 1
            }
        }
    }

    private func startFreshQuickTalk() {
        flushAndStopDictation()
        let fresh = shion.newTalk(in: .quick)
        shion.show(fresh, in: .quick)
        state.activeTalk = fresh
        fallbackTalk = fresh
        dictationTargetTalk = fresh
        dismissedDictationProblem = dictation?.problem
        onActiveTalkChanged?(fresh)
        showSendNotice = false
        pendingRecordingDiscard = nil
        linesContentHeight = 44
        state.focusTrigger &+= 1
    }

    private func handleSend(talk: Talk) {
        flushAndStopDictation()
        guard !talk.removed, !talk.draft.isEmpty, !attachmentStage.isPreparing(talk) else {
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
        attachmentStage.setProblem(nil, for: talk)
        talk.send(steering: talk.stopTarget != nil)
        onSubmit?()
    }

    private func handleOpenDesk(talk: Talk) {
        flushAndStopDictation()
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
        flushAndStopDictation()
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
    private var makeDictationHandler: ShionMakeDictationHandler?
    private var recordingCoordinator: ShionRecordingCoordinator?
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
        self.state.isPanelHidden = true
    }

    public func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) {
        self.openWorkspaceHandler = handler
    }

    public func setRequestPairingHandler(_ handler: @escaping @MainActor () -> Void) {
        self.requestPairingHandler = handler
    }

    public func setMakeDictationHandler(_ handler: @escaping ShionMakeDictationHandler) {
        self.makeDictationHandler = handler
    }

    public func setRecordingCoordinator(_ coordinator: ShionRecordingCoordinator?) {
        self.recordingCoordinator = coordinator
        self.state.recordingCoordinator = coordinator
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
        let talk = shion.shown(in: .quick) ?? shion.quickTalk()
        state.applyInitialSeedIfNeeded(to: talk)
        shion.show(talk, in: .quick)
        state.activeTalk = talk
        activeTalk = talk

        let p = ensurePanel()
        if talk.draft.isEmpty && talk.lines.isEmpty && !(recordingCoordinator?.hasVisibleBanner ?? false) {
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

        p.makeKeyAndOrderFront(nil)
        isVisible = true
        state.focusTrigger &+= 1
    }

    public func withSuspendedPanelForWindowCapture<T>(
        _ operation: @MainActor () async throws -> T
    ) async rethrows -> T {
        let wasVisible = (panel?.isVisible == true)
        if wasVisible {
            isVisible = false
            panel?.orderOut(nil)
            try? await Task.sleep(for: .milliseconds(60))
        }
        let restoreIfNeeded = { @MainActor [weak self] in
            guard let self, wasVisible else { return }
            self.panel?.makeKeyAndOrderFront(nil)
            self.isVisible = true
            self.state.focusTrigger &+= 1
        }
        do {
            let result = try await operation()
            restoreIfNeeded()
            return result
        } catch {
            restoreIfNeeded()
            throw error
        }
    }

    public func receiveExternalCapture(_ taken: Taken) {
        showPanel()
        guard let talk = shion.shown(in: .quick) ?? activeTalk else { return }
        AttachmentStage.shared.attachTaken(
            taken,
            into: talk,
            language: ShionLocaleManager.shared.resolvedLanguage
        ) { [weak self] in
            if self?.shion.shown(in: .quick) === talk {
                self?.state.focusTrigger &+= 1
            }
        }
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
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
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
            },
            onCaptureWindow: { [weak self] () async throws(TakeError) -> Taken? in
                guard let self else { return try await ThisMac.take(.window) }
                let outcome: Result<Taken?, TakeError> = await self.withSuspendedPanelForWindowCapture {
                    do throws(TakeError) {
                        return .success(try await ThisMac.take(.window))
                    } catch {
                        return .failure(error)
                    }
                }
                return try outcome.get()
            }
        )
        .environment(\.shionMakeDictation, { [weak self] in
            self?.makeDictationHandler?() ?? Dictation()
        })
        .shionLocaleScope()

        let hosted = QuickAskCoordinatorHostView(state: state, content: root)
        let host = NSHostingView(rootView: hosted)
        host.sizingOptions = []
        host.frame = rect
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
        return p
    }
}

private struct QuickAskCoordinatorHostView<Content: View>: View {
    let state: QuickAskState
    let content: Content

    var body: some View {
        content
            .environment(\.shionRecordingCoordinator, state.recordingCoordinator)
    }
}
#endif
