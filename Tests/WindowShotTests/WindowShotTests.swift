import AppKit
import DemoUI
import SwiftUI
import WindowShot
import XCTest

/// 窗口的搭法照着仓库里的 NativeWindowTests，只把取图那两行换掉。
@MainActor
final class WindowShotTests: XCTestCase {
    func testRealWindowInLightAndDark() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 735),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: appearance)
            let host = NSHostingView(rootView: DemoRoot())
            host.sizingOptions = []
            host.sceneBridgingOptions = [.all]
            window.contentView = host
            window.setContentSize(NSSize(width: 1080, height: 735))
            window.center()
            app.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            try await settle(1.5)
            window.makeFirstResponder(nil)
            try await settle(0.3)
            print("\(name)：前台 \(app.isActive)，主窗口 \(window.isKeyWindow)，倍率 \(window.backingScaleFactor)，尺寸 \(window.frame)，能录屏 \(CGPreflightScreenCaptureAccess())")

            for round in 1...2 {
                let clock = ContinuousClock(), start = clock.now
                let image = try await WindowShot.own(window)
                print("\(name)：第 \(round) 张 \(image.width)x\(image.height) 用时 \(clock.now - start)")
                if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
                    try WindowShot.write(image, to: URL(fileURLWithPath: folder).appendingPathComponent("h-test-\(name).self-sck.\(round).png"))
                }
            }
        }
    }

    /// 测试进程没有跑 NSApp.run()，激活、成为主窗口这些事件要自己取出来派发。
    private func settle(_ seconds: Double) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            while let event = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
