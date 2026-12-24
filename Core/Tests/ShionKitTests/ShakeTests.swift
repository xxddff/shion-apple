import Foundation
import ShionProtocol
import Testing
@testable import ShionKit

/// 随机打乱：断线、迟到、漏帧、坏帧、请求和回音丢在路上、拒收、点停、重答、另一台重答、插话、改口、清除、切分支、往上翻、旧内容再变。
/// 每一步都查画面，最后网络恢复，逐字对一遍。种子固定，出错能重放：SHAKE_SEED=数字 swift test --filter Shake
@Suite struct ShakeTests {
    static let rounds = ProcessInfo.processInfo.environment["SHAKE"].flatMap(Int.init) ?? 800
    static let one = ProcessInfo.processInfo.environment["SHAKE_SEED"].flatMap(UInt64.init)

    @Test(arguments: 0..<8) func shake(_ shard: Int) {
        if let one = Self.one { if shard == 0 { var trial = Trial(seed: one); trial.tracing = true; trial.run(); for fault in trial.faults { Issue.record("种子 \(one)：\(fault)") } }; return }
        var bad = 0, retried = 0
        for k in stride(from: shard, to: Self.rounds, by: 8) {
            let seed = UInt64(k) &* 7919 &+ 1
            var trial = Trial(seed: seed); trial.run(); retried += trial.side.retriesAnswered
            guard !trial.faults.isEmpty else { continue }
            bad += 1
            if bad <= 3 { Issue.record("种子 \(seed)：\(trial.faults.sorted().joined(separator: "；"))") }
        }
        #expect(bad == 0)
        #expect(retried > 5, "重答没轮到几次，等于没测")
    }
}

private struct Dice: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}

private let page = 3, moment = Date(timeIntervalSince1970: 1_798_000_000)

/// 假服务端：只记每行现在是什么样，和这个订阅上次发到哪里比一比，发差的那部分。
private struct Side {
    var lines: [ShionProtocol.Line] = [], branch = "B1", exists = false
    var seen: [String: Accepted] = [:], cancelled = Set<String>(), runs = 0
    var retried: [String: String] = [:], retryRuns: [String: String] = [:], again = Set<String>(), retriesAnswered = 0
    var sub: String?, n = -1, start: String?, sent: [String: ShionProtocol.Line] = [:], reset = false
    var said: [String: [String]] = [:]

    func index(_ id: String) -> Int? { lines.lastIndex { $0.id == id } }
    func active(_ i: Int) -> Bool { switch lines[i] { case .input(let l): l.phase == .queued || l.phase == .running; case .answer(let l): l.phase == .running; case .unknown: false } }

    mutating func input(_ id: String, _ phase: InputPhase) { if let i = index(id), case .input(var l) = lines[i] { l.phase = phase; lines[i] = .input(l) } }
    mutating func answer(_ i: Int, _ edit: (inout Answer) -> Void) { if case .answer(var l) = lines[i] { edit(&l); lines[i] = .answer(l); for case .text(let b) in l.blocks where said[l.answerId]?.last != b.text { said[l.answerId, default: []].append(b.text) } } }
    var running: Int? { lines.lastIndex { if case .answer(let l) = $0 { l.phase == .running } else { false } } }

