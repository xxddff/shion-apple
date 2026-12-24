// 假云盘的壳。另抄一份叫 Reader，替用户打开文件：命令行里的程序一概不许触发下载，正常打开的 App 才行。
// 用法：Cloud <日志> add | signal | evict <编号> | remove | list <文件夹> | read <文件…>
import AppKit
import FileProvider

let log = URL(fileURLWithPath: CommandLine.arguments[1]), domain = NSFileProviderDomain(identifier: .init("probe"), displayName: "Probe")
func say(_ text: String) { let old = (try? String(contentsOf: log, encoding: .utf8)) ?? ""; try? (old + text + "\n").write(to: log, atomically: true, encoding: .utf8) }
func list(_ folder: String) throws {
    for name in try FileManager.default.contentsOfDirectory(atPath: folder).sorted() {
        var st = stat(); lstat(folder + "/" + name, &st)
        let added = try? URL(filePath: folder + "/" + name).resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate
        let time = { (t: Double) in Date(timeIntervalSince1970: t).formatted(.iso8601.time(includingFractionalSeconds: true)) }
        say("  \(name)：编号 \(st.st_ino) 创建 \(time(Double(st.st_birthtimespec.tv_sec))) 改动 \(time(Double(st.st_mtimespec.tv_sec))) 状态 \(time(Double(st.st_ctimespec.tv_sec))) 放进 \(added.map { time($0.timeIntervalSince1970) } ?? "无") 大小 \(st.st_size) 块 \(st.st_blocks) \(st.st_flags & UInt32(SF_DATALESS) != 0 ? "没下载" : "在本机")")
    }
}
Task {
    do {
        switch CommandLine.arguments[2] {
        case "add":
            try? await NSFileProviderManager.remove(domain); try await NSFileProviderManager.add(domain)
            let manager = NSFileProviderManager(for: domain)!
            say("加好了：\(try await manager.getUserVisibleURL(for: .rootContainer).path)")
        case "signal": try await NSFileProviderManager(for: domain)!.signalEnumerator(for: .workingSet); say("告诉系统有变化了")
        case "evict": try await NSFileProviderManager(for: domain)!.evictItem(identifier: .init(CommandLine.arguments[3])); say("移除下载 \(CommandLine.arguments[3])")
        case "list": say("开关 \(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS))"); try list(CommandLine.arguments[3])
        case "read": for path in CommandLine.arguments.dropFirst(3) { say("读到 \(try String(contentsOfFile: path, encoding: .utf8))") }
        default: try await NSFileProviderManager.remove(domain); say("撤掉了")
        }
    } catch { say("\(CommandLine.arguments[2]) 没成：\(error)") }
    say("完")
    exit(0)
}
RunLoop.main.run()
