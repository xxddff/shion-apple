import Foundation
import Observation
import SwiftUI
import ShionKit
import ShionMacSystem
#if os(macOS)
import AppKit
#endif

// MARK: - Environment Key

private struct ShionRecordingCoordinatorKey: EnvironmentKey {
    static var defaultValue: ShionRecordingCoordinator? { nil }
}

extension EnvironmentValues {
    public var shionRecordingCoordinator: ShionRecordingCoordinator? {
        get { self[ShionRecordingCoordinatorKey.self] }
        set { self[ShionRecordingCoordinatorKey.self] = newValue }
    }
}

// MARK: - ShionRecordingCoordinator (P198 Non-Blocking App-Wide Recording Coordinator)

@MainActor
@Observable
public final class ShionRecordingCoordinator {
    public enum DiscardTarget: Equatable {
        case active
        case recovered(Recording)
    }

    public let recorder: Recorder
    public let recordingsFolder: URL
    public var preferredSources: Set<Recorder.Source> = [.microphone, .computer]

    private var consentRevision: Int = 0
    public var hasAcknowledgedConsent: Bool {
        get {
            _ = consentRevision
            return defaults.bool(forKey: consentDefaultsKey)
        }
        set {
            defaults.set(newValue, forKey: consentDefaultsKey)
            consentRevision &+= 1
        }
    }

    public private(set) var showConsentPrompt: Bool = false
    public private(set) var discardTarget: DiscardTarget? = nil
    public var showDiscardConfirmation: Bool { discardTarget != nil }
    public private(set) var recoveredRecordings: [Recording] = []
    public var attachProblem: Problem? = nil

    public var isRecording: Bool { recorder.recording != nil }

