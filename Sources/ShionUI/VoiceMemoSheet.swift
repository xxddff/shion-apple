import Foundation
import SwiftUI
import ShionKit
import ShionProtocol
#if os(macOS)
import AppKit
#endif

/// Only this explicit flow creates a recording. Dictation never invokes it.
struct VoiceMemoSheet: View {
    let store: ShionStore
    let attachTo: ShionComposerDraft?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shionLanguage) private var lang
    @Environment(\.scenePhase) private var scene
    @State private var recorder = ShionAudioRecorder()
    @State private var recorded: URL?
    @State private var progress = 0.0
    @State private var uploading = false
    @State private var error: String?

    private func tr(_ key: String) -> String { ShionL10n.string(key, language: lang) }

    var body: some View {
        VStack(spacing: 17) {
            Image(systemName: recorder.isRecording ? "waveform" : "waveform.badge.mic")
                .font(.system(size: 28, weight: .medium)).foregroundStyle(recorder.isRecording ? Color.red : Color.accentColor)
            Text(tr("memo.title")).font(.headline)
            Text(String(format: "%02d:%02d", recorder.elapsedSeconds / 60, recorder.elapsedSeconds % 60))
                .font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit()
            Text(tr("memo.notice")).font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                VStack(spacing: 6) {
                    Text(error).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    if let recorded {
                        Text(tr("memo.keep_copy")).font(.caption).foregroundStyle(.secondary)
                        Button(tr("memo.show_recording")) {
                            NSWorkspace.shared.activateFileViewerSelecting([recorded])
                        }
                        .buttonStyle(.link).accessibilityIdentifier("shion.memo.reveal")
                    }
                    #endif
                }
            }
            if uploading { ProgressView(value: progress) }
            HStack(spacing: 12) {
                Button(tr(recorder.isRecording || recorded != nil ? "audio.discard" : "threads.cancel")) {
                    cleanup(); dismiss()
                }.disabled(uploading)
                if let recorded {
                    Button(tr(attachTo == nil ? "memo.upload" : "memo.attach")) { upload(recorded) }
                        .buttonStyle(.borderedProminent).disabled(uploading).accessibilityIdentifier("shion.memo.upload")
                } else if recorder.isRecording {
                    Button(tr("memo.stop")) { finish() }.buttonStyle(.borderedProminent)
                } else {
                    Button(tr("memo.record")) {
                        error = nil
                        Task {
                            do { try await recorder.startRecording() }
                            catch is CancellationError {} catch { self.error = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent).disabled(recorder.requestingAccess || store.isDemoPreview)
                    .accessibilityIdentifier("shion.memo.record")
                }
            }
        }
        .padding(28).frame(idealWidth: 380, maxWidth: 480)
        .onChange(of: scene) { _, value in if value == .background { finish() } }
        .onChange(of: store.endpointGeneration) { _, _ in cleanup(); dismiss() }
        .onDisappear { if !uploading { cleanup() } }
        .interactiveDismissDisabled(recorder.isRecording || uploading || recorded != nil)
    }

    private func finish() {
        if recorder.isRecording { recorded = recorder.stopRecording() }
        else { recorder.pauseForReview() }
    }

    private func cleanup() {
        recorder.discard()
        if let recorded { try? FileManager.default.removeItem(at: recorded) }
        recorded = nil
    }

    private func upload(_ url: URL) {
        let generation = store.endpointGeneration
        uploading = true
        progress = 0
        error = nil
        Task {
            defer { uploading = false }
            do {
                guard generation == store.endpointGeneration else { return }
                let ref = try await store.uploadAttachment(fileURL: url, sourceHint: .voiceMemo) { value in
                    Task { @MainActor in progress = value.fractionCompleted }
                }
                guard generation == store.endpointGeneration else { return }
                attachTo?.stagedAttachments.append(ref)
                cleanup(); dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
