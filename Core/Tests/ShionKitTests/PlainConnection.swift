import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
@testable import ShionKit

/// 测试专用的 WebSocket 客户端，直接走 TCP，只支持 ws://。
/// Linux 上的 URLSession 会把 4 KB 以上的消息切开，在那边联调就靠它。
final class PlainConnection: Connection {
    private let socket: Socket
    private let mail: Mailbox
    private let pongLimit: Duration
    private let writing = DispatchQueue(label: "PlainConnection")      // 写完一帧再写下一帧
    private let pings = Mutex<(last: UInt32, waiting: [UInt32: Once<Void>])>((0, [:]))

    private init(_ socket: Socket, _ mail: Mailbox, _ pongLimit: Duration) {
        self.socket = socket
        self.mail = mail
        self.pongLimit = pongLimit
    }

    static func open(_ request: URLRequest, pongLimit: Duration = .seconds(10)) async throws(ServerError) -> any Connection {
        signal(SIGPIPE, SIG_IGN)        // 对方先断了再写，只要报错，不要整个进程退出
        let mail = Mailbox()
        return try await mail.wait(atMost: .seconds(request.timeoutInterval)) { opened in
            // 读和握手都会堵住线程，所以单独开一个
            Thread.detachNewThread {
                do {
                    let socket = try Socket(request)
                    let early = try socket.shakeHands(request)
                    let connection = PlainConnection(socket, mail, pongLimit)
                    if opened.finish(.success(connection)) { connection.read(early) }
                } catch let error as ServerError { opened.finish(.failure(error)) } catch {}
            }
        }
    }

    func send(_ message: Data) async throws(ServerError) {
        try await mail.wait { sent in write(.text, message, sent) }
    }

    func receive() async throws(ServerError) -> Data { try await mail.receive() }

    func ping() async throws(ServerError) {
        let number = pings.withLock { $0.last += 1; return $0.last }
        defer { pings.withLock { $0.waiting[number] = nil } }
        try await mail.wait(atMost: pongLimit) { pong in
            pings.withLock { $0.waiting[number] = pong }
            write(.ping, String(number).utf8)
        }
    }

    func close() {
        mail.end(.unreachable(Problem(.connectionLost)), dropUnread: true)
        hangUp([0x03, 0xE8])            // 1000，正常关闭
    }

    private func write(_ opcode: Opcode, _ payload: some Collection<UInt8> & Sendable, _ sent: Once<Void>? = nil) {
        writing.async { [socket] in
            let isSent = socket.write(clientFrame(opcode, payload))
            sent?.finish(isSent ? .success(()) : .failure(.unreachable(Problem(.connectionLost))))
        }
    }

    private func hangUp(_ code: [UInt8]) {
        write(.close, code)
        writing.async { [socket] in socket.hangUp() }
    }

    private func read(_ early: [UInt8]) {
        var frames = FrameReader(), bytes = early
        repeat {
            do {
                for event in try frames.take(bytes) {
                    switch event {
                    case .message(let message): mail.arrive(message)
                    case .ping(let payload): write(.pong, payload)
                    case .pong(let payload): answered(payload)
                    case .close(let payload):
                        mail.end(.unreachable(Problem(.connectionLost, ["close": "\(payload.prefix(2).reduce(0) { $0 << 8 | Int($1) })"])))
                        return hangUp(Array(payload.prefix(2)))
                    }
                }
            } catch {
                mail.end(error)
                return hangUp([0x03, 0xEA])     // 1002，不合协议
            }
            bytes = socket.read()
        } while !bytes.isEmpty
        mail.end(.unreachable(Problem(.connectionLost)))
    }

    /// 对方可以只回最近的一个 ping，前面的也一起算回过了。
    private func answered(_ payload: [UInt8]) {
        guard let number = UInt32(String(decoding: payload, as: UTF8.self)) else { return }
        for (_, pong) in pings.withLock({ $0.waiting.filter { $0.key <= number } }) { pong.finish(.success(())) }
    }
}

/// 一个 TCP 连接。没人再用时才真正关掉，免得读写到后来占了同一个编号的别人。
private final class Socket: Sendable {
    private let descriptor: Int32

    init(_ request: URLRequest) throws(ServerError) {
        guard let url = request.url, url.scheme == "ws", let host = url.host() else { throw .unreachable(Problem(.addressInvalid)) }
        var hints = addrinfo(), found: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = 1           // SOCK_STREAM，它在两个系统上的类型不一样
        guard getaddrinfo(host, String(url.port ?? 80), &hints, &found) == 0, let found else { throw .unreachable(Problem(.serverNotFound)) }
        defer { freeaddrinfo(found) }
        for address in sequence(first: found, next: { $0.pointee.ai_next }) {
            let descriptor = socket(address.pointee.ai_family, address.pointee.ai_socktype, address.pointee.ai_protocol)
            if connect(descriptor, address.pointee.ai_addr, address.pointee.ai_addrlen) == 0 { self.descriptor = descriptor; return }
            if descriptor >= 0 { close(descriptor) }
        }
        throw .unreachable(Problem(.serverNotFound))
    }

    deinit { close(descriptor) }

    /// 有多少读多少。空的就是断了。
    func read() -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: 1 << 16) { buffer, count in
            var got = -1
            repeat { got = recv(descriptor, buffer.baseAddress, buffer.count, 0) } while got < 0 && errno == EINTR
            count = max(0, got)
        }
    }

    func write(_ bytes: [UInt8]) -> Bool {
        var rest = bytes[...]
        while !rest.isEmpty {
            let sent = rest.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
            if sent > 0 { rest = rest.dropFirst(sent) } else if errno != EINTR { return false }
        }
        return true
    }

    /// 让堵在读写上的线程马上醒过来。
    func hangUp() { _ = shutdown(descriptor, Int32(SHUT_RDWR)) }

    /// 握手。返回跟在回应后面、已经读进来的帧。
    func shakeHands(_ request: URLRequest) throws(ServerError) -> [UInt8] {
        // 用 RFC 6455 给的示例钥匙，答案是现成的，不用自己算 SHA-1
        let key = "dGhlIHNhbXBsZSBub25jZQ==", answer = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
        let url = request.url!, host = url.host()!
        var fields = request.allHTTPHeaderFields ?? [:]
        fields["Host"] = url.port.map { "\(host):\($0)" } ?? host
        fields["Upgrade"] = "websocket"
        fields["Connection"] = "Upgrade"
        fields["Sec-WebSocket-Version"] = "13"
        fields["Sec-WebSocket-Key"] = key
        _ = write(Array(("GET \(url.path(percentEncoded: true)) HTTP/1.1\r\n" + fields.map { "\($0): \($1)\r\n" }.joined() + "\r\n").utf8))

        var reply: [UInt8] = []
        while true {
            if let end = reply.firstRange(of: Array("\r\n\r\n".utf8)) {
                let lines = String(decoding: reply[..<end.lowerBound], as: UTF8.self).split(separator: "\r\n")
                let status = lines.first?.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
                guard status == 101 else { throw .handshake(status, challenge: lines.first { $0.lowercased().hasPrefix("www-authenticate:") }?.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }) }
                guard lines.contains(where: { $0.lowercased().hasPrefix("sec-websocket-accept:") && $0.hasSuffix(answer) }) else { throw .unreachable(Problem(.notShion)) }
                return Array(reply[end.upperBound...])
            }
            let bytes = read()
            if bytes.isEmpty { throw .unreachable(Problem(.connectionLost)) }
            reply += bytes
        }
    }
}
