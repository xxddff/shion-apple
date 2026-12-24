import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 应当失败的事：交回那个错误，顺便查一遍里面有没有带出凭据、额外的头和网页正文。
func failure<Value>(_ work: () async throws -> Value) async -> ServerError? {
    do {
        _ = try await work()
        return nil
    } catch {
        for secret in [TestServer.token, "proxy-secret", "请先登录", "127.0.0.1"] {
            #expect(!"\(error)".contains(secret), "错误里带出了不该带的内容")
        }
        #expect(error is ServerError)
        return error as? ServerError
    }
}

extension ServerError {
    var isUnreachable: Bool { if case .unreachable = self { true } else { false } }
}

extension NetworkTests {
    /// 一个一个来：系统会让几个请求排同一条连接，`cut` 断掉一条，后面排着的也跟着失败。
    @Suite(.serialized) struct HTTP {
        let stop = Stop(requestId: "X1", branchId: "B1", target: StopTarget(type: .run, id: "R4"))

        func server(_ scene: String, token: String? = TestServer.token, timeout: TimeInterval = 10) -> HTTPServer {
            HTTPServer(base: TestServer.url(scene), token: token, headers: ["X-Proxy": "proxy-secret"], timeout: timeout)
        }

        /// 配对不带凭据，带额外的头。
        @Test(arguments: [nil, TestServer.token]) func pair(token: String?) async throws {
            let paired = try await server("ok", token: token).pair(code: "482913", deviceName: "示例 Mac")
            // 假服务端把收到的三样拼在一起：配对码、Authorization、额外的头
            #expect(paired == PairResponse(deviceId: "示例 Mac", deviceToken: "482913||proxy-secret"))
        }

        /// 提问发出去的字节一个不差。
        @Test(arguments: [
            Data(#"{ "text" : "帮我准备报名材料📝 \/ \u00e9",  "inputId":"Q7" }"#.utf8) + [0x0A],
            Data([0x00, 0xFF, 0x0D, 0x0A, 0x7B]),
            Data(repeating: 0x61, count: 300_000),
        ]) func ask(body: Data) async throws {
            let accepted = try await server("ok").ask(body, session: "S1")
            #expect(Data(base64Encoded: accepted.inputId) == body)
            #expect(accepted == Accepted(sessionId: "S1", branchId: "application/json", inputId: accepted.inputId, phase: .queued, runId: "proxy-secret", deduplicated: false))
        }

        /// 编号里有什么字符都不会改掉地址。
        @Test(arguments: ["0c9d-~._A", "a/b?c#d%2F e+&", "讨论一"]) func escaping(session: String) async throws {
            let accepted = try await server("ok").ask(Data("{}".utf8), session: session)
            #expect(accepted.sessionId.removingPercentEncoding == session)
        }

        @Test func stopping() async throws {
            let slashed = HTTPServer(base: URL(string: TestServer.url("ok").absoluteString + "/")!, token: TestServer.token)
            let result = try await slashed.stop(stop, session: "S1")
            #expect(result == StopResult(requestId: "X1", target: stop.target, stopApplied: true, outcome: .stopping, activeRunId: "S1"))
        }

        /// 看懂了但没答应，原样交回去。
        @Test(arguments: [400, 404, 409, 422, 507]) func refused(status: Int) async {
            let problem = Problem(code: "problem-\(status)", params: ["status": "\(status)"])
            #expect(await failure { try await server("\(status)").ask(Data(), session: "S1") } == .refused(status: status, problem))
        }

        /// 401 要重新配对。
        @Test func unpaired() async {
            #expect(await failure { try await server("401").stop(stop, session: "S1") } == .unpaired(Problem(.unpaired)))
            #expect(await failure { try await server("ok", token: "过期的").ask(Data(), session: "S1") } == .unpaired(Problem(.unpaired)))
        }

        /// 回应不是 Shion 给的，按状态码说原因。
        @Test(arguments: [("html401", LocalProblem.signInRequired), ("other401", .signInRequired), ("html403", .signInRequired), ("html404", .notShion), ("html200", .notShion), ("html501", .notShion), ("html502", .serverFault), ("429", .serverFault)])
        func notFromShion(scene: String, reason: LocalProblem) async {
            #expect(await failure { try await server(scene).ask(Data(), session: "S1") } == .unreachable(Problem(reason, ["status": String(scene.suffix(3))])))
        }

        /// 可以再试的，都算没连上。
        @Test(arguments: ["408", "425", "429", "500", "503", "html200", "html401", "html403", "html404", "html502", "cut"])
        func retryable(scene: String) async {
            #expect(await failure { try await server(scene).ask(Data(), session: "S1") }?.isUnreachable == true)
        }

        // 跳转指向的地方会成功，所以只要跟过去了，这里就不会报错
        /// 跳转一律不跟。
        @Test(arguments: [301, 302, 303, 307, 308]) func redirect(status: Int) async {
            #expect(await failure { try await server("\(status)").ask(Data("{}".utf8), session: "S1") } == .unreachable(Problem(.signInRequired, ["status": "\(status)"])))
        }

        /// 一直不回就超时。
        @Test func timeout() async {
            let clock = ContinuousClock.now
            #expect(await failure { try await server("silent", timeout: 1).ask(Data(), session: "S1") } == .timedOut)
            #expect(ContinuousClock.now - clock < .seconds(5))
        }

        /// 取消了马上返回。
        @Test func cancel() async {
            let clock = ContinuousClock.now
            let asking = Task { await failure { try await server("silent", timeout: 30).ask(Data(), session: "S1") } }
            try? await Task.sleep(for: .milliseconds(100))
            asking.cancel()
            #expect(await asking.value == .cancelled)
            #expect(ContinuousClock.now - clock < .seconds(5))
        }
    }
}

/// 不用服务端也能测的。
@Suite struct HTTPServerTests {
    // 这个端口上没有人，真发了请求就会是 unreachable
    let nobody = URL(string: "http://127.0.0.1:1")!

