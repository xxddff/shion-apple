import AppKit
import CoreGraphics
import ScreenCaptureKit
import WindowShot

_ = NSApplication.shared            // 命令行工具要先连上窗口服务，不然 ScreenCaptureKit 会直接断言失败

func text(_ mode: CGDisplayMode) -> String {
    "\(mode.width)x\(mode.height) 点 / \(mode.pixelWidth)x\(mode.pixelHeight) 像素 / \(mode.refreshRate) Hz / 能用 \(mode.isUsableForDesktopGUI())"
}

func displays() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
    CGGetOnlineDisplayList(8, &ids, &count)
    return Array(ids.prefix(Int(count)))
}

func modes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
    CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary) as? [CGDisplayMode] ?? []
}

func windows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
}

func bounds(_ window: [String: Any]) -> CGRect {
    (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .null
}

/// 画一张 480x300 的桌面图：给一个颜色就是纯色，给几个就竖着排开。
func paint(_ colors: [String], to path: String) throws {
    let size = CGSize(width: 480, height: 300)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw WindowShot.Failure("画不了桌面图") }
    let width = size.width / CGFloat(colors.count)
    for (index, color) in colors.enumerated() {
        let value = Int(color, radix: 16) ?? 0
        context.setFillColor(red: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        context.fill(CGRect(x: CGFloat(index) * width, y: 0, width: width.rounded(.up), height: size.height))
    }
    guard let image = context.makeImage() else { throw WindowShot.Failure("画不了桌面图") }
    try WindowShot.write(image, to: URL(fileURLWithPath: path))
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "env":
    let workspace = NSWorkspace.shared
    print("降低透明度 \(workspace.accessibilityDisplayShouldReduceTransparency)，减弱动态 \(workspace.accessibilityDisplayShouldReduceMotion)，增强对比 \(workspace.accessibilityDisplayShouldIncreaseContrast)")
    print("外观 \(NSApp.effectiveAppearance.name.rawValue)，本进程能录屏 \(CGPreflightScreenCaptureAccess())，最前面的应用 \(workspace.frontmostApplication?.bundleIdentifier ?? "无")")
    for screen in NSScreen.screens {
        print("屏幕 \(screen.localizedName) \(screen.frame) 可用 \(screen.visibleFrame) 倍率 \(screen.backingScaleFactor) 色彩 \(screen.colorSpace?.localizedName ?? "?") 桌面 \(workspace.desktopImageURL(for: screen)?.path ?? "无")")
    }
case "modes":
    for id in displays() {
        print("显示器 \(id)，主屏 \(CGDisplayIsMain(id) != 0)，现在 \(CGDisplayCopyDisplayMode(id).map(text) ?? "无")")
        for mode in modes(id) { print("    \(text(mode))") }
    }
case "windows":
    for window in windows() {
        print(window[kCGWindowNumber as String] ?? "?", window[kCGWindowOwnerName as String] ?? "?", "层", window[kCGWindowLayer as String] ?? "?", bounds(window))
    }
case "window-id" where arguments.count == 2:
    let mine = windows().filter { ($0[kCGWindowOwnerPID as String] as? Int) == Int(arguments[1]) && ($0[kCGWindowLayer as String] as? Int) == 0 }
    guard let biggest = mine.max(by: { bounds($0).width * bounds($0).height < bounds($1).width * bounds($1).height }) else { exit(1) }
    print(biggest[kCGWindowNumber as String] ?? "")
case "paint" where arguments.count > 2:
    try paint(Array(arguments.dropFirst(2)), to: arguments[1])
case "desktop" where arguments.count == 2:
    for screen in NSScreen.screens {
        try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: arguments[1]), for: screen,
                                                  options: [.imageScaling: NSImageScaling.scaleAxesIndependently.rawValue, .allowClipping: true])
    }
case "set-mode" where arguments.count == 3:
    let id = CGMainDisplayID()
    guard let mode = modes(id).first(where: { $0.width == Int(arguments[1]) && $0.height == Int(arguments[2]) && $0.isUsableForDesktopGUI() }) else {
        print("没有这个模式")
        exit(1)
    }
    var change: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&change)
    CGConfigureDisplayWithDisplayMode(change, id, mode, nil)
    print("改显示模式，结果 \(CGCompleteDisplayConfiguration(change, .forSession).rawValue)：\(text(mode))")
case "sck" where arguments.count >= 3:
    let image = try await WindowShot.other(CGWindowID(arguments[1]) ?? 0, enlarge: arguments.count > 3 ? CGFloat(Double(arguments[3]) ?? 1) : 1)
    try WindowShot.write(image, to: URL(fileURLWithPath: arguments[2]))
    print("\(image.width)x\(image.height)")
default:
    print("用法：shot env | modes | windows | window-id <进程号> | paint <图> <颜色>… | desktop <图> | set-mode <宽> <高> | sck <窗口号> <图> [放大几倍]")
    exit(2)
}
