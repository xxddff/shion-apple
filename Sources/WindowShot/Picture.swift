import AppKit
@preconcurrency import ScreenCaptureKit

// 截本进程自己的窗口。经过窗口服务合成，所以系统材质、玻璃、工具栏都在；
// 只问系统要自己的窗口，不要“屏幕录制”权限（macOS 14.4 起）。测试里直接用这两个函数就行。

/// 只截这一个窗口，不带阴影，背后是什么都不影响。
@MainActor
public func picture(of window: NSWindow) async throws -> CGImage {
    let content = try await SCShareableContent.currentProcess
    guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
        throw CocoaError(.featureUnsupported)
    }
    let filter = SCContentFilter(desktopIndependentWindow: target)
    return try await take(filter, size: filter.contentRect.size, scale: window.backingScaleFactor)
}

/// 把几个自己的窗口叠在一起截 region 这一块。玻璃和侧栏要透出背后的颜色时用：背后那张底也开成自己的窗口，一起给进来。
@MainActor
public func picture(of windows: [NSWindow], in region: NSRect, on screen: NSScreen) async throws -> CGImage {
    let content = try await SCShareableContent.currentProcess
    let ids = Set(windows.map { CGWindowID($0.windowNumber) })
    let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    guard let display = content.displays.first(where: { $0.displayID == number }) else { throw CocoaError(.featureUnsupported) }
    let filter = SCContentFilter(display: display, including: content.windows.filter { ids.contains($0.windowID) })
    let fromTop = CGRect(x: region.minX - screen.frame.minX, y: screen.frame.maxY - region.maxY, width: region.width, height: region.height)
    return try await take(filter, size: region.size, scale: screen.backingScaleFactor, part: fromTop)
}

@MainActor
private func take(_ filter: SCContentFilter, size: CGSize, scale: CGFloat, part: CGRect? = nil) async throws -> CGImage {
    let config = SCStreamConfiguration()
    if let part { config.sourceRect = part }
    config.width = Int((size.width * scale).rounded())
    config.height = Int((size.height * scale).rounded())
    config.captureResolution = .best
    config.ignoreShadowsSingleWindow = part == nil
    config.showsCursor = false
    config.colorSpaceName = CGColorSpace.sRGB
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
}