    /// 没配对就不发请求。
    @Test func needsToken() async {
        let server = HTTPServer(base: nobody), unpaired = ServerError.unpaired(Problem(.unpaired))
        #expect(await failure { try await server.ask(Data(), session: "S1") } == unpaired)
        #expect(await failure { try await server.connect() } == unpaired)
        #expect(await failure { try await server.pair(code: "1", deviceName: "2") }?.isUnreachable == true)
    }

    /// 地址不对就直说。
    @Test(arguments: ["shion.example", "ftp://shion.example", "http://", "file:///tmp"]) func badAddress(text: String) async throws {
        let server = HTTPServer(base: try #require(URL(string: text)), token: TestServer.token)
        #expect(await failure { try await server.ask(Data(), session: "S1") } == .unreachable(Problem(.addressInvalid)))
    }

    /// WebSocket 的地址和头。
    @Test(arguments: [("https://shion.example/home/?a=1#b", "wss://shion.example/home/api/v1/ws"), ("HTTP://10.0.0.2:8080", "ws://10.0.0.2:8080/api/v1/ws")])
    func socketRequest(base: String, expected: String) async throws {
        let server = HTTPServer(base: try #require(URL(string: base)), token: "T", headers: ["X-Proxy": "P", "Authorization": "别的"], timeout: 7) { request throws(ServerError) in
            #expect(request.url?.absoluteString == expected)
            #expect(request.allHTTPHeaderFields == ["X-Proxy": "P", "Authorization": "Bearer T"])
            #expect(request.timeoutInterval == 7)
            throw .unreachable(Problem(.connectionLost))
        }
        #expect(await failure { try await server.connect() } == .unreachable(Problem(.connectionLost)))
    }

    /// 系统的错误说得明白，又不带出网址。
    @Test func reasons() {
        func reason(_ error: any Error) -> ServerError { .unreachable(because: error) }
        let address = [NSURLErrorFailingURLErrorKey: URL(string: "https://shion.example/?secret") as Any]
        #expect(reason(URLError(.timedOut, userInfo: address)) == .timedOut)
        #expect(reason(URLError(.cancelled, userInfo: address)) == .cancelled)
        #expect(reason(URLError(.networkConnectionLost, userInfo: address)) == .unreachable(Problem(.connectionLost)))
        #expect(reason(URLError(.badServerResponse, userInfo: address)) == .unreachable(Problem(.connectionLost, ["error": "NSURLErrorDomain -1011"])))
        #expect(reason(URLError(.notConnectedToInternet)) == .unreachable(Problem(.networkOffline)))
    }

    /// 打印出来没有凭据。
    @Test func description() {
        let server = HTTPServer(base: nobody, token: TestServer.token, headers: ["X-Proxy": "proxy-secret"])
        #expect("\(server) \([server])" == "HTTPServer(127.0.0.1) [HTTPServer(127.0.0.1)]")
    }
}
