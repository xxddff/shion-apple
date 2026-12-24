import AppKit
import DemoUI
import SwiftUI
import WindowShot
import XCTest

/// 窗口的搭法照着仓库里的 NativeWindowTests，只把取图那两行换掉。
@MainActor
final class WindowShotTests: XCTestCase {
    func testWindowAloneAndOverABackdrop() async throws {
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 735),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: look)
            let host = NSHostingView(rootView: DemoRoot())
            host.sizingOptions = []
            host.sceneBridgingOptions = [.all]                              // 工具栏也交给系统画
            window.contentView = host
            window.setContentSize(NSSize(width: 1080, height: 735))
            window.center()

            // 测试进程默认不算应用，要先变成普通应用才能到前台；不到前台，窗口会画成没激活的灰样子。
            NSApplication.shared.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            try await settle(1.5)
            window.makeFirstResponder(nil)
            XCTAssertTrue(NSApp.isActive && window.isKeyWindow)
            try save(try await picture(of: window), as: "test-\(name)-window")

            // 侧栏和玻璃面板要透出背后的颜色：自己垫一张底，叠在一起截。
            let screen = try XCTUnwrap(window.screen)
            let backdrop = NSWindow(contentRect: window.frame.insetBy(dx: -40, dy: -40), styleMask: .borderless, backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.contentView = NSHostingView(rootView: LinearGradient(colors: [.orange, .pink, .blue], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
            backdrop.order(.below, relativeTo: window.windowNumber)
            let panel = makeDemoPanel()
            panel.appearance = window.appearance
            panel.setFrameOrigin(NSPoint(x: window.frame.midX - 60, y: window.frame.minY - 26))
            panel.orderFrontRegardless()
            defer { panel.close(); backdrop.close() }
            try await settle(0.8)
            try save(try await picture(of: [backdrop, window, panel], in: backdrop.frame, on: screen), as: "test-\(name)-together")
        }
    }

    private func save(_ image: CGImage, as name: String) throws {
        print("\(name)：\(image.width)x\(image.height)")
        guard let folder = ProcessInfo.processInfo.environment["OUT"] else { return }
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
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
