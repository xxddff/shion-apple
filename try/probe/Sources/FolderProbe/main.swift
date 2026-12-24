// 有自己包名的小应用，用正式的代码盯一个文件夹，把收到的都写进日志。
// 用法：--pick <面板停在哪个文件夹> | --path <文件夹> | --resume 1，再加 --log <日志> --state <清单> [--quiet 秒]
import AppKit
import ShionMacSystem

func argument(_ name: String) -> String? { CommandLine.arguments.firstIndex(of: "--" + name).map { CommandLine.arguments[$0 + 1] } }
let log = URL(fileURLWithPath: argument("log")!), state = URL(fileURLWithPath: argument("state")!), start = Date.now
func say(_ text: String) {
    let line = String(format: "%7.2f  ", Date.now.timeIntervalSince(start)) + text + "\n"
    if let file = try? FileHandle(forWritingTo: log) { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() } else { try? Data(line.utf8).write(to: log) }
}

@MainActor func choose() throws -> WatchedFolder {
    if argument("resume") != nil { return try JSONDecoder().decode(WatchedFolder.self, from: Data(contentsOf: state)) }
    if let path = argument("path") { return try WatchedFolder(URL(fileURLWithPath: path)) }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.directoryURL = URL(fileURLWithPath: argument("pick")!)
    NSApp.activate(); say("面板出来了")
    guard panel.runModal() == .OK, let url = panel.url else { throw CocoaError(.userCancelled) }
    say("选了 \(url.path)")
    return try WatchedFolder(url)
}

@MainActor final class Probe: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let folder = try choose(), quiet = Double(argument("quiet") ?? "2")!
                // 开了又停，看停得干不干净
                if let times = argument("churn").flatMap(Int.init) {
                    for _ in 0..<times {
                        let watching = Task { for await _ in folder.watch(quiet: .seconds(quiet)) { break } }
                        if times == 1 { try await Task.sleep(for: .seconds(1)); say("叫停"); watching.cancel() }
                        await watching.value
                    }
                    say("开停 \(times) 次"); return
                }
                say("开始盯 \(folder.url?.path ?? "找不到")，以前收过 \(folder.files.count) 份")
                for await update in folder.watch(quiet: .seconds(quiet)) {
                    let words = update.changes.prefix(8).map { change in
                        switch change {
                        case .added(let file): "新 \(file.path)"
                        case .changed(let file): "改 \(file.path)"
                        case .moved(let from, let file): "搬 \(from) → \(file.path)"
                        case .replaced(let file): "换 \(file.path)"
                        case .gone(let file): "没 \(file.path)"
                        }
                    }
                    say("变化 \(update.changes.count)：\(words)；一共 \(update.folder.files.count) 份；没收 \(update.leftOut.mapValues(\.code))；整个的毛病 \(update.problem?.code ?? "无")；在 \(update.folder.url?.path ?? "？")")
                    try? JSONEncoder().encode(update.folder).write(to: state, options: .atomic)
                }
            } catch { say("没开成：\((error as NSError).domain) \((error as NSError).code) \(((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError).map { "\($0.domain) \($0.code)" } ?? "")") }
        }
    }
}

let probe = Probe()
NSApplication.shared.delegate = probe
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
