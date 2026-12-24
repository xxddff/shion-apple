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
    @ObservationIgnored private var finishingIntoDraftIDs = Set<String>()
    @ObservationIgnored private var trackedRecordingID: String?
    @ObservationIgnored private var pendingDesiredSources: Set<Recorder.Source> = []
    @ObservationIgnored private var lastObservedTracks: [Recorder.Source: Recorder.Track] = [:]
    @ObservationIgnored private var pendingToggleCounts: [Recorder.Source: Int] = [:]
    @ObservationIgnored private var expectedTrackStateAfterTurn: [Recorder.Source: Bool] = [:]
    @ObservationIgnored private var toggleChain: Task<Void, Never>?
    private var desiredSourcesRevision: Int = 0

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

    public var desiredActiveSources: Set<Recorder.Source> {
        _ = desiredSourcesRevision
        guard let recID = recorder.recording?.id else {
            return []
        }
        let currentTracks = recorder.tracks
        var result: Set<Recorder.Source>
        let baselineTracks: [Recorder.Source: Recorder.Track]
        if trackedRecordingID == recID {
            result = pendingDesiredSources
            baselineTracks = lastObservedTracks
        } else if currentTracks.isEmpty {
            result = preferredSources.isEmpty ? Set(Recorder.Source.allCases) : preferredSources
            baselineTracks = [:]
        } else {
            result = Set(currentTracks.compactMap { $0.value.isOn ? $0.key : nil })
            baselineTracks = currentTracks
        }

        for source in Recorder.Source.allCases {
            guard (pendingToggleCounts[source] ?? 0) == 0 else { continue }
            guard let track = currentTracks[source] else { continue }

            if trackedRecordingID == recID, let expected = expectedTrackStateAfterTurn[source] {
                if track.isOn == expected {
                    if expected {
                        result.insert(source)
                    } else {
                        result.remove(source)
                    }
                } else if expected == true && !track.isOn && track.problem != nil {
                    result.remove(source)
                }
                continue
            }

            if trackedRecordingID != recID || baselineTracks[source] != track {
                if track.isOn {
                    result.insert(source)
                } else {
                    result.remove(source)
                }
            }
        }
        return result
    }

    private func reconcileDesiredActiveSources() {
        guard let recID = recorder.recording?.id else {
            let hadState = trackedRecordingID != nil || !pendingDesiredSources.isEmpty
            trackedRecordingID = nil
            pendingDesiredSources = []
            lastObservedTracks = [:]
            pendingToggleCounts = [:]
            expectedTrackStateAfterTurn = [:]
            if hadState {
                desiredSourcesRevision &+= 1
            }
            return
        }

        let currentTracks = recorder.tracks
        let reconciled = desiredActiveSources
        let changed = (trackedRecordingID != recID) || (pendingDesiredSources != reconciled)

        if trackedRecordingID != recID {
            trackedRecordingID = recID
            pendingToggleCounts = [:]
            expectedTrackStateAfterTurn = [:]
        }

        pendingDesiredSources = reconciled

        for source in Recorder.Source.allCases where (pendingToggleCounts[source] ?? 0) == 0 {
            if let track = currentTracks[source] {
                if let expected = expectedTrackStateAfterTurn[source] {
                    if track.isOn == expected || (expected == true && !track.isOn && track.problem != nil) {
                        expectedTrackStateAfterTurn.removeValue(forKey: source)
                        lastObservedTracks[source] = track
                    }
                } else {
                    lastObservedTracks[source] = track
                }
            }
        }

        if changed {
            desiredSourcesRevision &+= 1
        }
    }

    public static let silentHintThresholdSeconds = 15

    public func isSourceActive(_ source: Recorder.Source) -> Bool {
        if isRecording {
            return desiredActiveSources.contains(source)
        }
        return preferredSources.contains(source)
    }

    public func silentSeconds(for source: Recorder.Source) -> Int {
        guard isRecording,
              isSourceActive(source),
              let track = recorder.tracks[source],
              track.isOn else {
            return 0
        }
        return max(0, track.silent)
    }

    public func isSourceSilent(_ source: Recorder.Source) -> Bool {
        silentSeconds(for: source) >= Self.silentHintThresholdSeconds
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
        trackedRecordingID = nil
        pendingDesiredSources = sources
        lastObservedTracks = [:]
        pendingToggleCounts = [:]
        expectedTrackStateAfterTurn = [:]
        toggleChain = nil
        desiredSourcesRevision &+= 1

        await recorder.start(sources, in: recordingsFolder)
        if let recID = recorder.recording?.id, trackedRecordingID != recID {
            trackedRecordingID = recID
            pendingDesiredSources = sources
            lastObservedTracks = [:]
            pendingToggleCounts = [:]
            expectedTrackStateAfterTurn = [:]
        }
        reconcileDesiredActiveSources()
        if recorder.trouble != nil {
            await recoverUnfinished()
        }
    }

    public func toggleSource(_ source: Recorder.Source) async {
        if isRecording {
            reconcileDesiredActiveSources()
            guard let targetRecordingID = recorder.recording?.id else { return }
            let currentlyOn = pendingDesiredSources.contains(source)
            let turnOn: Bool
            if currentlyOn {
                let remaining = pendingDesiredSources.subtracting([source])
                guard !remaining.isEmpty else { return }
                pendingDesiredSources = remaining
                preferredSources.remove(source)
                if preferredSources.isEmpty {
                    preferredSources = remaining
                }
                turnOn = false
            } else {
                pendingDesiredSources.insert(source)
                preferredSources.insert(source)
                turnOn = true
            }
            expectedTrackStateAfterTurn[source] = turnOn
            pendingToggleCounts[source, default: 0] += 1
            desiredSourcesRevision &+= 1

            let previousTask = toggleChain
            let task = Task { @MainActor [weak self] in
                await previousTask?.value
                guard let self else { return }
                defer {
                    if self.trackedRecordingID == targetRecordingID {
                        let nextCount = (self.pendingToggleCounts[source] ?? 1) - 1
                        if nextCount <= 0 {
                            self.pendingToggleCounts.removeValue(forKey: source)
                        } else {
                            self.pendingToggleCounts[source] = nextCount
                        }
                        self.reconcileDesiredActiveSources()
                    }
                }
                guard self.recorder.recording?.id == targetRecordingID else { return }
                await self.recorder.turn(source, on: turnOn)
            }
            toggleChain = task
            await task.value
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

    public static func makeRecordingInfo(from recording: Recording, soundFileSize: Int = 0) -> RecordingInfo {
        _ = soundFileSize
        return recording.info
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
        guard !talk.removed else { return }
        discardTarget = nil
        let verifiedForCleanup: Recording? = await talk.preparing {
            guard let done = await recorder.stop() else {
                await recoverUnfinished()
                return nil
            }
            finishingIntoDraftIDs.insert(done.id)
            defer { finishingIntoDraftIDs.remove(done.id) }
            return await attachRecordingIntoPreparedTalk(done, into: talk, language: language) ? done : nil
        }
        if let done = verifiedForCleanup {
            recoveredRecordings.removeAll { $0.id == done.id }
            try? done.remove(in: recordingsFolder)
        }
    }

    public func attachRecovered(_ recording: Recording, into talk: Talk, language: ShionLanguage = .system) async {
        guard !talk.removed else { return }
        discardTarget = nil
        let verifiedForCleanup: Recording? = await talk.preparing {
            finishingIntoDraftIDs.insert(recording.id)
            defer { finishingIntoDraftIDs.remove(recording.id) }
            return await attachRecordingIntoPreparedTalk(recording, into: talk, language: language) ? recording : nil
        }
        if let done = verifiedForCleanup {
            recoveredRecordings.removeAll { $0.id == done.id }
            try? done.remove(in: recordingsFolder)
        }
    }

    private func attachRecordingIntoPreparedTalk(
        _ done: Recording,
        into talk: Talk,
        language: ShionLanguage
    ) async -> Bool {
        let soundURL = done.sound(in: recordingsFolder)
        guard !talk.removed else {
            rememberRecoveredOnDisk(done, soundURL: soundURL)
            return false
        }
        let info = done.info
        let name = Self.makeRecordingFileName(startedAt: done.started, language: language)
        let normalizedName = name.precomposedStringWithCanonicalMapping
        let problem = await talk.attach(soundURL, name: name, recording: info)
        let attachedInDraft = talk.draft.files.contains {
            ($0.name == name || $0.name == normalizedName) && $0.recording == info
        }
        if problem == nil && !talk.removed && attachedInDraft {
            attachProblem = nil
            return true
        } else {
            attachProblem = problem
            rememberRecoveredOnDisk(done, soundURL: soundURL)
            return false
        }
    }

    private func rememberRecoveredOnDisk(_ done: Recording, soundURL: URL) {
        guard FileManager.default.fileExists(atPath: soundURL.path) else { return }
        if let existingIndex = recoveredRecordings.firstIndex(where: { $0.id == done.id }) {
            recoveredRecordings[existingIndex] = done
        } else {
            recoveredRecordings.append(done)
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
        let unfinished = await recorder.unfinished(in: recordingsFolder)
        let activeID = recorder.recording?.id
        let inFlightIDs = finishingIntoDraftIDs
        let allOnDisk = Recording.all(in: recordingsFolder)
        let onDiskIDs = Set(allOnDisk.map(\.id))

        var candidatesByID: [String: Recording] = [:]
        for one in unfinished where one.id != activeID && !inFlightIDs.contains(one.id) {
            let soundURL = one.sound(in: recordingsFolder)
            if onDiskIDs.contains(one.id) || FileManager.default.fileExists(atPath: soundURL.path) {
                candidatesByID[one.id] = one
            }
        }
        for one in allOnDisk where one.seconds != nil && one.id != activeID && !inFlightIDs.contains(one.id) {
            if candidatesByID[one.id] == nil {
                candidatesByID[one.id] = one
            }
        }

        let orderedCandidates = candidatesByID.values.sorted {
            if $0.started != $1.started { return $0.started < $1.started }
            return $0.id < $1.id
        }

        var validIDs = Set<String>()
        for one in orderedCandidates {
            guard one.seconds == nil || (one.seconds ?? 0) > 0 else {
                recoveredRecordings.removeAll { $0.id == one.id }
                continue
            }
            validIDs.insert(one.id)
            if let existingIndex = recoveredRecordings.firstIndex(where: { $0.id == one.id }) {
                recoveredRecordings[existingIndex] = one
            } else {
                recoveredRecordings.append(one)
            }
        }

        recoveredRecordings.removeAll { rec in
            if rec.id == activeID { return true }
            if inFlightIDs.contains(rec.id) { return false }
            return !validIDs.contains(rec.id)
                && !FileManager.default.fileExists(atPath: rec.sound(in: recordingsFolder).path)
        }

        if case .recovered(let target) = discardTarget {
            if let updated = recoveredRecordings.first(where: { $0.id == target.id }) {
                if updated != target {
                    discardTarget = .recovered(updated)
                }
            } else if !inFlightIDs.contains(target.id) {
                discardTarget = nil
            }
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                microphoneToggleButton
                computerToggleButton
            }

            VStack(alignment: .leading, spacing: 6) {
                microphoneToggleButton
                computerToggleButton
            }
        }
    }

    private var microphoneToggleButton: some View {
        sourceToggleButton(
            source: .microphone,
            label: tr("desk.record.source_mic"),
            activeIcon: "mic.fill",
            inactiveIcon: "mic.slash",
            probeID: "shion.record.toggle.microphone"
        )
    }

    private var computerToggleButton: some View {
        sourceToggleButton(
            source: .computer,
            label: tr("desk.record.source_computer"),
            activeIcon: "speaker.wave.2.fill",
            inactiveIcon: "speaker.slash",
            probeID: "shion.record.toggle.computer"
        )
    }

    private func sourceToggleButton(
        source: Recorder.Source,
        label: String,
        activeIcon: String,
        inactiveIcon: String,
        probeID: String
    ) -> some View {
        let isActive = coordinator.isSourceActive(source)
        let isSilent = coordinator.isSourceSilent(source)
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
                    if isSilent {
                        Text(tr("desk.record.no_sound"))
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .shionDebugFrameProbe("\(probeID).noSound")
                    } else {
                        RecordingLevel(recorder: coordinator.recorder, source: source, color: palette.accent)
                    }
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
        let elapsed = recording.seconds.map {
            ShionRecordingCoordinator.formatElapsedSeconds(Int($0.rounded()))
        } ?? "--:--"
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