    public var hasVisibleBanner: Bool {
        showConsentPrompt
            || isRecording
            || discardTarget != nil
            || !recoveredRecordings.isEmpty
            || recorder.trouble != nil
            || attachProblem != nil
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let consentDefaultsKey: String
    @ObservationIgnored private let openSystemSettingsHandler: @MainActor (URL) -> Void

    public init(
        recorder: Recorder = Recorder(),
        recordingsFolder: URL? = nil,
        defaults: UserDefaults = .standard,
        consentDefaultsKey: String = "org.shion.reborn.recordingConsentAcknowledged",
        openSystemSettings: (@MainActor (URL) -> Void)? = nil
    ) {
        self.recorder = recorder
        let resolvedFolder: URL
        if let recordingsFolder {
            resolvedFolder = recordingsFolder
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL.applicationSupportDirectory
            resolvedFolder = base.appending(path: "ShionReborn/Recordings", directoryHint: .isDirectory)
        }
        try? FileManager.default.createDirectory(
            at: resolvedFolder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        self.recordingsFolder = resolvedFolder
        self.defaults = defaults
        self.consentDefaultsKey = consentDefaultsKey
        self.openSystemSettingsHandler = openSystemSettings ?? { url in
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
        }
    }

    // MARK: - Recording Lifecycle & Source Controls

    public func isSourceActive(_ source: Recorder.Source) -> Bool {
        if isRecording {
            if recorder.tracks.isEmpty {
                return preferredSources.contains(source)
            }
            return recorder.tracks[source]?.isOn ?? false
        }
        return preferredSources.contains(source)
    }

    public func requestStartRecording() {
        guard !isRecording else { return }
        attachProblem = nil
        if !hasAcknowledgedConsent {
            showConsentPrompt = true
        } else {
            Task { @MainActor in
                await startRecordingNow()
            }
        }
    }

    public func confirmConsentAndStart() async {
        hasAcknowledgedConsent = true
        showConsentPrompt = false
        await startRecordingNow()
    }

    public func cancelConsentPrompt() {
        showConsentPrompt = false
    }

    public func startRecordingNow() async {
        guard !isRecording else { return }
        attachProblem = nil
        showConsentPrompt = false
        try? FileManager.default.createDirectory(
            at: recordingsFolder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let sources = preferredSources.isEmpty ? Set(Recorder.Source.allCases) : preferredSources
        preferredSources = sources
        await recorder.start(sources, in: recordingsFolder)
        if recorder.trouble != nil {
            await recoverUnfinished()
        }
    }

    public func toggleSource(_ source: Recorder.Source) async {
        if isRecording {
            let currentlyOn = recorder.tracks.isEmpty
                ? preferredSources.contains(source)
                : (recorder.tracks[source]?.isOn ?? false)
            if currentlyOn {
                let otherOn = Recorder.Source.allCases.contains { other in
                    guard other != source else { return false }
                    return recorder.tracks.isEmpty
                        ? preferredSources.contains(other)
                        : (recorder.tracks[other]?.isOn ?? false)
                }
                guard otherOn else { return }
                preferredSources.remove(source)
                await recorder.turn(source, on: false)
            } else {
                preferredSources.insert(source)
                await recorder.turn(source, on: true)
            }
        } else {
            if preferredSources.contains(source) {
                guard preferredSources.count > 1 else { return }
                preferredSources.remove(source)
            } else {
                preferredSources.insert(source)
            }
        }
    }

    public func openSettings(for problem: Problem) {
        if let url = RecorderProblem(rawValue: problem.code)?.settings {
            openSystemSettingsHandler(url)
        }
    }

    // MARK: - Protocol Metadata & Formatting Helpers

    public static func makeRecordingInfo(from recording: Recording, soundFileSize: Int) -> RecordingInfo {
        var mappedSources: [RecordingSource] = []
        for source in recording.sources {
            let mapped: RecordingSource = switch source {
            case .microphone: .microphone
            case .computer: .computer
            }
            if !mappedSources.contains(mapped) {
                mappedSources.append(mapped)
            }
        }
        if mappedSources.isEmpty && soundFileSize > 0 {
            mappedSources = [.microphone, .computer]
        }

        let validSleeps = recording.sleeps
            .filter { $0.at.isFinite && $0.seconds.isFinite }
            .map { s in
                (
                    atMs: max(0, Int((s.at * 1000).rounded())),
                    ms: Int((s.seconds * 1000).rounded())
                )
            }
            .filter { $0.ms > 0 }
            .sorted { $0.atMs < $1.atMs }

        var coalescedSleeps: [RecordingSleep] = []
        for entry in validSleeps {
            if let lastIndex = coalescedSleeps.indices.last,
               coalescedSleeps[lastIndex].atMs == entry.atMs {
                coalescedSleeps[lastIndex].ms += entry.ms
            } else {
                coalescedSleeps.append(RecordingSleep(atMs: entry.atMs, ms: entry.ms))
            }
        }

        return RecordingInfo(
            startedAt: recording.started,
            sources: mappedSources,
            sleeps: coalescedSleeps.isEmpty ? nil : coalescedSleeps
        )
    }

    public static func makeRecordingFileName(startedAt: Date, language: ShionLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let timestamp = formatter.string(from: startedAt)
        let prefix = ShionL10n.string("desk.record.name_prefix", language: language.resolved())
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(prefix) \(timestamp).m4a"
    }

    public static func formatElapsedSeconds(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped >= 3600 {
            return String(format: "%d:%02d:%02d", clamped / 3600, (clamped % 3600) / 60, clamped % 60)
        } else {
            return String(format: "%02d:%02d", clamped / 60, clamped % 60)
        }
    }

    // MARK: - Finish Into Draft, Recovery & Explicit Discard

    public func finishIntoTalk(_ talk: Talk, language: ShionLanguage = .system) async {
        discardTarget = nil
        guard let done = await recorder.stop() else {
            await recoverUnfinished()
            return
        }
        await attachCompletedRecording(done, into: talk, language: language)
    }

    public func attachRecovered(_ recording: Recording, into talk: Talk, language: ShionLanguage = .system) async {
        discardTarget = nil
        await attachCompletedRecording(recording, into: talk, language: language)
    }

    private func attachCompletedRecording(_ done: Recording, into talk: Talk, language: ShionLanguage) async {
        guard !talk.removed else {
            let soundURL = done.sound(in: recordingsFolder)
            if FileManager.default.fileExists(atPath: soundURL.path),
               !recoveredRecordings.contains(where: { $0.id == done.id }) {
                recoveredRecordings.append(done)
            }
            return
        }
        let soundURL = done.sound(in: recordingsFolder)
        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: soundURL.path)[.size] as? NSNumber)?.intValue) ?? 0
        let info = Self.makeRecordingInfo(from: done, soundFileSize: fileSize)
        let name = Self.makeRecordingFileName(startedAt: done.started, language: language)
        let problem = await talk.preparing {
            await talk.attach(soundURL, name: name, recording: info)
        }
        if let problem {
            attachProblem = problem
            if !recoveredRecordings.contains(where: { $0.id == done.id }) {
                recoveredRecordings.append(done)
            }
        } else {
            attachProblem = nil
            recoveredRecordings.removeAll { $0.id == done.id }
            try? done.remove(in: recordingsFolder)
        }
    }

