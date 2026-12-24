// 量两件事：连接没了动静时，哪种设置真的会超时；服务器没收完就先回答时，系统多久把回答交出来。
// timing silent <端口> <最多等几秒>      timing early <说明> <方法> <地址> <多大> [请求头=值 ...]
import Foundation

func seconds(since start: Date) -> String { String(format: "%6.2f 秒", Date().timeIntervalSince(start)) }
final class Sent: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var bytes: Int64 = 0
    func urlSession(_: URLSession, task _: URLSessionTask, didSendBodyData _: Int64, totalBytesSent: Int64, totalBytesExpectedToSend _: Int64) { bytes = totalBytesSent }
}

@main struct Timing {
    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments[1] == "silent" {
            let address = URL(string: "http://127.0.0.1:\(arguments[2])/")!, most = Double(arguments[3])!
            await withTaskGroup(of: String.self) { group in
                for waits in [false, true] {
                    for place in ["会话", "请求"] {
                        for (name, size) in [("空的", 0), ("1 MB", 1 << 20), ("16 MB", 16 << 20)] {
                            group.addTask {
                                let configuration = URLSessionConfiguration.ephemeral
                                configuration.waitsForConnectivity = waits
                                if place == "会话" { configuration.timeoutIntervalForRequest = 8 }
                                let session = URLSession(configuration: configuration), sent = Sent()
                                var request = URLRequest(url: address)
                                request.httpMethod = "POST"
                                if place == "请求" { request.timeoutInterval = 8 }
                                let start = Date(), ready = request, body = Data(count: size)
                                let label = "waitsForConnectivity=\(waits) 8 秒设在\(place)上 正文\(name)"
                                return await withTaskGroup(of: String.self) { race in
                                    race.addTask {
                                        do { _ = try await session.upload(for: ready, from: body, delegate: sent); return "回答了？" }
                                        catch { return "\(seconds(since: start)) \((error as? URLError)?.code.rawValue ?? 0) 已交出 \(sent.bytes) 字节  \(label)" }
                                    }
                                    race.addTask { try? await Task.sleep(for: .seconds(most)); return "\(seconds(since: start)) 还没超时，已交出 \(sent.bytes) 字节  \(label)" }
                                    let first = await race.next()!; race.cancelAll(); return first
                                }
                            }
                        }
                    }
                }
                for await line in group { print(line) }
            }
        } else {
            var request = URLRequest(url: URL(string: arguments[4])!)
            request.httpMethod = arguments[3]
            for header in arguments.dropFirst(6) { let pair = header.split(separator: "=", maxSplits: 1); request.setValue(String(pair[1]), forHTTPHeaderField: String(pair[0])) }
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try Data(count: Int(arguments[5])!).write(to: file)
            for way in ["Data", "文件"] {
                let session = URLSession(configuration: .ephemeral), start = Date(), sent = Sent(); session.configuration.timeoutIntervalForRequest = 15
                do {
                    let (body, response) = way == "Data" ? try await session.upload(for: request, from: Data(count: Int(arguments[5])!), delegate: sent) : try await session.upload(for: request, fromFile: file, delegate: sent)
                    print("\(seconds(since: start)) 状态 \((response as! HTTPURLResponse).statusCode) \(String(decoding: body.prefix(60), as: UTF8.self)) 已交出 \(sent.bytes)  \(arguments[2])，正文用 \(way)")
                } catch { print("\(seconds(since: start)) \((error as? URLError)?.code.rawValue ?? 0) 已交出 \(sent.bytes)  \(arguments[2])，正文用 \(way)") }
            }
        }
    }
}
