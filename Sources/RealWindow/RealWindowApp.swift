import AppKit
import DemoUI
import SwiftUI
import WindowShot

struct Options {
    static let current = Options(CommandLine.arguments)

    var name = "window"
    var out = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    var appearance: NSAppearance.Name?
    var size = NSSize(width: 1080, height: 735)
    var settle = 1.5
    var panel = false
    var focus = false
    var selfCapture = false

    init(_ arguments: [String]) {
        var rest = arguments.dropFirst()
        while let key = rest.popFirst() {
            switch key {
            case "--name": name = rest.popFirst() ?? name
            case "--out": out = URL(fileURLWithPath: rest.popFirst() ?? out.path, isDirectory: true)
            case "--appearance": appearance = rest.popFirst() == "dark" ? .darkAqua : .aqua
            case "--settle": settle = Double(rest.popFirst() ?? "") ?? settle
            case "--panel": panel = true
            case "--focus": focus = true
            case "--self-capture": selfCapture = true
            default: break
            }
        }
    }
}

@main
struct RealWindowApp: App {
    @NSApplicationDelegateAdaptor(Stage.self) private var stage

    var body: some Scene {
        Window("给山田的回信", id: "workspace") {
            DemoRoot(focusComposer: Options.current.focus).frame(minWidth: 780, minHeight: 540)
        }
        .defaultSize(width: 1080, height: 735)
        .windowStyle(.hiddenTitleBar)
    }
}

/// 把窗口摆好、等它画稳，再把窗口号和状态写给外面的脚本。
@MainActor
final class Stage: NSObject, NSApplicationDelegate {
    private let options = Options.current
    private var panel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let name = options.appearance { NSApp.appearance = NSAppearance(named: name) }
        NSApp.activate()
        Task { await run() }
    }

    private func run() async {
        guard let window = await mainWindow() else { return note("没有等到主窗口") }
        place(window)
        window.makeKeyAndOrderFront(nil)
        if options.panel { showPanel(beside: window) }
        await pause(options.settle)
        if !options.focus { window.makeFirstResponder(nil) }
        await pause(0.3)
        writeState(window)
        if options.selfCapture { await captureMyself(window) }
        FileManager.default.createFile(atPath: stateFile("done").path, contents: nil)
    }

    private func mainWindow() async -> NSWindow? {
        for _ in 0..<100 {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) { return window }
            await pause(0.1)
        }
        return nil
    }

    private func place(_ window: NSWindow) {
        guard let room = NSScreen.screens.first?.visibleFrame else { return }        // 第一块屏是有菜单栏的那块
        let size = NSSize(width: min(options.size.width, room.width), height: min(options.size.height, room.height))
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

    private func writeState(_ window: NSWindow) {
        let workspace = NSWorkspace.shared
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        let around = window.frame.insetBy(dx: -40, dy: -40)
        let state: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "window": window.windowNumber,
            "panel": panel?.windowNumber ?? 0,
            "frame": NSStringFromRect(window.frame),
            "region": "\(Int(around.minX)),\(Int(screenTop - around.maxY)),\(Int(around.width)),\(Int(around.height))",
            "scale": window.backingScaleFactor,
            "screen": window.screen.map { "\($0.localizedName) \(NSStringFromRect($0.frame))" } ?? "",
            "active": NSApp.isActive,
            "key": window.isKeyWindow,
            "main": window.isMainWindow,
            "appearance": window.effectiveAppearance.name.rawValue,
            "reduceTransparency": workspace.accessibilityDisplayShouldReduceTransparency,
            "screenRecordingAllowed": CGPreflightScreenCaptureAccess(),
        ]
        let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: stateFile("json"))
    }

    private func captureMyself(_ window: NSWindow) async {
        let id = CGWindowID(window.windowNumber)
        for round in 1...2 {
            await measure("self-sck.\(round)") { try await WindowShot.own(window) }
            await measure("self-legacy.\(round)") { WindowShot.legacy(id) }
            await measure("self-cache.\(round)") { window.contentView?.superview.flatMap { WindowShot.cached($0) } }
        }
        if let panel {
            await measure("self-sck-panel.1") { try await WindowShot.own(panel) }
            await measure("self-cache-panel.1") { panel.contentView.flatMap { WindowShot.cached($0) } }
        }
    }

    private func measure(_ method: String, _ body: @MainActor () async throws -> CGImage?) async {
        note("\(method) 开始")
        let clock = ContinuousClock(), start = clock.now
        do {
            let image = try await body()
            let took = clock.now - start
            guard let image else { return note("\(method) 没有图") }
            try WindowShot.write(image, to: options.out.appendingPathComponent("\(options.name).\(method).png"))
            note("\(method) \(image.width)x\(image.height) 用时 \(took)")
        } catch {
            note("\(method) 失败：\(error)")
        }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func stateFile(_ kind: String) -> URL { options.out.appendingPathComponent("state/\(options.name).\(kind)") }

    private func note(_ line: String) {
        let file = stateFile("txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
