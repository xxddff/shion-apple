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
        talk.stop(talk.lines[0].id)
        await until("还回来了") { talk.lines.isEmpty && talk.draft.text == "整理一下这段" && talk.draft.files.map(\.name) == ["录音.m4a"] }
        await server.set { $0.stall = .max }
        #expect(await server.bodies.isEmpty)
        talk.draft.text += "，要点就行"; talk.send()
        await until("发出去了") { texts(talk) == ["问 整理一下这段，要点就行 done", "答 收到 done"] }
        #expect(await server.files.values.first?.count == 5_000_000)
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

    /// 留着看的超过了就从最久没碰的删起；草稿里用着的不算，也不删。
    @Test func oldCopiesMakeRoom() async throws {
        let depot = Shelf(folder: folder).depot
        var ids: [String] = []
        for i in 0..<5 { ids.append(try await depot.take { try Data(repeating: UInt8(i), count: 100).write(to: $0) }.id); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: depot.place(of: ids[i])!.path) }
        // 原件是老文件，拷进来那一刻起算新的
        let old = try note("老文件"); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: old.path)
        ids.append(try await depot.take { try Depot.copy(old, to: $0) }.id)
        depot.tidy(keeping: [ids[0]], cap: 250)
        #expect(kept == [ids[0], ids[3], ids[4], ids[5]].sorted())
        #expect(try await depot.named(Attached(hash: ids[5], name: "../上/下.txt", mediaType: "text/plain", size: 9)).lastPathComponent == ".._上_下.txt")
    }

    /// 协议不收的字符，带上的时候就换掉，不然整句都发不出去。
    @Test(arguments: [("a\\b\n.txt", "a_b_.txt"), ("カ\u{3099}イト\u{3099}.pdf", "ガイド.pdf"), ("..", "file"), ("  ", "file"), ("第3回 📝.md", "第3回 📝.md")])
    func namesTheServerAccepts(_ name: String, _ clean: String) { #expect(Array(Depot.clean(name).unicodeScalars) == Array(clean.unicodeScalars)) }

    /// 旧版本留下的草稿没有 files 这一项，照样读得出来。
    @Test func olderDrafts() throws {
        #expect(try Wire.decode(Draft.self, from: Data(#"{"text":"旧的","withoutMemory":false}"#.utf8)).text == "旧的")
    }
}
