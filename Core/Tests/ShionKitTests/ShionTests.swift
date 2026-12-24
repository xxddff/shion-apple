import Foundation
import Observation
import ShionProtocol
import Synchronization
import Testing
@testable import ShionKit

/// 整套接起来：连接、重连、落盘、给界面看的对象。
@MainActor @Suite struct ShionTests {
    let server = FakeServer(), keys = MemoryKeys(Access(address: URL(string: "https://shion.example:8443")!, token: "t0"))
    let folder = Scratch.folder()

    /// 等待都当场过，只有心跳那 20 秒一直等到取消。
    func make(now: @escaping @Sendable () -> Date = { .now }, convert: @escaping @Sendable (URL, String, URL) -> ReadableImageMediaType? = { _, _, _ in nil },
              timeZone: @escaping @Sendable () -> String? = { "Asia/Tokyo" }) -> Shion {
        var tools = Tools(sleep: { wait in if wait == .seconds(20) { try? await Task.sleep(for: .seconds(3600)) } else { try? await Task.sleep(for: .milliseconds(2)) } }, now: now)
        tools.convert = convert; tools.timeZone = timeZone
        return Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { [server] _ in server }
    }
    func until(_ what: Comment, _ met: @MainActor () async -> Bool) async {
        for _ in 0..<600 { if await met() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        Issue.record("等不到：\(what)")
    }
    func texts(_ talk: Talk) -> [String] {
        talk.lines.map { switch $0.content {
        case .asked(let asked): "问 \(asked.text) \(asked.phase)"
        case .answered(let answered): "答 " + answered.blocks.map { if case .text(let text) = $0.kind { text } else { "?" } }.joined() + " \(answered.phase)"
        } }
    }
    func online() async -> Shion { let shion = make(); shion.start(); await until("连上") { shion.link == .online }; return shion }

    @Test func firstQuestionInANewTalk() async {
        let shion = await online()
        #expect(shion.models.map(\.id) == ["m1", "m2"] && shion.pendingActionCount == 2)
        await server.set { $0.answersAtOnce = false }
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        // 第一天：没选过模型，也问得出去
        #expect(talk.model == "m1" && talk.sendProblem == nil)
        talk.draft.text = "  帮我准备报名材料 "; talk.send()
        #expect(texts(talk) == ["问 帮我准备报名材料 sending"] && talk.draft.text.isEmpty && talk.stopTarget == talk.lines[0].id)
        await until("在那一串里出现") { texts(talk) == ["问 帮我准备报名材料 running"] }
        let id = talk.lines[0].id
        await server.begin(talk.id, for: id); await server.say(talk.id, "报名"); await server.say(talk.id, "表📝")
        await until("一段段来") { texts(talk).last == "答 报名表📝 running" }
        #expect(talk.lines[0].id == id && talk.stopTarget == "a-" + id)
        await server.finish(talk.id)
        await until("答完") { texts(talk).last == "答 报名表📝 done" }
        #expect(talk.stopTarget == nil && shion.talks.map(\.id) == [talk.id])
        #expect(await server.bodies.count == 1)
    }

    /// 换讨论、收起速问的时候，听写总是晚一步才收尾。讨论已经放下了，最后半句也留得住；重新打开过以后，旧的那个再改就不算数。
    @Test func wordsThatComeAfterPuttingDown() async {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let shion = await online(), old = shion.talk("s"), quick = shion.newTalk(in: .quick)
        shion.show(old, in: .main); old.draft.text = "第一段，"; shion.show(quick, in: .quick); quick.draft.text = "随手，"
        shion.show(shion.talk("t"), in: .main); shion.show(nil, in: .quick)
        old.draft.text += "后半句"; quick.draft.text += "后半句"
        let back = shion.talk("s"), quickBack = shion.talk(quick.id)
        #expect(back !== old && back.draft.text == "第一段，后半句" && quickBack.draft.text == "随手，后半句")
        shion.show(back, in: .main); back.draft.text = "改过了"; shion.show(nil, in: .main)
        old.draft.text = "旧的那个还在改"
        shion.stop()
        let again = await online()
        #expect(again.talk("s").draft.text == "改过了" && again.talk(quick.id).draft.text == "随手，后半句")
    }

    /// 每句带着问的时候在哪个时区。断网时说的，网好了再送，还是说的那时候的。
    @Test func eachQuestionKnowsWhereItWasAsked() async throws {
        await server.seed("s", turns: 1)
        let zone = Mutex("Asia/Tokyo")
        let shion = make(timeZone: { zone.withLock { $0 } }); shion.start(); await until("连上") { shion.link == .online }
        let talk = shion.talk("s"); shion.show(talk, in: .main); await until("旧的到了") { talk.lines.count == 2 }
        await server.set { $0.up = false }; await server.drop()
        await until("断了") { if case .offline = shion.link { true } else { false } }
        talk.draft.text = "在东京说的"; talk.send(); zone.withLock { $0 = "Europe/Paris" }; talk.draft.text = "落地以后说的"; talk.send()
        await server.set { $0.up = true }
        await until("都送到了") { texts(talk).filter { $0.hasPrefix("问") && $0.hasSuffix("done") }.count == 3 }
        let asked = try await server.bodies.map { try Wire.decode(Ask.self, from: $0) }
        #expect(asked.first { $0.text == "在东京说的" }?.timeZone == "Asia/Tokyo" && asked.last { $0.text == "落地以后说的" }?.timeZone == "Europe/Paris")
    }

    /// 没有名字、只知道差几小时的，不带。带了服务端会把整句退回来，这台 Mac 就一句也问不了。
    @Test func timeZonesWithoutAName() {
        #expect(["Asia/Tokyo", "America/Argentina/Buenos_Aires", "Etc/GMT-9"].allSatisfy { TimeZone(identifier: $0)?.name == $0 })
        #expect(TimeZone(identifier: "UTC")?.name != nil)
        #expect([32400, -34200, 20700].allSatisfy { TimeZone(secondsFromGMT: $0)?.name == nil })
    }

    @Test func onlyTheAnsweringLineChanges() async {
        await server.seed("s", turns: 2); await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); talk.draft.text = "再问一句"
        await until("旧的到了") { talk.lines.count == 4 }
        talk.send()
        await until("送到") { texts(talk).last == "问 再问一句 running" }
        await server.begin("s", for: talk.lines.last!.id)
        await until("开始答") { talk.lines.count == 6 }
        nonisolated(unsafe) var list = 0, other = 0
        withObservationTracking { _ = talk.lines } onChange: { list += 1 }
        withObservationTracking { _ = talk.lines[0].content } onChange: { other += 1 }
        for piece in ["周", "五", "截止"] { await server.say("s", piece) }
        await until("字来了") { texts(talk).last == "答 周五截止 running" }
        #expect(list == 0 && other == 0)
    }

    @Test func saidWhileOffline() async {
        await server.seed("s", turns: 1)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        await until("旧的到了") { talk.lines.count == 2 }
        await server.set { $0.up = false }; await server.drop()
        await until("断了") { if case .offline = shion.link { true } else { false } }
        talk.draft.text = "断着说的第一句"; talk.send(); talk.draft.text = "第二句"; talk.send()
        #expect(texts(talk).suffix(2) == ["问 断着说的第一句 sending", "问 第二句 sending"])
        await server.set { $0.up = true }
        await until("都送到、都答了") { texts(talk).filter { $0.hasPrefix("答 收到 done") }.count == 2 }
        let order = texts(talk).filter { $0.hasPrefix("问") }
        #expect(order == ["问 第0问 done", "问 断着说的第一句 done", "问 第二句 done"])
    }

    /// 一直在重试：原因跟着最近一次走，从什么时候断的不变。
    @Test func offlineSaysWhyAndSinceWhen() async {
        let shion = await online()
        await server.drop()
        await until("自己又连上") { await server.connects == 2 && shion.link == .online }
        await server.set { $0.up = false }; await server.drop()
        var since: Date?
        await until("说得出为什么") {
            guard case .offline(let from, let why) = shion.link else { return false }
            since = since ?? from
            return why.code == "server_not_found"
        }
        await until("又试了几次") { await server.connects > 5 }
        #expect(shion.link == .offline(since: since!, problem: Problem(.serverNotFound)))
    }

