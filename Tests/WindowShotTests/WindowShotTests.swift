import AppKit
import DemoUI
import SwiftUI
import WindowShot
import XCTest

/// 窗口的搭法照着仓库里的 NativeWindowTests，只把取图那两行换掉。
@MainActor
final class WindowShotTests: XCTestCase {
    func testRealWindowInLightAndDark() async throws {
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
            host.sceneBridgingOptions = [.all]                              // 工具栏也交给系统画
            window.contentView = host
            window.setContentSize(NSSize(width: 1080, height: 735))
            window.center()
            try await bringForward(window)
            defer { window.close() }
            print("\(name)：前台 \(NSApp.isActive)，主窗口 \(window.isKeyWindow)，倍率 \(window.backingScaleFactor)")
            for round in 1...2 { try await save("h-test-\(name).\(round)") { try await picture(of: window) } }

            // 面板的底是玻璃，单独截没有东西可透；自己垫一张底，叠在一起截。
            let screen = try XCTUnwrap(window.screen)
            let paper = NSWindow(contentRect: window.frame.insetBy(dx: -40, dy: -40), styleMask: .borderless, backing: .buffered, defer: false)
            paper.isReleasedWhenClosed = false
            paper.contentView = NSHostingView(rootView: LinearGradient(colors: [.orange, .pink, .blue], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
            paper.order(.below, relativeTo: window.windowNumber)
            let panel = makeDemoPanel()
            panel.appearance = window.appearance
            panel.setFrameOrigin(NSPoint(x: window.frame.midX - 60, y: window.frame.minY - 26))
            panel.orderFrontRegardless()
            defer { panel.close(); paper.close() }
            try await settle(0.8)
            for round in 1...2 {
                try await save("h-test-\(name)-together.\(round)") { try await picture(of: [paper, window, panel], in: paper.frame, on: screen) }
            }
        }
    }

    private func save(_ name: String, _ body: () async throws -> CGImage) async throws {
        let clock = ContinuousClock(), start = clock.now
        let image = try await body()
        print("\(name) \(image.width)x\(image.height) 用时 \(clock.now - start)")
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try WindowShot.write(image, to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// 测试进程默认不算应用，要先变成普通应用才能到前台；不到前台，窗口会画成没激活的灰样子。
    private func bringForward(_ window: NSWindow) async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try await settle(1.5)
        window.makeFirstResponder(nil)
        try await settle(0.3)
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
