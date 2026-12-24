// TusTry <http://…/files> <存放目录> <每段多大> <会话: fg 或后台会话名> <最多等几秒> [文件...]
//   RETRY=1  失败之后过一秒再叫它重试一次，应用自己得补上的那部分
//   LEAVE=n  n 秒后直接退出
import Foundation
@preconcurrency import TUSKit

let began = Date()
func say(_ text: String) { print(String(format: "%7.2f  %@", Date().timeIntervalSince(began), text)); fflush(stdout) }

@MainActor final class Watcher: @preconcurrency TUSClientDelegate {
    var names: [UUID: String] = [:], tenth: [UUID: Int] = [:], waiting = Set<UUID>(), failures: [UUID: Int] = [:]
    var good = 0, bad = 0
    let retry = ProcessInfo.processInfo.environment["RETRY"] != nil, quiet = ProcessInfo.processInfo.environment["QUIET"] != nil
    func name(_ id: UUID, _ context: [String: String]?) -> String { names[id] ?? context?["name"] ?? String(id.uuidString.prefix(8)) }
    func didStartUpload(id: UUID, context: [String: String]?, client: TUSClient) { if !quiet { say("\(name(id, context)) 开始") } }
    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient) {
        waiting.remove(id); good += 1; if !quiet { say("\(name(id, context)) 送到 \(url.lastPathComponent.prefix(8))") }; check()
    }
    func uploadFailed(id: UUID, error: any Error, context: [String: String]?, client: TUSClient) {
        failures[id, default: 0] += 1
        if !quiet || !retry { say("\(name(id, context)) 失败第 \(failures[id]!) 次：\(String(describing: error).prefix(230))") }
        guard retry, failures[id]! < 60 else { waiting.remove(id); bad += 1; return check() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            do { if try !client.retry(id: id) { say("\(self.name(id, context)) 重试没接上"); self.waiting.remove(id); self.bad += 1; self.check() } } catch { say("重试报错 \(error)") }
        }
    }
    func fileError(error: TUSClientError, client: TUSClient) { say("文件出错：\(String(describing: error).prefix(200))") }
    func totalProgress(bytesUploaded: Int, totalBytes: Int, client: TUSClient) {}
    func progressFor(id: UUID, context: [String: String]?, bytesUploaded: Int, totalBytes: Int, client: TUSClient) {
        let now = bytesUploaded * 10 / max(totalBytes, 1); if tenth[id] != now { tenth[id] = now; if !quiet { say("\(name(id, context)) \(now * 10)%") } }
    }
    func check() { if waiting.isEmpty { say("完：成 \(good) 不成 \(bad)"); exit(bad == 0 ? 0 : 1) } }
}

let arguments = CommandLine.arguments, watcher = Watcher()
let configuration: URLSessionConfiguration = arguments[4] == "fg" ? .ephemeral : .background(withIdentifier: arguments[4])
let client = try TUSClient(server: URL(string: arguments[1])!, sessionIdentifier: arguments[4], sessionConfiguration: configuration,
                           storageDirectory: URL(filePath: arguments[2], directoryHint: .isDirectory).absoluteURL, chunkSize: Int(arguments[3])!)
client.delegate = watcher
let kept = client.start()
for (id, context) in kept { watcher.waiting.insert(id); watcher.names[id] = context?["name"] }
if !kept.isEmpty { say("接着送上次的 \(kept.count) 个") }
for file in arguments.dropFirst(6) {
    do {
        let url = URL(filePath: file), id = try client.uploadFileAt(filePath: url, context: ["name": url.lastPathComponent])
        watcher.waiting.insert(id); watcher.names[id] = url.lastPathComponent
    } catch { say("\(file) 没收下：\(error)"); watcher.bad += 1 }
}
if watcher.waiting.isEmpty { say("没有要送的"); exit(0) }
if let seconds = ProcessInfo.processInfo.environment["LEAVE"] { DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)!) { say("直接退出"); exit(0) } }
DispatchQueue.main.asyncAfter(deadline: .now() + Double(arguments[5])!) { say("等到头了，还有 \(watcher.waiting.count) 个没完：成 \(watcher.good) 不成 \(watcher.bad)"); exit(2) }
dispatchMain()