    public func requestDiscardActive() {
        discardTarget = .active
    }

    public func requestDiscardRecovered(_ recording: Recording) {
        discardTarget = .recovered(recording)
    }

    public func cancelDiscard() {
        discardTarget = nil
    }

    public func confirmDiscard() async {
        guard let target = discardTarget else { return }
        discardTarget = nil
        switch target {
        case .active:
            let done = await recorder.stop()
            try? done?.remove(in: recordingsFolder)
        case .recovered(let rec):
            recoveredRecordings.removeAll { $0.id == rec.id }
            try? rec.remove(in: recordingsFolder)
        }
    }

    public func recoverUnfinished() async {
        _ = await recorder.unfinished(in: recordingsFolder)
        let activeID = recorder.recording?.id
        let allOnDisk = Recording.all(in: recordingsFolder).filter { $0.id != activeID }

        var validIDs = Set<String>()
        for one in allOnDisk {
            let soundURL = one.sound(in: recordingsFolder)
            let fileSize = ((try? FileManager.default.attributesOfItem(atPath: soundURL.path)[.size] as? NSNumber)?.intValue) ?? 0
            if fileSize <= 0 || (one.seconds ?? 0) <= 0 {
                recoveredRecordings.removeAll { $0.id == one.id }
                try? one.remove(in: recordingsFolder)
            } else {
                validIDs.insert(one.id)
                if let existingIndex = recoveredRecordings.firstIndex(where: { $0.id == one.id }) {
                    recoveredRecordings[existingIndex] = one
                } else {
                    recoveredRecordings.append(one)
                }
            }
        }

        recoveredRecordings.removeAll { rec in
            !validIDs.contains(rec.id) && !FileManager.default.fileExists(atPath: rec.sound(in: recordingsFolder).path)
        }
    }

    public func stopForAppTermination() async {
        if isRecording {
            _ = await recorder.stop()
        }
    }
}

// MARK: - Workspace & QuickAsk Non-Blocking Recording Banner View

