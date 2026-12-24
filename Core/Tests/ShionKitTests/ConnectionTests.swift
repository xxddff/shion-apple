import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

extension Connection {
    func send(_ text: String) async throws(ServerError) { try await send(Data(text.utf8)) }
    func text() async throws(ServerError) -> String { String(decoding: try await receive(), as: UTF8.self) }
}

/// 应当马上有结果的事。别的时限都在 10 秒以上，所以 3 秒之内有结果，就不是等到了别的时限。
func soon<Value>(_ work: () async throws -> Value) async rethrows -> Value {
    let start = ContinuousClock.now
    let value = try await work()
    #expect(ContinuousClock.now - start < .seconds(3), "拖太久了")
    return value
}

extension NetworkTests {
    /// 发给假服务端的文字都是命令，有哪些看 server.mjs 里的 commands。
    /// 让对方断线的命令写 try?：对方断得快的话，这一句自己也会报错。
    @Suite struct WebSocket {
        /// 一来一回，也认得 ping。
        @Test(arguments: Client.usable) func echo(client: Client) async throws {
            let connection = try await client.open()
            for text in ["你好📝", "", String(repeating: "长", count: 1000)] {
                try await connection.send("say \(text)")
                #expect(try await connection.text() == text)
            }
            try await connection.ping()
            try await connection.ping()
            connection.close()
        }

        /// 不指定怎么打开，用的就是系统自带的。
        @Test(.enabled(if: Client.hasSystem)) func usesSystemByDefault() async throws {
            let connection = try await HTTPServer(base: TestServer.url("ok"), token: TestServer.token).connect()
            #expect(connection is WebSocketConnection)
            try await connection.send("say 在")
            #expect(try await connection.text() == "在")
            connection.close()
        }

        /// 2 MB 的一条，收到的还是一条。
        @Test(arguments: Client.whole) func big(client: Client) async throws {
            let connection = try await client.open()
            try await connection.send("big 700000")
            let message = try await connection.text()
            #expect(message.utf8.count == 2_100_000)
            #expect(message == String(repeating: "好", count: 700_000))
            try await connection.send("say 后面的不受影响")
            #expect(try await connection.text() == "后面的不受影响")
            connection.close()
        }

        /// 一个字节一个字节来，汉字切在两片里，中间还插着 ping。
        @Test(arguments: Client.whole) func pieces(client: Client) async throws {
            let connection = try await client.open(), text = "报名表📝要在周五之前交"
            try await connection.send("pieces \(text)")
            #expect(try await connection.text() == text)
            connection.close()
        }

        /// 断线：先前收齐的还能取，正在等的和后来的都马上报错。
        @Test(arguments: Client.usable) func drop(client: Client) async throws {
            let connection = try await client.open()
            try await connection.send("mute")
            let pinging = Task { await failure { try await connection.ping() } }
            try? await connection.send("drop 最后一句")
            #expect(try await soon { try await connection.text() } == "最后一句")
            #expect(await soon { await failure { try await connection.receive() } }?.isUnreachable == true)
            #expect(await soon { await pinging.value }?.isUnreachable == true)
            #expect(await soon { await failure { try await connection.send("say 还在吗") } }?.isUnreachable == true)
        }

        /// 服务端说了要关，就算 TCP 一直没断开，也算断线。
        @Test(arguments: Client.usable) func closedByServer(client: Client) async throws {
            let connection = try await client.open()
            try? await connection.send("close")
            #expect(await soon { await failure { try await connection.receive() } }?.isUnreachable == true)
            #expect(await soon { await failure { try await connection.ping() } }?.isUnreachable == true)
        }

        /// 自己关：在等的马上报错，服务端看到的是正常关闭。
        @Test(arguments: Client.usable) func close(client: Client) async throws {
            let connection = try await client.open(), name = "\(client)", other = try await client.open()
            try await connection.send("name \(name)")
            try await connection.send("mute")
            let receiving = Task { await failure { try await connection.receive() } }
            let pinging = Task { await failure { try await connection.ping() } }
            try await Task.sleep(for: .milliseconds(100))
            connection.close()
            connection.close()
            for task in [receiving, pinging] { #expect(await soon { await task.value } == .unreachable(Problem(.connectionLost))) }
            #expect(await failure { try await connection.receive() } == .unreachable(Problem(.connectionLost)))
            #expect(await failure { try await connection.ping() } == .unreachable(Problem(.connectionLost)))
            try await other.send("closed \(name)")
            #expect(try await soon { try await other.text() } == "1000")
            other.close()
        }

        /// 没等到 pong 就报错，收消息不受影响。
        @Test(arguments: Client.usable) func missingPong(client: Client) async throws {
            let connection = try await client.open(pongLimit: .milliseconds(500))
            try await connection.send("mute")
            #expect(await soon { await failure { try await connection.ping() } } == .timedOut)
            try await connection.send("say 还在")
            #expect(try await connection.text() == "还在")
            connection.close()
        }

        /// 二进制消息不收。
        @Test(arguments: Client.usable) func binary(client: Client) async throws {
            let connection = try await client.open()
            try? await connection.send("binary")
            #expect(await soon { await failure { try await connection.receive() } }?.isUnreachable == true)
            #expect(await soon { await failure { try await connection.ping() } }?.isUnreachable == true)
        }

        /// 握手时 401，要重新配对。
        @Test(arguments: Client.usable) func unpaired(client: Client) async {
            #expect(await soon { await failure { try await client.open("401") } } == .unpaired(Problem(.unpaired)))
            #expect(await soon { await failure { try await client.open("proxy401-both") } } == .unpaired(Problem(.unpaired)))
            #expect(await soon { await failure { try await client.open(token: "过期的") } } == .unpaired(Problem(.unpaired)))
        }

        /// 代理拦下的 401，不管长什么样都不当成配对失效。
        @Test(arguments: Client.usable, ["html401", "empty401", "proxy401-basic", "proxy401-bearer", "proxy401-other", "proxy401-split"]) func blockedByProxy(client: Client, scene: String) async {
            #expect(await soon { await failure { try await client.open(scene) } } == .unreachable(Problem(.signInRequired, ["status": "401"])))
        }

        // 302 指向的地方能连上，所以只要跟过去了，这里就不会报错
        /// 握手没成，都算没连上。
        @Test(arguments: Client.usable, ["200", "302", "307", "403", "404", "503", "cut"]) func refused(client: Client, scene: String) async {
            #expect(await soon { await failure { try await client.open(scene) } }?.isUnreachable == true)
        }

        /// 答不对握手的，不是真的 WebSocket。
        @Test func wrongAccept() async {
            #expect(await soon { await failure { try await Client.plain.open("liar") } }?.isUnreachable == true)
        }

        /// 握手没有回音就超时。
        @Test(arguments: Client.usable) func handshakeTimeout(client: Client) async {
            #expect(await soon { await failure { try await client.open("silent", timeout: 1) } } == .timedOut)
        }

        /// 取消 connect、receive、ping 都马上返回，后来的消息不丢。
        @Test(arguments: Client.usable) func cancel(client: Client) async throws {
            let connecting = Task { await failure { try await client.open("silent") } }
            let connection = try await client.open()
            try await connection.send("mute")
            let receiving = Task { await failure { try await connection.receive() } }
            let pinging = Task { await failure { try await connection.ping() } }
            try await Task.sleep(for: .milliseconds(100))
            for task in [connecting, receiving, pinging] {
                task.cancel()
                #expect(await soon { await task.value } == .cancelled)
            }
            try await connection.send("say 取消之后才来的")
            #expect(try await connection.text() == "取消之后才来的")
            connection.close()
        }
    }
}
