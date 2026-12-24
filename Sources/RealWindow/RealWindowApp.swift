import AppKit
import DemoUI
import SwiftUI

/// 演示参数写成“-键 值”，系统会自动放进 UserDefaults，不用自己拆：open -n App.app --args -panel YES -bands NO
@main
struct RealWindowApp: App {
    @NSApplicationDelegateAdaptor(Stage.self) private var stage

    var body: some Scene {
        Window("给山田的回信", id: "workspace") {
            DemoRoot(bands: UserDefaults.standard.object(forKey: "bands") == nil || UserDefaults.standard.bool(forKey: "bands"),
                     sidebarBar: UserDefaults.standard.bool(forKey: "sidebarBar"))
                .frame(minWidth: 780, minHeight: 540)
        }
        .defaultSize(width: 1080, height: 735)
        .windowStyle(.hiddenTitleBar)
    }
}

@MainActor
final class Stage: NSObject, NSApplicationDelegate {
    private var panel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.bool(forKey: "panel") { Task { await showPanel() } }
    }

    /// 面板一半压在窗口上，一半落在桌面上。
    private func showPanel() async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { continue }
            let panel = makeDemoPanel()
            panel.setFrameOrigin(NSPoint(x: window.frame.midX - 60, y: window.frame.minY - 26))
            panel.orderFrontRegardless()
            self.panel = panel
            return
        }
    }
}