    /// 开始答一问；上一个回答还在跑就排着。
    mutating func begin() {
        guard running == nil, let i = lines.firstIndex(where: { if case .input(let l) = $0 { l.phase == .queued } else { false } }), case .input(let l) = lines[i] else { return }
        input(l.inputId, .running); runs += 1
        // 重答的，还在原来那一行里
        if let run = retryRuns.removeValue(forKey: l.inputId) {
            retriesAnswered += 1
            if let old = lines.lastIndex(where: { if case .answer(let a) = $0 { a.inputIds.contains(l.inputId) } else { false } }) { answer(old) { $0.runId = run; $0.phase = .running; $0.blocks = [] } }
            else { lines.append(.answer(Answer(answerId: "a\(runs)", runId: run, inputIds: [l.inputId], modelId: "m", blocks: [], phase: .running, at: moment))) }
            return
        }
        lines.append(.answer(Answer(answerId: "a\(runs)", runId: "r\(runs)", inputIds: [l.inputId], modelId: "m", blocks: [], phase: .running, at: moment)))
    }
    mutating func finish(_ i: Int, _ phase: AnswerPhase) {
        guard case .answer(let l) = lines[i] else { return }
        answer(i) { $0.phase = phase }
        for id in l.inputIds { input(id, phase == .done ? .done : phase == .stopped ? .stopped : .failed) }
    }
    /// 只有最后一句没答成、被停了的能重答；同一个请求号再来，不再答一次。
    mutating func retry(_ ask: Retry) -> TalkState.Reply {
        if let run = retried[ask.requestId] { return .accepted(run: run) }
        if cancelled.contains(ask.requestId) { return .accepted() }             // 停先到了，这一次不算数，那一句不动
        guard ask.branchId == branch, running == nil,
              let last = lines.lastIndex(where: { if case .input = $0 { true } else { false } }), case .input(let l) = lines[last],
              l.inputId == ask.inputId, l.phase == .failed || l.phase == .stopped else { return .refused(Problem(code: "invalid_request", params: [:])) }
        runs += 1; let run = "r\(runs)"
        retried[ask.requestId] = run; retryRuns[l.inputId] = run; again.insert(l.inputId); input(l.inputId, .queued)
        return .accepted(run: run)
    }
    /// 返回 true：没收到过这一句，记住了，以后到了也不答。
    mutating func stop(_ target: StopTarget) -> Bool {
        if target.type == .input, seen[target.id] == nil { cancelled.insert(target.id); return true }
        if target.type == .input, again.contains(target.id) { return false }       // 按提问的编号只停头一次
        if target.type == .retry {
            guard let run = retried[target.id] else { cancelled.insert(target.id); return true }
            return stop(StopTarget(type: .run, id: run))
        }
        if target.type == .run {
            if let id = retryRuns.first(where: { $0.value == target.id })?.key { retryRuns[id] = nil; input(id, .stopped) }
            else if let i = lines.lastIndex(where: { if case .answer(let l) = $0 { l.runId == target.id && l.phase == .running } else { false } }) { finish(i, .stopped) }
        } else if let i = index(target.id), case .input(let l) = lines[i] {
            if l.phase == .queued { input(target.id, .stopped) }
            if l.phase == .running, let a = lines.lastIndex(where: { if case .answer(let x) = $0 { x.phase == .running && x.inputIds.contains(target.id) } else { false } }) { finish(a, .stopped) }
        }
        return false
    }

    /// 这次重答还在排队，或者还在答。
    func going(_ request: String) -> Bool {
        guard let run = retried[request] else { return false }
        return retryRuns.values.contains(run) || lines.contains { if case .answer(let l) = $0 { l.runId == run && l.phase == .running } else { false } }
    }

