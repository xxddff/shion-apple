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
    private var shooting: Task<Void, Never>?

    func pick() async throws -> Taken? {
        let picker = SCContentSharingPicker.shared
        var rules = SCContentSharingPickerConfiguration()
        rules.allowedPickerModes = .singleWindow
        rules.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap(\.self)     // 不然速问自己也在候选里
        picker.defaultConfiguration = rules
        return try await wait {
            picker.add(self); picker.isActive = true; picker.present(using: .window)    // 不打开的话，叫了也不出来
        } end: { isLast in
            picker.remove(self); if isLast { picker.isActive = false }
        }
    }

    /// 等用户选完、拍好。又开了一次，或者任务取消了，就是空的。isLast：后面没有别人接着在用。
    func wait(_ begin: () -> Void, end: (_ isLast: Bool) -> Void) async throws -> Taken? {
        Self.current?.giveUp(); Self.current = self
        defer { let isLast = Self.current === self; if isLast { Self.current = nil }; end(isLast) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done = $0; begin() }
        } onCancel: { Task { @MainActor in giveUp() } }
    }
    /// 不要了：正在拍的也停下，拍出来了也不给。系统的选取画面程序收不掉，留着等用户按 Esc，这时再选也没人收。
    private func giveUp() { shooting?.cancel(); answer(.success(nil)) }
    private func answer(_ result: Result<Taken?, any Error>) { done?.resume(with: result); done = nil }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter                                         // 系统交过来以后只有这里用
        finish { try await Screen.shot(of: filter) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { finish { nil } }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) { finish { throw error } }

    nonisolated func finish(_ result: @escaping @Sendable () async throws -> Taken?) {
        Task { @MainActor in
            guard done != nil, shooting == nil else { return }                          // 拍的时候系统要是又来叫一次，不拍第二张
            shooting = Task { do { answer(.success(try await result())) } catch { answer(.failure(error)) } }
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
