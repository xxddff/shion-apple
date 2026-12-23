import AppKit
import DemoUI
import SwiftUI
import WindowShot

/// “-键 值”成对写在启动参数里，系统会自动放进 UserDefaults，不用自己拆。
struct Options {
    static let current = Options()
    private let given = UserDefaults.standard

    var name: String { given.string(forKey: "name") ?? "window" }
    var out: URL? { given.string(forKey: "out").map { URL(fileURLWithPath: $0, isDirectory: true) } }
    var look: NSAppearance.Name? { given.string(forKey: "look").map { $0 == "dark" ? .darkAqua : .aqua } }
    var bands: Bool { given.object(forKey: "bands") == nil || given.bool(forKey: "bands") }
    var panel: Bool { given.bool(forKey: "panel") }
    var caret: Bool { given.bool(forKey: "caret") }
    var backdrop: Bool { given.bool(forKey: "backdrop") }
    var selfCapture: Bool { given.bool(forKey: "selfCapture") }
}

@main
struct RealWindowApp: App {
    @NSApplicationDelegateAdaptor(Stage.self) private var stage

    var body: some Scene {
        Window("给山田的回信", id: "workspace") {
            DemoRoot(focusComposer: Options.current.caret, bands: Options.current.bands).frame(minWidth: 780, minHeight: 540)
        }
        .defaultSize(width: 1080, height: 735)
        .windowStyle(.hiddenTitleBar)
    }
}

/// 给了 -out 才摆窗口、写状态、自己截图。平常启动什么都不多做，和普通应用一样。
@MainActor
final class Stage: NSObject, NSApplicationDelegate {
    private let options = Options.current
    private var panel: NSPanel?
    private var backdrop: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let look = options.look { NSApp.appearance = NSAppearance(named: look) }
        if options.out != nil || options.panel { Task { await run() } }
    }

    private func run() async {
        guard let window = await mainWindow() else { return note("没有等到主窗口") }
        if options.out != nil {
            place(window, size: NSSize(width: 1080, height: 735))
            window.makeKeyAndOrderFront(nil)
        }
        if options.backdrop { showBackdrop(behind: window) }
        if options.panel { showPanel(beside: window) }
        guard options.out != nil else { return }
        await pause(1.5)
        if options.caret {
            if let editor = window.firstResponder as? NSTextView { editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0)) }
        } else {
            window.makeFirstResponder(nil)
        }
        await pause(0.3)
        writeState(window)
        if options.selfCapture { await captureMyself(window) }
        if let done = file("state/\(options.name).done") { FileManager.default.createFile(atPath: done.path, contents: nil) }
    }

    private func mainWindow() async -> NSWindow? {
        for _ in 0..<100 {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) { return window }
            await pause(0.1)
        }
        return nil
    }

    private func place(_ window: NSWindow, size: NSSize) {
        guard let room = NSScreen.screens.first?.visibleFrame else { return }        // 第一块屏是有菜单栏的那块
        let size = NSSize(width: min(size.width, room.width), height: min(size.height, room.height))
        let origin = NSPoint(x: (room.midX - size.width / 2).rounded(), y: (room.midY - size.height / 2).rounded())
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// 面板一半压在窗口上，一半落在桌面上。
    private func showPanel(beside window: NSWindow) {
        let panel = makeDemoPanel()
        panel.setFrameOrigin(NSPoint(x: window.frame.midX - 60, y: window.frame.minY - 26))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    /// 自己铺一张“桌面”垫在窗口底下，这样透出来的颜色不看机器上是什么壁纸。
    private func showBackdrop(behind window: NSWindow) {
        guard let screen = window.screen else { return }
        let sheet = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: LinearGradient(colors: [.orange, .pink, .blue], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
        sheet.order(.below, relativeTo: window.windowNumber)
        backdrop = sheet
    }

    private func around(_ window: NSWindow) -> NSRect { window.frame.insetBy(dx: -40, dy: -40) }

    private func writeState(_ window: NSWindow) {
        let workspace = NSWorkspace.shared
        let area = around(window), top = NSScreen.screens.first?.frame.maxY ?? 0
        let state: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "window": window.windowNumber,
            "panel": panel?.windowNumber ?? 0,
            "frame": NSStringFromRect(window.frame),
            "region": "\(Int(area.minX)),\(Int(top - area.maxY)),\(Int(area.width)),\(Int(area.height))",
            "scale": window.backingScaleFactor,
            "active": NSApp.isActive,
            "key": window.isKeyWindow,
            "appearance": window.effectiveAppearance.name.rawValue,
            "reduceTransparency": workspace.accessibilityDisplayShouldReduceTransparency,
            "screenRecordingAllowed": CGPreflightScreenCaptureAccess(),
            "firstResponder": window.firstResponder.map { String(describing: type(of: $0)) } ?? "",
        ]
        guard let target = file("state/\(options.name).json") else { return }
        try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]).write(to: target)
    }

    private func captureMyself(_ window: NSWindow) async {
        for round in 1...2 {
            await measure("self-sck.\(round)") { try await picture(of: window) }
            await measure("self-cache.\(round)") { window.contentView?.superview.flatMap { WindowShot.cached($0) } }
        }
        if let backdrop, let screen = window.screen {
            let all = [backdrop, window, panel].compactMap { $0 }
            for round in 1...2 {
                await measure("self-together.\(round)") { try await picture(of: all, in: self.around(window), on: screen) }
            }
        }
    }

    private func measure(_ method: String, _ body: @MainActor () async throws -> CGImage?) async {
        note("\(method) 开始")
        let clock = ContinuousClock(), start = clock.now
        do {
            let image = try await body()
            let took = clock.now - start
            guard let image, let target = file("\(options.name).\(method).png") else { return note("\(method) 没有图") }
            try WindowShot.write(image, to: target)
            note("\(method) \(image.width)x\(image.height) 用时 \(took)")
        } catch {
            note("\(method) 失败：\(error)")
        }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func file(_ path: String) -> URL? { options.out?.appendingPathComponent(path) }

    private func note(_ line: String) {
        guard let target = file("state/\(options.name).txt") else { return }
        let old = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: target, atomically: true, encoding: .utf8)
    }
}
