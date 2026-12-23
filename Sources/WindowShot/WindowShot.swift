import AppKit
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

public enum WindowShot {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        public init(_ text: String) { description = text }
    }

    /// 只问系统要本进程自己的窗口（macOS 14.4 起），看它是不是真的不要“屏幕录制”权限。
    @MainActor
    public static func own(_ window: NSWindow) async throws -> CGImage {
        let content: SCShareableContent = try await withCheckedThrowingContinuation { next in
            SCShareableContent.getCurrentProcessShareableContent { content, error in
                if let content { next.resume(returning: content) }
                else { next.resume(throwing: error ?? Failure("没有拿到自己的窗口")) }
            }
        }
        return try await capture(CGWindowID(window.windowNumber), in: content)
    }

    /// 截别的进程的窗口，要有“屏幕录制”权限。
    public static func other(_ id: CGWindowID) async throws -> CGImage {
        try await capture(id, in: SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true))
    }

    private static func capture(_ id: CGWindowID, in content: SCShareableContent) async throws -> CGImage {
        guard let target = content.windows.first(where: { $0.windowID == id }) else {
            throw Failure("看不到窗口 \(id)，只看到 \(content.windows.map(\.windowID))")
        }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * CGFloat(filter.pointPixelScale)).rounded())
        config.height = Int((filter.contentRect.height * CGFloat(filter.pointPixelScale)).rounded())
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// 旧接口，SDK 里已经不让直接调用，留作对照。
    public static func legacy(_ id: CGWindowID) -> CGImage? {
        typealias Call = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let onlyThisWindow: UInt32 = 1 << 3, noShadow: UInt32 = 1 << 0, bestResolution: UInt32 = 1 << 3
        return unsafeBitCast(symbol, to: Call.self)(.null, onlyThisWindow, id, noShadow | bestResolution)?.takeRetainedValue()
    }

    /// 现在仓库里的做法：让视图自己重画一遍，不经过窗口服务。
    @MainActor
    public static func cached(_ view: NSView) -> CGImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    public static func write(_ image: CGImage, to url: URL) throws {
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure("写不了 \(url.path)")
        }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw Failure("写不了 \(url.path)") }
    }
}
