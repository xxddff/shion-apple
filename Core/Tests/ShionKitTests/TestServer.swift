import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ShionKit

/// 测试写盘的地方，跑完一起删。
enum Scratch {
    static let root: URL = {
        atexit { try? FileManager.default.removeItem(at: Scratch.root) }
        return FileManager.default.temporaryDirectory.appending(path: "shion-tests-\(ProcessInfo.processInfo.processIdentifier)")
    }()
    static func folder() -> URL { root.appending(path: UUID().uuidString) }
}

/// 要真服务端的测试都放在这一组里：组开始时启动一个 server.mjs，跑完就关。
@Suite(.enabled(if: TestServer.node != nil, "没找到 node，跳过要真服务端的测试"), TestServer(), .timeLimit(.minutes(1)))
enum NetworkTests {}

struct TestServer: SuiteTrait, TestScoping {
    static let token = "token-for-tests"
    @TaskLocal private static var port = 0

    /// 情形有哪些，看 server.mjs 开头。
    static func url(_ scene: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(scene)")! }

    static let node: URL? = {
        let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return (folders + ["/opt/homebrew/bin", "/usr/local/bin"]).map { URL(filePath: $0).appending(path: "node") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }()

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = Self.node
        process.arguments = [URL(filePath: #filePath).deletingLastPathComponent().appending(path: "server.mjs").path, Self.token]
        process.standardInput = input       // 我们这边一断，它自己会退出
        process.standardOutput = output
        try process.run()
        defer { process.terminate() }
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let port = try #require(Int(line.trimmingCharacters(in: .whitespacesAndNewlines)), "server.mjs 没起来")
        try await Self.$port.withValue(port) { try await function() }
    }
}

/// 同一组测试，两种 WebSocket 客户端各跑一遍。
enum Client: String, CaseIterable {
    case system, plain

    /// 这台机器上能用的。Linux 的系统客户端靠 libcurl，Ubuntu 24.04 自带的那份没编进 WebSocket。
    static let usable = hasSystem ? allCases : [.plain]
    static let hasSystem: Bool = {
        #if canImport(FoundationNetworking)
        let answered = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var isSupported = true
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:1")!)      // 没人的端口，只看它怎么说
        task.receive { result in
            if case .failure(let error) = result, (error as? URLError)?.code == .unsupportedURL { isSupported = false }
            answered.signal()
        }
        task.resume()
        _ = answered.wait(timeout: .now() + 5)
        return isSupported
        #else
        return true
        #endif
    }()

    /// 能把大消息、分片消息完整收下的。Linux 上的 URLSession 做不到。
    #if canImport(FoundationNetworking)
    static let whole = [Client.plain]
    #else
    static let whole = Client.allCases
    #endif

    func open(_ scene: String = "ok", token: String = TestServer.token, timeout: TimeInterval = 10, pongLimit: Duration = .seconds(10)) async throws(ServerError) -> any Connection {
        try await HTTPServer(base: TestServer.url(scene), token: token, timeout: timeout) { request throws(ServerError) in
            switch self {
            case .system: try await WebSocketConnection.open(request, pongLimit: pongLimit)
            case .plain: try await PlainConnection.open(request, pongLimit: pongLimit)
            }
        }.connect()
    }
}
