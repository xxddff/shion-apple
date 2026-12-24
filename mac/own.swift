// own add <队列> <文件...>          放进队列
// own hash <文件>                    算编号要多久
// own run <队列> <http://…/files>   把队列送完；中间随便杀
import CryptoKit
import Foundation
import Synchronization

@main struct Own {
    // WAITS=1、TIMEOUT=n：换掉会话的两个设置，看没动静时的差别
    static func uploader(_ files: URL) -> Uploader {
        let environment = ProcessInfo.processInfo.environment
        guard environment["WAITS"] != nil || environment["TIMEOUT"] != nil else { return Uploader(files: files) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = environment["WAITS"] != nil
        if let seconds = environment["TIMEOUT"].flatMap(Double.init) { configuration.timeoutIntervalForRequest = seconds }
        return Uploader(files: files, session: URLSession(configuration: configuration))
    }
    static func main() async throws {
        let arguments = CommandLine.arguments, began = Date()
        let queue = UploadQueue(folder: URL(filePath: arguments[2]), uploader: uploader(URL(string: arguments.count > 3 && arguments[1] == "run" ? arguments[3] : "http://127.0.0.1/")!))
        @Sendable func say(_ text: String) { print(String(format: "%7.2f  %@", Date().timeIntervalSince(began), text)); fflush(stdout) }
        if arguments[1] == "add" {
            for file in arguments.dropFirst(3) { _ = try queue.add(URL(filePath: file)) }
            return say("放进 \(arguments.count - 3) 个")
        }
        if arguments[1] == "hash" {
            let data = try Data(contentsOf: URL(filePath: arguments[2]), options: .alwaysMapped)
            let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return say("\(data.count / 1_000_000) MB 算编号用的时间，\(id.prefix(16))")
        }
        let shown = Mutex<[String: Int]>([:]), good = Atomic<Int>(0), bad = Atomic<Int>(0)
        let quiet = ProcessInfo.processInfo.environment["QUIET"] != nil
        let places = queue.waiting, name = Dictionary(uniqueKeysWithValues: places.map { ($0, (try? FileManager.default.contentsOfDirectory(atPath: $0.path).first) ?? "?") })
        await queue.run(places) { file, sent, size in
            let tenth = size > 0 ? sent * 10 / size : 10, name = file.lastPathComponent
            let changed = shown.withLock { let old = $0[name]; $0[name] = tenth; return old != tenth }
            if changed && !quiet { say("\(name) \(tenth * 10)% \(sent)/\(size)") }
        } finished: { place, result in
            switch result {
            case .success(let id): good.add(1, ordering: .relaxed); if !quiet { say("\(name[place]!) 送到 \(id.prefix(16))") }
            case .failure(let error): bad.add(1, ordering: .relaxed); say("\(name[place]!) 不成：\(error)")
            }
        }
        var usage = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        say("完：成 \(good.load(ordering: .relaxed)) 不成 \(bad.load(ordering: .relaxed)) 内存峰值 \(usage.ri_lifetime_max_phys_footprint / 1_000_000) MB")
    }
}