    /// 刚睡醒时可能还卡在旧网络上连着：说一声重连，就丢下那一次马上再来。
    @Test func reconnectDropsAStuckAttempt() async {
        let shion = await online()
        await server.set { $0.hangs = true }; await server.drop()
        await until("卡在半路") { await server.stuck == 1 }
        await server.set { $0.hangs = false }
        shion.reconnect()
        await until("又连上") { shion.link == .online }
        #expect(await server.stuck == 0)
    }

    @Test(arguments: [("shion.example", "https://shion.example"), (" http://192.0.2.7:8787/shion \n", "http://192.0.2.7:8787/shion"),
                      ("HTTPS://shion.example:8443", "HTTPS://shion.example:8443"), ("", nil), ("https://", nil), ("ftp://shion.example", nil),
                      // 没写开头的，近处的当成 http
                      ("127.0.0.1:8790", "http://127.0.0.1:8790"), ("localhost:8790/", "http://localhost:8790/"), ("Mac-mini.local", "http://Mac-mini.local"), ("nas:8790", "http://nas:8790"),
                      ("192.168.1.5:8790", "http://192.168.1.5:8790"), ("172.20.0.3", "http://172.20.0.3"), ("100.101.2.3:8790", "http://100.101.2.3:8790"), ("[::1]:8790", "http://[::1]:8790"),
                      ("https://192.168.1.5", "https://192.168.1.5"), ("172.40.0.3", "https://172.40.0.3"), ("203.0.113.7", "https://203.0.113.7"), ("10.example.com", "https://10.example.com"), ("[2001:db8::1]", "https://[2001:db8::1]"),
                      // 看着近，系统会连到外面去的
                      ("010.0.0.1:8790", "https://010.0.0.1:8790"), ("134744072", "https://134744072"), ("0x08080808", "https://0x08080808"), ("nas..local", "https://nas..local")])
    func typedAddress(_ typed: String, _ address: String?) {
        #expect(Access.address(from: typed)?.absoluteString == address)
    }

    /// 从没选过模型：用服务端列的第一个能用的；选过一次就一直用选的那个，用不了也不偷偷换。一个能用的也没有，说得出为什么。
    @Test func theFirstModelOnTheFirstDay() async {
        await server.set { $0.offers = [("m1", false), ("m2", true), ("m3", true)] }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        #expect(talk.model == "m2" && talk.sendProblem == nil)
        talk.draft.model = "m3"; talk.draft.text = "用这个"; talk.send(); await until("答完") { texts(talk).last == "答 收到 done" }
        #expect(shion.newTalk(in: .main).model == "m3")
        await server.set { $0.offers = [("m1", true), ("m3", false)] }; await server.drop(); await until("又连上") { await server.connects == 2 && shion.models.count == 2 }
        #expect(shion.newTalk(in: .main).model == "m3" && shion.newTalk(in: .main).sendProblem?.code == "account_unavailable")

        // 模型全撤掉了：以前选过、草稿里正选着的，都发不出去，写的字留着
        await server.set { $0.offers = [] }; await server.drop(); await until("又连上") { await server.connects == 3 && shion.link == .online }
        for model in [nil, "m3"] {
            let talk = shion.newTalk(in: .main); shion.show(talk, in: .main); talk.draft.model = model; talk.draft.text = "还没发的"; talk.send()
            #expect(talk.sendProblem?.code == "no_models" && talk.draft.text == "还没发的" && talk.lines.isEmpty)
        }
        #expect(talk.sendProblem?.code == "no_models")

        for (offers, code) in [([("m1", false)], "account_unavailable"), ([], "no_models")] as [([(String, Bool)], String)] {
            await server.set { $0.offers = offers }
            let shion = Shion(keys: keys, shelf: Shelf(folder: nil)) { [server] _ in server }       // 什么都没选过的另一台
            shion.start(); await until("连上") { shion.link == .online }
            #expect(shion.newTalk(in: .main).sendProblem?.code == code)
        }
    }

    /// 配对时没连上，说的是连不上，不说“断了，正在重连”；上次没存成凭据的警告，这次存成了就收掉。
    @Test func pairingAgainClearsTheWarning() async throws {
        let keys = MemoryKeys(nil), shion = Shion(keys: keys, shelf: Shelf(folder: folder)) { [server] _ in server }
        await server.set { $0.hangs = true }
        await #expect(throws: ServerError.unreachable(Problem(.serverNotFound))) { try await shion.pair(address: URL(string: "http://a.example")!, code: "对的码", deviceName: "测试") }
        await server.set { $0.hangs = false }
        keys.broken = true; try await shion.pair(address: URL(string: "http://a.example")!, code: "对的码", deviceName: "测试")
        #expect(shion.trouble == Problem(.keychain))
        keys.broken = false; try await shion.pair(address: URL(string: "http://a.example")!, code: "对的码", deviceName: "测试")
        #expect(try shion.trouble == nil && keys.load()?.token == "t1")
    }

    /// 换了一版，系统问能不能读钥匙串：窗口照样出来，说清在等什么；答应了就连上，拒绝了就说要重新配对。
    @Test(arguments: [true, false]) func theWindowDoesNotWaitForTheKeychain(allowed: Bool) async {
        let gate = DispatchSemaphore(value: 0), shion = make()
        keys.gate = gate; keys.broken = !allowed
        shion.launch(); shion.launch()
        #expect(shion.link == .connecting && shion.trouble == nil)
        await until("说清在等什么") { shion.trouble == Problem(.keychainAsking) }
        gate.signal()
        if allowed { await until("连上") { shion.link == .online }; #expect(shion.trouble == nil); #expect(await server.connects == 1) }
        else { await until("说要重新配对") { shion.trouble == Problem(.keychain) }; #expect(shion.link == .unpaired()) }
    }

    /// 系统还在问的时候就打开的讨论：答完以后发得出去。写了字的字都在，哪怕刚敲下、还没来得及存。
    @Test(arguments: [true, false]) func talksOpenedWhileTheKeychainAsks(typed: Bool) async {
        let gate = DispatchSemaphore(value: 0), keys = keys
        let tools = Tools(sleep: { wait in try? await Task.sleep(for: [.seconds(20), .milliseconds(500)].contains(wait) ? .seconds(3600) : .milliseconds(2)) })
        let shion = Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { [server] _ in server }
        func open(_ place: Shion.Place) -> Talk {       // 界面就是这么取的
            let talk = shion.shown(in: place) ?? (place == .quick ? shion.quickTalk() : shion.newTalk(in: place))
            shion.show(talk, in: place)
            return talk
        }
        keys.gate = gate; shion.launch()
        for place in Shion.Place.allCases { let talk = open(place); if typed { talk.draft.text = "写给\(place)" } }
        gate.signal(); await until("连上") { shion.link == .online }
        for place in Shion.Place.allCases {
            let talk = open(place)
            #expect(talk.draft.text == (typed ? "写给\(place)" : ""))
            talk.draft.text = "写给\(place)"; talk.send()
            await until("答完") { texts(talk) == ["问 写给\(place) done", "答 收到 done"] }
        }
    }

    /// 没答之前就重新配了一台：迟到的旧凭据不能把新的顶掉；等待的提示马上收掉，之后也不再冒出来，更不能盖掉“没存成”的警告。
    @Test(arguments: [true, false], [true, false]) func pairingWhileTheKeychainAsks(told: Bool, saved: Bool) async throws {
        let gate = DispatchSemaphore(value: 0), late = Mutex(told), keys = keys
        // told：重新配对的时候，等待的提示已经在屏幕上了；不然就是配完了它才到点
        let tools = Tools(sleep: { wait in if wait == .seconds(20) { try? await Task.sleep(for: .seconds(3600)) }; while wait == .seconds(1), !late.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(1)) } })
        let shion = Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { [server] _ in server }
        keys.gate = gate; shion.launch()
        if told { await until("说清在等什么") { shion.trouble == Problem(.keychainAsking) } }
        keys.broken = !saved
        try await shion.pair(address: URL(string: "http://new.example")!, code: "对的码", deviceName: "测试")
        let right = saved ? nil : Problem(.keychain)
        #expect(shion.trouble == right)
        await until("连上新的") { shion.link == .online }
        late.withLock { $0 = true }; try await Task.sleep(for: .milliseconds(50)); #expect(shion.trouble == right)
        gate.signal(); try await Task.sleep(for: .milliseconds(100))
        #expect(shion.serverAddress?.absoluteString == "http://new.example" && shion.link == .online && shion.trouble == right)
    }

