import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ShionProtocol
import Testing
@testable import ShionKit

/// 连着真的服务端跑，模型是离线替身。平时跳过；给出装好依赖的 shion-reborn 才跑，要 Node 24：
///   SHION_SERVER=目录 swift test --package-path Core --filter LiveTests
@MainActor @Suite(.enabled(if: Live.isReady, "没给 SHION_SERVER，跳过联调"), .serialized, .timeLimit(.minutes(3))) struct LiveTests {
    let live = Live()

    func texts(_ talk: Talk) -> [String] {
        talk.lines.map { switch $0.content {
        case .asked(let asked): "问 \(asked.text) \(asked.phase)"
        case .answered(let answered): "答 " + answered.blocks.map { switch $0.kind { case .text(let text): text; case .search(let search): "〔\(search.query) \(search.state)〕"; case .unknown: "?" } }.joined() + " \(answered.phase)"
        } }
    }
    func until(_ what: Comment, seconds: Double = 15, _ met: @MainActor () async -> Bool) async {
        for _ in 0..<Int(seconds * 100) { if await met() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        Issue.record("等不到：\(what)")
    }
    /// 一句话叫什么：有字用字，只有文件的用文件名。
    func name(_ text: String, _ files: [Attached]) -> String { text.isEmpty ? "〔\(files.first?.name ?? "")〕" : text }
    func names(_ draft: Draft) -> Set<String> { Set(draft.text.split(separator: "\n").map(String.init) + draft.files.map { "〔\($0.name)〕" }) }
    func count(to n: Int) -> String { (1...n).map { "\($0)📝" }.joined(separator: " ") }
    func paired(_ mac: Live.Mac) async throws { try await mac.shion.pair(address: live.address, code: live.code, deviceName: "联调"); await until("连上") { mac.shion.link == .online } }

    @Test func oneConversation() async throws {
        try live.start(); defer { live.stop() }
        let mac = live.mac(); try await paired(mac)
        let shion = mac.shion, talk = shion.newTalk(in: .main)
        #expect(shion.models.map(\.id) == ["local", "other"])
        shion.show(talk, in: .main); talk.draft.model = "local"; talk.draft.text = "数到 40"; talk.send()
        var seen = Set<String>()
        await until("一段段来") { if let last = texts(talk).last { seen.insert(last) }; return texts(talk) == ["问 数到 40 done", "答 \(count(to: 40)) done"] }
        #expect(seen.count > 5)

        // 答到一半停下，再重答，还在原来那一行
        talk.draft.text = "数到 60"; talk.send()
        await until("答到一半") { texts(talk).last?.contains("9📝") == true }
        let line = talk.lines.last!.id
        talk.stop(talk.stopTarget!)
        await until("停了") { texts(talk).last?.hasSuffix("stopped") == true && talk.retryTarget == line }
        #expect(texts(talk).last!.contains("9📝") && talk.lines.count == 4)
        talk.retry(line)
        await until("重答完") { texts(talk).last == "答 \(count(to: 60)) done" }
        #expect(talk.lines.count == 4 && talk.lines.last!.id == line)

        // 答不出来的，说得出原因，也能再试
        talk.draft.text = "答不出来"; talk.send()
        await until("没答成") { texts(talk).last?.hasSuffix("failed") == true }
        #expect(talk.retryTarget != nil && talk.stopTarget == nil)

        // 正答着时插一句
        talk.draft.text = "数到 80"; talk.send(); await until("开始答") { texts(talk).last?.contains("3📝") == true }
        talk.draft.text = "顺便问一句"; talk.send(steering: true)
        await until("两句都答了") { talk.stopTarget == nil && texts(talk).contains("问 顺便问一句 done") }

        // 只有凭据的另一台，看到的一样
        let other = live.mac(keys: mac.keys); other.shion.start(); await until("也连上") { other.shion.link == .online }
        let same = other.shion.talk(talk.id); other.shion.show(same, in: .main)
        await until("看到的一样") { texts(same) == texts(talk) }
        #expect(other.shion.talks.map(\.id) == [talk.id])
        await until("算看过了") { same.seen(); return talk.head?.unread == false && same.head?.unread == false }
    }

    @Test func pairingEnds() async throws {
        try live.start(); defer { live.stop() }
        let mac = live.mac()
        await #expect(throws: ServerError.refused(status: 403, Problem(code: "pairing_code_invalid", params: [:]))) { try await mac.shion.pair(address: live.address, code: "错的", deviceName: "联调") }
        try await paired(mac)
        try live.revokeAll()
        mac.shion.reconnect()
        await until("回到没配对") { if case .unpaired = mac.shion.link { true } else { false } }
        #expect(try mac.keys.load() == nil)
    }

    /// 两台 Mac 同时传同一份，边传边杀掉服务端再起：取回来一个字节不差。撤销配对以后，传和取都不行。
    @Test(.enabled(if: Live.takesFiles, "这个服务端还不收文件"), arguments: Live.seeds) func originals(_ seed: UInt64) async throws {
        var dice = Seeded(state: seed)
        try live.start(); defer { live.stop() }
        var servers: [HTTPServer] = []
        for _ in 0..<2 { let mac = live.mac(); try await mac.shion.pair(address: live.address, code: try live.newCode(), deviceName: "联调"); servers.append(HTTPServer(base: live.address, token: try mac.keys.load()!.token)) }
        let folder = Scratch.folder(), tools = Tools(sleep: { try? await Task.sleep(for: min($0, .milliseconds(300))) })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var ids: [String] = []
        for size in [0, 1, Int.random(in: 2...300_000, using: &dice), Int.random(in: 20_000_000...45_000_000, using: &dice)] {
            var bytes = Data(count: size); bytes.withUnsafeMutableBytes { for i in stride(from: 0, to: size, by: 97) { $0[i] = UInt8.random(in: 0...255, using: &dice) } }
            let file = folder.appending(path: "\(size)"), back = folder.appending(path: "取回 \(size)")
            try bytes.write(to: file)
            let id = try Digest.sha256(of: file); ids.append(id)
            let done = Task { try await withThrowingTaskGroup { group in for server in servers { group.addTask { try await Live.carry(file, as: id, to: server, tools) } }; try await group.waitForAll() } }
            if size > 1_000_000 { for _ in 0..<4 { try await Task.sleep(for: .milliseconds(Int.random(in: 0...250, using: &dice))); live.kill(); try live.start() } }
            try await done.value
            try await servers[0].fetch(id, to: back)
            #expect(try Data(contentsOf: back) == bytes)
        }
        try live.revokeAll()
        await #expect(throws: ServerError.unpaired(Problem(.unpaired))) { _ = try await servers[1].send(Data(), of: ids[3], from: 0, size: 1) }
        await #expect(throws: ServerError.unpaired(Problem(.unpaired))) { try await servers[1].fetch(ids[3], to: folder.appending(path: "不给")) }
    }

    /// 没开转写的服务端：录音照样存下，卡片上写明没开；点“转写”、去取稿子，说法都对得上。
    @Test(.enabled(if: Live.transcribes, "这个服务端还不转写")) func recordingsWithoutTranscription() async throws {
        try live.start(); defer { live.stop() }
        let mac = live.mac(); try await paired(mac)
        let talk = mac.shion.newTalk(in: .main), sound = Scratch.folder(); mac.shion.show(talk, in: .main); talk.draft.model = "local"
        try Data(repeating: 7, count: 5000).write(to: sound); defer { try? FileManager.default.removeItem(at: sound) }
        #expect(await talk.attach(sound, name: "第三回.m4a", recording: RecordingInfo(startedAt: Date(timeIntervalSince1970: 1_800_000_000), sources: [.microphone, .computer])) == nil)
        talk.draft.text = "数到 3"; talk.send()
        func card() -> Attached? { talk.lines.lazy.compactMap { if case .asked(let asked) = $0.content { asked.files.first } else { nil } }.first }
        await until("写明没开") { card()?.transcript?.problem?.code == "transcription_unavailable" }
        let file = try #require(card())
        #expect(try await mac.shion.transcribe(file).problem?.code == "transcription_unavailable")
        let got = try await mac.shion.transcript(of: file)
        #expect(got.fileId == file.hash && got.segments.isEmpty && got.transcript.problem?.code == "transcription_unavailable")
        var plain = file; plain.recording = nil
        await #expect(throws: ServerError.refused(status: 404, Problem(code: "transcript_missing", params: [:]))) { try await mac.shion.transcript(of: plain) }
    }

    /// 一边问，一边随机断线、杀掉服务端再起、停、重答、重开 App。最后每句只答一次，两台看到的一样，没有一句还卡着。
    @Test(arguments: Live.seeds) func storm(_ seed: UInt64) async throws {
        var dice = Seeded(state: seed)
        try live.start(speed: 400); defer { live.stop() }
        var mac = live.mac(); try await paired(mac)
        var brought: [String: String] = [:], codes: [String: String] = [:]     // 哪句话带了哪份文件；是短文本的，里面写着什么暗号
        var recordings: [String: RecordingInfo] = [:]                          // 是录音的，怎么录的
        var asked: [String: [String]] = [:], returned = Set<String>(), talks: [String] = [], restarts = 0, searches: [String: Int] = [:]
        for step in 0..<60 {
            let shion = mac.shion
            switch Int.random(in: 0..<100, using: &dice) {
            case 0..<45:
                let quick = Bool.random(using: &dice), talk = talks.isEmpty || Int.random(in: 0..<5, using: &dice) == 0 ? shion.newTalk(in: quick ? .quick : .main) : shion.talk(talks.randomElement(using: &dice)!)
                shion.show(talk, in: quick ? .quick : .main)
                if talk.model == nil { talk.draft.model = "local" }
                var text = "第\(step)问 \(Int.random(in: 0..<3, using: &dice) == 0 ? "先查 " : "")数到 \(Int.random(in: 1...30, using: &dice))"
                returned.formUnion(names(talk.draft))       // 撤下来还给输入框的，这里要改写掉，先记着
                talk.draft.files = []
                if Live.asksWithFiles, Int.random(in: 0..<4, using: &dice) == 0 {
                    // 短文本她读得到；二进制的、超过 64 KiB 的只存着。照片后面跟着另转的一份，录音带着是怎么录的
                    let isText = Bool.random(using: &dice), isPhoto = !isText && Live.takesCopies && Bool.random(using: &dice), code = "暗号 \(1000 + step)"
                    let isSound = !isText && !isPhoto && Live.takesRecordings && Bool.random(using: &dice)
                    let data = isText ? Data((code + String(repeating: "，凑字数", count: Int.random(in: 0...8000, using: &dice))).utf8) : Data(repeating: UInt8(step), count: Int.random(in: 0...3_000_000, using: &dice))
                    let name = "第\(step)份" + (isText ? ".txt" : isPhoto ? ".heic" : isSound ? ".m4a" : ".bin")
                    if isSound {
                        let sleeps = Bool.random(using: &dice) ? [RecordingSleep(atMs: step * 1000, ms: 60_000), RecordingSleep(atMs: step * 1000 + 1, ms: 1)] : nil
                        let info = RecordingInfo(startedAt: Date(timeIntervalSince1970: 1_800_000_000.125 + Double(step)), sources: [[.microphone], [.computer], [.computer, .microphone]].randomElement(using: &dice)!, sleeps: sleeps)
                        let place = Scratch.folder(); try data.write(to: place); defer { try? FileManager.default.removeItem(at: place) }
                        #expect(await talk.attach(place, name: name, recording: info) == nil)
                        recordings[name] = info
                    } else {
                        #expect(await talk.attach(data, name: name, mediaType: isText ? "text/plain" : isPhoto ? "image/heic" : "application/octet-stream") == nil)
                    }
                    #expect((talk.draft.files.first?.readable != nil) == isPhoto)
                    if Bool.random(using: &dice) { text = "" }          // 只有文件，读得到才有回答
                    let question = text.isEmpty ? "〔\(name)〕" : text
                    brought[question] = name + " \(data.count)"
                    if isText, data.count <= 64 << 10 { codes[question] = code }
                }
                talk.draft.text = text; talk.send(steering: Int.random(in: 0..<4, using: &dice) == 0)
                guard talk.draft.isEmpty else { Issue.record("没发出去：\(String(describing: talk.sendProblem))"); break }
                asked[talk.id, default: []].append(text.isEmpty ? brought.keys.first { $0.hasPrefix("〔第\(step)份.") }! : text); if !talks.contains(talk.id) { talks.append(talk.id) }
            case 45..<60: mac.cut()
            case 60..<68: if let talk = shion.shown(in: .main), let line = talk.stopTarget { talk.stop(line) }
            case 68..<76: if let talk = shion.shown(in: .main), let line = talk.retryTarget { talk.retry(line) }
            case 76..<84: restarts += 1; live.kill(); try? await Task.sleep(for: .milliseconds(Int.random(in: 0...200, using: &dice))); try live.start(speed: 400)
            case 84..<88:       // 解除配对，再配上就是一台新设备；没有回音的那几句会用原来的编号再发
                shion.unpair()
                let code = try live.newCode()
                for _ in 0..<20 { do { try await shion.pair(address: live.address, code: code, deviceName: "又一台"); break } catch { try? await Task.sleep(for: .milliseconds(50)) } }
            case 88..<92: shion.flush(); let disk = live.copy(mac.folder); mac.close(); mac = live.mac(keys: mac.keys, folder: disk); mac.shion.start()
            default: break
            }
            try? await Task.sleep(for: .milliseconds(Int.random(in: 0...60, using: &dice)))
        }
        let shion = mac.shion
        await until("又连上", seconds: 30) { shion.link == .online }
        let fresh = live.mac(keys: mac.keys); fresh.shion.start(); await until("另一台连上") { fresh.shion.link == .online }
        for id in talks {
            let talk = shion.talk(id), same = fresh.shion.talk(id)
            shion.show(talk, in: .main); fresh.shion.show(same, in: .main)
            // 问过的全撤回了，服务端就没有这一段
            let allTakenBack = asked[id]!.allSatisfy { returned.contains($0) || names(talk.draft).contains($0) }
            func settled() -> Bool { talk.stopTarget == nil && talk.state.outbox.isEmpty && (!talk.lines.isEmpty || allTakenBack) && texts(talk) == texts(same) && !texts(talk).contains { $0.hasSuffix("running") || $0.hasSuffix("queued") || $0.hasSuffix("sending") || $0.contains(" running〕") } }
            for _ in 0..<2000 { if settled() { break }; try? await Task.sleep(for: .milliseconds(10)) }
            if !settled() {
                Issue.record("""
                    \(id.prefix(4)) 没有都有结果，或者两台不一样
                    这台：\(texts(talk).map { String($0.prefix(60)) + "…" + $0.suffix(8) })
                    另一台：\(texts(same).map { String($0.prefix(60)) + "…" + $0.suffix(8) })
                    待发：\(talk.state.outbox.map { "\($0.text) \($0.state) \($0.stopped) \(String(describing: $0.again))" })；停：\(talk.state.stops)；连接：\(shion.link) \(fresh.shion.link)；没了：\(talk.removed) \(same.removed)；在等：\(talk.state.feed.waiting)
                    """)
            }
            while talk.hasOlder { await talk.loadOlder() }
            let questions = talk.lines.compactMap { if case .asked(let asked) = $0.content { name(asked.text, asked.files) } else { nil } }
            #expect(questions.count == Set(questions).count, "同一句问了两次")
            // 撤下来还给输入框的可以没有；迟到了，会记成停了，排在后面。其余的都在，次序也不变
            let given = returned.union(names(talk.draft))
            #expect(questions.filter { !given.contains($0) } == asked[id]!.filter { questions.contains($0) && !given.contains($0) }, "次序变了")
            for line in talk.lines { if case .asked(let asked) = line.content { #expect(asked.files.map { "\($0.name) \($0.size)" } == (brought[name(asked.text, asked.files)].map { [$0] } ?? []), "文件不对：\(asked.text)") } }
            for line in talk.lines { if case .asked(let asked) = line.content { for file in asked.files { #expect(file.recording == recordings[file.name], "录音的说明不对：\(file)") } } }
            #expect(asked[id]!.allSatisfy { questions.contains($0) || given.contains($0) }, "有话不见了：\(asked[id]!.filter { !questions.contains($0) && !given.contains($0) })")
            for line in talk.lines { if case .answered(let answered) = line.content { for case .search(let search) in answered.blocks.map(\.kind) { searches["\(search.state)", default: 0] += 1 } } }
            // 读没读到说得对：答完的，短文本都读到了，别的都没有。旧一点的服务端一份也不读
            for line in talk.lines {
                guard case .asked(let asked) = line.content, asked.phase == .done, let file = asked.files.first else { continue }
                #expect(file.unread == !(Live.readsText && codes[name(asked.text, asked.files)] != nil), "读没读到说错了：\(asked.text) \(file)")
            }
            // 答完的，内容一个字不少；读到的，暗号也在
            for (one, next) in zip(talk.lines, talk.lines.dropFirst()) {
                guard case .asked(let asked) = one.content, case .answered(let answered) = next.content, answered.phase == .done, answered.questions == [asked.id], case .text(let text)? = answered.blocks.last?.kind else { continue }
                let n = asked.text.firstMatch(of: /数到 (\d+)/).flatMap { Int($0.1) }, code = Live.readsText ? codes[name(asked.text, asked.files)] : nil
                let whole = (n.map(count) ?? "收到：") + (code.map { " " + $0 } ?? "")
                #expect(text == whole || code == nil && whole.hasPrefix(text), "答的不对：\(asked.text) → \(text.prefix(60))…\(text.suffix(20))")
            }
        }
        print("种子 \(seed)：带文件 \(brought.count)（只有文件的 \(brought.keys.count { $0.hasPrefix("〔") })，读得到的 \(codes.count)，录音 \(recordings.count)），\(talks.count) 段，\(asked.values.map(\.count).reduce(0, +)) 句，服务端被杀 \(restarts) 次，查询 \(searches.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "、"))")
    }
}

/// 起服务、杀服务，造客户端。
@MainActor final class Live {
    nonisolated static var isReady: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"] != nil }
    nonisolated static var takesFiles: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].map { FileManager.default.fileExists(atPath: $0 + "/src/files.ts") } ?? false }
    nonisolated static var asksWithFiles: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].flatMap { try? String(contentsOfFile: $0 + "/protocol/shion-protocol.schema.json", encoding: .utf8) }?.contains("\"InputFile\"") ?? false }
    nonisolated static var takesCopies: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].flatMap { try? String(contentsOfFile: $0 + "/protocol/shion-protocol.schema.json", encoding: .utf8) }?.contains("\"ReadableImage\"") ?? false }
    nonisolated static var takesRecordings: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].flatMap { try? String(contentsOfFile: $0 + "/protocol/shion-protocol.schema.json", encoding: .utf8) }?.contains("\"RecordingInfo\"") ?? false }
    nonisolated static var transcribes: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].map { FileManager.default.fileExists(atPath: $0 + "/src/transcripts.ts") } ?? false }
    nonisolated static var readsText: Bool { ProcessInfo.processInfo.environment["SHION_SERVER"].map { FileManager.default.fileExists(atPath: $0 + "/src/file-context.ts") } ?? false }
    /// 服务端没起来的时候送不过去，过会儿再叫一次，和 App 里一样。
    nonisolated static func carry(_ file: URL, as id: String, to server: HTTPServer, _ tools: Tools) async throws(ServerError) {
        for left in (0..<30).reversed() {
            do throws(ServerError) { return try await Carrier(server: server, tools: tools).carry(file, as: id) { _ in true } } catch { guard error.isUnreachable, left > 0 else { throw error } }
        }
    }
    /// SHION_STORM=5-8 换几个种子。
    nonisolated static var seeds: [UInt64] {
        let range = (ProcessInfo.processInfo.environment["SHION_STORM"] ?? "1-4").split(separator: "-").compactMap { UInt64($0) }
        return range.count == 2 ? Array(range[0]...range[1]) : range
    }
    private let home = Scratch.folder()
    private var process: Process?, input: Pipe?, macs: [Mac] = []
    private(set) var port = 0, code = ""
    var address: URL { URL(string: "http://127.0.0.1:\(port)")! }

    func start(speed: Int = 60) throws {
        let process = Process(), output = Pipe(), input = Pipe()
        process.executableURL = TestServer.node
        let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "live.mjs").path
        process.arguments = [script, ProcessInfo.processInfo.environment["SHION_SERVER"]!, home.path, String(port), String(speed)]
        process.standardOutput = output; process.standardInput = input
        try process.run()
        var said = ""
        while !said.contains("\n") { let data = output.fileHandleForReading.availableData; if data.isEmpty { break }; said += String(decoding: data, as: UTF8.self) }
        let words = said.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 3, let port = Int(words[1]) else { throw CocoaError(.executableLoad) }
        self.port = port; code = words[2]; self.process = process; self.input = input
    }
    /// 断电那样，什么都来不及做。
    func kill() { if let process { Foundation.kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }; process = nil }
    func stop() { macs.forEach { $0.close() }; kill() }
    /// 像在服务器上那样，再要一个配对码。
    func newCode() throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = TestServer.node
        process.arguments = [ProcessInfo.processInfo.environment["SHION_SERVER"]! + "/src/cli.ts", "pair"]
        process.environment = ProcessInfo.processInfo.environment.merging(["SHION_HOME": home.path]) { $1 }
        process.standardOutput = output
        try process.run()
        return String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func revokeAll() throws {
        let process = Process()
        process.executableURL = TestServer.node
        process.arguments = ["-e", "const {DatabaseSync}=require('node:sqlite');const d=new DatabaseSync(process.argv[1]);d.exec('DELETE FROM devices');d.close()", home.appending(path: "shion.sqlite").path]
        try process.run(); process.waitUntilExit()
    }

    @MainActor final class Mac {
        let shion: Shion, keys: MemoryKeys, folder: URL
        private let connections: Connections
        init(keys: MemoryKeys, folder: URL) {
            let connections = Connections()
            self.keys = keys; self.folder = folder; self.connections = connections
            var tools = Tools(sleep: { try? await Task.sleep(for: min($0, .milliseconds(300))) })
            tools.convert = { file, type, place in type == "image/heic" ? (try? (Data("转好的".utf8) + Data(contentsOf: file)).write(to: place)).map { .imageJpeg } : nil }
            shion = Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { access in
                HTTPServer(base: access.address, token: access.token) { request throws(ServerError) in
                    if connections.isClosed { throw .unreachable(Problem(.connectionLost)) }
                    let connection = Client.hasSystem && Client.whole.contains(.system) ? try await WebSocketConnection.open(request) : try await PlainConnection.open(request)
                    connections.last = connection
                    return connection
                }
            }
        }
        /// 网断了一下。
        func cut() { connections.last?.close() }
        /// App 退出：以后什么都不再做。
        func close() { shion.stop(); connections.isClosed = true }
    }
    /// 退出那一刻磁盘上的样子。旧的那个之后再写什么，都和重开的无关。
    func copy(_ folder: URL) -> URL {
        let new = home.appending(path: "mac-" + UUID().uuidString)
        try? FileManager.default.copyItem(at: folder, to: new)
        return new
    }
    func mac(keys: MemoryKeys = MemoryKeys(nil), folder: URL? = nil) -> Mac {
        let mac = Mac(keys: keys, folder: folder ?? home.appending(path: "mac-" + UUID().uuidString))
        macs.append(mac); return mac
    }
}
private final class Connections: @unchecked Sendable {
    private let lock = NSLock(); private var _last: (any Connection)?, _closed = false
    var last: (any Connection)? { get { lock.withLock { _last } } set { lock.withLock { _last = newValue } } }
    var isClosed: Bool { get { lock.withLock { _closed } } set { lock.withLock { _closed = newValue } } }
}
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}
