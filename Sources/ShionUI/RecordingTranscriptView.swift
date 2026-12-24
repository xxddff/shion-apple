import Foundation
import SwiftUI
import ShionKit
#if os(macOS)
import AppKit
#endif

// MARK: - Transcript Wall-Clock TimeZone Environment Hook

private struct ShionTranscriptTimeZoneKey: EnvironmentKey {
    static var defaultValue: TimeZone { .autoupdatingCurrent }
}

public extension EnvironmentValues {
    var shionTranscriptTimeZone: TimeZone {
        get { self[ShionTranscriptTimeZoneKey.self] }
        set { self[ShionTranscriptTimeZoneKey.self] = newValue }
    }
}

// MARK: - Recording & Timed Transcript Formatting Support

public enum RecordingTranscriptSupport: Sendable {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    public static func isAudioOrRecording(_ file: Attached) -> Bool {
        file.recording != nil
            || file.transcript != nil
            || file.durationMs != nil
            || file.mediaType
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .hasPrefix("audio/")
    }

    public static func formatDurationMs(_ ms: Int) -> String {
        let totalSeconds = max(0, ms / 1000)
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if totalSeconds >= 3600 {
            let hours = totalSeconds / 3600
            return String(format: "%d:%02d:%02d", locale: posixLocale, hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", locale: posixLocale, minutes, seconds)
        }
    }

    public static func formatSegmentRange(startMs: Int, endMs: Int) -> String {
        endMs > startMs
            ? "\(formatDurationMs(startMs))–\(formatDurationMs(endMs))"
            : formatDurationMs(startMs)
    }

    public static func formatWallClock(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = posixLocale
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    public static func formatCopyableTranscript(
        segments: [TranscriptSegment],
        language: ShionLanguage
    ) -> String {
        segments.map { seg in
            let range = formatSegmentRange(startMs: seg.startMs, endMs: seg.endMs)
            let sideLabel: String? = seg.side.flatMap { side in
                switch side {
                case .microphone:
                    return ShionL10n.string("talk.audio.side_mic", language: language)
                case .computer:
                    return ShionL10n.string("talk.audio.side_computer", language: language)
                case .unknown(let raw):
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
            }
            if let sideLabel {
                return "[\(range)] \(sideLabel): \(seg.text)"
            } else {
                return "[\(range)] \(seg.text)"
            }
        }
        .joined(separator: "\n")
    }
}

// MARK: - Audio & Dual-Channel Recording Attachment Card + Timed Transcript Drawer

public struct AudioRecordingAttachmentCardView: View {
    public let shion: Shion
    public let talk: Talk
    public let asked: Asked
    public let index: Int
    public let file: Attached
    public var compact: Bool
    public var palette: RebornPalette
    public var language: ShionLanguage

    @Environment(\.shionTranscriptTimeZone) private var transcriptTimeZone
    @Environment(\.shionOpenAttachmentAction) private var openAttachmentAction
    @Environment(\.shionPasteboardName) private var shionPasteboardName
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isExpanded = false
    @State private var loadedTranscript: Transcript?
    @State private var isLoading = false
    @State private var loadProblem: Problem?
    @State private var retryCounter = 0
    @State private var activeFetchID = 0
    @State private var fileFetchProblem: Problem?
    @State private var didCopyTranscript = false
    @State private var copyResetTask: Task<Void, Never>?

    private struct TranscriptFetchTrigger: Equatable {
        var hash: String
        var status: TranscriptStatus?
        var retryCount: Int
    }

    private enum ReadRangeBadge: Equatable {
        case unread(String)
        case partial(String)
    }

    public init(
        shion: Shion,
        talk: Talk,
        asked: Asked,
        index: Int,
        file: Attached,
        compact: Bool = false,
        palette: RebornPalette,
        language: ShionLanguage
    ) {
        self.shion = shion
        self.talk = talk
        self.asked = asked
        self.index = index
        self.file = file
        self.compact = compact
        self.palette = palette
        self.language = language
    }

    private var borderWidth: CGFloat {
        colorSchemeContrast == .increased ? 1.5 : 1.0
    }

    private func tr(_ key: String) -> String {
        ShionL10n.string(key, language: language)
    }

    private func sourceLabel(for source: RecordingSource) -> String? {
        switch source {
        case .microphone:
            return tr("talk.audio.side_mic")
        case .computer:
            return tr("talk.audio.side_computer")
        case .unknown(let raw):
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private var recordedChannelBadges: [(source: RecordingSource, label: String)] {
        guard let sources = file.recording?.sources, !sources.isEmpty else { return [] }
        return sources.compactMap { source in
            sourceLabel(for: source).map { (source, $0) }
        }
    }

    private var readRangeBadge: ReadRangeBadge? {
        if file.unread {
            switch asked.phase {
            case .sending:
                return nil
            case .queued:
                return .unread(tr("talk.file.saved_queued"))
            case .running, .done, .stopped, .failed, .unknown:
                return .unread(tr("talk.file.saved_unread"))
            }
        }
        if let readUntilMs = file.readUntilMs,
           file.durationMs.map({ readUntilMs < $0 }) ?? true {
            let formatted = RecordingTranscriptSupport.formatDurationMs(readUntilMs)
            return .partial(ShionL10n.format("talk.audio.read_until", formatted, language: language))
        }
        return nil
    }

    private var hasTranscriptStatusBadge: Bool {
        guard let ts = file.transcript else { return false }
        switch ts.state {
        case .queued, .running, .done, .failed:
            return true
        case .unknown:
            return false
        }
    }

    private var canToggleTranscript: Bool {
        guard let ts = file.transcript else { return false }
        switch ts.state {
        case .done:
            return true
        case .running:
            return (ts.untilMs ?? 0) > 0
        case .queued, .failed, .unknown:
            return false
        }
    }

    public var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: compact ? 11 : 13, style: .continuous)
        let hasBadges = !recordedChannelBadges.isEmpty || readRangeBadge != nil || hasTranscriptStatusBadge
        let showMetadataRow = hasBadges || canToggleTranscript

        VStack(alignment: .leading, spacing: 0) {
            openOriginalHeaderButton

            if let fetchProblem = fileFetchProblem {
                Text(fetchProblem.localizedDescription(in: language, models: shion.models))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.bottom, 8)
                    .shionDebugFrameProbe("shion.talk.fileProblem.\(asked.id).\(index)")
                    .accessibilityIdentifier("shion.talk.fileProblem.\(asked.id).\(index)")
            }

            if showMetadataRow {
                Rectangle()
                    .fill(palette.hairline.opacity(0.75))
                    .frame(height: 1)

                metadataAndTranscriptStatusRow(hasBadges: hasBadges)
            }

            if isExpanded && canToggleTranscript {
                transcriptDrawer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.userBubble, in: cardShape)
        .clipShape(cardShape)
        .overlay(cardShape.strokeBorder(palette.hairline, lineWidth: borderWidth))
        .shionDebugFrameProbe("shion.talk.audioCard.\(asked.id).\(index)")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.talk.audioCard.\(asked.id).\(index)")
        .onChange(of: file.id) { _, _ in
            isExpanded = false
            loadedTranscript = nil
            isLoading = false
            loadProblem = nil
            retryCounter = 0
            fileFetchProblem = nil
            didCopyTranscript = false
            copyResetTask?.cancel()
            copyResetTask = nil
        }
        .onChange(of: canToggleTranscript) { _, allowed in
            if !allowed && isExpanded {
                isExpanded = false
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - Top Clickable Open-Original Header

    private var openOriginalHeaderButton: some View {
        let sentBytes = talk.sent[file.hash]
        let isOpeningDisabled = (asked.phase == .sending && shion.local(file) == nil)
        let uploadProgress: Double? = {
            guard asked.phase == .sending,
                  let sentBytes,
                  file.size > 0,
                  sentBytes < file.size else {
                return nil
            }
            return min(max(Double(sentBytes) / Double(file.size), 0.0), 1.0)
        }()
        let byteSubtitle: String = {
            if asked.phase == .sending, let sentBytes, file.size > 0 {
                let clampedSent = min(max(0, sentBytes), file.size)
                let sentLabel = clampedSent == 0 ? "0 B" : AttachmentSupport.formatByteCount(clampedSent)
                return "\(sentLabel) / \(AttachmentSupport.formatByteCount(file.size))"
            } else if file.size > 0 {
                return AttachmentSupport.formatByteCount(file.size)
            }
            return ""
        }()
        let durationLabel: String? = {
            guard let d = file.durationMs, d > 0 else { return nil }
            return RecordingTranscriptSupport.formatDurationMs(d)
        }()
        let badgeSize: CGFloat = compact ? 32 : 36
        let badgeShape = RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
        let symbolName = file.recording != nil ? "waveform" : "waveform.circle"

        return Button {
            Task { @MainActor in
                do throws(ServerError) {
                    fileFetchProblem = nil
                    _ = try await AttachmentSupport.openAttachment(
                        file,
                        using: shion,
                        customHandler: openAttachmentAction
                    )
                } catch {
                    fileFetchProblem = error.problem
                }
            }
        } label: {
            HStack(spacing: compact ? 9 : 11) {
                Image(systemName: symbolName)
                    .font(.system(size: compact ? 14 : 15.5, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(palette.composerCard, in: badgeShape)
                    .overlay(badgeShape.strokeBorder(palette.hairline, lineWidth: 0.75))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.name)
                        .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !byteSubtitle.isEmpty {
                        Text(verbatim: byteSubtitle)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if let durationLabel {
                    Text(verbatim: durationLabel)
                        .font(.system(size: compact ? 11.5 : 12, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, compact ? 7 : 8)
                        .padding(.vertical, 3)
                        .background(palette.composerCard.opacity(0.75), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
                        .layoutPriority(1)
                }
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 8.5 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottomLeading) {
                if let uploadProgress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(palette.accent.opacity(0.14))
                            Rectangle()
                                .fill(palette.accent)
                                .frame(width: max(4, geo.size.width * uploadProgress))
                        }
                        .frame(height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isOpeningDisabled)
        .help(ShionL10n.format("talk.file.open_help", file.name, language: language))
        .shionDebugFrameProbe("shion.talk.file.\(asked.id).\(index)")
        .accessibilityIdentifier("shion.talk.file.\(asked.id).\(index)")
    }

    // MARK: - Metadata & Transcript Status Row

    private func metadataAndTranscriptStatusRow(hasBadges: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if hasBadges {
                TranscriptBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 5) {
                    ForEach(Array(recordedChannelBadges.enumerated()), id: \.offset) { _, entry in
                        recordedChannelBadgeView(source: entry.source, label: entry.label)
                    }

                    if let badge = readRangeBadge {
                        readRangeBadgeView(badge)
                    }

                    if let ts = file.transcript {
                        transcriptStatusBadgeView(ts)
                    }
                }
            }

            if canToggleTranscript {
                Spacer(minLength: 4)
                transcriptToggleButton
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 7 : 8)
    }

    private func recordedChannelBadgeView(source: RecordingSource, label: String) -> some View {
        let iconName: String = switch source {
        case .microphone: "mic"
        case .computer: "desktopcomputer"
        case .unknown: "waveform"
        }
        return HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.inkMuted)
                .accessibilityHidden(true)
            Text(verbatim: label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(palette.composerCard.opacity(0.72), in: Capsule())
        .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
    }

    @ViewBuilder
    private func readRangeBadgeView(_ badge: ReadRangeBadge) -> some View {
        switch badge {
        case .unread(let text):
            Text(verbatim: text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(palette.composerCard.opacity(0.65), in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))

        case .partial(let text):
            Text(verbatim: text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(palette.accent.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(palette.accent.opacity(0.30), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    private func transcriptStatusBadgeView(_ ts: TranscriptStatus) -> some View {
        switch ts.state {
        case .queued:
            HStack(spacing: 5) {
                miniActivityIndicator
                Text(tr("talk.audio.transcript_queued"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.composerCard.opacity(0.72), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))

        case .running:
            let label = if let until = ts.untilMs, until > 0 {
                ShionL10n.format(
                    "talk.audio.transcript_running_until",
                    RecordingTranscriptSupport.formatDurationMs(until),
                    language: language
                )
            } else {
                tr("talk.audio.transcript_running")
            }
            HStack(spacing: 5) {
                miniActivityIndicator
                Text(verbatim: label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.accent.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.accent.opacity(0.26), lineWidth: 0.75))

        case .done:
            HStack(spacing: 4.5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)
                Text(tr("talk.audio.transcript_done"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.composerCard.opacity(0.72), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))

        case .failed:
            let failureText = ts.problem?.localizedDescription(in: language, models: shion.models)
                ?? tr("talk.audio.transcript_retry_load")
            let badgeShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)
                Text(verbatim: failureText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(palette.accent.opacity(0.10), in: badgeShape)
            .overlay(badgeShape.strokeBorder(palette.accent.opacity(0.28), lineWidth: 0.75))

        case .unknown:
            EmptyView()
        }
    }

    @ViewBuilder
    private var miniActivityIndicator: some View {
        if reduceMotion {
            Image(systemName: "waveform")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
        } else {
            ProgressView()
                .controlSize(.mini)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
        }
    }

    private var transcriptToggleButton: some View {
        let title = isExpanded ? tr("talk.audio.hide_transcript") : tr("talk.audio.show_transcript")
        let chevron = isExpanded ? "chevron.up" : "chevron.down"

        return Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 4.5) {
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: chevron)
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4)
            .background(palette.composerCard, in: Capsule())
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .shionDebugFrameProbe("shion.talk.transcriptToggle.\(asked.id).\(index)")
        .accessibilityLabel(title)
        .accessibilityIdentifier("shion.talk.transcriptToggle.\(asked.id).\(index)")
    }

    // MARK: - Expandable Timed Transcript Drawer

    private var transcriptDrawer: some View {
        let drawerShape = RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
        let trigger = TranscriptFetchTrigger(
            hash: file.hash,
            status: file.transcript,
            retryCount: retryCounter
        )

        return Group {
            if let loaded = loadedTranscript, !loaded.segments.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    transcriptDrawerHeader(segments: loaded.segments)

                    Rectangle()
                        .fill(palette.hairline.opacity(0.65))
                        .frame(height: 1)

                    if loaded.segments.count > 6 {
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: compact ? 8 : 10) {
                                ForEach(Array(loaded.segments.enumerated()), id: \.offset) { _, seg in
                                    transcriptSegmentRow(seg)
                                }
                            }
                            .padding(.horizontal, compact ? 10 : 12)
                            .padding(.vertical, compact ? 9 : 11)
                        }
                        .frame(height: 240)
                    } else {
                        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                            ForEach(Array(loaded.segments.enumerated()), id: \.offset) { _, seg in
                                transcriptSegmentRow(seg)
                            }
                        }
                        .padding(.horizontal, compact ? 10 : 12)
                        .padding(.vertical, compact ? 9 : 11)
                    }

                    if !isLoading, let problem = loadProblem {
                        Rectangle()
                            .fill(palette.hairline.opacity(0.75))
                            .frame(height: 1)

                        transcriptLoadProblemRow(problem)
                    }
                }
            } else if !isLoading, let problem = loadProblem {
                transcriptLoadProblemRow(problem)
            } else if let loaded = loadedTranscript, loaded.segments.isEmpty, !isLoading {
                Text(tr("talk.audio.transcript_empty"))
                    .font(.system(size: compact ? 12 : 12.5, weight: .regular))
                    .foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, compact ? 9 : 11)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(tr("talk.audio.transcript_loading"))
                        .font(.system(size: compact ? 12 : 12.5, weight: .regular))
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 9 : 11)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.composerCard, in: drawerShape)
        .overlay(drawerShape.strokeBorder(palette.hairline, lineWidth: 0.75))
        .shionDebugFrameProbe("shion.talk.transcriptDrawer.\(asked.id).\(index)")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.talk.transcriptDrawer.\(asked.id).\(index)")
        .padding(.horizontal, compact ? 8 : 10)
        .padding(.top, 2)
        .padding(.bottom, compact ? 8 : 10)
        .task(id: trigger) {
            await loadTranscript()
        }
    }

    private func transcriptDrawerHeader(segments: [TranscriptSegment]) -> some View {
        let copyTitle = tr("desk.record.copy_transcript")
        let iconName = didCopyTranscript ? "checkmark" : "doc.on.doc"

        return HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button {
                copyTranscriptToPasteboard(segments: segments)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: iconName)
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(verbatim: copyTitle)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(didCopyTranscript ? palette.accent : palette.inkSecondary)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 3.5)
                .background(palette.userBubble, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(copyTitle)
            .shionDebugFrameProbe("shion.talk.transcriptCopy.\(asked.id).\(index)")
            .accessibilityLabel(copyTitle)
            .accessibilityIdentifier("shion.talk.transcriptCopy.\(asked.id).\(index)")
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 7)
    }

    private func copyTranscriptToPasteboard(segments: [TranscriptSegment]) {
        let text = RecordingTranscriptSupport.formatCopyableTranscript(
            segments: segments,
            language: language
        )
        guard !text.isEmpty else { return }
        #if os(macOS)
        let pasteboard: NSPasteboard = if let customName = shionPasteboardName {
            NSPasteboard(name: NSPasteboard.Name(customName))
        } else {
            .general
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
        didCopyTranscript = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            didCopyTranscript = false
        }
    }

    private func transcriptLoadProblemRow(_ problem: Problem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)

                Text(problem.localizedDescription(in: language, models: shion.models))
                    .font(.system(size: compact ? 12 : 12.5, weight: .regular))
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                loadProblem = nil
                isLoading = true
                retryCounter += 1
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(tr("talk.audio.transcript_retry_load"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(palette.userBubble, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .shionDebugFrameProbe("shion.talk.transcriptRetry.\(asked.id).\(index)")
            .accessibilityIdentifier("shion.talk.transcriptRetry.\(asked.id).\(index)")
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 9 : 11)
        .shionDebugFrameProbe("shion.talk.transcriptProblem.\(asked.id).\(index)")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shion.talk.transcriptProblem.\(asked.id).\(index)")
    }

    private func transcriptSegmentRow(_ seg: TranscriptSegment) -> some View {
        let mediaRange = RecordingTranscriptSupport.formatSegmentRange(
            startMs: seg.startMs,
            endMs: seg.endMs
        )
        let wallClockText: String? = file.recording.map { rec in
            RecordingTranscriptSupport.formatWallClock(
                rec.clock(at: seg.startMs),
                timeZone: transcriptTimeZone
            )
        }
        let sideInfo: (source: RecordingSource, label: String)? = seg.side.flatMap { side in
            sourceLabel(for: side).map { (side, $0) }
        }

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: mediaRange)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkSecondary)

                if let wallClockText {
                    Text(verbatim: wallClockText)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.inkMuted)
                }

                if let sideInfo {
                    segmentSpeakerTag(source: sideInfo.source, label: sideInfo.label)
                }

                Spacer(minLength: 0)
            }

            Text(verbatim: seg.text)
                .font(.system(size: compact ? 12.5 : 13.5, weight: .regular))
                .lineSpacing(compact ? 3 : 4)
                .foregroundStyle(palette.inkPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segmentSpeakerTag(source: RecordingSource, label: String) -> some View {
        let isMic = (source == .microphone)
        return Text(verbatim: label)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(isMic ? palette.accent : palette.inkSecondary)
            .lineLimit(1)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 1.5)
            .background(
                isMic ? palette.accent.opacity(0.11) : palette.userBubble,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isMic ? palette.accent.opacity(0.24) : palette.hairline,
                    lineWidth: 0.75
                )
            )
    }

    @MainActor
    private func loadTranscript() async {
        activeFetchID &+= 1
        let currentID = activeFetchID
        isLoading = true
        loadProblem = nil
        do throws(ServerError) {
            let fetched = try await shion.transcript(of: file)
            guard !Task.isCancelled, activeFetchID == currentID else { return }
            loadedTranscript = fetched
            loadProblem = nil
            isLoading = false
        } catch {
            guard !Task.isCancelled, activeFetchID == currentID else { return }
            loadProblem = error.problem
            isLoading = false
        }
    }
}

// MARK: - Compact Wrapping Flow Layout for Metadata Badges

private struct TranscriptBadgeFlowLayout: SwiftUI.Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 5

    private struct PlacedItem {
        var index: Int
        var frame: CGRect
    }

    private struct Metrics {
        var items: [PlacedItem]
        var size: CGSize
    }

    private func measure(proposal: ProposedViewSize, subviews: Subviews) -> Metrics {
        guard !subviews.isEmpty else {
            return Metrics(items: [], size: .zero)
        }

        let maxLineWidth: CGFloat? = {
            guard let w = proposal.width, w.isFinite else { return nil }
            return max(0, w)
        }()

        var rowIndices: [[(index: Int, size: CGSize)]] = [[]]
        var currentRowWidth: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let natural = subview.sizeThatFits(.unspecified)
            let itemSize: CGSize
            // 系统会拿 0 来问最窄能到多窄。当成不限宽来答，长一点的失败原因会把整个窗口撑出去
            if let limit = maxLineWidth, natural.width > limit {
                let constrained = subview.sizeThatFits(ProposedViewSize(width: limit, height: nil))
                itemSize = CGSize(width: min(limit, ceil(constrained.width)), height: ceil(constrained.height))
            } else {
                itemSize = CGSize(width: ceil(natural.width), height: ceil(natural.height))
            }

            if let limit = maxLineWidth,
               !rowIndices[rowIndices.count - 1].isEmpty,
               currentRowWidth + horizontalSpacing + itemSize.width > limit {
                rowIndices.append([(index, itemSize)])
                currentRowWidth = itemSize.width
            } else {
                if !rowIndices[rowIndices.count - 1].isEmpty {
                    currentRowWidth += horizontalSpacing
                }
                rowIndices[rowIndices.count - 1].append((index, itemSize))
                currentRowWidth += itemSize.width
            }
        }

        var placed: [PlacedItem] = []
        placed.reserveCapacity(subviews.count)
        var currentY: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for (rowIdx, row) in rowIndices.enumerated() {
            let rowHeight = row.reduce(CGFloat(0)) { max($0, $1.size.height) }
            var currentX: CGFloat = 0
            for (itemIdx, entry) in row.enumerated() {
                if itemIdx > 0 {
                    currentX += horizontalSpacing
                }
                let yOffset = currentY + floor((rowHeight - entry.size.height) * 0.5)
                placed.append(
                    PlacedItem(
                        index: entry.index,
                        frame: CGRect(origin: CGPoint(x: currentX, y: yOffset), size: entry.size)
                    )
                )
                currentX += entry.size.width
            }
            maxUsedWidth = max(maxUsedWidth, currentX)
            currentY += rowHeight
            if rowIdx + 1 < rowIndices.count {
                currentY += verticalSpacing
            }
        }

        return Metrics(
            items: placed,
            size: CGSize(width: maxUsedWidth, height: currentY)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        measure(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = measure(
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
            subviews: subviews
        )
        for item in metrics.items {
            subviews[item.index].place(
                at: CGPoint(x: bounds.minX + item.frame.minX, y: bounds.minY + item.frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(item.frame.size)
            )
        }
    }
}