public struct RecordingWorkspaceBannerView: View {
    public let coordinator: ShionRecordingCoordinator
    public var talk: Talk?
    public var compact: Bool
    public var onFinished: (@MainActor () -> Void)?

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        coordinator: ShionRecordingCoordinator,
        talk: Talk? = nil,
        compact: Bool = false,
        onFinished: (@MainActor () -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.talk = talk
        self.compact = compact
        self.onFinished = onFinished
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

    public var body: some View {
        let p = palette
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        Group {
            if compact {
                RecordingControlsStack(
                    coordinator: coordinator,
                    talk: talk,
                    resolveTalk: nil,
                    language: activeLanguage,
                    palette: p,
                    borderWidth: borderWidth,
                    layoutMode: .compactBar,
                    onFinished: onFinished
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            } else {
                RecordingControlsStack(
                    coordinator: coordinator,
                    talk: talk,
                    resolveTalk: nil,
                    language: activeLanguage,
                    palette: p,
                    borderWidth: borderWidth,
                    layoutMode: .workspaceCard,
                    onFinished: onFinished
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(p.composerCard, in: shape)
                .overlay(shape.strokeBorder(p.composerHairline, lineWidth: borderWidth))
                .shadow(color: p.composerShadow, radius: 10, x: 0, y: 3)
            }
        }
        .shionDebugFrameProbe("shion.record.banner")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.record.banner")
    }
}

// MARK: - Menu Bar Recording Control Popover View

public struct RecordingControlPopoverView: View {
    public let coordinator: ShionRecordingCoordinator
    public var talk: Talk?
    private let resolveTalk: (@MainActor () -> Talk?)?
    private let onClose: (@MainActor () -> Void)?

    @Environment(\.shionLanguage) private var environmentLanguage
    @Environment(\.shionLanguageOverride) private var languageOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        coordinator: ShionRecordingCoordinator,
        talk: Talk? = nil,
        resolveTalk: (@MainActor () -> Talk?)? = nil,
        onClose: (@MainActor () -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.talk = talk
        self.resolveTalk = resolveTalk
        self.onClose = onClose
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

    public var body: some View {
        let p = palette

        RecordingControlsStack(
            coordinator: coordinator,
            talk: talk,
            resolveTalk: resolveTalk,
            language: activeLanguage,
            palette: p,
            borderWidth: borderWidth,
            layoutMode: .popover,
            onFinished: onClose
        )
        .padding(14)
        .frame(width: 324)
        .background(p.composerCard)
        .tint(p.accent)
        .shionDebugFrameProbe("shion.record.popover")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.record.popover")
    }
}

// MARK: - Small Pieces That Change While Recording

/// 录了多久。只有它一秒重算一次。
private struct RecordingClock: View {
    let recorder: Recorder
    var body: some View {
        Text(ShionRecordingCoordinator.formatElapsedSeconds(recorder.seconds)).lineLimit(1).fixedSize()
    }
}

/// 现在有多响。一秒变十次，大小固定，只有它自己重画。
private struct RecordingLevel: View {
    let recorder: Recorder
    let source: Recorder.Source
    let color: Color
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(color.opacity(0.30 + 0.70 * min(1, max(0, recorder.levels[source] ?? 0))))
            .frame(width: 14, height: 4)
            .accessibilityHidden(true)
    }
}

/// 菜单里“录音”那一项。正在录的时候每秒都在变，单独一块，别的菜单和窗口不用跟着重算。
/// open：把主窗带到前面。空着的，正在录的时候点不了。
public struct RecordingMenuItem: View {
    private let coordinator: ShionRecordingCoordinator, language: ShionLanguage, open: (@MainActor () -> Void)?

    public init(coordinator: ShionRecordingCoordinator, language: ShionLanguage, open: (@MainActor () -> Void)? = nil) {
        self.coordinator = coordinator; self.language = language; self.open = open
    }

    public var body: some View {
        if coordinator.isRecording {
            Button { open?() } label: {
                Label(ShionL10n.format("desk.record.menu_active", ShionRecordingCoordinator.formatElapsedSeconds(coordinator.recorder.seconds), language: language), systemImage: "waveform.circle.fill")
            }
            .disabled(open == nil)
            .accessibilityIdentifier("shion.attach.record")
        } else {
            Button {
                if !coordinator.hasAcknowledgedConsent { open?() }
                coordinator.requestStartRecording()
            } label: {
                Label(ShionL10n.string("desk.record.menu_start", language: language), systemImage: "waveform.circle")
            }
            .accessibilityIdentifier("shion.attach.record")
        }
    }
}

// MARK: - Shared Warm Editorial Recording Controls Layout

private struct RecordingControlsStack: View {
    enum LayoutMode {
        case workspaceCard
        case compactBar
        case popover
    }

    let coordinator: ShionRecordingCoordinator
    let talk: Talk?
    let resolveTalk: (@MainActor () -> Talk?)?
    let language: ShionLanguage
    let palette: RebornPalette
    let borderWidth: CGFloat
    let layoutMode: LayoutMode
    let onFinished: (@MainActor () -> Void)?

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: language)
    }

    private func targetTalk() -> Talk? {
        if let talk, !talk.removed {
            return talk
        }
        if let resolved = resolveTalk?(), !resolved.removed {
            return resolved
        }
        return talk
    }

    private var canAttachToDraft: Bool {
        if let talk {
            return !talk.removed
        }
        return resolveTalk != nil
    }

    private struct ProblemNotice: Identifiable {
        let id: String
        let problem: Problem
        let hasSettingsLink: Bool
    }

    private var activeRecorderProblems: [ProblemNotice] {
        var seen = Set<String>()
        var list: [ProblemNotice] = []
        let candidates: [Problem?] = [
            coordinator.recorder.tracks[.microphone]?.problem,
            coordinator.recorder.tracks[.computer]?.problem,
            coordinator.recorder.trouble
        ]
        for candidate in candidates {
            guard let problem = candidate, seen.insert(problem.code).inserted else { continue }
            let hasSettings = RecorderProblem(rawValue: problem.code)?.settings != nil
            list.append(ProblemNotice(id: problem.code, problem: problem, hasSettingsLink: hasSettings))
        }
        return list
    }

    var body: some View {
        let problems = activeRecorderProblems
        let firstSettingsProblemID = problems.first(where: \.hasSettingsLink)?.id

        VStack(alignment: .leading, spacing: layoutMode == .compactBar ? 8 : 10) {
            if coordinator.showConsentPrompt && !coordinator.isRecording {
                consentPromptSection
            }

            if coordinator.isRecording {
                activeRecordingSection
            } else if coordinator.discardTarget == .active {
                discardConfirmationRow
            } else if layoutMode == .popover && !coordinator.showConsentPrompt && coordinator.recoveredRecordings.isEmpty {
                popoverIdleStartSection
            }

            if !problems.isEmpty {
                ForEach(problems) { item in
                    recorderProblemRow(
                        item: item,
                        isPrimarySettingsButton: item.id == firstSettingsProblemID
                    )
                }
            }

            if let attachProblem = coordinator.attachProblem {
                attachProblemRow(problem: attachProblem)
            }

            if !coordinator.recoveredRecordings.isEmpty {
                ForEach(Array(coordinator.recoveredRecordings.enumerated()), id: \.element.id) { index, rec in
                    recoveredRecordingRow(recording: rec, isPrimaryProbe: index == 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - First-Time Consent Prompt

    private var consentPromptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("desk.record.consent_title"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(tr("desk.record.consent_body"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    sourceToggleRow
                    Spacer(minLength: 6)
                    consentActionButtons
                }

                VStack(alignment: .leading, spacing: 8) {
                    sourceToggleRow
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        consentActionButtons
                    }
                }
            }
        }
    }

    private var consentActionButtons: some View {
        HStack(spacing: 8) {
            Button {
                coordinator.cancelConsentPrompt()
            } label: {
                Text(tr("desk.record.consent_cancel"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(palette.userBubble, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.record.consent.cancel")
            .accessibilityIdentifier("shion.record.consent.cancel")

            Button {
                Task { @MainActor in
                    await coordinator.confirmConsentAndStart()
                }
            } label: {
                Text(tr("desk.record.consent_confirm"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.record.consent.confirm")
            .accessibilityIdentifier("shion.record.consent.confirm")
        }
    }

    // MARK: - Active Recording Controls

    @ViewBuilder
    private var activeRecordingSection: some View {
        if layoutMode == .popover {
            VStack(alignment: .leading, spacing: 10) {
                recordingStatusHeader
                sourceToggleRow
                if coordinator.discardTarget == .active {
                    discardConfirmationRow
                } else {
                    activeActionButtonsRow
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        recordingStatusHeader
                        sourceToggleRow
                        Spacer(minLength: 6)
                        if coordinator.discardTarget != .active {
                            activeActionButtons
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            recordingStatusHeader
                            Spacer(minLength: 6)
                            if coordinator.discardTarget != .active {
                                activeActionButtons
                            }
                        }
                        sourceToggleRow
                    }
                }

                if coordinator.discardTarget == .active {
                    discardConfirmationRow
                }
            }
        }
    }

    private var recordingStatusHeader: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(palette.accent)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(tr("desk.record.status_recording"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if layoutMode == .popover {
                Spacer(minLength: 6)
            }

            // 每秒都在变。占的地方固定，字叠在上面：不然每一秒整个窗口都要重排一遍，聊得长的时候打字会卡
            Text(verbatim: "0:00:00")
                .fixedSize()
                .hidden()
                .overlay(alignment: layoutMode == .popover ? .trailing : .leading) {
                    RecordingClock(recorder: coordinator.recorder).foregroundStyle(palette.accent)
                }
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
        }
    }

    private var sourceToggleRow: some View {
        HStack(spacing: 6) {
            sourceToggleButton(
                source: .microphone,
                label: tr("desk.record.source_mic"),
                activeIcon: "mic.fill",
                inactiveIcon: "mic.slash",
                probeID: "shion.record.toggle.microphone"
            )

            sourceToggleButton(
                source: .computer,
                label: tr("desk.record.source_computer"),
                activeIcon: "speaker.wave.2.fill",
                inactiveIcon: "speaker.slash",
                probeID: "shion.record.toggle.computer"
            )
        }
    }

    private func sourceToggleButton(
        source: Recorder.Source,
        label: String,
        activeIcon: String,
        inactiveIcon: String,
        probeID: String
    ) -> some View {
        let isActive = coordinator.isSourceActive(source)
        let fill = isActive ? palette.accent.opacity(0.14) : palette.paper
        let stroke = isActive ? palette.accent.opacity(0.65) : palette.hairline
        let fg = isActive ? palette.accent : palette.inkSecondary

        return Button {
            Task { @MainActor in
                await coordinator.toggleSource(source)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isActive ? activeIcon : inactiveIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fg)

                Text(label)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? palette.inkPrimary : palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if coordinator.isRecording && isActive {
                    RecordingLevel(recorder: coordinator.recorder, source: source, color: palette.accent)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: borderWidth))
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe(probeID)
        .accessibilityIdentifier(probeID)
    }

    private var activeActionButtonsRow: some View {
        HStack(spacing: 8) {
            activeActionButtons
            Spacer(minLength: 0)
        }
    }

    private var activeActionButtons: some View {
        HStack(spacing: 7) {
            Button {
                guard let target = targetTalk() else { return }
                Task { @MainActor in
                    await coordinator.finishIntoTalk(target, language: language)
                    onFinished?()
                }
            } label: {
                Text(tr("desk.record.finish_to_draft"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(palette.accent.opacity(canAttachToDraft ? 1.0 : 0.45), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canAttachToDraft)
            .shionDebugFrameProbe("shion.record.finish")
            .accessibilityIdentifier("shion.record.finish")

            Button {
                coordinator.requestDiscardActive()
            } label: {
                Text(tr("desk.record.discard"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(palette.userBubble, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.record.discard")
            .accessibilityIdentifier("shion.record.discard")
        }
    }

    // MARK: - Popover Idle Start Fallback

    private var popoverIdleStartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sourceToggleRow
            Button {
                coordinator.requestStartRecording()
            } label: {
                Label(tr("desk.record.menu_start"), systemImage: "waveform.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Explicit Discard Confirmation

    private var discardConfirmationRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.accent)

                Text(tr("desk.record.discard_confirm_prompt"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                discardConfirmButtons
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.accent)

                    Text(tr("desk.record.discard_confirm_prompt"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    discardConfirmButtons
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.userBubble, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: borderWidth)
        )
    }

    private var discardConfirmButtons: some View {
        HStack(spacing: 7) {
            Button {
                coordinator.cancelDiscard()
            } label: {
                Text(tr("desk.record.consent_cancel"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(palette.paper, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.record.discard.cancel")
            .accessibilityIdentifier("shion.record.discard.cancel")

            Button {
                Task { @MainActor in
                    await coordinator.confirmDiscard()
                }
            } label: {
                Text(tr("desk.record.discard_confirm_action"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe("shion.record.discard.confirm")
            .accessibilityIdentifier("shion.record.discard.confirm")
        }
    }

    // MARK: - Permission / Device / Disk Problem Rows

    private func recorderProblemRow(item: ProblemNotice, isPrimarySettingsButton: Bool) -> some View {
        let settingsID = isPrimarySettingsButton
            ? "shion.record.openSettings"
            : "shion.record.openSettings.\(item.id)"

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.accent)

                Text(item.problem.localizedDescription(in: language))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                if item.hasSettingsLink {
                    openSettingsButton(problem: item.problem, probeID: settingsID)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.top, 1)

                    Text(item.problem.localizedDescription(in: language))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if item.hasSettingsLink {
                    openSettingsButton(problem: item.problem, probeID: settingsID)
                }
            }
        }
    }

    private func openSettingsButton(problem: Problem, probeID: String) -> some View {
        Button {
            coordinator.openSettings(for: problem)
        } label: {
            Text(tr("desk.record.open_settings"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(palette.accent.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(palette.accent.opacity(0.42), lineWidth: borderWidth))
        }
        .buttonStyle(.plain)
        .shionDebugFrameProbe(probeID)
        .accessibilityIdentifier(probeID)
    }

    private func attachProblemRow(problem: Problem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.accent)

            Text(problem.localizedDescription(in: language))
                .font(.system(size: 12))
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button {
                coordinator.attachProblem = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("desk.dismiss"))
            .accessibilityLabel(tr("desk.dismiss"))
        }
    }

    // MARK: - Recovered Unfinished Recordings

    @ViewBuilder
    private func recoveredRecordingRow(recording: Recording, isPrimaryProbe: Bool) -> some View {
        let elapsed = ShionRecordingCoordinator.formatElapsedSeconds(
            Int((recording.seconds ?? 0).rounded())
        )
        let titleText = ShionL10n.format("desk.record.recovered_title", elapsed, language: language)
        let attachProbeID = isPrimaryProbe
            ? "shion.record.recovered.attach"
            : "shion.record.recovered.attach.\(recording.id)"
        let discardProbeID = isPrimaryProbe
            ? "shion.record.recovered.discard"
            : "shion.record.recovered.discard.\(recording.id)"

        if coordinator.discardTarget == .recovered(recording) {
            discardConfirmationRow
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.exclamationmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.accent)

                    Text(titleText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 6)

                    recoveredActionButtons(
                        recording: recording,
                        attachProbeID: attachProbeID,
                        discardProbeID: discardProbeID
                    )
                }

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform.badge.exclamationmark")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.accent)

                        Text(titleText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 7) {
                        Spacer(minLength: 0)
                        recoveredActionButtons(
                            recording: recording,
                            attachProbeID: attachProbeID,
                            discardProbeID: discardProbeID
                        )
                    }
                }
            }
        }
    }

    private func recoveredActionButtons(
        recording: Recording,
        attachProbeID: String,
        discardProbeID: String
    ) -> some View {
        HStack(spacing: 7) {
            Button {
                guard let target = targetTalk() else { return }
                Task { @MainActor in
                    await coordinator.attachRecovered(recording, into: target, language: language)
                    onFinished?()
                }
            } label: {
                Text(tr("desk.record.recovered_attach"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.accent.opacity(canAttachToDraft ? 1.0 : 0.45), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canAttachToDraft)
            .shionDebugFrameProbe(attachProbeID)
            .accessibilityIdentifier(attachProbeID)

            Button {
                coordinator.requestDiscardRecovered(recording)
            } label: {
                Text(tr("desk.record.discard"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.userBubble, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: borderWidth))
            }
            .buttonStyle(.plain)
            .shionDebugFrameProbe(discardProbeID)
            .accessibilityIdentifier(discardProbeID)
        }
    }
}
