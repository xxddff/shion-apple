import Foundation
import AVFoundation
import Observation
import SwiftUI
import ShionProtocol
import ShionKit

/// Pure sidebar filtering and DomainTag grouping rules enforcing zero scratch-thread clutter.
public enum ShionThreadFilter {
    public struct DomainGroup: Identifiable, Sendable, Equatable {
        public var id: DomainTag { domain }
        public let domain: DomainTag, threads: [ThreadSummary]
    }
    public static func sidebarThreads(from threads: [ThreadSummary]) -> [ThreadSummary] {
        threads
            .filter { !($0.archived ?? false) && ($0.mode == .pinned || $0.originCardId != nil || $0.originInsightId != nil) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    public static func groupedByDomain(_ threads: [ThreadSummary]) -> [DomainGroup] {
        let eligible = sidebarThreads(from: threads)
        return DomainTag.allCases.compactMap { d in
            let m = eligible.filter { $0.domain == d }
            return m.isEmpty ? nil : DomainGroup(domain: d, threads: m)
        }
    }
}

/// Deduplicates PDF citation page jumps so streaming chat updates do not snap the reader's scroll position back.
public struct ShionPDFCitationJumpTracker: Sendable, Equatable {
    public private(set) var loadedFileURL: URL?
    public private(set) var lastAppliedCitationId: UUID?
    public init() {}

    public mutating func checkDocumentReload(fileURL: URL) -> Bool {
        guard loadedFileURL != fileURL else { return false }
        loadedFileURL = fileURL
        lastAppliedCitationId = nil
        return true
    }

    public mutating func pageToJump(for citationTarget: ShionCitationTarget?, documentPageCount: Int) -> Int? {
        guard let target = citationTarget,
              target.id != lastAppliedCitationId,
              let page = target.pageNumber,
              page >= 1,
              page <= documentPageCount else {
            return nil
        }
        lastAppliedCitationId = target.id
        return page
    }
}

/// Manages parallel `compareModels` selection pills capped at 3 models.
public enum ShionCompareModelSelection {
    public static let maxModels = 3
    public static func toggle(_ slot: ModelSlotId, in current: [ModelSlotId], maxCount: Int = maxModels) -> [ModelSlotId] {
        guard slot != .auto, slot != .azureTriage else { return current }
        if let idx = current.firstIndex(of: slot) { var c = current; c.remove(at: idx); return c }
        return current.count < maxCount ? current + [slot] : current
    }
}

/// Unified diff line classifier for reviewing staged self-extension code.
public struct ShionUnifiedDiffLine: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case fileHeader, hunkHeader, addition, deletion, context }
    public let id: Int, text: String, kind: Kind
    public static func parse(_ rawText: String) -> [ShionUnifiedDiffLine] {
        rawText.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { idx, sub in
            let l = String(sub)
            let k: Kind = (l.hasPrefix("+++") || l.hasPrefix("---")) ? .fileHeader : l.hasPrefix("@@") ? .hunkHeader : l.hasPrefix("+") ? .addition : l.hasPrefix("-") ? .deletion : .context
            return ShionUnifiedDiffLine(id: idx, text: l, kind: k)
        }
    }
}

/// Multiplatform (`macOS` & `iOS`) 1-tap AAC `.m4a` voice memo recorder feeding TUSKit -> VPS 2-stage audio pipeline.
@MainActor
@Observable
public final class ShionAudioRecorder {
    public private(set) var isRecording = false
    public private(set) var elapsedSeconds = 0
    public private(set) var isPaused = false
    public private(set) var requestingAccess = false
    @ObservationIgnored private let lease = UUID()
    @ObservationIgnored private var startGeneration: UInt64 = 0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var activeFileURL: URL?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    public init() {}

    public func startRecording() async throws {
        guard !isRecording, !requestingAccess else { return }
        try AudioCaptureLease.take(lease)
        defer { if !isRecording { AudioCaptureLease.release(lease) } }
        startGeneration &+= 1
        let generation = startGeneration
        requestingAccess = true
        defer { requestingAccess = false }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard generation == startGeneration, !Task.isCancelled else { throw CancellationError() }
        guard allowed else {
            throw NSError(domain: "ShionAudioRecorder", code: 2,
                userInfo: [NSLocalizedDescriptionKey: ShionL10n.string("audio.permission")])
        }
        isPaused = false
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shion-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        let rec = try AVAudioRecorder(url: url, settings: settings)
        guard rec.record() else { try? FileManager.default.removeItem(at: url); throw NSError(domain: "ShionAudioRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to start audio capture."]) }
        recorder = rec; activeFileURL = url; elapsedSeconds = 0; isRecording = true
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.isRecording, !self.isPaused, !Task.isCancelled else { return }
                self.elapsedSeconds += 1
            }
        }
    }

    /// Closing a floating panel must not continue collecting sound.
    /// The clip remains local until the user finishes or discards it.
    public func pauseForReview() {
        startGeneration &+= 1
        guard isRecording, !isPaused else { return }
        timerTask?.cancel()
        recorder?.pause()
        isPaused = true
    }

    public func discard() {
        startGeneration &+= 1
        guard isRecording, let url = stopRecording() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func stopRecording() -> URL? {
        isPaused = false
        timerTask?.cancel(); timerTask = nil; recorder?.stop(); recorder = nil; isRecording = false
        AudioCaptureLease.release(lease)
        defer { activeFileURL = nil }
        return activeFileURL
    }
}

struct RecordingControls: View {
    let recorder: ShionAudioRecorder
    @Environment(\.shionLanguage) private var lang

    var body: some View {
        HStack {
            Image(systemName: recorder.isPaused ? "pause.fill" : "record.circle").foregroundStyle(.red)
            Text(String(format: "%d:%02d", recorder.elapsedSeconds / 60, recorder.elapsedSeconds % 60))
                .monospacedDigit()
            Text(ShionL10n.string(recorder.isPaused ? "audio.paused" : "audio.notice", language: lang))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(role: .destructive) { recorder.discard() } label: { Image(systemName: "trash") }
                .accessibilityLabel(ShionL10n.string("audio.discard", language: lang))
        }
    }
}
