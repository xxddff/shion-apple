// own add <队列> <文件...>          放进队列
// own run <队列> <http://…/files>   把队列送完；中间随便杀
import Foundation
import Synchronization

@main struct Own {
    static func main() async throws {
        let arguments = CommandLine.arguments, began = Date()
        let queue = UploadQueue(folder: URL(filePath: arguments[2]), uploader: Uploader(files: URL(string: arguments.count > 3 && arguments[1] == "run" ? arguments[3] : "http://127.0.0.1/")!, session: Uploader.session))
        @Sendable func say(_ text: String) { print(String(format: "%7.2f  %@", Date().timeIntervalSince(began), text)); fflush(stdout) }
        if arguments[1] == "add" {
            for file in arguments.dropFirst(3) { try queue.add(URL(filePath: file)) }
            return say("放进 \(arguments.count - 3) 个")
        }
        let shown = Mutex<[String: Int]>([:]), good = Atomic<Int>(0), bad = Atomic<Int>(0)
        let quiet = ProcessInfo.processInfo.environment["QUIET"] != nil
        await queue.run { file, sent, size in
            let tenth = size > 0 ? sent * 10 / size : 10, name = file.lastPathComponent
            let changed = shown.withLock { let old = $0[name]; $0[name] = tenth; return old != tenth }
            if changed && !quiet { say("\(name) \(tenth * 10)% \(sent)/\(size)") }
        } finished: { file, result in
            switch result {
            case .success(let id): good.add(1, ordering: .relaxed); if !quiet { say("\(file.lastPathComponent) 送到 \(id.prefix(16))") }
            case .failure(let error): bad.add(1, ordering: .relaxed); say("\(file.lastPathComponent) 不成：\(error)")
            }
        }
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        say("完：成 \(good.load(ordering: .relaxed)) 不成 \(bad.load(ordering: .relaxed)) 内存峰值 \(usage.ru_maxrss / 1_000_000) MB")
    }
}
