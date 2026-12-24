import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 送文件的规矩：断了接着送，回答丢了重问，一个字节都不能错。
@Suite struct FileTests {
    let folder = Scratch.folder(), tools = Tools(sleep: { _ in })

    func file(_ data: Data, _ name: String = "讲义 第3回.pdf") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name); try data.write(to: url); return url
    }
    func noise(_ count: Int, _ seed: UInt64) -> Data { var dice = Dice(state: seed); return Data((0..<(count + 7) / 8).flatMap { _ in withUnsafeBytes(of: dice.next()) { Array($0) } }.prefix(count)) }

    @Test(arguments: [("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"), ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")])
    func digest(text: String, expected: String) throws { #expect(try Digest.sha256(of: file(Data(text.utf8))) == expected) }

    /// 随机地：没送到、送到了回答丢了、只到了一半、那边攒的一份坏了。
    @Test(arguments: 0..<120 as Range<UInt64>) func arrivesWhole(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        let data = noise(Int.random(in: 0...3_000_000, using: &dice), seed), server = Shaky(seed: seed), url = try file(data), id = try Digest.sha256(of: url)
        let told = Told()
        for _ in 0..<40 { do { try await Carrier(server: server, tools: tools).carry(url, as: id) { await told.add($0); return true }; break } catch { if case .refused(422, _) = error { continue }; #expect(error.isUnreachable) } }       // 接连坏两次才会说对不上
        #expect(await server.done == data)
        #expect(await told.all.allSatisfy { $0 <= data.count })
    }

    @Test func aFileThatNeverMatchesIsRefused() async throws {
        let url = try file(noise(900_000, 1)), server = Shaky(seed: 1, calm: true)
        await #expect(throws: ServerError.refused(status: 422, Problem(code: "file_mismatch", params: [:]))) { try await Carrier(server: server, tools: tools).carry(url, as: String(repeating: "0", count: 64)) { _ in true } }
        #expect(await server.mismatches == 2, "从头再来过一次，就不再试了")
    }

    @Test func notWantedAnyMore() async throws {
        let url = try file(noise(2_000_000, 2)), server = Shaky(seed: 2, calm: true), id = try Digest.sha256(of: url)
        await #expect(throws: ServerError.cancelled) { try await Carrier(server: server, tools: tools).carry(url, as: id) { $0 == 0 } }
        #expect(await server.done == nil)
    }

    /// 网快就一段段加大，慢了就减半，进度一两秒动一次。
    @Test func piecesFitTheLine() {
        #expect(Carrier.next(1 << 20, took: .milliseconds(300)) == 2 << 20 && Carrier.next(1 << 20, took: .milliseconds(1500)) == 1 << 20 && Carrier.next(1 << 20, took: .seconds(5)) == 512 << 10)
        #expect(Carrier.next(Carrier.largest, took: .zero) == Carrier.largest && Carrier.next(Carrier.smallest, took: .seconds(60)) == Carrier.smallest)
    }

    /// 任务取消了，下一段就不送了。
    @Test func cancelledTasksStop() async throws {
        let url = try file(noise(3_000_000, 4)), server = Shaky(seed: 4, calm: true), id = try Digest.sha256(of: url)
        let carrying = Task { try await Carrier(server: server, tools: tools).carry(url, as: id) { if $0 > 0 { withUnsafeCurrentTask { $0?.cancel() } }; return true } }
        await #expect(throws: ServerError.cancelled) { try await carrying.value }
        #expect(await server.done == nil)
        #expect(await server.part.count == 1 << 20)
    }

    /// 说的进度自相矛盾，不能信：不当成传完了，也不会一直问下去。
    @Test(arguments: [(1, true), (4, false), (5, false), (-1, false), (0, true), (5, true)], ["四个字节", ""])
    func progressThatMakesNoSense(_ said: (Int, Bool), _ which: String) async throws {
        let data = Data((which.isEmpty ? "" : "abcd").utf8)
        guard said != (0, true) || !data.isEmpty else { return }        // 空文件本来就是这样回的
        let url = try file(data), server = Liar(state: UploadState(received: said.0, complete: said.1)), told = Told()
        await #expect(throws: ServerError.unreachable(Problem(.notShion))) { try await Carrier(server: server, tools: tools).carry(url, as: "x") { await told.add($0); return true } }
        #expect(await told.all.allSatisfy { 0...data.count ~= $0 })
        #expect(await server.asked <= 6)
    }

    @Test func aMissingFileSaysSo() async {
        await #expect(throws: ServerError.refused(status: 0, Problem(.fileUnreadable, ["name": "没有"]))) { try await Carrier(server: Shaky(seed: 3), tools: tools).carry(folder.appending(path: "没有"), as: "x", name: "没有") { _ in true } }
    }
}

extension NetworkTests {
    @Suite(.serialized) struct Files {
        /// 真的走 HTTP：送过去，再取回来，一个字节不差。
        @Test func thereAndBack() async throws {
            let folder = Scratch.folder(), url = folder.appending(path: "录音.m4a"), server = HTTPServer(base: TestServer.url("ok"), token: TestServer.token)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var dice = Dice(state: 9); let data = Data((0..<700_000).map { _ in UInt8.random(in: 0...255, using: &dice) })
            try data.write(to: url)
            let id = try Digest.sha256(of: url)
            await #expect(throws: ServerError.refused(status: 404, Problem(code: "file_missing", params: [:]))) { try await server.fetch(id, to: folder.appending(path: "x")) }
            try await Carrier(server: server, tools: Tools()).carry(url, as: id) { _ in true }
            let back = folder.appending(path: "取回来/录音.m4a")
            try await server.fetch(id, to: back)
            #expect(try Data(contentsOf: back) == data)
            #expect(try await server.send(Data(), of: id, from: 0, size: data.count) == UploadState(received: data.count, complete: true))
        }

        /// 转写按要的那一路去取。假服务端把问的是哪一路写在段落里。
        @Test(arguments: [TranscriptSource.microphone, .mixed, .both]) func transcripts(source: TranscriptSource) async throws {
            let server = HTTPServer(base: TestServer.url("ok"), token: TestServer.token), id = String(repeating: "c", count: 64)
            let got = try await server.transcript(id, source: source)
            #expect(got.fileId == id && got.segments.map(\.text) == ["要的是 \(source.raw)"])
        }

        @Test func transcribing() async throws {
            let server = HTTPServer(base: TestServer.url("ok"), token: TestServer.token)
            let got = try await server.transcribe(String(repeating: "c", count: 64), TranscriptRequest(requestId: "R1", source: .both))
            #expect(got == TranscriptStatus(state: .failed, problem: Problem(code: "both", params: ["requestId": "R1"])))
        }

        /// 拿回来的不是那一份，或者根本放不进去：原来在那里的东西一样都不动。
        @Test func whatIsAlreadyThereStays() async throws {
            let folder = Scratch.folder(), place = folder.appending(path: "讲义.pdf"), good = Data("原来那份".utf8)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try good.write(to: place)
            for (scene, id) in [("html200", String(repeating: "a", count: 64)), ("ok", String(repeating: "b", count: 64))] {
                await #expect(throws: ServerError.unreachable(Problem(.notShion, ["status": "200"]))) { try await HTTPServer(base: TestServer.url(scene), token: TestServer.token).fetch(id, to: place) }
            }
            #expect(try Data(contentsOf: place) == good)

            let server = HTTPServer(base: TestServer.url("ok"), token: TestServer.token), sent = folder.appending(path: "传过去的"), full = folder.appending(path: "文件夹")
            try Data("新的一份".utf8).write(to: sent); let id = try Digest.sha256(of: sent)
            try await Carrier(server: server, tools: Tools()).carry(sent, as: id) { _ in true }
            try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true); try good.write(to: full.appending(path: "里面的"))
            await #expect(throws: ServerError.unreachable(Problem(.disk))) { try await server.fetch(id, to: full) }
            #expect(try Data(contentsOf: full.appending(path: "里面的")) == good)
            try await server.fetch(id, to: place)
            #expect(try Data(contentsOf: place) == Data("新的一份".utf8))
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["传过去的", "文件夹", "讲义.pdf"].sorted(), "没留下半成品")
        }
    }
}

/// 不管问什么都这么回。
private actor Liar: Server {
    let state: UploadState
    private(set) var asked = 0
    init(state: UploadState) { self.state = state }
    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState { asked += 1; if asked > 20 { throw .refused(status: 0, Problem(.disk)) }; return state }
    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse { throw .cancelled }
    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .cancelled }
    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult { throw .cancelled }
    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .cancelled }
    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary { throw .cancelled }
    func fetch(_ file: String, to place: URL) async throws(ServerError) { throw .cancelled }
    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript { throw .cancelled }
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus { throw .cancelled }
    func connect() async throws(ServerError) -> any Connection { throw .cancelled }
}
private actor Told { var all: [Int] = []; func add(_ n: Int) { all.append(n) } }
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}

