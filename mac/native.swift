// 只用系统自带的续传。
//   native up   <地址> <文件> <续传数据>            前台会话；失败把续传数据写到第三个参数，下次有就接着传
//   native bg   <地址> <文件> <会话名> <留几秒>      后台会话；留几秒之后直接退出，不等
//   native join <会话名> <最多等几秒>                另一个进程接回同一个后台会话
//   native chunks <地址> <目录> <会话名> <几条连接>  后台会话：目录里切好的每一段各是一个任务，按名字排好，全交出去就退出
//   native handover <http://…/files> <文件> <从哪儿起> <会话名> <放小段的目录> <每段多大>   自己那套方案：退出前把剩下的交给后台会话
//   环境变量 DIGEST：建立上传时带上的内容编号
//   环境变量 TIMEOUT：多少秒没动静算超时
//   native hold <地址> <文件> <续传数据> <几秒后暂停>  主动暂停，拿到续传数据就退出
import CryptoKit
import Foundation

let began = Date()
func say(_ text: String) {
    print(String(format: "%7.2f  %@", Date().timeIntervalSince(began), text)); fflush(stdout)
}

final class Watcher: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate, @unchecked Sendable {
    let finished = DispatchSemaphore(value: 0)
    var resume: URL?
    private var lastPercent = -1
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceiveInformationalResponse response: HTTPURLResponse) {
        say("提示 \(response.statusCode) \(response.allHeaderFields)")
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let percent = totalBytesExpectedToSend > 0 ? Int(totalBytesSent * 10 / totalBytesExpectedToSend) * 10 : -1
        if percent != lastPercent { lastPercent = percent; say("已发 \(percent)% \(totalBytesSent)/\(totalBytesExpectedToSend)") }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error = error as? URLError {
            say("失败 \(error.code.rawValue) \(error.localizedDescription) 续传数据 \(error.uploadTaskResumeData?.count ?? -1) 字节")
            if let data = error.uploadTaskResumeData, let resume { try? data.write(to: resume) }
        } else {
            let answer = task.response as? HTTPURLResponse
            say("结束 状态 \(answer?.statusCode ?? -1) 错误 \(String(describing: error)) 共发 \(task.countOfBytesSent) 期待 \(task.countOfBytesExpectedToSend)")
        }
        finished.signal()
    }
    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) { say("等网络") }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { say("后台事件都交完了") }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) { say("会话失效 \(String(describing: error))") }
}

let arguments = CommandLine.arguments
let watcher = Watcher()
func request(_ address: String) -> URLRequest {
    var request = URLRequest(url: URL(string: address)!)
    request.httpMethod = "POST"
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    if let digest = ProcessInfo.processInfo.environment["DIGEST"] { request.setValue(digest, forHTTPHeaderField: "Shion-Digest") }
    return request
}

switch arguments[1] {
case "up", "hold":
    let resume = URL(fileURLWithPath: arguments[4])
    watcher.resume = resume
    let configuration = URLSessionConfiguration.ephemeral
    if let seconds = ProcessInfo.processInfo.environment["TIMEOUT"] { configuration.timeoutIntervalForRequest = Double(seconds)! }
    let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
    let task: URLSessionUploadTask
    if let data = try? Data(contentsOf: resume) {
        say("用上次的续传数据，\(data.count) 字节")
        try? FileManager.default.removeItem(at: resume)
        task = session.uploadTask(withResumeData: data)
    } else {
        task = session.uploadTask(with: request(arguments[2]), fromFile: URL(fileURLWithPath: arguments[3]))
    }
    task.resume()
    if arguments[1] == "hold" {
        Thread.sleep(forTimeInterval: Double(arguments[5])!)
        let got = DispatchSemaphore(value: 0)
        task.cancel(byProducingResumeData: { data in
            say("暂停，续传数据 \(data?.count ?? -1) 字节")
            try? data?.write(to: resume)
            got.signal()
        })
        got.wait()
    } else {
        watcher.finished.wait()
    }
case "bg":
    let configuration = URLSessionConfiguration.background(withIdentifier: arguments[4])
    configuration.isDiscretionary = false
    let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
    let task = session.uploadTask(with: request(arguments[2]), fromFile: URL(fileURLWithPath: arguments[3]))
    task.resume()
    say("后台任务 \(task.taskIdentifier) 已交出去，包标识 \(Bundle.main.bundleIdentifier ?? "无")")
    if watcher.finished.wait(timeout: .now() + Double(arguments[5])!) == .timedOut { say("不等了，直接退出"); exit(0) }
case "chunks":
    let configuration = URLSessionConfiguration.background(withIdentifier: arguments[4])
    configuration.isDiscretionary = false
    configuration.httpMaximumConnectionsPerHost = Int(arguments[5])!
    let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
    let pieces = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: arguments[3]), includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
    for piece in pieces { session.uploadTask(with: request(arguments[2] + "?piece=" + piece.lastPathComponent), fromFile: piece).resume() }
    say("\(pieces.count) 段都交出去了")
    Thread.sleep(forTimeInterval: 0.5); exit(0)
case "handover":
    let configuration = URLSessionConfiguration.background(withIdentifier: arguments[5])
    configuration.isDiscretionary = false
    configuration.httpMaximumConnectionsPerHost = 1  // 一条连接，就是一段一段按顺序送
    let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .alwaysMapped), pieces = URL(fileURLWithPath: arguments[6])
    let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), step = Int(arguments[7])!
    try FileManager.default.createDirectory(at: pieces, withIntermediateDirectories: true)
    for from in stride(from: Int(arguments[4])!, to: data.count, by: step) {
        let piece = pieces.appending(path: "\(from)")
        try data[from..<min(from + step, data.count)].write(to: piece)
        session.uploadTask(with: request("\(arguments[2])/\(id)?from=\(from)&size=\(data.count)"), fromFile: piece).resume()
    }
    say("剩下的都交给系统了，退出"); exit(0)
case "join":
    let configuration = URLSessionConfiguration.background(withIdentifier: arguments[2])
    let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
    let counted = DispatchSemaphore(value: 0)
    session.getAllTasks { tasks in
        for task in tasks { say("还在的任务 \(task.taskIdentifier) 状态 \(task.state.rawValue) 已发 \(task.countOfBytesSent)/\(task.countOfBytesExpectedToSend)") }
        say("一共 \(tasks.count) 个任务"); counted.signal()
    }
    counted.wait()
    if watcher.finished.wait(timeout: .now() + Double(arguments[3])!) == .timedOut { say("等到头了，没有结束的消息") }
default: fatalError("?")
}