    /// 没配过对的，照旧是没配对；样例不受影响。
    @Test func launchingWithNothingPaired() async throws {
        let fresh = Shion(keys: MemoryKeys(nil), shelf: Shelf(folder: nil)) { [server] _ in server }
        fresh.launch(); await until("没配对") { fresh.link == .unpaired() }
        let sample = try Shion.replay(#"{"step":"receive","frame":{"type":"snapshot","sub":"x","n":0}}"#); let shown = sample.link
        sample.launch(); #expect(sample.link == shown)
    }

    @Test func newTalksKeepTheLastModelAndEffort() async {
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        talk.draft.model = "m1"; talk.draft.effort = "high"; talk.draft.text = "想仔细点"; talk.send()
        await until("答完") { texts(talk).last == "答 收到 done" }
        let next = shion.newTalk(in: .main)
        #expect(next.model == "m1" && next.effort == "high")
        next.draft.model = "m2"
        #expect(next.effort == nil)
        next.draft.effort = "low"
        #expect(next.effort == "low" && talk.effort == "high")
    }

    /// 上次选过“仔细想”，这次选回默认：这句按默认发，以后的新讨论也是默认。
    @Test func backToTheDefaultEffort() async {
        let shion = await online()
        shion.chose(model: "m1", effort: "high")
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main)
        #expect(talk.effort == "high")
        talk.effort = nil
        #expect(talk.effort == nil)
        talk.draft.text = "随便答"; talk.send()
        await until("答完") { texts(talk).last == "答 收到 done" }
        let ask = await server.bodies.first.flatMap { try? Wire.decode(Ask.self, from: $0) }
        #expect(ask != nil && ask?.effort == nil && shion.newTalk(in: .main).effort == nil)
    }

    @Test func reopensWhereYouWere() async {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let before = await online()
        before.show(before.talk("t"), in: .main); before.show(before.talk("s"), in: .main)
        nonisolated(unsafe) var told = false
        withObservationTracking { _ = before.shown(in: .main) } onChange: { told = true }
        before.show(before.talk("t"), in: .main); before.show(before.talk("s"), in: .main)
        #expect(told)
        let after = make(); after.start()
        #expect(after.shown(in: .main)?.id == "s")
        await until("接着看") { after.shown(in: .main)?.lines.count == 2 }
        after.show(nil, in: .main)
        let again = make(); again.start()
        #expect(again.shown(in: .main) == nil)
    }

    /// 断着网打开 App，接着上次那段写。那时还不知道分支，连上了照样送得到；那段要是已经没了，就把话还给用户。
    @Test(arguments: [false, true]) func writesOfflineAfterReopening(_ gone: Bool) async {
        await server.seed("s", turns: 1)
        let before = await online()
        before.show(before.talk("s"), in: .main); await until("到了") { before.talk("s").lines.count == 2 }
        before.stop(); await server.set { $0.up = false }
        let after = make(); after.start()
        let talk = after.shown(in: .main)!
        #expect(talk.lines.isEmpty && !talk.isNew, "旧讨论还没取到，不是新讨论")
        talk.draft.model = "m1"
        for text in ["断着写的", "又一句"] { talk.draft.text = text; talk.send() }
        #expect(texts(talk) == ["问 断着写的 sending", "问 又一句 sending"])
        if gone { await server.forbid("s") }
        await server.set { $0.up = true }
        if gone {
            await until("还给用户") { talk.removed && texts(talk) == ["问 断着写的 failed", "问 又一句 failed"] }
            #expect(await server.bodies.isEmpty)
            talk.takeBack(talk.lines[0].id)
            #expect(talk.draft.text == "断着写的")
        } else {
            await until("都答了") { texts(talk).suffix(4) == ["问 断着写的 done", "答 收到 done", "问 又一句 done", "答 收到 done"] }
            #expect(await server.bodies.count == 2)
        }
    }

    /// 停在一段还没写字的新讨论上退出，重开还是一段新的，不会说它“已经不在了”。
    @Test func reopensOnAnEmptyNewTalk() async {
        let before = await online()
        before.show(before.newTalk(in: .main), in: .main)
        for _ in 1...2 {
            let after = make(); after.start(); await until("连上") { after.link == .online }
            try? await Task.sleep(for: .milliseconds(30))
            let talk = after.shown(in: .main)
            #expect(talk != nil && talk?.removed == false && talk?.isNew == true && talk?.lines.isEmpty == true)
        }
        #expect(await server.subscribes.isEmpty)
    }

    /// 界面手里还拿着放下过的那一段，再拿来看照样跟着更新。
    @Test func showingATalkThatWasPutDown() async {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        await until("到了") { talk.lines.count == 2 }
        shion.show(shion.talk("t"), in: .main)
        shion.show(talk, in: .main); talk.draft.text = "接着问"; talk.send()
        await until("答完") { texts(talk).suffix(2) == ["问 接着问 done", "答 收到 done"] }
        #expect(shion.shown(in: .main) === talk && shion.talk("s") === talk)
    }

    /// 速问：刚问完几分钟内、还在答、写了一半，都停在刚才那段；不然另起一段。
    @Test func quickAskStaysForAFewMinutes() async {
        let clock = Clock()
        let shion = make(now: { clock.now }); shion.start(); await until("连上") { shion.link == .online }
        let first = shion.quickTalk()
        shion.show(first, in: .quick); first.draft.model = "m1"; first.draft.text = "随手问一句"; first.send()
        await until("答完") { texts(first).last == "答 收到 done" }
        shion.show(nil, in: .quick)
        clock.now += 4 * 60
        #expect(shion.quickTalk().id == first.id)
        clock.now += 2 * 60
        let second = shion.quickTalk()
        #expect(second.id != first.id && second.lines.isEmpty)

        await server.set { $0.answersAtOnce = false }
        shion.show(second, in: .quick); second.draft.model = "m1"; second.draft.text = "要答很久的"; second.send()
        await until("送到") { texts(second) == ["问 要答很久的 running"] }
        clock.now += 60 * 60
        #expect(shion.quickTalk().id == second.id)
        await server.finish(second.id)
        await until("停下来了") { second.stopTarget == nil }
        second.draft.text = "写了一半"
        #expect(shion.quickTalk().id == second.id)
        second.draft.text = ""; clock.now += 60 * 60
        #expect(shion.quickTalk().id != second.id)
    }

    @Test func proxyHeadersAreKeptWithThePairing() async throws {
        let keys = MemoryKeys(nil), given = Access.cloudflare(id: "编号", secret: "密钥")
        nonisolated(unsafe) var used: [[String: String]] = []
        let shion = Shion(keys: keys, shelf: Shelf(folder: nil)) { [server] in used.append($0.headers); return server }
        try await shion.pair(address: URL(string: "https://shion.example")!, code: "对的码", deviceName: "示例 Mac", headers: given)
        #expect(try given.count == 2 && used == [given, given] && keys.load()?.headers == given)
        #expect(Access.cloudflare(id: "只填了一个", secret: " ") == [:])
    }

    /// 说了“这次不用记忆”，没发成的重试、撤回来再发，都还是不用。
    @Test func withoutMemorySurvivesRetryAndTakeBack() async {
        await server.set { $0.refuses = Problem(code: "model_unavailable", params: [:]) }
        let shion = await online(), talk = shion.newTalk(in: .main)
        func asks() async -> [Ask] { await server.bodies.compactMap { try? Wire.decode(Ask.self, from: $0) } }
        func failed() -> Bool { texts(talk) == ["问 这句别记 failed"] }
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "这句别记"; talk.draft.withoutMemory = true; talk.send()
        await until("没答应") { failed() }
        #expect(!talk.draft.withoutMemory)
        talk.retry(talk.lines[0].id)
        await until("还是没答应") { await server.bodies.count == 2 && failed() }
        talk.takeBack(talk.lines[0].id)
        #expect(talk.lines.isEmpty && talk.draft.text == "这句别记" && talk.draft.withoutMemory)
        await server.set { $0.refuses = nil }
        talk.send()
        await until("答完") { texts(talk).last == "答 收到 done" }
        #expect(await asks().map(\.withoutMemory) == [true, true, true])
        #expect(await asks().map(\.create) == [true, true, true])
    }

