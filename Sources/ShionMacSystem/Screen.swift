import AppKit
import CoreImage
import ScreenCaptureKit

/// 拍屏幕上的东西。
enum Screen {
    /// 用户在系统的选取器里点一个窗口，只拍那一个，所以系统不问“屏幕录制”权限。
    static func window() async throws(TakeError) -> Taken? {
        do { return try await WindowPicker().pick() } catch { throw TakeError(.windowFailed, ["error": "\((error as NSError).code)"]) }
    }

    /// 开一条流，只要第一帧。用 `SCScreenshotManager` 拍同一个窗口，系统反而要“屏幕录制”权限。
    @concurrent static func shot(of filter: SCContentFilter) async throws -> Taken {
        let settings = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
        settings.width = Int(filter.contentRect.width * scale); settings.height = Int(filter.contentRect.height * scale)
        settings.showsCursor = false; settings.ignoreShadowsSingleWindow = true; settings.shouldBeOpaque = true
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 1)      // 只要一张，窗口里在放视频也别每帧都转
        let frames = Frames(), stream = SCStream(filter: filter, configuration: settings, delegate: frames)
        try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: nil)
        try await stream.startCapture()
        // 窗口刚好关了、缩起来了，就不会再来画面，等 5 秒算没拍成
        let end = frames.pictures.continuation, late = Task { try await Task.sleep(for: .seconds(5)); end.finish(throwing: CancellationError()) }
        let first: Result<Data?, any Error>
        do { first = .success(try await frames.pictures.stream.first { _ in true }) } catch { first = .failure(error) }
        late.cancel(); try? await stream.stopCapture()
        guard let first = try first.get() else { throw CancellationError() }
        let window = filter.includedWindows.first
        return Taken(content: .image(first), app: window?.owningApplication?.applicationName, title: window?.title)
    }
}

/// 系统的选取器，由控制中心画出来，只让选一个窗口。
@MainActor final class WindowPicker: NSObject, SCContentSharingPickerObserver {
    /// 选取器全 App 只有一个，选好了谁都会收到。所以又开一次，前一次就算取消。
    private static var current: WindowPicker?
    private var done: CheckedContinuation<Taken?, any Error>?

    func pick() async throws -> Taken? {
        let picker = SCContentSharingPicker.shared
        var rules = SCContentSharingPickerConfiguration()
        rules.allowedPickerModes = .singleWindow
        rules.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap(\.self)     // 不然速问自己也在候选里
        picker.defaultConfiguration = rules
        Self.current?.giveUp(); Self.current = self
        picker.add(self); picker.isActive = true                                        // 不打开的话，叫了也不出来
        defer { picker.remove(self); if Self.current === self { Self.current = nil; picker.isActive = false } }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done = $0; picker.present(using: .window) }
        } onCancel: { Task { @MainActor in giveUp() } }
    }
    private func giveUp() { done?.resume(returning: nil); done = nil }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter                                         // 系统交过来以后只有这里用
        finish { try await Screen.shot(of: filter) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { finish { nil } }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) { finish { throw error } }

    private nonisolated func finish(_ result: @escaping @Sendable () async throws -> Taken?) {
        Task { @MainActor in
            guard let done else { return }
            self.done = nil                                                             // 先拿走再去拍：拍的时候系统要是又来叫一次，不能答两遍
            do { done.resume(returning: try await result()) } catch { done.resume(throwing: error) }
        }
    }
}

/// 流里来的画面，转成 PNG。
private final class Frames: NSObject, SCStreamOutput, SCStreamDelegate {
    let pictures = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // 刚开始会来没有画面的帧
        let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        guard info?[.status] as? Int == SCFrameStatus.complete.rawValue, let pixels = buffer.imageBuffer, let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let png = CIContext().pngRepresentation(of: CIImage(cvPixelBuffer: pixels), format: .RGBA8, colorSpace: sRGB) else { return }
        pictures.continuation.yield(png)
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { pictures.continuation.finish(throwing: error) }
}
