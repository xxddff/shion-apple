import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 带着文件问：先拷一份自己的，传完才发问，中途怎么断、怎么停都不丢。
extension ShionTests {
    func note(_ text: String, _ name: String = "讲义 第3回.txt") throws -> URL {
        let url = folder.appending(path: "原件/" + name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url); return url
    }
    func files(_ talk: Talk) -> [[Attached]] { talk.lines.compactMap { if case .asked(let asked) = $0.content { asked.files } else { nil } } }
    var kept: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "files").path)) ?? []).sorted() }

    /// 选好以后原件就删了、改了，都不碍事。只有文件没有字也发得出去。
    @Test func askingWithAFile() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main), original = try note("第一页")
        shion.show(talk, in: .main); talk.draft.model = "m1"
        #expect(await talk.attach(original) == nil)
        #expect(await talk.attach(original) == nil)
        #expect(await talk.attach(Data([1, 2, 3]), name: "截图.png", mediaType: "image/png") == nil)
        #expect(talk.draft.files.map(\.name) == ["讲义 第3回.txt", "截图.png"] && talk.draft.files.map(\.size) == [9, 3], "一样的不重复带")
        #expect(await talk.attach(try note("第一页", "讲义 副本.txt")) == nil)
        #expect(talk.draft.files.map(\.name).last == "讲义 副本.txt" && Set(talk.draft.files.map(\.id)).count == 3 && kept.count == 2, "内容一样、名字不同，都带上，只存一份")
        talk.draft.files.removeLast()
        try FileManager.default.removeItem(at: original)
        talk.send()
        #expect(talk.draft.isEmpty && files(talk).first?.map(\.name) == ["讲义 第3回.txt", "截图.png"])
        await until("收下了") { texts(talk) == ["问  done"] }
        #expect(files(talk).first?.map(\.unread) == [true, true] && talk.sent.isEmpty && talk.stopTarget == nil && talk.retryTarget == nil)
        #expect(await server.files.values.map(\.count).sorted() == [3, 9])

        // 拿去看：名字是原来的，改了也不影响留着的
        let file = files(talk)[0][0], copy = try await shion.file(file)
        #expect(copy.lastPathComponent == "讲义 第3回.txt")
        #expect(shion.local(file).flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "第一页")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "第一页")
        try FileManager.default.removeItem(at: copy); try FileManager.default.removeItem(at: folder.appending(path: "files/" + file.hash))
        #expect(shion.local(file) == nil)
        #expect(try String(contentsOf: await shion.file(file), encoding: .utf8) == "第一页", "手上没有，就从服务端取")
    }

    /// 模型读不了的图：先传原件，再传转好的一份给模型看。看的、打开的都是原件；停了再发，转好的还在。
    @Test func aPictureTheModelCannotRead() async throws {
        let shion = make(convert: { file, type, place in type == "image/heic" ? (try? Data("转好的".utf8).write(to: place)).map { .imageJpeg } : nil })
        shion.start(); await until("连上") { shion.link == .online }
        let talk = shion.newTalk(in: .main), photo = Data(repeating: 9, count: 3_000_000)
        shion.show(talk, in: .main); talk.draft.model = "m1"
        #expect(await talk.attach(photo, name: "IMG_0012.HEIC", mediaType: "image/heic") == nil)
        #expect(await talk.attach(try note("第一页")) == nil)
        let copy = try #require(talk.draft.files[0].readable)
        #expect(copy.mediaType == .imageJpeg && talk.draft.files[1].readable == nil && kept.count == 3)

        await server.set { $0.stall = 1_000_000 }; talk.send()
        await until("传了一部分") { talk.sent.values.first == 1 << 20 }
        #expect(await server.files[copy.id] == nil, "原件没到，先不传转好的")
        talk.stop(talk.lines[0].id); #expect(talk.draft.files[0].readable == copy)
        await server.set { $0.stall = .max }; talk.send()
        await until("收下了") { texts(talk) == ["问  done"] }
        #expect(await server.files[copy.id] == Data("转好的".utf8))
        let file = files(talk)[0][0]
        #expect(file.name == "IMG_0012.HEIC" && shion.local(file).flatMap { try? Data(contentsOf: $0) } == photo)

        // 发过的可以清掉，草稿里用着的两份都留着
        await talk.attach(photo, name: "IMG_0012.HEIC", mediaType: "image/heic"); shion.flush(); shion.depot.tidy(keeping: Set(talk.draft.files.flatMap { $0.kept }), cap: 0)
        #expect(kept == [file.hash, copy.id].sorted())
    }

    /// 带上自己录的一段：怎么录的一起说，重开 App 再发也还在。
    @Test func askingWithARecording() async throws {
        let info = RecordingInfo(startedAt: Date(timeIntervalSince1970: 1_798_000_000), sources: [.computer], sleeps: [.init(atMs: 60_000, ms: 600_000)]), sound = try note("录到的声音", "x.m4a")
        var shion = await online()
        shion.show(shion.newTalk(in: .main), in: .main)
        #expect(await shion.shown(in: .main)?.attach(sound, name: "第三回.m4a", recording: info) == nil)
        shion.shown(in: .main)!.draft.model = "m1"; shion.flush(); shion = await online()
        let talk = try #require(shion.shown(in: .main)); talk.draft.text = "整理一下"; talk.send()
        await until("送到了") { texts(talk).first == "问 整理一下 done" }
        let file = try #require(try await Wire.decode(Ask.self, from: server.bodies[0]).files?.first)
        #expect(file.recording == info)
        #expect(file.mediaType == "audio/mp4" && file.name == "第三回.m4a" && file.readable == nil)

        // 只录了一路的只取那一路，拖进来的普通音频取不分左右的
        let one = Transcript(fileId: file.id, transcript: .init(state: .done), segments: [.init(startMs: 0, endMs: 900, side: .computer, text: "下周三交报告")])
        await server.set { $0.transcripts = [file.id + "?computer": one, file.id + "?mixed": Transcript(fileId: file.id, transcript: .init(state: .running), segments: [])] }
        #expect(try await shion.transcript(of: Attached(hash: file.id, name: "", mediaType: "audio/mp4", size: 1, recording: info)) == one)
        #expect(try await shion.transcript(of: Attached(hash: file.id, name: "", mediaType: "audio/mp4", size: 1)).segments.isEmpty)
    }

    /// 点“重新转写”：自己录的按录了哪几路，拖进来的不分左右；每点一次是一个新的请求。
    @Test func transcribingAgain() async throws {
        let shion = await online(), at = Date(timeIntervalSince1970: 0), id = String(repeating: "a", count: 64)
        for sources in [[.computer, .microphone], [.computer], [.microphone], nil] as [[RecordingSource]?] {
            let file = Attached(hash: id, name: "x.m4a", mediaType: "audio/mp4", size: 1, recording: sources.map { RecordingInfo(startedAt: at, sources: $0) })
            #expect(try await shion.transcribe(file).state == .queued)
        }
        let sent = await server.transcribed
        #expect(sent.map(\.request.source) == [.both, .computer, .microphone, .mixed] && sent.allSatisfy { $0.file == id } && Set(sent.map(\.request.requestId)).count == 4)
    }

    /// 录音放进草稿，说放好了就是写在磁盘上了：马上断电也在。写不进的要说出来，外面那份才不会被删掉。
    @Test func aRecordingIsOnDiskOnceAttached() async throws {
        let info = RecordingInfo(startedAt: Date(timeIntervalSince1970: 1_798_000_000), sources: [.microphone]), sound = try note("录到的声音", "x.m4a")
        // 打字停半秒才写的那个计时，永远不到点
        let tools = Tools(sleep: { wait in try? await Task.sleep(for: [.milliseconds(500), .seconds(20)].contains(wait) ? .seconds(3600) : .milliseconds(2)) })
        let shion = Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { [server] _ in server }; shion.start(); await until("连上") { shion.link == .online }
        let talk = shion.newTalk(in: .main); shion.show(talk, in: .main); talk.draft.text = "先写的字"
        #expect(await talk.attach(sound, name: "第三回.m4a", recording: info) == nil)
        let again = await online()                      // 没退出、没收尾，直接从磁盘上重开一份
        #expect(again.shown(in: .main)?.draft.files.map(\.name) == ["第三回.m4a"] && again.shown(in: .main)?.draft.text == "先写的字")

        // 收着尾就换走了的，一样
        await talk.preparing { shion.show(nil, in: .main); #expect(await talk.attach(sound, name: "第四回.m4a", recording: info) == nil) }
        #expect(await online().talk(talk.id).draft.files.map(\.name) == ["第三回.m4a", "第四回.m4a"])

        // 草稿那里写不进
        let full = shion.talk(talk.id); shion.show(full, in: .main)
        let notes = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.lastPathComponent == "notes" })
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: notes.path); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: notes.path) }
        #expect(await full.attach(sound, name: "第五回.m4a", recording: info)?.code == "disk")
        #expect(full.draft.files.map(\.name).last == "第五回.m4a", "草稿里照样看得到，只是说一声没写成")
    }

    /// 录到第 60 秒合了十分钟盖子：第 90 秒说的话，是开始以后 11 分 30 秒说的。
    @Test func clockTimeSkipsNothing() {
        let info = RecordingInfo(startedAt: Date(timeIntervalSince1970: 0), sources: [.microphone], sleeps: [.init(atMs: 60_000, ms: 600_000), .init(atMs: 100_000, ms: 5000)])
        #expect([0, 59_999, 60_000, 90_000, 100_000].map { Int((info.clock(at: $0).timeIntervalSince1970 * 1000).rounded()) } == [0, 59_999, 660_000, 690_000, 705_000])
    }

    /// 编号是服务端给的，拼不出别处的路径；手上没有的去取，核过内容才放。
    @Test(arguments: ["../../../../etc/hosts", "", "..", String(repeating: "A", count: 64), String(repeating: "a", count: 63) + "/"])
    func idsThatAreNotHashes(_ id: String) async {
        let shion = await online(), file = Attached(hash: id, name: "hosts", mediaType: "text/plain", size: 1)
        #expect(shion.local(file) == nil && shion.depot.place(of: id) == nil)
        await #expect(throws: ServerError.refused(status: 0, Problem(.fileUnreadable, ["name": "hosts"]))) { try await shion.file(file) }
    }

    /// 选的是个链接，带的是它指着的那份内容，不是链接本身。
    @Test func attachingALink() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main), original = try note("真的内容"), link = folder.appending(path: "链接.txt"), pipe = folder.appending(path: "管子")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "原件/" + original.lastPathComponent)
        #expect(await talk.attach(link) == nil)
        try Data("改过了".utf8).write(to: original)
        #expect(talk.draft.files.map(\.name) == ["链接.txt"] && talk.draft.files.map(\.size) == [12])
        #expect(shion.local(talk.draft.files[0]).flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "真的内容")
        mkfifo(pipe.path, 0o600)
        #expect(await talk.attach(pipe)?.code == "file_unreadable", "读不完的东西不收，也不会卡住")
    }

    /// 拖进来几份，地址还没取到就切去了别的讨论：什么时候回来都一份不少。到齐之前发不出去。
    @Test(arguments: [false, true]) func switchingAwayWhilePreparing(isBackEarly: Bool) async throws {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let shion = await online(), originals = [try note("甲", "甲.txt"), try note("乙", "乙.txt")], (gate, open) = AsyncStream<Void>.makeStream()
        let talk = shion.talk("s"); shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "看看这两份"
        let bringing = Task.immediate { await talk.preparing { for await _ in gate { break }; for original in originals { await talk.attach(original) } } }
        #expect(talk.attaching == 1, "一接下就算")
        talk.send(); #expect(talk.draft.text == "看看这两份")
        shion.show(shion.talk("t"), in: .main)
        if isBackEarly { shion.show(shion.talk("s"), in: .main) }
        open.yield(); await bringing.value
        let back = shion.talk("s"); shion.show(back, in: .main)
        #expect(back.draft.files.map(\.name) == ["甲.txt", "乙.txt"] && back.attaching == 0)
        back.send(); #expect(back.draft.isEmpty)
    }

    /// 两处同时拿去看，谁也看不到放了一半的。
    @Test func openedByTwoAtOnce() async throws {
        let depot = Shelf(folder: folder).depot, data = Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), id = try await depot.take { try data.write(to: $0) }.id
        let all = (0..<8).map { _ in Task.detached { try Data(contentsOf: await depot.named(Attached(hash: id, name: "\(id.prefix(6)).bin", mediaType: "x/y", size: data.count))) == data } }
        var whole = true
        for one in all { whole = try await one.value && whole }
        #expect(whole)
    }

    /// 取到一半解除了配对：取回来的不留。
    @Test func unpairedWhileFetching() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; await talk.attach(try note("第一页")); talk.send()
        await until("收下了") { texts(talk) == ["问  done"] }
        let file = files(talk)[0][0]
        try FileManager.default.removeItem(at: shion.local(file)!)
        await server.set { $0.slowFetch = true }
        let getting = Task { try await shion.file(file) }
        await until("在取") { await server.fetching == 1 }
        shion.unpair(); await server.set { $0.slowFetch = false }
        await #expect(throws: ServerError.cancelled) { try await getting.value }
        #expect(kept.isEmpty)
    }

    @Test func unreadableFilesSayWhy() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main)
        #expect(await talk.attach(folder.appending(path: "没有.pdf")) == Problem(.fileUnreadable, ["name": "没有.pdf"]))
        _ = try note("x"); #expect(await talk.attach(folder.appending(path: "原件"))?.code == "file_unreadable", "文件夹不收")
        #expect(talk.draft.isEmpty && talk.attaching == 0 && kept.isEmpty)
    }

    /// 还在拷的时候点了发送，不会少带一份就发出去；切去看别的，拷好了照样在草稿里。
    @Test func stillCopying() async throws {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let shion = await online(), talk = shion.talk("s"), big = folder.appending(path: "录像.mov")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data(repeating: 1, count: 60_000_000).write(to: big)
        shion.show(talk, in: .main); talk.draft.text = "看看这段"
        let copying = Task { await talk.attach(big) }
        await until("在拷") { talk.attaching == 1 }
        talk.send()
        #expect(talk.draft.text == "看看这段" && talk.draft.files.isEmpty)
        shion.show(shion.talk("t"), in: .main)
        #expect(await copying.value == nil)
        #expect(shion.talk("s").draft.files.map(\.name) == ["录像.mov"] && talk.attaching == 0)
        shion.flush()
        #expect(Shelf(folder: folder).at(Shion.folder(for: URL(string: "https://shion.example:8443")!)).read("notes/s", as: Talk.Note.self)?.draft.files.count == 1)
    }

    /// 传到一半点停：没发出去，字和文件都回到输入框，再发还接得上。
    @Test func stoppedHalfway() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main), big = folder.appending(path: "录音.m4a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data(repeating: 7, count: 5_000_000).write(to: big)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "整理一下这段"
        await talk.attach(big)
        await server.set { $0.stall = 1_000_000 }
        talk.send()
        await until("传了一部分") { talk.sent.values.first == 1 << 20 }
        #expect(texts(talk) == ["问 整理一下这段 sending"])
        // 还没问出去，不用等服务端点头，当场就还
        talk.stop(talk.lines[0].id)
        #expect(talk.lines.isEmpty && talk.draft.text == "整理一下这段" && talk.draft.files.map(\.name) == ["录音.m4a"] && talk.sent.isEmpty && talk.state.stops.isEmpty)
        await server.set { $0.stall = .max }
        #expect(await server.bodies.isEmpty)
        talk.draft.text += "，要点就行"; talk.send()
        await until("发出去了") { texts(talk) == ["问 整理一下这段，要点就行 done", "答 收到 done"] }
        #expect(await server.files.values.first?.count == 5_000_000)
    }

    /// 传着传着断网了，点停也当场还；后面排着的那句，网好了自己发。
    @Test func stoppedWhileOffline() async throws {
        await server.seed("s", turns: 1)
        let shion = await online(), talk = shion.talk("s"), big = folder.appending(path: "录音.m4a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data(repeating: 7, count: 5_000_000).write(to: big)
        shion.show(talk, in: .main); await until("旧的到了") { talk.lines.count == 2 }
        await talk.attach(big); await server.set { $0.stall = 1_000_000 }
        talk.send(); talk.draft.text = "排在后面的"; talk.send()
        await until("传了一部分") { talk.sent.values.first == 1 << 20 }
        await server.set { $0.up = false; $0.stall = .max }; await server.drop()
        await until("断了") { if case .offline = shion.link { true } else { false } }
        talk.stop(talk.lines[2].id)
        #expect(texts(talk).dropFirst(2) == ["问 排在后面的 sending"] && talk.draft.files.map(\.name) == ["录音.m4a"])
        await server.set { $0.up = true }
        await until("后面那句发出去了") { texts(talk).last == "答 收到 done" }
        #expect(await server.bodies.count == 1 && talk.draft.files.count == 1)
    }

    /// 只有文件的那句停过再答一次，服务端直接说好了、没有回答：别一直等着。
    @Test func retryingWithoutAnAnswer() {
        let line = ShionProtocol.Line.input(Input(inputId: "Q", text: "", files: [InputFile(id: "h", name: "甲.txt", mediaType: "text/plain", size: 1, unread: true)], phase: .stopped, at: .wholeMillisecond))
        let summary = SessionSummary(sessionId: "s", title: nil, activeBranchId: "B", origin: .user, modelId: "m1", state: .idle, unread: false, needsAction: false, updatedAt: .wholeMillisecond)
        var state = TalkState(session: "s", branch: "B", isNew: false)
        state.watching(as: "x")
        _ = state.take(.snapshot(Snapshot(sub: "x", n: 0, value: .session(SessionView(summary: summary, lines: [line], hasOlder: false)))))
        _ = state.ask(Outgoing(id: "R", text: "", body: Data(), at: .now, after: nil, again: state.again))
        _ = state.sendNext(); _ = state.replied("R", .accepted(run: "r9"))
        #expect(state.outbox.count == 1)
        _ = state.take(.put(Put(sub: "x", n: 1, item: .input(Input(inputId: "Q", text: "", files: nil, phase: .done, at: .wholeMillisecond)))))
        #expect(state.outbox.isEmpty)
    }

    /// 带两份时看得出哪份传完了、哪份还没轮到。
    @Test func progressOfEachFile() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main), big = folder.appending(path: "录音.m4a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data(repeating: 7, count: 3_000_000).write(to: big)
        shion.show(talk, in: .main); talk.draft.model = "m1"
        await talk.attach(try note("第一页")); await talk.attach(big); await talk.attach(try note("最后一份", "丙.txt"))
        let sizes = talk.draft.files.map(\.size), ids = talk.draft.files.map(\.hash)
        await server.set { $0.stall = 1_000_000 }
        talk.send()
        await until("第二份传了一部分") { talk.sent[ids[1]] == 1 << 20 }
        #expect(talk.sent == [ids[0]: sizes[0], ids[1]: 1 << 20])
        await server.set { $0.stall = .max }
        await until("发出去了") { texts(talk) == ["问  done"] && talk.sent.isEmpty }
    }

    /// 传到一半退出，重开自己接着传，问题只发一次。
    @Test func quitHalfway() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main), big = folder.appending(path: "录音.m4a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try Data(repeating: 7, count: 5_000_000).write(to: big)
        shion.show(talk, in: .main); talk.draft.model = "m1"; await talk.attach(big); try FileManager.default.removeItem(at: big)
        await server.set { $0.stall = 1_000_000 }
        talk.send()
        await until("传了一部分") { talk.sent.values.first == 1 << 20 }
        shion.stop(); await server.set { $0.stall = .max }
        let again = await online(), same = again.talk(talk.id)
        again.show(same, in: .main)
        await until("接着发出去了") { texts(same) == ["问  done"] }
        #expect(await server.bodies.count == 1 && files(same).first?.map(\.name) == ["录音.m4a"])
    }

    /// 刚传完服务端又没了，自己再传一遍；太大的，那句留着说明原因，放得回输入框。
    @Test func missingAndTooLarge() async throws {
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "看看"; await talk.attach(try note("第一页"))
        let id = talk.draft.files[0].hash
        await server.set { $0.holds = true }
        talk.send()
        await until("发到了") { await server.held == 1 }
        await server.lose(id); await server.set { $0.holds = false }
        await until("又传了一遍") { texts(talk) == ["问 看看 done", "答 收到 done"] }
        #expect(await Set(server.bodies).count == 1, "重发的一字不差")

        await server.set { $0.fileLimit = 3 }
        talk.draft.text = "再看这个"; await talk.attach(try note("更长的一页", "大.txt")); talk.send()
        await until("说太大") { if case .asked(let asked)? = talk.lines.last?.content { asked.problem?.code == "file_too_large" && asked.unsent } else { false } }
        talk.takeBack(talk.lines.last!.id)
        #expect(talk.draft.text == "再看这个" && talk.draft.files.map(\.name) == ["大.txt"])
    }

    /// 没配对时带上的，配对后跟着走。撤销配对，留着看的都清掉，还没发的不动。
    @Test func filesFollowTheDraft() async throws {
        let address = "https://a.example", shion = make([address: server], keys: MemoryKeys(nil))
        await shion.newTalk(in: .main).attach(try note("没配对时选的", "甲.txt"))
        await pair(shion, address)
        let talk = shion.shown(in: .main)!
        #expect(talk.draft.files.map(\.name) == ["甲.txt"])
        talk.draft.model = "m1"; talk.send()
        await until("收下了") { texts(talk) == ["问  done"] }
        let another = shion.newTalk(in: .quick); shion.show(another, in: .quick)
        await another.attach(try note("没送到的", "丙.txt")); await server.set { $0.dropsAsks = true }
        another.draft.model = "m1"; another.send()
        await until("没送到") { await server.bodies.count >= 2 }
        await talk.attach(try note("还没发的", "乙.txt"))
        #expect(kept.count == 3)
        let left = talk.draft.files[0].hash, waiting = files(another)[0][0].hash
        await server.revoke()
        await until("回到配对") { if case .unpaired = shion.link { true } else { false } }
        #expect(kept == [left, waiting].sorted())
    }

    /// 不解除、直接配到另一台，前一台留着看的也清掉，写了一半的不动。
    @Test func switchingServersClearsCopies() async throws {
        let first = "https://a.example", other = "https://b.example", shion = make([first: server, other: FakeServer()], keys: MemoryKeys(nil))
        await pair(shion, first)
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; await talk.attach(try note("发过的", "甲.txt")); talk.send()
        await until("收下了") { texts(talk) == ["问  done"] }
        await talk.attach(try note("写了一半的", "乙.txt"))
        let left = talk.draft.files[0].hash
        await pair(shion, other)
        #expect(kept == [left])
    }

    /// 留着看的超过了就从最久没碰的删起；草稿里用着的不算，也不删。
    @Test func oldCopiesMakeRoom() async throws {
        let depot = Shelf(folder: folder).depot
        var ids: [String] = []
        for i in 0..<5 { ids.append(try await depot.take { try Data(repeating: UInt8(i), count: 100).write(to: $0) }.id); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: depot.place(of: ids[i])!.path) }
        // 原件是老文件，拷进来那一刻起算新的
        let old = try note("老文件"); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: old.path)
        ids.append(try await depot.take { try Depot.copy(old, to: $0) }.id)
        // 正在放进来的不碰；放了几天还在的，是上次没放完的
        let coming = folder.appending(path: "files/new-1"), left = folder.appending(path: "files/new-2")
        for file in [coming, left] { try Data([1]).write(to: file) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -200_000)], ofItemAtPath: left.path)
        depot.tidy(keeping: [ids[0]], cap: 250)
        #expect(kept == [ids[0], ids[3], ids[4], ids[5], "new-1"].sorted())
        #expect(try await depot.named(Attached(hash: ids[5], name: "../上/下.txt", mediaType: "text/plain", size: 9)).lastPathComponent == ".._上_下.txt")
    }

    /// 协议不收的字符，带上的时候就换掉，不然整句都发不出去。
    @Test(arguments: [("a\\b\n.txt", "a_b_.txt"), ("カ\u{3099}イト\u{3099}.pdf", "ガイド.pdf"), ("..", "file"), ("  ", "file"), ("第3回 📝.md", "第3回 📝.md")])
    func namesTheServerAccepts(_ name: String, _ clean: String) { #expect(Array(Depot.clean(name).unicodeScalars) == Array(clean.unicodeScalars)) }

    @Test func longTitlesAndOddTypes() {
        let name = Depot.clean(String(repeating: "很长的标题", count: 60) + ".txt")
        #expect(name.utf8.count <= 255 && name.utf8.count > 250 && name.hasSuffix(".txt") && name.hasPrefix("很长的标题"))
        #expect(Depot.clean(String(repeating: "a", count: 300)).utf8.count == 255)
        #expect(Depot.clean(mediaType: "text/plain; charset=utf-8") == "text/plain" && Depot.clean(mediaType: "") == "application/octet-stream" && Depot.clean(mediaType: "图片") == "application/octet-stream")
    }

    /// 旧版本留下的草稿没有 files 这一项，照样读得出来。
    @Test func olderDrafts() throws {
        #expect(try Wire.decode(Draft.self, from: Data(#"{"text":"旧的","withoutMemory":false}"#.utf8)).text == "旧的")
    }
}