    private var summary: SessionSummary { SessionSummary(sessionId: "S", activeBranchId: branch, origin: .user, modelId: "m", state: running == nil ? .idle : .running, unread: false, needsAction: false, updatedAt: moment) }
    private var lastPage: Int { max(0, lines.count - page) }
    private mutating func snapshot(from i: Int) -> ServerFrame {
        let window = Array(lines[i...]); start = window.first?.id; reset = false; n += 1
        sent = Dictionary(uniqueKeysWithValues: window.map { ($0.id, $0) })
        return .snapshot(Snapshot(sub: sub!, n: n, value: .session(SessionView(summary: summary, lines: window, hasOlder: i > 0))))
    }
    mutating func subscribe(_ ask: SubscribeSession) -> ServerFrame {
        sub = ask.sub; n = -1
        guard exists else { n = 0; let gone = Gone(sub: ask.sub, n: 0, reason: .unavailable); sub = nil; return .gone(gone) }
        if let from = ask.from, let i = index(from) { return snapshot(from: max(0, min(i - (ask.older ?? 0), lastPage))) }
        return snapshot(from: lastPage)
    }
    mutating func changes() -> [ServerFrame] {
        guard sub != nil else { return [] }
        if reset { return [snapshot(from: min(start.flatMap(index) ?? lastPage, lastPage))] }
        var out: [ServerFrame] = []
        for line in lines[(start.flatMap(index) ?? 0)...] where sent[line.id] != line {
            n += 1
            if case .answer(let new) = line, case .answer(let old)? = sent[line.id], old.phase == new.phase, old.inputIds == new.inputIds, old.blocks.count == new.blocks.count,
               let last = new.blocks.indices.last, case .text(let a) = old.blocks[last], case .text(let b) = new.blocks[last],
               old.blocks.dropLast() == new.blocks.dropLast(), b.text.utf16.count > a.text.utf16.count, Array(b.text.utf16).starts(with: Array(a.text.utf16)) {
                out.append(.append(Append(sub: sub!, n: n, answerId: new.answerId, blockId: b.id, text: String(decoding: Array(b.text.utf16).dropFirst(a.text.utf16.count), as: UTF16.self))))
            } else {
                let item: PutItem = switch line { case .input(let l): .input(l); case .answer(let l): .answer(l); case .unknown(let t): .unknown(t) }
                out.append(.put(Put(sub: sub!, n: n, item: item)))
            }
            sent[line.id] = line
        }
        if start == nil { start = lines.first?.id }
        return out
    }
}

private struct Trial {
    enum Down { case frame(ServerFrame), garbage }
    var dice: Dice, side = Side(), mac = TalkState(session: "S", branch: "B1", isNew: true), faults = Set<String>()
    var online = false, calm = false, subs = 0, asked = 0, clock = 0
    var down: [Down] = [], late: [Down] = [], up: [SubscribeSession] = []
    var posts: [(id: String, body: Data)] = [], replies: [(String, TalkState.Reply)] = [], stops: [StopTarget] = []
    var retries = 0, retried = Set<String>(), stoppedRuns = Set<String>(), myRuns = Set<String>(), stopping: [StopTarget] = []
    var mine: [String] = [], givenBack: [String] = [], clicked = Set<String>(), waited: [String: Int] = [:]
    let corpus = Array("报名表📝已填好👨‍👩‍👧‍👦初稿。Café 🇯🇵 期限は12月28日👩🏽‍🔬まで。n=48，p<0.05🙂🙃".unicodeScalars)

    var tracing = false
    /// 只在重放一个种子时打印经过。
    func note(_ text: @autoclosure () -> String) { if tracing { print("\(clock)\t\(text())\t待发 \(mac.outbox.map { "\($0.id) \($0.state)\($0.stopped ? " 停" : "")" })\t停 \(mac.stops.map(\.id))\t服务端 \(side.lines.map(\.id))") } }

