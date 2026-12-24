import Foundation
import SwiftUI
import ShionKit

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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var showSendProblemHint = false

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
            composerInputField(palette: p)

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
        .onChange(of: talk.id) { _, _ in
            showSendProblemHint = false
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
            submit: { handlePrimarySubmit() }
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
        let hasText = !talk.draft.isEmpty

        if let stopId = talk.stopTarget {
            HStack(spacing: 6) {
                if hasText && talk.sendProblem == nil {
                    steerAndQueueSplitControl(palette: p)
                }

                stopCircleButton(stopId: stopId, palette: p)
            }
        } else {
            sendCircleButton(hasText: hasText, palette: p)
        }
    }

    private func steerAndQueueSplitControl(palette p: RebornPalette) -> some View {
        HStack(spacing: 0) {
            Button {
                showSendProblemHint = false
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
                    showSendProblemHint = false
                    talk.send(steering: true)
                }
                Button(tr("desk.composer.queue_followup")) {
                    showSendProblemHint = false
                    talk.send(steering: false)
                }
            }

            Rectangle()
                .fill(p.onAccent.opacity(0.24))
                .frame(width: 1, height: 16)

            Menu {
                Button(tr("desk.composer.steer")) {
                    showSendProblemHint = false
                    talk.send(steering: true)
                }
                Button(tr("desk.composer.queue_followup")) {
                    showSendProblemHint = false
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
        .disabled(talk.removed)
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

    private func sendCircleButton(hasText: Bool, palette p: RebornPalette) -> some View {
        let isActive = hasText && !talk.removed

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
        .disabled(talk.removed)
        .help(tr("desk.composer.send"))
        .accessibilityLabel(tr("desk.composer.send"))
        .accessibilityIdentifier("shion.desk.composer.send")
    }

    // MARK: - Primary Submit Handling

    private func handlePrimarySubmit() {
        guard !talk.removed, !talk.draft.isEmpty else { return }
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
        if talk.stopTarget != nil {
            talk.send(steering: true)
        } else {
            talk.send(steering: false)
        }
    }
}
