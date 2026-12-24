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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var showSendProblemHint = false
    @State private var attachmentProblem: Problem? = nil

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

    private var canSendDraft: Bool {
        !talk.draft.isEmpty && talk.attaching == 0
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
            || !quietWhenEmpty
            || showSendProblemHint {
            return problem
        }
        return nil
    }

    public var body: some View {
        let lang = activeLanguage
        let p = palette
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            if !talk.draft.files.isEmpty || talk.attaching > 0 {
                draftAttachmentStrip(palette: p, language: lang)
            }

            composerInputField(palette: p)

            if let model = visionUnsupportedModel {
                visionHintRow(for: model, palette: p, language: lang)
            }

            if let problem = attachmentProblem {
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
            guard !talk.removed else { return false }
            return AttachmentSupport.extractDroppedFileURLs(from: providers) { urls in
                attachURLs(urls)
            }
        }
        .onChange(of: talk.id) { _, _ in
            showSendProblemHint = false
            attachmentProblem = nil
        }
        .onChange(of: talk.model) { _, _ in
            if talk.sendProblem == nil {
                showSendProblemHint = false
            }
        }
    }

    // MARK: - Input Editor

    @ViewBuilder
    private func composerInputField(palette p: RebornPalette) -> some View {
        let placeholder = isReplyMode
            ? tr("desk.composer.reply_placeholder")
            : tr("desk.composer.placeholder")

        #if os(macOS)
        MacMessageInput(
            text: $talk.draft.text,
            placeholder: placeholder,
            compact: false,
            enabled: !talk.removed,
            focus: focusTrigger,
            submit: { handlePrimarySubmit() },
            onAttachURLs: { urls in attachURLs(urls) },
            onAttachImageData: { pngData in attachImageData(pngData) }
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

                if talk.attaching > 0 {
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
                        attachmentProblem = error.problem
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
                if talk.draft.files.indices.contains(offset) {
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
        .overlay(chipShape.strokeBorder(p.hairline, lineWidth: 1))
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
                attachmentProblem = nil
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

            if showQuickAskHint, let onQuickAsk {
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
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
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
        let pageLabel = ThisMac.browser.map {
            ShionL10n.format("desk.capture.page_in", $0, language: lang)
        } ?? tr("desk.capture.page")
        let clipKind = ThisMac.clipboard
        let clipLabel: String = switch clipKind {
        case .files: tr("desk.capture.clipboard_files")
        case .image: tr("desk.capture.clipboard_image")
        case .text: tr("desk.capture.clipboard_text")
        case nil: tr("desk.capture.clipboard")
        }

        Menu {
            Button {
                presentAttachFilesPanel()
            } label: {
                Label(tr("desk.composer.attach_files"), systemImage: "doc.badge.plus")
            }

            Divider()

            Button {
                captureFromMac(.window)
            } label: {
                Label(tr("desk.capture.window"), systemImage: "macwindow")
            }

            Button {
                captureFromMac(.page)
            } label: {
                Label(pageLabel, systemImage: "globe")
            }

            Button {
                captureFromMac(.clipboard)
            } label: {
                Label(clipLabel, systemImage: "doc.on.clipboard")
            }
            .disabled(clipKind == nil)

            Divider()

            Text(tr("desk.capture.region_hint"))
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.inkSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .disabled(talk.removed)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(p.paper, in: Capsule())
        .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
        .shionDebugFrameProbe("shion.desk.composer.attach")
        .help(tr("desk.composer.attach"))
        .accessibilityLabel(tr("desk.composer.attach"))
        .accessibilityIdentifier("shion.desk.composer.attach")
        #endif
    }

    #if os(macOS)
    private func presentAttachFilesPanel() {
        guard !talk.removed else { return }
        AttachmentSupport.presentFilePicker { urls in
            attachURLs(urls)
        }
    }

    private func captureFromMac(_ source: ThisMac.Source) {
        guard !talk.removed else { return }
        attachmentProblem = nil
        let targetTalk = talk
        let lang = activeLanguage
        Task { @MainActor in
            do throws(TakeError) {
                guard let taken = try await ThisMac.take(source) else { return }
                if let problem = await AttachmentSupport.attachTaken(taken, to: targetTalk, language: lang) {
                    attachmentProblem = problem
                }
            } catch {
                attachmentProblem = error.problem
            }
        }
    }
    #endif

    private func attachURLs(_ urls: [URL]) {
        guard !talk.removed, !urls.isEmpty else { return }
        attachmentProblem = nil
        let targetTalk = talk
        Task { @MainActor in
            var firstProblem: Problem?
            for url in urls {
                if let problem = await targetTalk.attach(url), firstProblem == nil {
                    firstProblem = problem
                }
            }
            if let firstProblem {
                attachmentProblem = firstProblem
            }
        }
    }

    private func attachImageData(_ pngData: Data) {
        guard !talk.removed, !pngData.isEmpty else { return }
        attachmentProblem = nil
        let targetTalk = talk
        let name = "\(tr("desk.capture.name.screenshot")).png"
        Task { @MainActor in
            if let problem = await targetTalk.attach(pngData, name: name, mediaType: "image/png") {
                attachmentProblem = problem
            }
        }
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

        return Menu {
            Toggle(
                isOn: Binding(
                    get: { currentEffort == nil },
                    set: { _ in talk.effort = nil }
                )
            ) {
                Text(tr("talk.effort.default"))
            }

            Divider()

            ForEach(model.efforts, id: \.self) { level in
                Toggle(
                    isOn: Binding(
                        get: { currentEffort == level },
                        set: { _ in talk.effort = level }
                    )
                ) {
                    Text(ShionL10n.effortDisplayName(level, in: lang))
                }
            }
        } label: {
            Text(pillTitle)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.inkSecondary)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .disabled(talk.removed)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, 10)
        .padding(.trailing, 22)
        .padding(.vertical, 5.5)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(p.inkMuted)
                .padding(.trailing, 8.5)
                .allowsHitTesting(false)
        }
        .background(p.paper, in: Capsule())
        .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
        .help(tr("desk.composer.effort_picker"))
        .accessibilityLabel("\(tr("desk.composer.effort_picker")): \(pillTitle)")
        .accessibilityIdentifier("shion.desk.composer.effort")
    }

    // MARK: - AppKit-Safe Model Picker Pill (Explicit Account Identity, Never "Auto")

    @ViewBuilder
    private func modelPickerPill(
        palette p: RebornPalette,
        language lang: ShionLanguage,
        allowCompression: Bool = false
    ) -> some View {
        if shion.models.isEmpty {
            let staticTitle = talk.model ?? (
                shion.link == .online
                    ? tr("desk.composer.model_catalog_pending")
                    : tr("desk.composer.model_unpaired")
            )
            let hasExplicitModel = (talk.model != nil)

            HStack(spacing: 5) {
                Text(staticTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(hasExplicitModel ? p.inkSecondary : p.inkMuted)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(p.inkMuted.opacity(hasExplicitModel ? 1.0 : 0.7))
            }
            .fixedSize(horizontal: !allowCompression, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(p.paper.opacity(hasExplicitModel ? 1.0 : 0.74), in: Capsule())
            .overlay(Capsule().strokeBorder(p.hairline, lineWidth: borderWidth))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(tr("desk.composer.model_picker")): \(staticTitle)")
            .accessibilityIdentifier("shion.desk.composer.model")
        } else {
            let currentId = talk.model
            let displayTitle = activeModelDisplayTitle(currentId: currentId, language: lang)
            let isModelProblem = (currentId != nil) && (selectedModel?.available != true)

            Menu {
                ForEach(shion.models, id: \.id) { model in
                    Toggle(
                        isOn: Binding(
                            get: { currentId == model.id },
                            set: { _ in selectModel(model) }
                        )
                    ) {
                        Text(verbatim: modelMenuItemLabel(for: model, language: lang))
                    }
                    .disabled(!model.available)
                }
            } label: {
                Text(displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isModelProblem ? p.accent : (currentId == nil ? p.inkMuted : p.inkSecondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .disabled(talk.removed)
            .fixedSize(horizontal: !allowCompression, vertical: false)
            .frame(minWidth: allowCompression ? 84 : nil)
            .padding(.leading, 10)
            .padding(.trailing, 22)
            .padding(.vertical, 5.5)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isModelProblem ? p.accent : p.inkMuted)
                    .padding(.trailing, 8.5)
                    .allowsHitTesting(false)
            }
            .background(p.paper, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isModelProblem ? p.accent.opacity(0.65) : p.hairline,
                    lineWidth: borderWidth
                )
            )
            .help(tr("desk.composer.model_picker"))
            .accessibilityLabel("\(tr("desk.composer.model_picker")): \(displayTitle)")
            .accessibilityIdentifier("shion.desk.composer.model")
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

    private func steerAndQueueSplitControl(palette p: RebornPalette) -> some View {
        HStack(spacing: 0) {
            Button {
                guard canSendDraft else { return }
                showSendProblemHint = false
                attachmentProblem = nil
                talk.send(steering: true)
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
            .help(tr("desk.composer.steer_help"))
            .accessibilityLabel(tr("desk.composer.steer"))
            .accessibilityIdentifier("shion.desk.composer.steer")
            .contextMenu {
                Button(tr("desk.composer.steer")) {
                    guard canSendDraft else { return }
                    showSendProblemHint = false
                    attachmentProblem = nil
                    talk.send(steering: true)
                }
                Button(tr("desk.composer.queue_followup")) {
                    guard canSendDraft else { return }
                    showSendProblemHint = false
                    attachmentProblem = nil
                    talk.send(steering: false)
                }
            }

            Rectangle()
                .fill(p.onAccent.opacity(0.24))
                .frame(width: 1, height: 16)

            Menu {
                Button(tr("desk.composer.steer")) {
                    guard canSendDraft else { return }
                    showSendProblemHint = false
                    attachmentProblem = nil
                    talk.send(steering: true)
                }
                Button(tr("desk.composer.queue_followup")) {
                    guard canSendDraft else { return }
                    showSendProblemHint = false
                    attachmentProblem = nil
                    talk.send(steering: false)
                }
            } label: {
                Text(verbatim: "▾")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(p.onAccent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 30)
            .help(tr("desk.composer.queue_followup"))
            .accessibilityLabel(tr("desk.composer.queue_followup"))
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
        .disabled(talk.removed || talk.attaching > 0)
        .help(tr("desk.composer.send"))
        .accessibilityLabel(tr("desk.composer.send"))
        .accessibilityIdentifier("shion.desk.composer.send")
    }

    // MARK: - Primary Submit Handling

    private func handlePrimarySubmit() {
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
        attachmentProblem = nil
        if talk.stopTarget != nil {
            talk.send(steering: true)
        } else {
            talk.send(steering: false)
        }
    }
}
