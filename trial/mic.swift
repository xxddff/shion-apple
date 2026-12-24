// 只问麦克风的小 App：先看系统记着什么，再去要，写进参数给的文件里。
import AppKit
import AVFoundation

let mark = "__MARK__"                                     // 几份各不一样，指纹就不一样，好比几次构建
let file = URL(filePath: CommandLine.arguments.last!)
var lines = ["这份是 \(mark)，机器上的麦克风：\(AVCaptureDevice.default(for: .audio)?.localizedName ?? "没有")"]
func note(_ line: String) { lines.append(line); try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8) }
func now() -> String {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .notDetermined: "还没问过"
    case .authorized: "允许"
    case .denied: "拒绝"
    case .restricted: "受限制"
    @unknown default: "不认识"
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        NSApp.activate()
        note("打开时系统记着：\(now())")
        let start = Date()
        AVCaptureDevice.requestAccess(for: .audio) { yes in
            note("回答：\(yes ? "允许" : "不允许")，\(String(format: "%.1f", Date().timeIntervalSince(start))) 秒，现在记着：\(now())")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
        }
    }
}
let delegate = Delegate()
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
