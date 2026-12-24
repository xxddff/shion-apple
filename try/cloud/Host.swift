// 假云盘的壳：Cloud <日志> add | signal | evict <编号> | remove
import AppKit
import FileProvider

let log = URL(fileURLWithPath: CommandLine.arguments[1]), domain = NSFileProviderDomain(identifier: .init("probe"), displayName: "Probe")
func say(_ text: String) { let old = (try? String(contentsOf: log, encoding: .utf8)) ?? ""; try? (old + text + "\n").write(to: log, atomically: true, encoding: .utf8) }
Task {
    do {
        switch CommandLine.arguments[2] {
        case "add":
            try? await NSFileProviderManager.remove(domain); try await NSFileProviderManager.add(domain)
            let manager = NSFileProviderManager(for: domain)!
            say("加好了：\(try await manager.getUserVisibleURL(for: .rootContainer).path)")
        case "signal": try await NSFileProviderManager(for: domain)!.signalEnumerator(for: .workingSet); say("告诉系统有变化了")
        case "evict": try await NSFileProviderManager(for: domain)!.evictItem(identifier: .init(CommandLine.arguments[3])); say("移除下载 \(CommandLine.arguments[3])")
        default: try await NSFileProviderManager.remove(domain); say("撤掉了")
        }
    } catch { say("\(CommandLine.arguments[2]) 没成：\(error)") }
    exit(0)
}
RunLoop.main.run()