    /// 一半的轮次里老是答不成，问得也少，好多试几次重答。
    let goesWrong: Bool
    init(seed: UInt64) { dice = Dice(s: seed); goesWrong = Bool.random(using: &dice) }
    mutating func chance(_ p: Double) -> Bool { !calm && Double.random(in: 0..<1, using: &dice) < p }
    mutating func pick(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    mutating func words() -> String { let a = pick(corpus.count - 8); var s = String.UnicodeScalarView(); s.append(contentsOf: corpus[a..<a + 1 + pick(8)]); return String(s) }

    // 外壳做的事，这里替它做
    mutating func perform(_ effects: [TalkState.Effect]) {
        if effects.contains(where: { $0 != .send && $0 != .save }) { note("要做 \(effects)") }
        for effect in effects {
            switch effect {
            case .watch: watch()
            case .send: post()
            case .stop(let target): stops.append(target)
            case .giveBack(let item): givenBack.append(item.text)
            case .save, .hold: break
            }
        }
    }
    mutating func watch(older: Int? = nil) {
        guard online, !mac.isNew else { return }
        subs += 1; mac.watching(as: "s\(subs)")
        up.append(SubscribeSession(sub: "s\(subs)", sessionId: "S", from: mac.feed.oldest, older: mac.feed.oldest == nil ? nil : older))
    }
    mutating func post() {
        guard online, let item = mac.sendNext() else { return }
        if chance(0.12) { replies.append((item.id, .lost)) } else { posts.append((item.id, item.body)) }   // 没送到
    }
    mutating func send(_ frames: [ServerFrame]) {
        for frame in frames {
            if chance(0.01) { continue }                                    // 漏一帧
            down.append(chance(0.02) ? .garbage : .frame(frame))
            if chance(0.03) { down.append(.frame(frame)) }                  // 重复
        }
    }
    mutating func deliver(_ one: Down) {
        switch one { case .garbage: watch(); case .frame(let frame): perform(mac.take(frame)) }
        look()
    }
    mutating func receive(_ post: (id: String, body: Data)) {
        if let retry = try? Wire.decode(Retry.self, from: post.body) {
            let reply = side.retry(retry)
            if case .accepted(let run?) = reply { myRuns.insert(run) }
            replies.append((post.id, chance(0.15) ? .lost : reply)); note("服务端收到重答 \(retry.inputId)，回 \(reply)")
            return
        }
        guard let ask = try? Wire.decode(Ask.self, from: post.body) else { faults.insert("请求解不开"); return }
        var reply = TalkState.Reply.accepted()
        if side.seen[ask.inputId] == nil {
            if chance(0.06) { reply = .refused(Problem(code: "model_unavailable", params: [:])) }
            else if side.running != nil, chance(0.1) { reply = .refused(Problem(code: "model_busy", params: [:])) }
            else if !side.exists && ask.create != true { reply = .refused(Problem(code: "unavailable", params: [:])) }
            else if side.exists && ask.branchId != side.branch { reply = .refused(Problem(code: "branch_changed", params: [:])) }
            else {
                side.exists = true
                side.seen[ask.inputId] = Accepted(sessionId: "S", branchId: ask.branchId, inputId: ask.inputId, phase: .queued, deduplicated: false)
                side.lines.append(.input(Input(inputId: ask.inputId, text: ask.text, phase: side.cancelled.contains(ask.inputId) ? .stopped : .queued, at: moment)))
                if ask.whenBusy == .steer, !side.cancelled.contains(ask.inputId), let i = side.running, case .answer(let old) = side.lines[i] {        // 插话：前一行收住，另起一行
                    side.answer(i) { $0.phase = .done }; for id in old.inputIds { side.input(id, .done) }
                    side.input(ask.inputId, .running); side.runs += 1
                    side.lines.append(.answer(Answer(answerId: "a\(side.runs)", runId: old.runId, inputIds: [ask.inputId], modelId: "m", blocks: [], phase: .running, at: moment)))
                }
            }
        }
        replies.append((post.id, chance(0.15) ? .lost : reply))             // 回音也会丢
        note("服务端收到 \(post.id)，回 \(replies.last!.1)")
    }

    mutating func look() {
        for target in stopping where target.type == .retry && !mac.stops.contains(target) && side.going(target.id) { faults.insert("停重答，没说到就忘了") }
        stopping = mac.stops
        let rows = mac.rows, ids = rows.map(\.id)
        if Set(ids).count != ids.count { faults.insert("同一行画了两次") }
        for (i, id) in mine.enumerated() where !ids.contains(id) && !givenBack.contains("第\(i + 1)问") {
            guard side.seen[id] != nil else { faults.insert("自己的话不见了"); continue }
            if let at = side.index(id), let top = mac.feed.oldest.flatMap(side.index), at > top { note("\(id) 不见了，画面 \(ids)"); faults.insert("自己的话不见了") }
        }
        let places = mac.feed.lines.compactMap { side.index($0.id) }
        if zip(places, places.dropFirst()).contains(where: { $1 != $0 + 1 }) { faults.insert("中间缺一截") }
        for case .answer(let l) in mac.feed.lines { for case .text(let b) in l.blocks where side.said[l.answerId]?.contains(where: { Array($0.utf16).starts(with: Array(b.text.utf16)) }) != true && !b.text.isEmpty { faults.insert("文字拼错") } }
        for case .answer(let l) in mac.feed.lines where l.phase == .running && !stoppedRuns.contains(l.runId) {
            if case .answered(let shown)? = rows.first(where: { $0.id == l.answerId }), shown.phase != .running { faults.insert("没点过停，却画成停了") }
        }
    }

    mutating func connect() {
        online = true
        if side.exists { perform(mac.listed(on: side.branch)) }
        watch(); perform(mac.online() + [.send])
    }

    mutating func step() {
        clock += 1
        if chance(0.06), let again = mac.again {
            retries += 1; let retry = Retry(requestId: "again\(retries)", branchId: mac.branch, inputId: again.input)
            note("点重答 \(again.input)"); retried.insert(again.input)
            perform(mac.ask(Outgoing(id: retry.requestId, text: "", body: try! Wire.encode(retry), at: moment, after: nil, again: again))); look()
            return
        }
        if chance(0.03), case .input(let last)? = side.lines.last(where: { if case .input = $0 { true } else { false } }) {
            retries += 1; note("另一台重答 \(last.inputId)")
            if case .accepted = side.retry(Retry(requestId: "other\(retries)", branchId: side.branch, inputId: last.inputId)) { retried.insert(last.inputId) }
        }
        switch pick(100) {
        case 0..<5 where clock < (goesWrong ? 60 : 200):
            asked += 1; let id = "q\(asked)", text = "第\(asked)问"
            let ask = Ask(branchId: mac.branch, inputId: id, text: text, modelId: "m", whenBusy: chance(0.3) ? .steer : nil)
            mine.append(id); perform(mac.ask(Outgoing(id: id, text: text, body: try! Wire.encode(ask), at: moment, after: mac.rows.last?.id))); look()
        case 5..<15: if !posts.isEmpty { receive(posts.removeFirst()) }
        case 15..<24: if !replies.isEmpty { let (id, reply) = replies.removeFirst(); perform(mac.replied(id, reply)); look() }
        case 24..<30: side.begin()
        case 30..<48:
            guard let i = side.running, case .answer(let l) = side.lines[i] else { return }
            let more = words()
            if l.blocks.isEmpty || chance(0.05) { side.answer(i) { $0.blocks.append(.text(TextBlock(id: "\(l.answerId)-\(l.blocks.count)", text: more))) } }
            else if chance(0.05) { side.answer(i) { $0.blocks = [] } }                                            // 重来
            else { side.answer(i) { l in guard case .text(var b) = l.blocks.removeLast() else { return }; b.text = calm ? b.text + more : (more.count == 3 ? more : b.text + more); l.blocks.append(.text(b)) } }   // 偶尔改口
        case 48..<51: if let i = side.running { side.finish(i, chance(goesWrong ? 0.3 : 0.85) ? .done : .failed); side.begin() }
        case 51..<62: send(side.changes())
        case 62..<80: for _ in 0..<4 where !down.isEmpty { deliver(down.removeFirst()) }
        case 80..<85: if !up.isEmpty { let ask = up.removeFirst(); send([side.subscribe(ask)]) }
        case 85..<87: if online { online = false; late += down; down = []; up = []; side.sub = nil; stops = [] } else { connect() }     // 断着，停也说不出去
        case 87..<89: if !late.isEmpty { deliver(late.remove(at: pick(late.count))) }
        case 89..<91:
            if let id = mac.stopTarget {
                note("点停 \(id)"); clicked.insert(id)
                if case .answer(let l)? = mac.feed.lines.last(where: { $0.id == id }) { stoppedRuns.insert(l.runId) }
                let effects = mac.stop(id)
                // 自己点的重答还没开始，按提问的编号是停不到的，除非前一下已经在停了
                for case .stop(let target) in effects where target.type == .input {
                    guard let run = side.retryRuns[target.id], myRuns.contains(run), !mac.stops.contains(where: { $0.id == run || side.retried[$0.id] == run }) else { continue }
                    faults.insert("重答停不到")
                }
                perform(effects); look()
            }
        case 91..<94: if !stops.isEmpty { let target = stops.removeFirst(); if chance(0.2) { stops.append(target); return }; let never = side.stop(target); if chance(0.15) { stops.append(target); return }; stopping.removeAll { $0 == target }; perform(mac.stopAnswered(target, never: never)); side.begin() }
        case 94..<95:       // 清掉一行，或者切了分支
            guard side.lines.count > 2, side.running == nil else { return }
            if chance(0.6) { side.lines.remove(at: pick(side.lines.count)) } else { side.lines.removeLast(2); side.branch = "B\(clock)" }
            side.reset = true; note("清掉或切分支")
        case 95..<96: if online, mac.feed.hasOlder { watch(older: page) }
        case 96..<98:       // 很久以前的也会再变
            if let i = side.lines.indices.filter({ if case .answer(let l) = side.lines[$0] { l.phase != .running && !l.blocks.isEmpty } else { false } }).randomElement(using: &dice) { side.answer(i) { $0.blocks = [.unknown(ExtensionBlock(type: "card.done", id: "c\(clock)", fallbackText: "已处理"))] } }
        default: if !online { connect() }
        }
        let overdue = mac.overdue; waited = waited.filter { overdue.contains($0.key) }
        for id in overdue { waited[id, default: 0] += 1 }
        if waited.values.contains(where: { $0 > 60 }), !mac.feed.waiting { waited = [:]; watch() }
    }

    mutating func run() {
        for _ in 0..<320 { step() }
        note("——收尾——")
        send(side.changes())
        calm = true
        connect()
        var guardrail = 0
        while guardrail < 3000 {
            guardrail += 1
            if !up.isEmpty { let ask = up.removeFirst(); send([side.subscribe(ask)]) }
            else if !down.isEmpty { deliver(down.removeFirst()) }
            else if !posts.isEmpty { receive(posts.removeFirst()) }
            else if !replies.isEmpty { let (id, reply) = replies.removeFirst(); perform(mac.replied(id, reply)); look() }
            else if !stops.isEmpty { let target = stops.removeFirst(), never = side.stop(target); stopping.removeAll { $0 == target }; perform(mac.stopAnswered(target, never: never)) }
            else if case let new = side.changes(), !new.isEmpty { send(new) }
            else if side.exists, mac.isNew { perform(mac.listed(on: side.branch)) }
            else if mac.next != nil { post() }
            else if let i = side.running { side.finish(i, .done) }
            else if side.lines.contains(where: { if case .input(let l) = $0 { l.phase == .queued } else { false } }) { side.begin() }
            else if !mac.overdue.isEmpty { watch() }        // 服务端没别的事了，还等不到的才催
            else { break }
        }
        if guardrail == 3000 { faults.insert("停不下来") }
        for one in late { deliver(one) }

        let shown = mac.feed.lines, truth = Array(side.lines.suffix(shown.count))
        if side.exists, shown != truth || shown.count < min(page, side.lines.count) { faults.insert("最后对不上") }
        if mac.outbox.contains(where: { if case .refused = $0.state { false } else { true } }) { faults.insert("还有没送到的") }
        // 点过停的，服务端那边不能是答完的：要么停了、撤了，要么本来就已经结束
        let order = side.lines.compactMap { line in mine.firstIndex(of: line.id) }
        if zip(order, order.dropFirst()).contains(where: { $0 > $1 }) { faults.insert("先后颠倒") }
        for (i, id) in mine.enumerated() where givenBack.contains("第\(i + 1)问") && !retried.contains(id) {
            if let at = side.index(id), case .input(let l) = side.lines[at], l.phase == .done { faults.insert("撤下的还是答了") }
        }
        if Set(givenBack).count != givenBack.count { faults.insert("同一句还了两次") }
    }
}
