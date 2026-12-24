// 拿正式的接口走一遍：浮着一条面板，等一秒去取一样，把拿到的写下来。用法：<App> --take window|area|page|clipboard --out <前缀>，几样用逗号隔开；不给 --take 就等“服务”送来。
import AppKit
import ShionMacSystem

func option(_ name: String) -> String? { let a = CommandLine.arguments; return a.firstIndex(of: name).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
let out = option("--out") ?? NSTemporaryDirectory() + (Bundle.main.bundleIdentifier ?? "lib")
let began = Date.now
@MainActor func note(_ text: String) {
    let line = String(format: "%6.2f ", Date.now.timeIntervalSince(began)) + text + "\n"
    if let file = FileHandle(forWritingAtPath: out + ".txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() } else { try? line.write(toFile: out + ".txt", atomically: false, encoding: .utf8) }
}
@MainActor func describe(_ got: Taken) -> String {
    let what = switch got.content {
    case .image(let data): "图 \(data.count) 字节 \(NSBitmapImageRep(data: data).map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "看不懂")"
    case .selection(let text): "选中的那段「\(text)」"
    case .page(let text): "整页正文「\(text.prefix(80))」共 \(text.count) 字"
    case .address: "只有网址"
    case .text(let text): "剪贴板文字「\(text.prefix(80))」"
    case .files(let files): "文件 \(files.map { $0.lastPathComponent + " ← " + $0.path })"
    }
    if case .image(let data) = got.content { try? data.write(to: URL(filePath: out + ".png")) }
    return "\(what)，App \(got.app ?? "—")，标题 \(got.title ?? "—")，网址 \(got.address?.absoluteString ?? "—")"
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let panel = NSPanel(contentRect: NSRect(x: 442, y: 640, width: 628, height: 66), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        note("开了 \(Bundle.main.bundleIdentifier ?? "—")，\(ProcessInfo.processInfo.operatingSystemVersionString)")
        panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true; panel.level = .floating; panel.hidesOnDeactivate = false; panel.backgroundColor = .systemOrange
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
        guard let takes = option("--take") else { return }
        Task {
            @MainActor func pick(_ name: String) -> Task<Void, Never> {
                Task { @MainActor in
                    do throws(TakeError) {
                        if let got = try await ThisMac.take(.window) { note(name + "：" + describe(got)) } else { note(name + "：空的") }
                    } catch { note(name + "：没带成 \(error.problem.code) \(error.problem.params)") }
                }
            }
            if takes == "both" {        // 主窗和随手问都点了“选窗口”
                let one = pick("先点的"); try? await Task.sleep(for: .seconds(3)); let two = pick("后点的"); await one.value; note("先点的已经回来了"); await two.value
                note("完"); return NSApp.terminate(nil)
            }
            if takes == "late" {        // 选到一半，这次操作不要了
                let one = pick("不要了的"); try? await Task.sleep(for: .seconds(4)); one.cancel(); await one.value; try? await Task.sleep(for: .seconds(4))
                note("完"); return NSApp.terminate(nil)
            }
            for take in takes.split(separator: ",") {
                let source: ThisMac.Source = switch take { case "window": .window; case "page": .page; default: .clipboard }
                try? await Task.sleep(for: .seconds(1))
                if source == .clipboard { note("剪贴板里依次有 \((NSPasteboard.general.types ?? []).map(\.rawValue))") }
                note("按钮上写：浏览器 \(ThisMac.browser ?? "没有")，剪贴板 \(ThisMac.clipboard.map { "\($0)" } ?? "空的")")
                if option("--hide") != nil { panel.orderOut(nil) }
                do throws(TakeError) {
                    if let got = try await ThisMac.take(source) { note("拿到 " + describe(got)) } else { note("空的：用户取消了") }
                } catch { note("没带成 \(error.problem.code) \(error.problem.params)") }
                note("回来时：面板是键盘焦点 \(panel.isKeyWindow)，自己在前面 \(NSApp.isActive)")
                // 和速问的 showPanel() 一样再叫一次，看焦点回不回得来
                NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(500))
                note("再叫一次以后：面板是键盘焦点 \(panel.isKeyWindow)，自己在前面 \(NSApp.isActive)")
            }
            note("完"); NSApp.terminate(nil)
        }
    }
}
// 和真的 App 一样，在开场之前就登记
ThisMac.onSelection { note("服务送来 " + describe($0)) }
let delegate = Delegate()
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
