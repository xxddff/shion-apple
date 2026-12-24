import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ShionKit
import ShionMacSystem
#if os(macOS)
import AppKit
#endif

// MARK: - Concentric Editorial Composer Card

public struct ComposerView: View {
    public let shion: Shion
    @Bindable public var talk: Talk
    public var isReplyMode: Bool
    public var focusTrigger: Int
    public var onQuickAsk: (@MainActor () -> Void)?
    public var onRequestPairing: (@MainActor () -> Void)?

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.shionOpenAttachmentAction) private var openAttachmentAction
    @Environment(\.shionMakeDictation) private var makeDictation
    @Environment(\.shionQuickAskShortcutConflict) private var shionQuickAskShortcutConflict
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private struct PendingRecordingDiscard: Equatable {
        let offset: Int
        let fileID: String
    }

    @State private var showSendProblemHint = false
    @State private var dictation: Dictation?
    @State private var dismissedProblem: Problem?
    @State private var dictationTargetTalk: Talk?
    @State private var pendingRecordingDiscard: PendingRecordingDiscard?
    private let attachmentStage = AttachmentStage.shared

    public init(
        shion: Shion,
        talk: Talk,
        isReplyMode: Bool,
        focusTrigger: Int = 1,
        onQuickAsk: (@MainActor () -> Void)? = nil,
        onRequestPairing: (@MainActor () -> Void)? = nil
    ) {
        self.shion = shion
        self.talk = talk
        self.isReplyMode = isReplyMode
        self.focusTrigger = focusTrigger
        self.onQuickAsk = onQuickAsk
        self.onRequestPairing = onRequestPairing
    }

    private var activeLanguage: ShionLanguage {
        if let languageOverride {
            return languageOverride.resolved()
        }
        if environmentLanguage != .system {
            return environmentLanguage.resolved()
        }
        return ShionLocaleManager.shared.resolvedLanguage
    }

    private var palette: RebornPalette {
        RebornPalette(colorScheme, contrast: colorSchemeContrast)
    }

    private var borderWidth: CGFloat {
        colorSchemeContrast == .increased ? 1.5 : 1.0
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: activeLanguage)
    }

    private var selectedModel: Model? {
        guard let modelId = talk.model else { return nil }
        return shion.models.first { $0.id == modelId }
    }

    private var isPreparingAttachments: Bool {
        attachmentStage.isPreparing(talk)
    }

    private var isDictationForCurrentTalk: Bool {
        dictationTargetTalk == nil || dictationTargetTalk === talk
    }

    private var activeDictationState: Dictation.State {
        guard isDictationForCurrentTalk, let dictation else { return .off }
        return dictation.state
    }

    private var activeRawPending: String {
        guard isDictationForCurrentTalk, let dictation else { return "" }
        return dictation.pending
    }

    private var pendingSuffix: String {
        DictationSupport.pendingSuffix(for: activeRawPending, after: talk.draft.text)
    }

    private var activeDictationProblem: Problem? {
        guard isDictationForCurrentTalk,
              let problem = dictation?.problem,
              problem != dismissedProblem else {
            return nil
        }
        return problem
    }

    private var canSendDraft: Bool {
        (!talk.draft.isEmpty || !activeRawPending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !isPreparingAttachments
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

    private func toggleDictation() {
        guard !talk.removed else { return }
        let d = ensureDictation()
        if d.state == .off {
            dismissedProblem = nil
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

    private var visionUnsupportedModel: Model? {
        guard !talk.removed,
              let model = selectedModel,
              !model.supportsImages,
              talk.draft.files.contains(where: { AttachmentSupport.isImageMediaType($0.mediaType) }) else {
            return nil
        }
        return model
    }

    private var inlineSendProblem: Problem? {
        guard !talk.removed, let problem = talk.sendProblem else { return nil }
        let quietWhenEmpty = problem.code == LocalProblem.modelMissing.rawValue
            || problem.code == LocalProblem.notPaired.rawValue
        if !talk.draft.isEmpty
            || !activeRawPending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !quietWhenEmpty
            || showSendProblemHint {
            return problem
        }
        return nil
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

    public var body: some View {
        let lang = activeLanguage
        let p = palette
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            if !talk.draft.files.isEmpty || isPreparingAttachments {
                draftAttachmentStrip(palette: p, language: lang)
            }

            if resolvedPendingRecordingDiscardIndex(in: talk.draft.files) != nil {
                draftRecordingDiscardConfirmationRow(palette: p)
            }

            composerInputField(palette: p)

            if let model = visionUnsupportedModel {
                visionHintRow(for: model, palette: p, language: lang)
            }

            if activeDictationState == .downloading {
                dictationDownloadingNoticeRow(palette: p)
            }

            if let problem = activeDictationProblem {
                dictationProblemNoticeRow(problem: problem, palette: p, language: lang)
            }

            if let problem = attachmentStage.problem(for: talk) {
                attachmentProblemNoticeRow(problem: problem, palette: p, language: lang)
            }

            if let problem = inlineSendProblem {
                sendProblemNoticeRow(problem: problem, palette: p, language: lang)
            }

            bottomControlRow(palette: p, language: lang)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 11)
        .frame(maxWidth: 680)
        .background(p.composerCard, in: outerShape)
        .overlay(outerShape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
        .shadow(color: p.composerShadow, radius: 14, x: 0, y: 5)
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            attachmentStage.acceptDroppedProviders(providers, into: talk)
        }
        .onAppear {
            ensureDictation()
        }
        .onChange(of: talk.id) { _, _ in
            flushAndStopDictation()
            dismissedProblem = dictation?.problem
            dictationTargetTalk = talk
            showSendProblemHint = false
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
        .onChange(of: dictation?.problem) { _, newProblem in
            if newProblem == nil {
                dismissedProblem = nil
            }
        }
        .onChange(of: talk.model) { _, _ in
            if talk.sendProblem == nil {
                showSendProblemHint = false
            }
        }
        .onDisappear {
            flushAndStopDictation()
            dictationTargetTalk = nil
        }
    }

    // MARK: - Input Editor

    @ViewBuilder
    private func composerInputField(palette p: RebornPalette) -> some View {
        let isListeningEmpty = activeDictationState == .listening
            && talk.draft.text.isEmpty
            && activeRawPending.isEmpty
        let placeholder = isListeningEmpty
            ? tr("desk.dictate.listening_placeholder")
            : (isReplyMode ? tr("desk.composer.reply_placeholder") : tr("desk.composer.placeholder"))

        #if os(macOS)
        MacMessageInput(
            talkID: talk.id,
            text: $talk.draft.text,
            placeholder: placeholder,
            compact: false,
            enabled: !talk.removed,
            focus: focusTrigger,
            submit: { handlePrimarySubmit() },
            onAttachURLs: { urls in attachURLs(urls) },
            onAttachImageData: { pngData in attachImageData(pngData) },
            pendingText: pendingSuffix,
            onEscapeIntercept: {
                if let d = dictation, d.state != .off {
                    d.stop()
                    return true
                }
                return false
            }
        )
        .frame(maxWidth: .infinity, minHeight: isReplyMode ? 36 : 42)
        .accessibilityIdentifier("shion.desk.composer.input")
        #else
        TextField(placeholder, text: $talk.draft.text, axis: .vertical)
            .lineLimit(2...6)
            .font(.system(size: 15))
            .foregroundStyle(p.inkPrimary)
            .textFieldStyle(.plain)
            .disabled(talk.removed)
            .onSubmit { handlePrimarySubmit() }
            .accessibilityIdentifier("shion.desk.composer.input")
        #endif
    }

    // MARK: - Draft Attachment Strip, Vision Hint & Attachment Problem Row

    private func draftAttachmentStrip(
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(talk.draft.files.enumerated()), id: \.offset) { offset, file in
                    draftAttachmentChip(
                        file: file,
                        offset: offset,
                        palette: p,
                        language: lang
                    )
                }

                if isPreparingAttachments {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(tr("desk.composer.attaching"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.inkMuted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(p.userBubble, in: Capsule())
                    .overlay(Capsule().strokeBorder(p.hairline, lineWidth: 1))
                    .shionDebugFrameProbe("shion.desk.composer.attaching")
                    .accessibilityIdentifier("shion.desk.composer.attaching")
                }
            }
            .padding(.vertical, 1)
        }
        .shionDebugFrameProbe("shion.desk.composer.attachments")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.desk.composer.attachments")
    }

    private func draftAttachmentChip(
        file: Attached,
        offset: Int,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let chipShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let openHelp = ShionL10n.format("talk.file.open_help", file.name, language: lang)
        let removeHelp = ShionL10n.format("desk.composer.remove_attachment", file.name, language: lang)
        let byteText = AttachmentSupport.formatByteCount(file.size)

        let targetTalk = talk
        return HStack(spacing: 4) {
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
                HStack(spacing: 8) {
                    draftAttachmentThumbnail(for: file, palette: p)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: file.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 180, alignment: .leading)

                        if !byteText.isEmpty {
                            Text(verbatim: byteText)
                                .font(.system(size: 11))
                                .foregroundStyle(p.inkMuted)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.desk.composer.attachment.\(offset)")
            .help(openHelp)
            .accessibilityLabel(openHelp)
            .accessibilityIdentifier("shion.desk.composer.attachment.\(offset)")

            Button {
                guard talk.draft.files.indices.contains(offset) else { return }
                let targetFile = talk.draft.files[offset]
                if targetFile.recording != nil {
                    pendingRecordingDiscard = PendingRecordingDiscard(
                        offset: offset,
                        fileID: targetFile.id
                    )
                } else {
                    talk.draft.files.remove(at: offset)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(talk.removed)
            .shionDebugFrameProbe("shion.desk.composer.removeAttachment.\(offset)")
            .help(removeHelp)
            .accessibilityLabel(removeHelp)
            .accessibilityIdentifier("shion.desk.composer.removeAttachment.\(offset)")
        }
        .padding(.leading, 6)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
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

    private func draftRecordingDiscardConfirmationRow(palette p: RebornPalette) -> some View {
        let rowShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .accessibilityHidden(true)

                Text(tr("desk.record.discard_confirm_prompt"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(p.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                draftRecordingDiscardConfirmButtons(palette: p)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .accessibilityHidden(true)

                    Text(tr("desk.record.discard_confirm_prompt"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    draftRecordingDiscardConfirmButtons(palette: p)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(p.userBubble, in: rowShape)
        .overlay(rowShape.strokeBorder(p.hairline, lineWidth: borderWidth))
        .shionDebugFrameProbe("shion.desk.composer.discardRecording")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.desk.composer.discardRecording")
    }

    private func draftRecordingDiscardConfirmButtons(palette p: RebornPalette) -> some View {
        HStack(spacing: 7) {
            Button {
                pendingRecordingDiscard = nil
            } label: {
                Text(tr("desk.record.consent_cancel"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(p.paper, in: Capsule())
                    .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.desk.composer.discardRecording.cancel")
            .accessibilityIdentifier("shion.desk.composer.discardRecording.cancel")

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
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(p.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.desk.composer.discardRecording.confirm")
            .accessibilityIdentifier("shion.desk.composer.discardRecording.confirm")
        }
    }

    @ViewBuilder
    private func draftAttachmentThumbnail(for file: Attached, palette p: RebornPalette) -> some View {
        let thumbShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        #if os(macOS)
        if let thumb = AttachmentSupport.localThumbnail(for: file, in: shion) {
            Image(nsImage: thumb)
                .resizable()
                .scaledToFill()
                .frame(width: 28, height: 28)
                .clipShape(thumbShape)
        } else {
            Image(systemName: AttachmentSupport.symbolName(for: file.mediaType, fileName: file.name))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.inkSecondary)
                .frame(width: 28, height: 28)
                .background(p.codeBlock, in: thumbShape)
        }
        #else
        Image(systemName: AttachmentSupport.symbolName(for: file.mediaType, fileName: file.name))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(p.inkSecondary)
            .frame(width: 28, height: 28)
            .background(p.codeBlock, in: thumbShape)
        #endif
    }

    private func visionHintRow(
        for model: Model,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "photo")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .accessibilityHidden(true)

            Text(ShionL10n.format("desk.composer.model_no_vision", model.name, language: lang))
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(p.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .shionDebugFrameProbe("shion.desk.composer.visionHint")
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shion.desk.composer.visionHint")
    }

    private func dictationDownloadingNoticeRow(palette p: RebornPalette) -> some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)

            Text(tr("desk.dictate.downloading"))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button {
                dictation?.stop()
            } label: {
                Text(tr("desk.dictate.cancel_download"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.desk.composer.dictationCancel")
            .help(tr("desk.dictate.cancel_download"))
            .accessibilityLabel(tr("desk.dictate.cancel_download"))
            .accessibilityIdentifier("shion.desk.composer.dictationCancel")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(p.userBubble, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(p.hairline, lineWidth: 1)
        )
        .shionDebugFrameProbe("shion.desk.composer.dictationStatus")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.desk.composer.dictationStatus")
    }

    private func dictationProblemNoticeRow(
        problem: Problem,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let message = problem.localizedDescription(in: lang, models: shion.models)
        return HStack(spacing: 9) {
            Circle()
                .fill(p.accent)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button {
                dismissedProblem = problem
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.desk.composer.dictationProblemDismiss")
            .help(tr("desk.dismiss"))
            .accessibilityLabel(tr("desk.dismiss"))
            .accessibilityIdentifier("shion.desk.composer.dictationProblemDismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(p.userBubble, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(p.hairline, lineWidth: 1)
        )
        .shionDebugFrameProbe("shion.desk.composer.dictationProblem")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message)
        .accessibilityIdentifier("shion.desk.composer.dictationProblem")
    }

    private func attachmentProblemNoticeRow(
        problem: Problem,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        HStack(spacing: 9) {
            Circle()
                .fill(p.accent)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)

            Text(problem.localizedDescription(in: lang, models: shion.models))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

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
            .accessibilityIdentifier("shion.desk.composer.dismissAttachProblem")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(p.userBubble, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(p.hairline, lineWidth: 1)
        )
        .shionDebugFrameProbe("shion.desk.composer.attachProblem")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.desk.composer.attachProblem")
    }

    // MARK: - Inline Send-Problem Notice

    private func sendProblemNoticeRow(
        problem: Problem,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let isUnpaired: Bool = {
            if case .unpaired = shion.link { return true }
            return false
        }()

        return HStack(spacing: 9) {
            Circle()
                .fill(p.accent)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)

            Text(problem.localizedDescription(in: lang, models: shion.models))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            if isUnpaired, let onRequestPairing {
                Button(action: onRequestPairing) {
                    Text(tr("desk.open_pairing"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(p.userBubble, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(p.hairline, lineWidth: 1)
        )
        .shionDebugFrameProbe("shion.desk.composer.problem")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.desk.composer.problem")
    }

    // MARK: - Bottom Control Row (Adaptive Across Wide & 780x540 Narrow Windows)

    private func bottomControlRow(palette p: RebornPalette, language lang: ShionLanguage) -> some View {
        ViewThatFits(in: .horizontal) {
            bottomControlRowContent(
                palette: p,
                language: lang,
                showQuickAskHint: true,
                compactMemoryIcon: false,
                compressibleModelPill: false
            )
            bottomControlRowContent(
                palette: p,
                language: lang,
                showQuickAskHint: false,
                compactMemoryIcon: false,
                compressibleModelPill: false
            )
            bottomControlRowContent(
                palette: p,
                language: lang,
                showQuickAskHint: false,
                compactMemoryIcon: true,
                compressibleModelPill: true
            )
        }
    }

    private func bottomControlRowContent(
        palette p: RebornPalette,
        language lang: ShionLanguage,
        showQuickAskHint: Bool,
        compactMemoryIcon: Bool,
        compressibleModelPill: Bool
    ) -> some View {
        HStack(spacing: compactMemoryIcon ? 6 : 8) {
            attachAndCaptureMenuPill(palette: p, language: lang)

            withoutMemoryTogglePill(palette: p, iconOnly: compactMemoryIcon)

            if shionQuickAskShortcutConflict, let openSettings = onRequestPairing ?? onQuickAsk {
                // 窄窗放不下字，也留着图标：没有它，用户不知道快捷键为什么没反应。
                Button(action: openSettings) {
                    HStack(spacing: 4.5) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                        if showQuickAskHint {
                            Text(tr("quickask.shortcut_conflict_hint"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(p.accent)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, showQuickAskHint ? 5 : 6)
                    .background(p.accent.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(p.accent.opacity(0.55), lineWidth: borderWidth))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .shionDebugFrameProbe("shion.desk.composer.quickAskConflictHint")
                .help(showQuickAskHint ? tr("mac.settings.hotkey_already_claimed") : tr("quickask.shortcut_conflict_hint"))
                .accessibilityLabel(tr("quickask.shortcut_conflict_hint"))
                .accessibilityIdentifier("shion.desk.composer.quickAskConflictHint")
            } else if showQuickAskHint, let onQuickAsk {
                Button(action: onQuickAsk) {
                    Text(tr("quickask.shortcut_hint"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background(p.paper, in: Capsule())
                        .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .shionDebugFrameProbe("shion.desk.composer.quickAskHint")
                .accessibilityIdentifier("shion.desk.composer.quickAskHint")
            }

            Spacer(minLength: compactMemoryIcon ? 6 : 8)

            if let model = selectedModel, !model.efforts.isEmpty {
                effortPickerPill(for: model, palette: p, language: lang)
            }

            modelPickerPill(
                palette: p,
                language: lang,
                allowCompression: compressibleModelPill
            )

            DictationMicButton(
                state: activeDictationState,
                palette: p,
                language: lang,
                compact: false,
                identifier: "shion.desk.composer.dictate"
            ) {
                toggleDictation()
            }
            .disabled(talk.removed)

            actionControls(palette: p)
        }
    }

    // MARK: - Attach & ThisMac Context Capture Menu Pill

    @ViewBuilder
    private func attachAndCaptureMenuPill(
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        #if os(macOS)
        AttachMenu(
            id: "shion.desk.composer.attach",
            language: lang,
            isEnabled: !talk.removed,
            choose: presentAttachFilesPanel,
            capture: captureFromMac
        ) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(p.paper, in: Capsule())
                .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
                .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        #endif
    }

    #if os(macOS)
    private func presentAttachFilesPanel() {
        let targetTalk = talk
        guard !targetTalk.removed else { return }
        AttachmentSupport.presentFilePicker { urls in
            attachmentStage.attachURLs(urls, into: targetTalk)
        }
    }

    private func captureFromMac(_ source: ThisMac.Source) {
        let targetTalk = talk
        let lang = activeLanguage
        attachmentStage.capture(into: targetTalk, language: lang) {
            try await ThisMac.take(source)
        }
    }
    #endif

    private func attachURLs(_ urls: [URL]) {
        attachmentStage.attachURLs(urls, into: talk)
    }

    private func attachImageData(_ pngData: Data) {
        let name = "\(tr("desk.capture.name.screenshot")).png"
        attachmentStage.attachImageData(pngData, name: name, into: talk)
    }

    // MARK: - Per-Turn Without-Memory Toggle Pill

    private func withoutMemoryTogglePill(palette p: RebornPalette, iconOnly: Bool = false) -> some View {
        let isActive = talk.draft.withoutMemory
        let fill = isActive ? p.accent.opacity(0.14) : p.paper
        let stroke = isActive ? p.accent : p.hairline
        let fg = isActive ? p.accent : p.inkSecondary

        return Button {
            guard !talk.removed else { return }
            talk.draft.withoutMemory.toggle()
        } label: {
            if iconOnly {
                HStack(spacing: 4) {
                    Image(systemName: isActive ? "eye.slash.fill" : "eye.slash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(fg)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(fill, in: Capsule())
                .overlay(Capsule().strokeBorder(stroke, lineWidth: borderWidth))
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isActive ? p.accent : p.inkMuted.opacity(0.55))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text(tr("desk.composer.without_memory"))
                        .font(.system(size: 12.0, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(fg)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(fill, in: Capsule())
                .overlay(Capsule().strokeBorder(stroke, lineWidth: borderWidth))
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(talk.removed)
        .help(tr("desk.composer.without_memory_help"))
        .accessibilityLabel(tr("desk.composer.without_memory"))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("shion.desk.composer.withoutMemory")
    }

    // MARK: - AppKit-Safe Thinking Effort Picker Pill

    private func effortPickerPill(
        for model: Model,
        palette p: RebornPalette,
        language lang: ShionLanguage
    ) -> some View {
        let currentEffort = talk.effort
        let pillTitle = ShionL10n.effortDisplayName(currentEffort, in: lang)
        let defaultTitle = tr("talk.effort.default")
        let levels = model.efforts

        return ShionPopupMenuTrigger(
            id: "shion.desk.composer.effort",
            accessibilityLabel: "\(tr("desk.composer.effort_picker")): \(pillTitle)",
            accessibilityValue: pillTitle,
            help: tr("desk.composer.effort_picker"),
            isEnabled: !talk.removed,
            buildItems: {
                var items: [ShionPopupMenuItem] = [
                    .action(
                        title: defaultTitle,
                        isSelected: currentEffort == nil,
                        handler: { talk.effort = nil }
                    ),
                    .separator
                ]
                for level in levels {
                    let levelTitle = ShionL10n.effortDisplayName(level, in: lang)
                    items.append(
                        .action(
                            title: levelTitle,
                            isSelected: currentEffort == level,
                            handler: { talk.effort = level }
                        )
                    )
                }
                return items
            }
        ) {
            HStack(spacing: 5) {
                Text(pillTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(p.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
            .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - AppKit-Safe Model Picker Pill (Explicit Account Identity, Never "Auto")

    @ViewBuilder
    private func modelPickerPill(
        palette p: RebornPalette,
        language lang: ShionLanguage,
        allowCompression: Bool = false
    ) -> some View {
        if shion.models.isEmpty {
            let isNoModelsProblem = (talk.sendProblem?.code == LocalProblem.noModels.rawValue)
            let staticTitle = isNoModelsProblem
                ? tr("desk.composer.model_none")
                : (talk.model ?? (
                    shion.link == .online
                        ? tr("desk.composer.model_catalog_pending")
                        : tr("desk.composer.model_unpaired")
                ))
            let hasExplicitModel = (talk.model != nil)

            HStack(spacing: 5) {
                Text(staticTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isNoModelsProblem ? p.accent : (hasExplicitModel ? p.inkSecondary : p.inkMuted))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isNoModelsProblem ? p.accent : p.inkMuted.opacity(hasExplicitModel ? 1.0 : 0.7))
            }
            .fixedSize(horizontal: !allowCompression, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(p.paper.opacity((hasExplicitModel || isNoModelsProblem) ? 1.0 : 0.74), in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isNoModelsProblem ? p.accent.opacity(0.65) : p.hairline,
                    lineWidth: borderWidth
                )
            )
            .shionDebugFrameProbe("shion.desk.composer.model")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(tr("desk.composer.model_picker")): \(staticTitle)")
            .accessibilityIdentifier("shion.desk.composer.model")
        } else {
            let currentId = talk.model
            let displayTitle = activeModelDisplayTitle(currentId: currentId, language: lang)
            let isModelProblem = (currentId != nil) && (selectedModel?.available != true)

            ShionPopupMenuTrigger(
                id: "shion.desk.composer.model",
                accessibilityLabel: "\(tr("desk.composer.model_picker")): \(displayTitle)",
                accessibilityValue: displayTitle,
                help: tr("desk.composer.model_picker"),
                isEnabled: !talk.removed,
                buildItems: {
                    shion.models.map { model in
                        .action(
                            title: modelMenuItemLabel(for: model, language: lang),
                            isSelected: currentId == model.id,
                            isEnabled: model.available,
                            handler: { selectModel(model) }
                        )
                    }
                }
            ) {
                HStack(spacing: 5) {
                    Text(displayTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isModelProblem ? p.accent : (currentId == nil ? p.inkMuted : p.inkSecondary))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isModelProblem ? p.accent : p.inkMuted)
                }
                .frame(minWidth: allowCompression ? 64 : nil)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(p.paper, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        isModelProblem ? p.accent.opacity(0.65) : p.hairline,
                        lineWidth: borderWidth
                    )
                )
                .contentShape(Capsule())
            }
            .fixedSize(horizontal: !allowCompression, vertical: false)
        }
    }

    private func activeModelDisplayTitle(currentId: String?, language lang: ShionLanguage) -> String {
        guard let currentId else {
            return ShionL10n.string("desk.composer.model_picker", language: lang)
        }
        guard let found = shion.models.first(where: { $0.id == currentId }) else {
            return currentId
        }
        let trimmedAccount = found.account.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedAccount.isEmpty {
            return found.name
        }
        return ShionL10n.format(
            "desk.composer.model_account_format",
            found.name,
            trimmedAccount,
            language: lang
        )
    }

    private func modelMenuItemLabel(for model: Model, language lang: ShionLanguage) -> String {
        let trimmedAccount = model.account.trimmingCharacters(in: .whitespacesAndNewlines)
        var label = trimmedAccount.isEmpty
            ? "\(model.name) — \(model.provider)"
            : "\(model.name) — \(model.provider) · \(trimmedAccount)"
        if !model.available {
            let reason = model.problem?.localizedDescription(in: lang, models: shion.models)
                ?? ShionL10n.string("desk.composer.model_unavailable_tag", language: lang)
            label += " (\(reason))"
        }
        return label
    }

    private func selectModel(_ model: Model) {
        guard model.available else { return }
        talk.draft.model = model.id
        if let eff = talk.draft.effort, !eff.isEmpty, !model.efforts.contains(eff) {
            talk.effort = nil
        }
        if talk.sendProblem == nil {
            showSendProblemHint = false
        }
    }

    // MARK: - Send / Steer / Queue / Stop Controls

    @ViewBuilder
    private func actionControls(palette p: RebornPalette) -> some View {
        let canSend = canSendDraft

        if let stopId = talk.stopTarget {
            HStack(spacing: 6) {
                if canSend && talk.sendProblem == nil {
                    steerAndQueueSplitControl(palette: p)
                }

                stopCircleButton(stopId: stopId, palette: p)
            }
        } else {
            sendCircleButton(canSend: canSend, palette: p)
        }
    }

    private func submitDuringActiveTurn(steering: Bool) {
        flushAndStopDictation()
        guard !talk.removed, canSendDraft else { return }
        showSendProblemHint = false
        attachmentStage.setProblem(nil, for: talk)
        talk.send(steering: steering)
    }

    private func steerAndQueueSplitControl(palette p: RebornPalette) -> some View {
        HStack(spacing: 0) {
            Button {
                submitDuringActiveTurn(steering: true)
            } label: {
                Text(tr("desk.composer.steer"))
                    .font(.system(size: 12.0, weight: .semibold))
                    .foregroundStyle(p.onAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 11)
                    .padding(.trailing, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .shionDebugFrameProbe("shion.desk.composer.steer")
            .help(tr("desk.composer.steer_help"))
            .accessibilityLabel(tr("desk.composer.steer"))
            .accessibilityIdentifier("shion.desk.composer.steer")
            .contextMenu {
                Button(tr("desk.composer.steer")) {
                    submitDuringActiveTurn(steering: true)
                }
                Button(tr("desk.composer.queue_followup")) {
                    submitDuringActiveTurn(steering: false)
                }
            }

            Rectangle()
                .fill(p.onAccent.opacity(0.24))
                .frame(width: 1, height: 16)

            ShionPopupMenuTrigger(
                id: "shion.desk.composer.steerMenu",
                accessibilityLabel: tr("desk.composer.queue_followup"),
                accessibilityValue: tr("desk.composer.queue_followup"),
                help: tr("desk.composer.queue_followup"),
                isEnabled: !talk.removed && canSendDraft,
                buildItems: {
                    [
                        .action(
                            title: tr("desk.composer.steer"),
                            isEnabled: canSendDraft,
                            handler: {
                                submitDuringActiveTurn(steering: true)
                            }
                        ),
                        .action(
                            title: tr("desk.composer.queue_followup"),
                            isEnabled: canSendDraft,
                            handler: {
                                submitDuringActiveTurn(steering: false)
                            }
                        )
                    ]
                }
            ) {
                Text(verbatim: "▾")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(p.onAccent)
                    .padding(.leading, 6)
                    .padding(.trailing, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .background(p.accent, in: Capsule())
        .disabled(talk.removed || !canSendDraft)
    }

    private func stopCircleButton(stopId: Line.ID, palette p: RebornPalette) -> some View {
        Button {
            talk.stop(stopId)
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(p.accent)
                .frame(width: 32, height: 32)
                .background(p.accent.opacity(0.15), in: Circle())
                .overlay(Circle().strokeBorder(p.accent.opacity(0.45), lineWidth: borderWidth))
        }
        .buttonStyle(.plain)
        .disabled(talk.removed)
        .shionDebugFrameProbe("shion.desk.composer.stop")
        .help(tr("desk.composer.stop"))
        .accessibilityLabel(tr("desk.composer.stop"))
        .accessibilityIdentifier("shion.desk.composer.stop")
    }

    private func sendCircleButton(canSend: Bool, palette p: RebornPalette) -> some View {
        let isActive = canSend && !talk.removed

        return Button(action: handlePrimarySubmit) {
            Image(systemName: "arrow.up")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.onAccent.opacity(isActive ? 1.0 : 0.92))
                .frame(width: 32, height: 32)
                .background(
                    p.accent.opacity(isActive ? 1.0 : 0.44),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .disabled(talk.removed || isPreparingAttachments)
        .shionDebugFrameProbe("shion.desk.composer.send")
        .help(tr("desk.composer.send"))
        .accessibilityLabel(tr("desk.composer.send"))
        .accessibilityIdentifier("shion.desk.composer.send")
    }

    // MARK: - Primary Submit Handling

    private func handlePrimarySubmit() {
        flushAndStopDictation()
        guard !talk.removed, canSendDraft else { return }
        if case .unpaired = shion.link {
            showSendProblemHint = true
            onRequestPairing?()
            return
        }
        if talk.sendProblem != nil {
            showSendProblemHint = true
            return
        }
        showSendProblemHint = false
        attachmentStage.setProblem(nil, for: talk)
        if talk.stopTarget != nil {
            talk.send(steering: true)
        } else {
            talk.send(steering: false)
        }
    }
}