    /// 前一句在画面里都答完了，回音才到：排在后面的那句要马上接着发，不能一直停在“发送中”。
    @Test func lateReplyDoesNotHoldUpTheNextQuestion() async {
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "先建起来"; talk.send()
        await until("答完") { texts(talk).last == "答 收到 done" }
        await server.set { $0.slowReplies = true }
        talk.draft.text = "回音慢的"; talk.send()
        await until("画面先到") { texts(talk).suffix(2) == ["问 回音慢的 done", "答 收到 done"] }
        talk.draft.text = "后一句"; talk.send()
        #expect(texts(talk).last == "问 后一句 sending")
        await server.set { $0.slowReplies = false }
        await until("接着发") { texts(talk).suffix(2) == ["问 后一句 done", "答 收到 done"] }
    }

    /// 刚点了发送就撤回：不能再发出去。
    @Test func takingBackRightAwaySendsNothing() async {
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "收回的"; talk.send()
        talk.stop(talk.lines[0].id)
        #expect(talk.draft.text == "收回的" && talk.lines.isEmpty)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(await server.bodies.isEmpty)
        talk.draft.text = "改好了"; talk.send()
        await until("只发改好的") { texts(talk) == ["问 改好了 done", "答 收到 done"] }
        #expect(await server.bodies.count == 1)
    }

    /// 断着网新起一段，连写三句，撤下第一句，重开 App 再连上：由第二句来新建讨论。
    @Test func theNextQuestionCreatesTheTalk() async {
        await server.set { $0.up = false }
        let before = make(); before.start()
        let first = before.newTalk(in: .main)
        before.show(first, in: .main); first.draft.model = "m1"
        for text in ["甲", "乙", "丙"] { first.draft.text = text; first.send() }
        first.stop(first.lines[0].id)
        #expect(first.draft.text == "甲" && texts(first) == ["问 乙 sending", "问 丙 sending"])
        before.stop(); await server.set { $0.up = true }
        let after = await online(), talk = after.shown(in: .main)!
        await until("都答了") { texts(talk) == ["问 乙 done", "答 收到 done", "问 丙 done", "答 收到 done"] }
        #expect(await server.bodies.compactMap { try? Wire.decode(Ask.self, from: $0) }.map(\.create) == [true, nil])
        #expect(talk.draft.text == "甲")
    }

    /// 第一句没被答应，也由后一句来新建。
    @Test func aRefusedFirstQuestionDoesNotBlockTheNext() async {
        let shion = await online(), talk = shion.newTalk(in: .main)
        await server.set { $0.refuses = Problem(code: "model_unavailable", params: [:]) }
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "甲"; talk.send()
        await until("没答应") { texts(talk) == ["问 甲 failed"] }
        await server.set { $0.refuses = nil }
        talk.draft.text = "乙"; talk.send()
        await until("乙答了") { texts(talk) == ["问 甲 failed", "问 乙 done", "答 收到 done"] }
    }

    /// 第一句发出去没有回音，断了很久，这期间点了停又写了一句。连上之后停要再说一遍，后一句才知道该不该新建。
    @Test(arguments: [false, true]) func stopIsRepeatedAfterALongBreak(_ arrived: Bool) async {
        await server.set { $0.losesReplies = true; $0.answersAtOnce = false; $0.dropsAsks = !arrived }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "甲"; talk.send()
        await until("发过") { await server.bodies.count >= 1 }
        await server.set { $0.up = false }; await server.drop()
        await until("断了") { if case .offline = shion.link { true } else { false } }
        talk.stop(talk.lines[0].id); talk.draft.text = "乙"; talk.send()
        try? await Task.sleep(for: .milliseconds(60))       // 停试了几次都没说出去，不再试了
        await server.set { $0.up = true; $0.losesReplies = false; $0.dropsAsks = false }
        await until("乙送到，甲停了") { texts(talk) == (arrived ? ["问 甲 stopped", "问 乙 running"] : ["问 乙 running"]) }
        #expect(talk.draft.text == (arrived ? "" : "甲"))
    }

    /// 没答成的那句：点了马上有反应，还在原来那一行里重答。
    @Test func retryAnswersInPlace() async {
        await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "问一句"; talk.send()
        await until("送到") { texts(talk) == ["问 问一句 running"] }
        let question = talk.lines[0].id
        await server.begin(talk.id, for: question); await server.say(talk.id, "答了一半"); await server.finish(talk.id, .failed)
        await until("没答成") { texts(talk) == ["问 问一句 failed", "答 答了一半 failed"] }
        #expect(talk.retryTarget == "a-" + question && talk.stopTarget == nil)

        await server.set { $0.losesReplies = true }
        talk.retry(talk.retryTarget!)
        #expect(texts(talk) == ["问 问一句 sending", "答 答了一半 sending"] && talk.retryTarget == nil && talk.stopTarget == "a-" + question)
        await until("重新在答") { texts(talk) == ["问 问一句 running", "答  running"] }
        await server.set { $0.losesReplies = false }
        await server.say(talk.id, "这次好了"); await server.finish(talk.id)
        await until("答完") { texts(talk) == ["问 问一句 done", "答 这次好了 done"] }
        #expect(await Set(server.retries).count == 1)
        #expect(talk.retryTarget == nil && talk.state.outbox.isEmpty)
    }

    @Test func refusedRetrySaysWhy() async {
        await server.seed("s", turns: 1); await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); talk.draft.text = "再问"
        await until("到了") { talk.lines.count == 2 }
        #expect(talk.retryTarget == nil)
        talk.send(); await until("送到") { texts(talk).last == "问 再问 running" }
        await server.finish("s", .failed)
        await until("没答成") { talk.retryTarget == talk.lines.last?.id && talk.lines.count == 3 }
        await server.set { $0.refuses = Problem(code: "account_unavailable", params: [:]) }
        talk.retry(talk.retryTarget!)
        await until("说明为什么") { if case .asked(let asked)? = talk.lines.last?.content { asked.phase == .failed && asked.problem?.code == "account_unavailable" } else { false } }
        #expect(talk.retryTarget == talk.lines.last?.id)
        if case .asked(let asked)? = talk.lines.last?.content { #expect(!asked.unsent) }
    }