/// 照约定收文件，只是老出事。
private actor Shaky: Server {
    var part = Data(), done: Data?, mismatches = 0
    private var dice: Dice, calm: Bool
    init(seed: UInt64, calm: Bool = false) { dice = Dice(state: seed &+ 77); self.calm = calm }
    private func chance(_ p: Double) -> Bool { !calm && Double.random(in: 0..<1, using: &dice) < p }

    func send(_ piece: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        let lost = ServerError.unreachable(Problem(.connectionLost))
        if chance(0.15) { throw lost }
        if done != nil { return UploadState(received: size, complete: true) }
        if chance(0.05), !part.isEmpty { part[0] ^= 1 }                     // 盘上那半份坏了
        if from == part.count {
            let half = chance(0.2); part += half ? piece.prefix(piece.count / 2) : piece
            if half { throw lost }
        }
        guard part.count >= size else { if chance(0.15) { throw lost }; return UploadState(received: part.count, complete: false) }
        let url = Scratch.folder(); let right = (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil && (try? part.write(to: url.appending(path: "x"))) != nil && (try? Digest.sha256(of: url.appending(path: "x"))) == file
        guard right else { part = Data(); mismatches += 1; throw .refused(status: 422, Problem(code: "file_mismatch", params: [:])) }
        done = part
        if chance(0.15) { throw lost }
        return UploadState(received: size, complete: true)
    }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse { throw .cancelled }
    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .cancelled }
    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult { throw .cancelled }
    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .cancelled }
    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary { throw .cancelled }
    func fetch(_ file: String, to place: URL) async throws(ServerError) { throw .cancelled }
    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript { throw .cancelled }
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus { throw .cancelled }
    func connect() async throws(ServerError) -> any Connection { throw .cancelled }
}
