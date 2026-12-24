import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 正式用的连接，走系统自带的 URLSession。
/// Linux 上的 URLSession 会把 4 KB 以上的消息切开，所以那边只用来测，不能拿来联调。
struct WebSocketConnection: Connection {
    private let task: URLSessionWebSocketTask
    private let mail: Mailbox
    private let pongLimit: Duration

    /// 连上了才返回。握手最多等多久，看请求里的 timeoutInterval。
    static func open(_ request: URLRequest, pongLimit: Duration = .seconds(10)) async throws(ServerError) -> any Connection {
        let events = Events()
        let session = URLSession(configuration: .bare, delegate: events, delegateQueue: nil)
        var patient = request
        patient.timeoutInterval = 24 * 60 * 60      // 握手的时限自己计；连上以后闲着，不该被当成超时
        let task = session.webSocketTask(with: patient)
        task.maximumMessageSize = 32 << 20          // 快照是一整条，默认的 1 MB 不够
        let connection = WebSocketConnection(task: task, mail: events.mail, pongLimit: pongLimit)
        do {
            try await events.mail.wait(for: events.opened, atMost: .seconds(request.timeoutInterval)) { _ in task.resume() }
        } catch {
            connection.close()
            throw error
        }
        connection.pump()
        return connection
    }

    func send(_ message: Data) async throws(ServerError) {
        let text = String(decoding: message, as: UTF8.self)
        try await mail.wait { sent in task.send(.string(text)) { sent.finish($0) } }
    }

    func receive() async throws(ServerError) -> Data { try await mail.receive() }

    func ping() async throws(ServerError) {
        try await mail.wait(atMost: pongLimit) { pong in task.sendPing { pong.finish($0) } }
    }

    func close() {
        mail.end(.unreachable(Problem(.connectionLost)), dropUnread: true)
        task.cancel(with: .normalClosure, reason: nil)
    }

    /// 一直收着，不等有人来要。这样断线马上知道，取消了的 receive 也不会带走消息。
    private func pump() {
        task.receive { result in
            switch result {
            case .success(.string(let text)):
                mail.arrive(Data(text.utf8))
                pump()
            case .success:
                mail.end(.unreachable(Problem(.notShion)))
                task.cancel(with: .unsupportedData, reason: nil)
            case .failure(let error):
                mail.end(Events.reason(task, error))
                task.cancel()
            }
        }
    }
}

/// URLSession 的回调都落在这里。
private final class Events: NSObject, URLSessionWebSocketDelegate {
    let mail = Mailbox()
    let opened = Once<Void>()

    func urlSession(_: URLSession, webSocketTask task: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        // Linux 上握手被拒也会走到这里，要看状态码
        if let refusal = Self.refusal(task) { mail.end(refusal) } else { opened.finish(.success(())) }
    }

    // 对方关了连接，在收的那次自然会报错。写在这里是因为 Linux 上不能省
    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didCloseWith _: URLSessionWebSocketTask.CloseCode, reason _: Data?) {}

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        mail.end(Self.reason(task, error))
        session.finishTasksAndInvalidate()          // 不作废的话，session 会一直留着这个代理
    }

    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private static func refusal(_ task: URLSessionTask) -> ServerError? {
        guard let response = task.response as? HTTPURLResponse, response.statusCode != 101 else { return nil }
        return .handshake(response.statusCode, challenge: response.value(forHTTPHeaderField: "WWW-Authenticate"))
    }

    static func reason(_ task: URLSessionTask, _ error: (any Error)?) -> ServerError {
        if let refusal = refusal(task) { return refusal }
        if let code = (task as? URLSessionWebSocketTask)?.closeCode, code != .invalid { return .unreachable(Problem(.connectionLost, ["close": "\(code.rawValue)"])) }
        return .unreachable(because: error)
    }
}

private extension Once<Void> {
    /// URLSession 的回调只给一个错误，没有就是成了。
    func finish(_ error: (any Error)?) {
        finish(error.map { .failure(.unreachable(because: $0)) } ?? .success(()))
    }
}