    /// 断着的时候点了重答，又改了主意：什么都不发。
    @Test func retryCanBeCalledOff() async {
        await server.seed("s", turns: 1); await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); talk.draft.text = "再问"; await until("到了") { talk.lines.count == 2 }
        talk.send(); await until("送到") { texts(talk).last == "问 再问 running" }
        await server.finish("s", .stopped); await until("停了") { texts(talk).last == "问 再问 stopped" }
        await server.set { $0.up = false }; await server.drop()
        await until("断了") { if case .offline = shion.link { true } else { false } }
        talk.retry(talk.retryTarget!)
        #expect(texts(talk).last == "问 再问 sending")
        talk.stop(talk.stopTarget!)
        #expect(texts(talk).last == "问 再问 stopped" && talk.retryTarget != nil)
        await server.set { $0.up = true }
        await until("又连上") { shion.link == .online && !talk.state.feed.waiting }
        #expect(await server.retries.isEmpty)
        talk.retry(talk.retryTarget!)
        await until("重新在答") { texts(talk).last == "问 再问 running" }
    }

    /// 刚点了重答又点停，重答还在路上：停的是这一次，它后来到了也不再答。
    @Test(arguments: [false, true]) func stoppingARetryOnItsWay(_ arrived: Bool) async {
        await server.seed("s", turns: 1); await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); talk.draft.text = "再问"; await until("到了") { talk.lines.count == 2 }
        talk.send(); await until("送到") { texts(talk).last == "问 再问 running" }
        await server.finish("s", .failed); await until("没答成") { talk.retryTarget != nil }
        await server.set { $0.slowReplies = !arrived; $0.losesReplies = arrived }
        talk.retry(talk.retryTarget!)
        await until("重答出门了") { await server.retries.count >= 1 }
        if arrived { await until("在答") { texts(talk).last == "问 再问 running" } }
        talk.stop(talk.stopTarget!)
        await until("停的有回音") { talk.state.stops.isEmpty }
        await server.set { $0.slowReplies = false; $0.losesReplies = false }
        await until("停下来了") { texts(talk).last == (arrived ? "问 再问 stopped" : "问 再问 failed") && talk.state.outbox.isEmpty && talk.retryTarget != nil }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await server.started.count == (arrived ? 1 : 0))
        #expect(texts(talk).last != "问 再问 running")
    }

    @Test func seenIsSaidOnce() async {
        await server.seed("s", turns: 1); await server.change("s") { $0.unread = true }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        #expect(talk.head?.unread == true)
        talk.seen()             // 内容还没到，不能算看过
        await until("到了") { talk.lines.count == 2 }
        #expect(await server.reads.isEmpty)
        talk.seen(); talk.seen(); talk.seen()
        await until("算看过了") { talk.head?.unread == false && shion.talks.first?.unread == false }
        #expect(await server.reads.count == 1)
        await server.change("s") { $0.unread = true; $0.updatedAt += 60 }
        await until("又有新的") { talk.head?.unread == true }
        talk.seen()
        await until("也算看过了") { talk.head?.unread == false }
        #expect(await server.reads.count == 2)
    }

    @Test func quickAsksSayWhereTheyCameFrom() async {
        let shion = await online()
        func origins() async -> [AskOrigin?] { await server.bodies.compactMap { try? Wire.decode(Ask.self, from: $0) }.map(\.origin) }
        for place in Shion.Place.allCases {
            let talk = shion.newTalk(in: place)
            shion.show(talk, in: place); talk.draft.model = "m1"
            for text in ["第一句", "第二句"] { talk.draft.text = text; talk.send(); await until("答完") { talk.lines.count.isMultiple(of: 2) && texts(talk).last == "答 收到 done" && texts(talk).contains("问 \(text) done") } }
        }
        #expect(await origins() == [nil, nil, .quick, nil])
    }

    /// 断着网随手问了一句就退出，重开以后送到的，还是随手问。
    @Test func aQuickAskFromBeforeQuittingStaysQuick() async {
        await server.set { $0.up = false }
        let before = make(); before.start()
        before.chose(model: "m1", effort: nil)          // 沿用上次选的：这次选了模型，草稿不空，会顺带记住
        let talk = before.quickTalk()
        before.show(talk, in: .quick); talk.draft.text = "顺手问"; talk.send(); before.stop()
        await server.set { $0.up = true }
        let shion = await online()
        await until("送到") { shion.talks.map(\.id) == [talk.id] }
        let ask = await server.bodies.first.flatMap { try? Wire.decode(Ask.self, from: $0) }
        #expect(ask?.create == true && ask?.origin == .quick)
    }

    /// 随手问写了一半就退出，重开再发，还记得是随手问的。收起来的有草稿就先露出来。
    @Test func foldedUnlessSomethingIsUnsent() async {
        let before = await online(), draft = before.newTalk(in: .quick)
        draft.draft.text = "写了一半"; before.flush()
        await server.seed("s", turns: 1); await server.change("s") { $0.origin = .quick; $0.folded = true }
        let shion = await online(), talk = shion.talk("s")
        await until("收着") { shion.talks.map(\.folded) == [true] && shion.talks[0].origin == .quick }
        talk.draft.text = "接着写"
        await until("露出来") { shion.talks.map(\.folded) == [false] }
        talk.draft.text = ""
        await until("又收起来") { shion.talks.map(\.folded) == [true] }
        let again = shion.newTalk(in: .quick)
        #expect(again.id == draft.id && again.draft.text == "写了一半")
        again.draft.model = "m1"; again.send()
        await until("送到") { await server.bodies.count == 1 }
        #expect(await server.bodies.first.flatMap { try? Wire.decode(Ask.self, from: $0) }?.origin == .quick)
    }

    /// 她正答着，换个模型接着问：不报错，等她答完马上发。
    @Test func anotherModelWaitsForTheAnswer() async {
        await server.set { $0.answersAtOnce = false }
        let tools = Tools(sleep: { _ in try? await Task.sleep(for: .seconds(3600)) })       // 歇着就一直歇，只能靠她答完来叫醒
        let shion = Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { [server] _ in server }
        shion.start(); await until("连上") { shion.link == .online }
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "先问一句"; talk.send()
        await until("送到") { texts(talk) == ["问 先问一句 running"] }
        await server.begin(talk.id, for: talk.lines[0].id); await until("在答") { talk.lines.count == 2 }
        talk.draft.model = "m2"; talk.draft.text = "换一个再问"; talk.send()
        await until("先不收") { await server.bodies.count == 2 }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(texts(talk).last == "问 换一个再问 sending")
        await server.finish(talk.id)
        await until("答完就发") { await server.bodies.count == 3 && texts(talk).last == "问 换一个再问 running" }
        #expect(await Set(server.bodies).count == 2)
    }

    /// 往上翻得太多，服务端一次给不了：退回最近一页，说明翻不上去了，别一直断开重连。
    @Test func aWindowTooLargeFallsBack() async {
        await server.seed("s", turns: 10)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); await until("到了") { talk.lines.count == 4 }
        await server.set { $0.windowLimit = 8 }
        await talk.loadOlder()
        await until("退回最近一页") { shion.link == .online && talk.lines.count == 4 && talk.olderLimited }
        let connects = await server.connects
        #expect(connects == 2 && talk.hasOlder)
        await talk.loadOlder()
        #expect(await server.connects == connects)
    }

    /// 连最近一页都太大：这一段说打不开，不再一遍遍重连，别的讨论照常用。
    @Test func aTalkTooLargeToOpenLeavesTheRestAlone() async {
        await server.seed("big", turns: 1); await server.seed("small", turns: 6); await server.set { $0.tooLarge = ["big"] }
        let shion = await online(), big = shion.talk("big"), small = shion.talk("small")
        shion.show(small, in: .quick); await until("到了") { small.lines.count == 4 }
        await small.loadOlder()
        shion.show(big, in: .main)
        await until("说打不开") { big.problem?.code == "window_too_large" && shion.link == .online }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await server.connects == 2 && small.problem == nil && small.lines.count == 12, "翻出来的还在")
        await server.set { $0.tooLarge = [] }
        shion.reconnect()
        await until("再试一次就好了") { big.lines.count == 2 && big.problem == nil }
    }

    @Test func lostReplyIsNotAskedTwice() async {
        await server.set { $0.losesReplies = true }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "只问一次"; talk.send()
        // 回音一直丢，也从那一串里看得到已经答了；重发的都是同一份字节，服务端只算一次
        await until("答了") { texts(talk) == ["问 只问一次 done", "答 收到 done"] }
        #expect(Set(await server.bodies).count == 1)
        #expect(await server.lines[talk.id]?.count == 2)
    }

    @Test func survivesQuitting() async {
        await server.set { $0.up = false }
        let before = make(); before.start()
        let talk = before.newTalk(in: .main)
        talk.draft.model = "m1"; talk.draft.text = "没送到就退出了"; talk.send()
        talk.draft.text = "写了一半"; talk.reading = "某一行"; talk.readingPart = 0.4
        before.flush()
        await server.set { $0.up = true }
        let after = await online()
        await until("重开之后自己送到") { await server.lines[talk.id]?.count == 2 }
        let again = after.talk(talk.id)
        #expect(again.draft.text == "写了一半" && again.reading == "某一行" && again.readingPart == 0.4 && again.draft.model == "m1")
        after.show(again, in: .main)
        await until("看得到") { texts(again) == ["问 没送到就退出了 done", "答 收到 done"] }
        let kept = folder.appending(path: Shion.folder(for: after.serverAddress!) + "/outbox/")
        #expect(FileManager.default.fileExists(atPath: kept.path))
        await until("不再留着") { !FileManager.default.fileExists(atPath: kept.appending(path: talk.id + ".json").path) }
    }

    @Test func halfWrittenNewTalkComesBack() async {
        let shion = await online(), quick = shion.newTalk(in: .quick)
        quick.draft.text = "速问写了一半"
        #expect(shion.newTalk(in: .quick) === quick && shion.newTalk(in: .main) !== quick)
        shion.flush()
        let again = await online()
        #expect(again.newTalk(in: .quick).draft.text == "速问写了一半")
        quick.draft.model = "m1"; shion.show(quick, in: .quick); quick.send()
        #expect(shion.newTalk(in: .quick) !== quick)
    }

    @Test func stoppingBeforeItArrivesGivesTheWordsBack() async {
        await server.set { $0.losesReplies = true; $0.refuses = nil }
        let shion = await online()
        await server.set { $0.up = false }; await server.drop()
        let talk = shion.newTalk(in: .main)
        talk.draft.model = "m1"; talk.draft.text = "说错了"; talk.send()
        talk.stop(talk.lines[0].id)
        #expect(talk.lines.isEmpty && talk.draft.text == "说错了")
        #expect(await server.bodies.isEmpty)
    }

    @Test func stoppingAnAnswerFreezesItAtOnce() async {
        await server.set { $0.answersAtOnce = false }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "说个长的"; talk.send()
        await until("送到") { texts(talk) == ["问 说个长的 running"] }
        await server.begin(talk.id, for: talk.lines[0].id); await server.say(talk.id, "从前")
        await until("开始答") { texts(talk).last == "答 从前 running" }
        talk.stop(talk.stopTarget!)
        #expect(texts(talk).last == "答 从前 stopped" && talk.stopTarget != talk.lines.last?.id)
        await until("服务端也停了") { texts(talk) == ["问 说个长的 stopped", "答 从前 stopped"] }
    }

    @Test func refusedStaysAndCanBeRetried() async {
        await server.set { $0.refuses = Problem(code: "model_unavailable", params: ["modelId": "m1"]) }
        let shion = await online(), talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "先被拒"; talk.send()
        await until("标成没发成") { texts(talk) == ["问 先被拒 failed"] }
        if case .asked(let asked) = talk.lines[0].content { #expect(asked.problem?.code == "model_unavailable") }
        await server.set { $0.refuses = nil }
        talk.retry(talk.lines[0].id)
        await until("再发就成了") { texts(talk) == ["问 先被拒 done", "答 收到 done"] }
    }

    @Test func scrollingUp() async {
        await server.seed("s", turns: 6)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        await until("最近一页") { talk.lines.count == 4 && talk.hasOlder }
        let kept = talk.lines[0]
        await server.set { $0.pageLimit = 10 }
        await talk.loadOlder()
        #expect(talk.lines.count == 10 && talk.lines.contains { $0 === kept })
        await talk.loadOlder()
        #expect(talk.lines.count == 10 && talk.olderLimited)
    }

    @Test func nonsenseDoesNotLoopForever() async {
        await server.seed("s", turns: 1); await server.set { $0.garbles = 100 }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        await until("停下来告诉用户") { talk.problem?.code == "unreadable" }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await server.subscribes.count == 3 && shion.link == .online)
    }

    @Test func oneBrokenFrameRecovers() async {
        await server.seed("s", turns: 1)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        await until("到了") { talk.lines.count == 2 }
        await server.rawPush(#"{"sub":"?"#)
        await until("重订了一次") { await server.subscribes.count == 2 }
        await until("还在") { talk.lines.count == 2 && shion.link == .online && talk.problem == nil }
    }

    @Test func newerProtocolAsksForAnUpdate() async {
        await server.set { $0.version = 2 }
        let shion = make(); shion.start()
        await until("请用户更新") { shion.link == .needsUpdate }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await server.connects == 1)
        await server.set { $0.version = 1 }
        shion.reconnect(); shion.start()
        await until("再试就好了") { shion.link == .online }
        #expect(await server.connects == 2)
    }

    @Test func revokedDeviceForgetsEverythingButDrafts() async {
        await server.seed("s", turns: 1)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); talk.draft.text = "还没发"
        await until("到了") { talk.lines.count == 2 }
        await server.revoke()
        await until("回到配对") { if case .unpaired(let problem) = shion.link { problem?.code == "revoked" } else { false } }
        #expect(shion.talks.isEmpty && shion.models.isEmpty && shion.pendingActionCount == 0 && shion.shown(in: .main) == nil)
        #expect(try! keys.load() == nil)
        await server.set { $0.revoked = false }
        try! await shion.pair(address: URL(string: "https://shion.example:8443")!, code: "对的码", deviceName: "示例 Mac")
        await until("又连上") { shion.link == .online }
        #expect(shion.talk("s").draft.text == "还没发" && (try! keys.load())?.token == "t1")
    }

    // MARK: 换服务端

    /// 每个地址各有一台服务端，用同一个本机文件夹。
    func make(_ servers: [String: FakeServer], keys: MemoryKeys) -> Shion {
        let tools = Tools(sleep: { wait in try? await Task.sleep(for: wait == .seconds(20) ? .seconds(3600) : .milliseconds(2)) })
        return Shion(keys: keys, shelf: Shelf(folder: folder), tools: tools) { servers[$0.address.absoluteString]! }
    }
    func pair(_ shion: Shion, _ address: String) async {
        do { try await shion.pair(address: URL(string: address)!, code: "对的码", deviceName: "示例 Mac") } catch { Issue.record("没配上：\(error)") }
        await until("连上") { shion.link == .online }
    }

    /// 没配对时写的字：退出还在；配对后带进那台的新讨论，摆在主窗；那边写了一半的不动。写给 A 的只留在 A。
    @Test func wordsWrittenBeforePairing() async {
        let a = FakeServer(), b = FakeServer(), keys = MemoryKeys(nil), first = "https://a.example", other = "https://b.example"
        func open() -> Shion { let shion = make([first: a, other: b], keys: keys); shion.start(); return shion }
        let before = open(), loose = before.newTalk(in: .main)
        before.show(loose, in: .main)
        loose.draft.text = "没配对时写的"
        #expect(loose.isNew && loose.sendProblem?.code == "not_paired")
        loose.send()
        #expect(loose.lines.isEmpty && loose.draft.text == "没配对时写的")
        before.quickTalk().draft.text = "随手写的"
        before.stop()

        let shion = open()
        #expect(shion.newTalk(in: .main).draft.text == "没配对时写的")
        await pair(shion, first)
        #expect(shion.shown(in: .main)?.draft.text == "没配对时写的" && shion.newTalk(in: .quick).draft.text == "随手写的")
        #expect(shion.shown(in: .main)?.sendProblem?.code != "not_paired")

        shion.shown(in: .main)?.draft.text = "只写给 A 的"
        shion.unpair()
        #expect(shion.newTalk(in: .main).draft.isEmpty && shion.newTalk(in: .quick).draft.isEmpty)
        await pair(shion, other)
        #expect(shion.newTalk(in: .main).draft.isEmpty)
        shion.unpair(); shion.newTalk(in: .main).draft.text = "又写了一句"
        await pair(shion, first)
        #expect(shion.newTalk(in: .main).draft.text == "只写给 A 的", "那边写了一半的不动")
        shion.unpair()
        #expect(shion.newTalk(in: .main).draft.text == "又写了一句", "没带过去的还在")
    }

    /// 占住一个地方，让它写不进去：该是文件夹的放个文件，该是文件的放个文件夹。
    func block(_ place: URL) throws {
        let isFile = place.pathExtension == "json"
        try FileManager.default.createDirectory(at: isFile ? place : place.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !isFile { try Data().write(to: place) }
    }
    func there(_ address: String) -> URL { folder.appending(path: Shion.folder(for: URL(string: address)!)) }

    /// 带过去时那边写不进磁盘：原稿留着，不能两头都没有。后来写成了才删，不然解除配对以后旧稿又冒出来。
    @Test(arguments: ["", "/notes", "/new-main.json"])
    func looseWordsStayUntilTheOtherSideIsWritten(_ name: String) async throws {
        let server = FakeServer(), keys = MemoryKeys(nil), address = "https://a.example"
        func open() -> Shion { let shion = make([address: server], keys: keys); shion.start(); return shion }
        let shion = open(), blocked = URL(filePath: there(address).path + name)
        for place in Shion.Place.allCases { shion.newTalk(in: place).draft.text = "没配对时写的" }
        shion.flush()
        try block(blocked)
        await pair(shion, address)
        #expect(shion.trouble?.code == "disk")
        #expect(shion.shown(in: .main)?.draft.text == "没配对时写的")
        let loose = Shelf(folder: folder).at("unpaired")
        #expect(loose.read("notes/" + (loose.read("new-main") ?? ""), as: Talk.Note.self)?.draft.text == "没配对时写的")

        // 又改了几个字；别的写成了也不能把提示抹掉。能写了以后，退出前补上最新的那份
        for place in Shion.Place.allCases { shion.newTalk(in: place).draft.text += "，又改了" }
        try? await Task.sleep(for: .milliseconds(30))
        shion.chose(model: "m1", effort: nil)
        #expect(shion.trouble?.code == "disk")
        try FileManager.default.removeItem(at: blocked)
        shion.flush()
        #expect(shion.trouble == nil)
        let again = open()
        for place in Shion.Place.allCases { #expect(again.newTalk(in: place).draft.text == "没配对时写的，又改了") }
        again.unpair()
        for place in Shion.Place.allCases { #expect(again.newTalk(in: place).draft.isEmpty) }
    }

    /// 那边写不进，就解除配对接着写：原稿又是正在写的那份，那边后来写成了也不能删它。
    /// 换一台带过去了，照样不留旧稿，不管头一台写没写成。
    @Test(arguments: [false, true]) func looseWordsWrittenOnAfterUnpairing(_ moves: Bool) async throws {
        let a = FakeServer(), b = FakeServer(), keys = MemoryKeys(nil), first = "https://a.example", other = "https://b.example"
        let shion = make([first: a, other: b], keys: keys)
        for place in Shion.Place.allCases { shion.newTalk(in: place).draft.text = "没配对时写的" }
        try block(there(first))
        await pair(shion, first)
        shion.unpair()
        for place in Shion.Place.allCases { shion.newTalk(in: place).draft.text += "，接着写" }
        if moves {
            await pair(shion, other)
            for place in Shion.Place.allCases { #expect(shion.newTalk(in: place).draft.text == "没配对时写的，接着写") }
            #expect(shion.trouble?.code == "disk", "头一台的还没写成")
            shion.unpair()
        } else {
            try FileManager.default.removeItem(at: there(first))
        }
        shion.flush()
        let again = make([first: a, other: b], keys: keys)
        for place in Shion.Place.allCases { #expect(again.newTalk(in: place).draft.text == (moves ? "" : "没配对时写的，接着写")) }
    }

    /// 带过去就发，没送到，也写不进磁盘：退出再开，字还在。
    @Test func looseWordsSentButNeitherDeliveredNorWritten() async throws {
        let server = FakeServer(), address = "https://a.example", keys = MemoryKeys(nil), shion = make([address: server], keys: keys)
        shion.newTalk(in: .main).draft.text = "没配对时写的"
        try block(there(address))
        await server.set { $0.dropsAsks = true }
        await pair(shion, address)
        shion.chose(model: "m1", effort: nil); shion.shown(in: .main)?.send()
        #expect(shion.shown(in: .main)?.lines.count == 1)
        shion.flush()
        let again = make([address: server], keys: keys)
        again.start()
        #expect(again.shown(in: .main)?.draft.text == "没配对时写的")
    }

    /// 带过去了，原稿一时删不掉：解除配对也不再摆出来，新写的字不受过后那次删除牵连。管理员什么都删得掉，测不出来。
    @Test(.enabled(if: geteuid() != 0)) func looseWordsThatCannotBeDeletedYet() async throws {
        let server = FakeServer(), address = "https://a.example", keys = MemoryKeys(nil), shion = make([address: server], keys: keys)
        shion.newTalk(in: .main).draft.text = "没配对时写的"
        shion.flush()
        func allow(_ mode: Int) throws {
            for path in ["unpaired", "unpaired/notes"] { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.appending(path: path).path) }
        }
        try allow(0o500)
        await pair(shion, address)
        #expect(shion.trouble?.code == "disk")
        shion.unpair()
        #expect(shion.newTalk(in: .main).draft.isEmpty)
        shion.newTalk(in: .main).draft.text = "又写了一句"
        try allow(0o700)
        shion.flush()
        #expect(shion.trouble == nil)
        let again = make([address: server], keys: keys)
        #expect(again.newTalk(in: .main).draft.text == "又写了一句")
        #expect(Shelf(folder: folder).at("unpaired").names(in: "notes").count == 1)
    }

    /// 磁盘写不进，字也不能从眼前没了：切走再切回、收起再呼出、解除配对再配回来，都还在；没送到的接着送。
    @Test func wordsStayInSightWhileTheDiskFails() async throws {
        let server = FakeServer(), address = "https://a.example", shion = make([address: server], keys: MemoryKeys(nil))
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        try block(there(address))
        await pair(shion, address)
        shion.show(shion.talk("s"), in: .main); shion.talk("s").draft.text = "写了一半"
        shion.show(shion.talk("t"), in: .main)
        #expect(shion.talk("s").draft.text == "写了一半")
        let quick = shion.quickTalk()
        shion.show(quick, in: .quick); quick.draft.text = "随手写的"
        shion.show(nil, in: .quick)
        #expect(shion.quickTalk().draft.text == "随手写的")

        await server.set { $0.dropsAsks = true }
        shion.talk("t").draft.text = "没送到的"; shion.talk("t").send()
        await until("发过，没送到") { await server.bodies.count >= 1 }
        shion.show(shion.talk("s"), in: .main)
        shion.unpair()
        await server.set { $0.dropsAsks = false }
        await pair(shion, address)
        await until("接着送到了") { await server.lines["t"]?.contains { if case .input(let input) = $0 { input.text == "没送到的" } else { false } } == true }
        #expect(shion.talk("s").draft.text == "写了一半" && shion.quickTalk().draft.text == "随手写的")
        #expect(shion.trouble?.code == "disk")

        // 能写了，不用谁叫，过几秒自己补上
        try FileManager.default.removeItem(at: there(address))
        await until("补上了") { shion.trouble == nil }
        #expect(Shelf(folder: there(address)).read("notes/s", as: Talk.Note.self)?.draft.text == "写了一半")
    }

    /// 写给 A 的话没有回音，换到 B 之后绝不能发给 B；配回 A 接着送。地址只差一点点也一样。
    @Test(arguments: ["https://shion.example/team_a", "https://shion.example/team/A", "http://shion.example/team/a", "https://shion.example:8443/team/a", "https://b.example/team/a"])
    func unsentWordsStayWithTheirServer(_ other: String) async {
        let first = "https://shion.example/team/a", a = FakeServer(), b = FakeServer()
        let shion = make([first: a, other: b], keys: MemoryKeys(nil))
        await pair(shion, first)
        await a.set { $0.losesReplies = true; $0.answersAtOnce = false }
        let talk = shion.newTalk(in: .main)
        talk.draft.model = "m1"; talk.draft.text = "只写给 A 的"; talk.send(); talk.draft.text = "也是只给 A 的草稿"
        await until("发过，没有回音") { await a.bodies.count >= 1 }

        shion.unpair(); await pair(shion, other)
        // 手里还拿着旧讨论，再写、再发、再停，也不会跑到 B 去
        talk.send(); talk.stop(talk.lines[0].id); talk.draft.text = "旧窗口里又写了一句"; talk.send()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(await b.bodies.isEmpty)
        #expect(await b.subscribes.isEmpty)
        #expect(shion.talks.isEmpty && shion.newTalk(in: .main).draft.isEmpty)
        #expect(Shelf(folder: folder).at(Shion.folder(for: URL(string: other)!)).names(in: "outbox").isEmpty)

        await a.set { $0.losesReplies = false }
        let sent = await a.bodies.count
        shion.unpair(); await pair(shion, first)
        await until("接着送给 A") { let now = await a.bodies.count, lines = await a.lines[talk.id]; return now > sent && lines?.count == 1 }
        #expect(await Set(a.bodies).count == 1)
        #expect(shion.talk(talk.id).draft.text == "也是只给 A 的草稿")
        #expect(await b.bodies.isEmpty)
    }

    /// A 迟到的“配对失效”，不能动 B 的钥匙；原地址重新配过也一样。
    @Test(arguments: ["https://b.example", "https://a.example"])
    func lateUnpairedDoesNotTouchTheNewPairing(_ next: String) async throws {
        let a = FakeServer(), b = FakeServer(), keys = MemoryKeys(nil), first = "https://a.example"
        nonisolated(unsafe) var reached = 0
        let tools = Tools(sleep: { _ in try? await Task.sleep(for: .milliseconds(2)) })
        let shion = Shion(keys: keys, shelf: Shelf(folder: nil), tools: tools) { access in
            if access.token.isEmpty { reached += 1 }
            return reached == 1 ? a : b
        }
        await pair(shion, first)
        await a.set { $0.holds = true }
        let talk = shion.newTalk(in: .main)
        shion.show(talk, in: .main); talk.draft.model = "m1"; talk.draft.text = "问 A"; talk.send()
        await until("A 扣着没回") { await a.held == 1 }
        shion.unpair(); await pair(shion, next)
        let access = try keys.load()
        #expect(access?.address.absoluteString == next)

        await a.set { $0.revoked = true; $0.holds = false }; await a.revoke()
        await until("A 回了") { await a.held == 0 }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(try keys.load() == access)
        #expect(shion.link == .online && shion.serverAddress?.absoluteString == next)
        #expect(await b.bodies.isEmpty)
    }

    /// 往上翻到一半：解除配对、切到别的讨论、整段没了，等着的那边都要能回来。
    @Test(arguments: ["解除配对", "切走", "没了", "断线"]) func aWaitingLoadAlwaysEnds(_ how: String) async {
        await server.seed("s", turns: 6); await server.seed("t", turns: 1)
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main); await until("到了") { talk.hasOlder }
        await server.set { $0.deaf = how != "没了" }
        let loading = Task { await talk.loadOlder() }
        await until("问了服务端") { await server.subscribes.last?.older == 50 }
        switch how {
        case "解除配对": shion.unpair()
        case "切走": shion.show(shion.talk("t"), in: .main)
        case "没了": await server.forbid("s")
        default: await server.drop()
        }
        await loading.value
        await talk.loadOlder()          // 没在看的时候再叫，也马上回来
    }

    /// 主窗和速问各看一段。一段打不开，不会因为另一段有了新的就当成好了。
    @Test func oneTalksTroubleIsItsOwn() async {
        await server.seed("s", turns: 1); await server.seed("t", turns: 1)
        let shion = await online(), broken = shion.talk("s"), fine = shion.talk("t")
        await server.set { $0.garbles = 100 }
        shion.show(broken, in: .main)
        await until("打不开") { broken.problem?.code == "unreadable" }
        await server.set { $0.garbles = 0 }
        shion.show(fine, in: .quick)
        await until("这段好好的") { fine.lines.count == 2 }
        #expect(broken.problem?.code == "unreadable" && fine.problem == nil)
    }

    /// 快照还没到，标题和模型先用列表里的。
    @Test func headComesFromTheListFirst() async {
        await server.seed("s", turns: 1); await server.set { $0.deaf = true }
        let shion = await online(), talk = shion.talk("s")
        shion.show(talk, in: .main)
        #expect(talk.head?.title == "旧讨论" && talk.model == "m1" && talk.lines.isEmpty)
        // 速问里换了模型，主窗空着的新讨论跟着变
        let empty = shion.newTalk(in: .main)
        nonisolated(unsafe) var told = false
        withObservationTracking { _ = empty.model } onChange: { told = true }
        let quick = shion.quickTalk()
        shion.show(quick, in: .quick); quick.draft.model = "m2"; quick.draft.text = "问"; quick.send()
        #expect(told && empty.model == "m2")
    }

    @Test func everyServerHasItsOwnFolder() {
        func folder(_ address: String) -> String { Shion.folder(for: URL(string: address)!) }
        // 不同的：放在不分大小写的磁盘上也不能撞
        let different = ["https://shion.example", "http://shion.example", "https://shion.example:8443", "https://shion.example/a/b", "https://shion.example/a_b", "https://shion.example/a%2Fb",
                         "https://shion.example/A/b", "https://shion.example/a-b", "https://shion.example/a+b", "https://shion.example./a/b", "https://shion.example8443", "http://[2001:db8::1]:8443", "https://xn--fsq.example"]
        #expect(Set(different.map { folder($0).lowercased() }).count == different.count)
        #expect(different.allSatisfy { address in folder(address).allSatisfy { $0.isLowercase || $0.isNumber || "._-+".contains($0) } })
        // 同一台的不同写法
        for (one, other) in [("https://shion.example", "HTTPS://Shion.Example:443/"), ("http://shion.example/a", "http://shion.example:80/a//")] { #expect(folder(one) == folder(other)) }
    }

    @Test func emptyReplayIsUnpaired() throws {
        let shion = try Shion.replay()
        #expect(shion.link == .unpaired() && shion.talks.isEmpty && shion.serverAddress == nil)
        let reconnect = try String(contentsOf: SampleReplayTests.folder.appending(path: "02-reconnect.jsonl"), encoding: .utf8)
        #expect(try Shion.replay(reconnect).link == .online)
    }

    /// 截图和预览要能摆出没被答应的样子；只有一段讨论、没有目录的样例也算连上。
    @Test func replayShowsARefusedQuestion() throws {
        let shion = try Shion.replay("""
            {"step":"send","frame":{"type":"subscribe","sub":"s","scope":"session","sessionId":"S"}}
            {"step":"receive","frame":{"type":"snapshot","sub":"s","n":0,"value":{"type":"session","summary":{"type":"summary","sessionId":"S","activeBranchId":"B","origin":"user","modelId":"m","state":"idle","unread":false,"needsAction":false,"updatedAt":"2026-12-24T08:30:00Z"},"hasOlder":false,"lines":[{"type":"input","inputId":"Q1","phase":"done","at":"2026-12-24T08:30:00Z","text":"问过的"}]}}}
            {"step":"request","key":"a","op":"ask","sessionId":"S","body":{"branchId":"B","inputId":"Q2","modelId":"m","text":"没被答应的"}}
            {"step":"reply","key":"a","status":422,"body":{"code":"model_unknown","params":{"modelId":"m"}}}
            """)
        let talk = try #require(shion.shown(in: .main))
        #expect(shion.link == .online && texts(talk) == ["问 问过的 done", "问 没被答应的 failed"])
        if case .asked(let asked)? = talk.lines.last?.content { #expect(asked.problem == Problem(.modelUnknown, ["modelId": "m"])) }
    }

    @Test func wrongPairingCode() async {
        let shion = Shion(keys: MemoryKeys(nil), shelf: Shelf(folder: nil)) { [server] _ in server }
        shion.start()
        #expect(shion.link == .unpaired())
        await #expect(throws: ServerError.refused(status: 403, Problem(code: "pairing_code_invalid", params: [:]))) {
            try await shion.pair(address: URL(string: "https://shion.example")!, code: "错的", deviceName: "示例 Mac")
        }
        #expect(shion.link == .unpaired())
    }

    @Test func brokenFileIsKeptAside() throws {
        let shelf = Shelf(folder: folder)
        try shelf.write(["好的"], to: "a/b")
        try Data("半截".utf8).write(to: folder.appending(path: "a/b.json"))
        #expect(shelf.read("a/b", as: [String].self) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "a").path).contains { $0.contains("broken") })
        #expect(shelf.names(in: "a").isEmpty)
    }
}

/// 能拨的钟。
private final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var time = Date.now
    var now: Date { get { lock.withLock { time } } set { lock.withLock { time = newValue } } }
}
