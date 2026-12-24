import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 太长的消息：服务端没收完就说不行，这边看到的是“太长了”，还是“断了”。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIG_SERVER"] != nil), .serialized) struct BigAskTests {
    @Test(arguments: [200_000, 262_145, 300_000, 1_000_000, 5_000_000, 30_000_000]) func ask(size: Int) async throws {
        let base = URL(string: ProcessInfo.processInfo.environment["BIG_SERVER"]!)!, body = Data(repeating: 0x61, count: size)
        for i in 0..<4 {
            if i.isMultiple(of: 2) { try? await Task.sleep(for: .milliseconds(50)) }
            let start = ContinuousClock.now, what: String
            do throws(ServerError) { what = "收下 " + (try await HTTPServer(base: base, token: "t", timeout: 8).ask(body, session: "S")).inputId } catch { what = "\(error)" }
            FileHandle.standardError.write(Data("\(size) 字节 \(ContinuousClock.now - start) \(what)\n".utf8))
        }
    }
}
