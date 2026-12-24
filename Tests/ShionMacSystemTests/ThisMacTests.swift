import AppKit
import ShionKit
import ShionProtocol
import Testing
@testable import ShionMacSystem

@Suite struct LoginKeychainTests {
    @Test func remembersReplacesAndForgets() throws {
        let keys = LoginKeychain(service: "org.shion.tests." + UUID().uuidString)
        defer { try? keys.save(nil) }
        #expect(try keys.load() == nil)
        let first = Access(address: URL(string: "https://shion.example:8443/家")!, token: "一次性的假凭据")
        try keys.save(first)
        #expect(try LoginKeychain(service: "org.shion.tests.other").load() == nil)
        #expect(try keys.load() == first)
        let second = Access(address: URL(string: "http://192.0.2.7:8787")!, token: "换过的", headers: Access.cloudflare(id: " 假的编号", secret: "假的密钥 "))
        try keys.save(second)
        #expect(try keys.load() == second)
        try keys.save(nil); try keys.save(nil)
        #expect(try keys.load() == nil)
    }
}

@MainActor @Suite struct ThisMacTests {
    @Test func hasAName() { #expect(!ThisMac.name.isEmpty) }

    @Test func reconnectsOnWakeAndSavesOnQuit() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "shion-mac-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let calls = Calls()
        let shion = Shion(keys: FixedKeys(), shelf: Shelf(folder: folder), tools: Tools(sleep: { _ in try? await Task.sleep(for: .seconds(3600)) })) { _ in Unreachable(calls: calls) }
        shion.followThisMac(); shion.start()
        try await until { await calls.count == 1 }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        try await until { await calls.count == 2 }

        let talk = shion.newTalk(in: .main)
        talk.draft.text = "没写完就退出了"
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        let again = Shion(keys: FixedKeys(), shelf: Shelf(folder: folder)) { _ in Unreachable(calls: calls) }
        again.start()
        #expect(again.newTalk(in: .main).draft.text == "没写完就退出了")
    }

    private func until(_ met: () async -> Bool) async throws {
        for _ in 0..<400 { if await met() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("等不到")
    }
}

private actor Calls { var count = 0; func add() { count += 1 } }
private struct FixedKeys: Keys {
    func load() throws -> Access? { Access(address: URL(string: "https://shion.example")!, token: "假的") }
    func save(_ access: Access?) throws {}
}
private struct Unreachable: Server {
    let calls: Calls
    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse { throw .unreachable(Problem(.serverNotFound)) }
    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .unreachable(Problem(.serverNotFound)) }
    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult { throw .unreachable(Problem(.serverNotFound)) }
    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .unreachable(Problem(.serverNotFound)) }
    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary { throw .unreachable(Problem(.serverNotFound)) }
    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState { throw .unreachable(Problem(.serverNotFound)) }
    func fetch(_ file: String, to place: URL) async throws(ServerError) { throw .unreachable(Problem(.serverNotFound)) }
    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript { throw .unreachable(Problem(.serverNotFound)) }
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus { throw .unreachable(Problem(.serverNotFound)) }
    func connect() async throws(ServerError) -> any Connection { await calls.add(); throw .unreachable(Problem(.serverNotFound)) }
}
