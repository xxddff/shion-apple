import Foundation
import ShionProtocol

/// 用户说了、服务端那一串里还没出现的一句话。落盘，重开 App 还在。
struct Outgoing: Codable, Equatable, Sendable, Identifiable {
    enum State: Codable, Equatable, Sendable {
        case waiting            // 还没发过，也许正在传它带的文件
        case sending            // 正在路上
        case unsure             // 发过，没有回音，可能到了也可能没到
        case accepted           // 有回音了，等它在那一串里出现
        case refused(Problem)   // 服务端没答应，留着让用户改
    }
    let id: String
    let text: String
    /// 先把这些传完，才发得出去。没有就是空的。
    var files: [Attached]?
    /// 第一次发的时候定下的原样字节，重发时一字不差。
    private(set) var body: Data
    let at: Date
    /// 说这句话时最后一行是哪行。没发成的留在原处，不跟着往下跑。空字串是开头第一句；没有就是那时还没看到前面的，放在最后。
    let after: String?
    /// 不是一句新的话，是让服务端把那一句再答一次。
    var again: Again?
    struct Again: Codable, Equatable, Sendable {
        let input: String
        /// 重答定下的是哪次运行，有回音了才知道。
        var newRun: String?
    }
    var state = State.waiting
    var stopped = false

    /// 发的时候选的那些，都在原样的字节里。
    var ask: Ask? { try? Wire.decode(Ask.self, from: body) }
    /// 头一次要发了，定下字节：写的时候不知道分支的补上，要不要由它来新建讨论。发过的不能再动。
    mutating func settle(branch: String, creates: Bool, isQuick: Bool) {
        guard state == .waiting, again == nil, var ask else { return }
        if ask.branchId.isEmpty { ask.branchId = branch }
        ask.create = creates ? true : nil; ask.origin = creates && isQuick ? .quick : nil
        if let body = try? Wire.encode(ask) { self.body = body }
    }
}

/// 一段讨论在 Mac 上的全部状态。只有规则，不碰网络、磁盘和界面；要做的事交给外面去做。
struct TalkState: Sendable {
    enum Effect: Equatable, Sendable {
        case watch              // 换个号重订
        case send               // 看看有没有该发的
        case stop(StopTarget)
        case save               // 待发的变了，落盘
        case giveBack(Outgoing) // 放回输入框
        case hold               // 等她答完再发
    }

    let session: String
    /// 在随手问里起的。第一句话要告诉服务端。
    let isQuick: Bool
    /// 空着就是还不知道：断着网打开旧讨论，要等目录或者快照来了才知道。
    private(set) var branch: String
    private(set) var feed = TalkFeed()
    private(set) var outbox: [Outgoing]
    /// 点了停、还没有回音的。断过线就在新快照到的时候再说一遍。
    private(set) var stops: [StopTarget]
    /// 再答一次没被答应，原因写在那一行上。
    private var refusal: (input: String, problem: Problem)?
    /// 点停那一刻的样子。停下之前服务端还会送几个字来，不再往上画。只管停的那一次：别处重答了，还是这一行，但要照新的画。
    private var frozen: [String: Answer] = [:]
    /// 这次订阅之前就有回音的：快照里要是没有它们，就真的没有了。
    private var settledBefore = Set<String>()
    /// 服务端有这段讨论。本机新起的、第一句还没送到的，这里是假的。
    private var exists: Bool
    /// 别处删了，或者没权限了。
    private(set) var removed = false

    init(session: String, branch: String, isNew: Bool, isQuick: Bool = false, outbox: [Outgoing] = [], stops: [StopTarget] = []) {
        self.session = session; self.branch = branch; self.isQuick = isQuick; self.stops = stops; exists = !isNew
        // 上次关掉时正在路上的，不知道到了没有
        self.outbox = outbox.map { var item = $0; if item.state == .sending { item.state = .unsure }; return item }
    }

    /// 服务端还不知道有这段讨论：第一句话要带上“新建”，也先不订阅，不然会收到“没有”。
    var isNew: Bool { !exists }

    // MARK: 说一句

    mutating func ask(_ item: Outgoing) -> [Effect] {
        outbox.append(item); refusal = nil
        return [.save, .send]
    }

    /// 该发的下一句。一句有了回音再发下一句，不然先后会颠倒。
    var next: Outgoing? {
        guard !branch.isEmpty, !outbox.contains(where: { $0.state == .sending }) else { return nil }
        // 第一句发过、没有回音，又点了停：讨论建没建成还不知道，后面的等停的结果
        if !exists, outbox.contains(where: \.stopped) { return nil }
        return outbox.first { ($0.state == .waiting || $0.state == .unsure) && !$0.stopped }
    }

    /// run：定下的是哪次运行。
    enum Reply: Equatable, Sendable { case accepted(run: String? = nil), refused(Problem), lost }

    /// 取出该发的，记成在路上。前面的可能撤下了，也可能没被答应，所以由谁来新建讨论，轮到谁发才定。
    mutating func sendNext() -> Outgoing? {
        guard let item = next, let i = outbox.firstIndex(where: { $0.id == item.id }) else { return nil }
        outbox[i].settle(branch: branch, creates: !exists, isQuick: isQuick)
        outbox[i].state = .sending
        return outbox[i]
    }

    /// 连上了。点了停、还没有回音的再说一遍：没在看的、还没建成的讨论，等不到新快照来提醒。
    func online() -> [Effect] { stops.map { .stop($0) } }

    /// 回音只管还要不要重发，不动画面；等那一串里出现了，才从待发里拿掉。
    mutating func replied(_ id: String, _ reply: Reply) -> [Effect] {
        guard let item = outbox.first(where: { $0.id == id }) else { return [] }
        // 停的回音先到，已经知道它到了：这边迟到的“没回音”“没答应”不能再改回去
        if case .accepted = reply {} else if item.state != .sending { return [] }
        switch reply {
        case .accepted(let run):
            change(id) { $0.again?.newRun = run }
            return arrived(id)
        case .refused(let problem):
            if let again = item.again {
                // 多半是手上的画面旧了，重订一次
                outbox.removeAll { $0.id == id }
                if !item.stopped { refusal = (again.input, problem) }
                return [.save, .watch, .send]
            }
            if item.stopped { return giveBack(item) + [.send] }
            // 有一份那边又没有了，这句没收下：回到没发过的样子，重新传
            if problem.code == "file_missing", item.files != nil { change(id) { $0.state = .waiting }; return [.save, .hold] }
            // 换了模型，可她还在用原来的答：不算没答应，答完再发
            if problem.code == "model_busy" { change(id) { $0.state = .unsure }; return [.save, .hold] }
            change(id) { $0.state = .refused(problem) }
            return [.save, .send]
        case .lost:
            change(id) { $0.state = .unsure }
            // 停了的重答不再发。到没到，重订一次看新的整份就知道
            return [.save] + (item.again != nil && item.stopped ? [.watch] : []) + [.send]
        }
    }

    /// 带的文件没传成。没答应的留着说明原因；只是断了，还是没发过的样子，过会儿再传。
    mutating func notCarried(_ id: String, _ reply: Reply) -> [Effect] {
        guard case .refused(let problem) = reply else { return [] }
        change(id) { $0.state = .refused(problem) }
        return [.save, .send]
    }

    /// 服务端收下了这一句。第一句收下，讨论也就建成了，可以订阅了。
    private mutating func arrived(_ id: String) -> [Effect] {
        change(id) { $0.state = .accepted }
        putDown()
        let first = !exists; exists = true
        return [.save] + (first ? [.watch] : []) + [.send]
    }

    /// 目录里有这段讨论。第一句撤下之后才迟到服务端时，讨论照样会建成。
    mutating func listed(on branch: String) -> [Effect] {
        let effects = learn(branch)
        guard !exists else { return effects }
        exists = true
        return effects + [.save, .watch]
    }

    /// 刚知道是哪个分支：之前写下的几句这时才发得出去。
    private mutating func learn(_ branch: String) -> [Effect] {
        guard self.branch.isEmpty else { return [] }
        self.branch = branch
        return outbox.isEmpty ? [] : [.save, .send]
    }

    // MARK: 停

    /// 停一行。指着哪一行就停哪一行，别的排队的不动。
    mutating func stop(_ id: String) -> [Effect] {
        if let item = outbox.first(where: { !$0.stopped && $0.again.map { $0.input == id || row(of: $0.input) == id } == true }) {
            if item.state == .waiting { outbox.removeAll { $0.id == item.id }; return [.save] }
            change(item.id) { $0.stopped = true }
            // 停的只能是自己这一次：同一句可能又在别处重答了，不能看见哪次运行就停哪次
            return (item.again?.newRun.map { stopping(.run, $0) } ?? stopping(.retry, item.id)) + [.save]
        }
        if let line = feed.lines.last(where: { $0.id == id }) {
            switch line {
            case .answer(var answer) where answer.phase == .running:
                answer.phase = .stopped
                for i in answer.blocks.indices {        // 正查着的也画成没查完，别一直转
                    if case .search(var search) = answer.blocks[i], search.data.state == .running { search.data.state = .stopped; answer.blocks[i] = .search(search) }
                }
                frozen[id] = answer
                return stopping(.run, answer.runId) + [.save]
            case .input(let input) where Phase(input.phase).active:
                // 重答的那次，按提问的编号停不到，要停回答那一行
                if let answer = answer(to: id), answer.phase == .running { return stop(answer.answerId) }
                return stopping(.input, id) + [.save]
            default: return []
            }
        }
        guard let item = outbox.first(where: { $0.id == id }), !item.stopped else { return [] }
        switch item.state {
        case .waiting: return giveBack(item)
        // 可能还在路上，也可能到了。都直接告诉服务端停：没到的它会记住，迟到了也不答
        case .sending, .unsure, .accepted: change(id) { $0.stopped = true }; return stopping(.input, id) + [.save]
        case .refused: return []
        }
    }

    /// 停有回音了。never：服务端没收到过这句，以后收到也不答，文字就还给用户。
    /// 别的情况停没停成，以那一串里说的为准。
    mutating func stopAnswered(_ target: StopTarget, never: Bool) -> [Effect] {
        guard stops.contains(target) else { return [] }
        stops.removeAll { $0 == target }
        // 停的是重答：要么永远不会开始，要么正在停，都不用再等它了，结果以那一串里说的为准
        if target.type != .input { outbox.removeAll { $0.id == target.id || $0.again?.newRun == target.id }; return [.save, .send] }
        guard let item = outbox.first(where: { $0.id == target.id }) else { return [.save] }
        if never { return giveBack(item) + [.send] }
        return arrived(item.id)         // 停得到它，就是收到过了
    }

    /// 输入框旁边的停止按钮，现在停的是哪一行。
    var stopTarget: String? {
        if let answer = feed.lines.last(where: { if case .answer(let a) = $0 { a.phase == .running && frozen[a.answerId] == nil } else { false } }) { return answer.id }
        if let input = feed.lines.last(where: { if case .input(let i) = $0 { Phase(i.phase).active } else { false } }) { return input.id }
        guard let item = outbox.last(where: { !$0.stopped && [.waiting, .sending, .unsure, .accepted].contains($0.state) }) else { return nil }
        return item.again.map { row(of: $0.input) } ?? item.id
    }

    /// 可以再答一次的那一行：最后一句没答成，或者被停了，后面也没有别的话。
    var retryTarget: String? {
        guard outbox.isEmpty, let last = feed.lines.last, question(of: last) != nil else { return nil }
        return switch last {
        case .answer(let answer) where answer.phase == .failed || answer.phase == .stopped: answer.answerId
        case .input(let input) where input.phase == .failed || input.phase == .stopped: input.inputId
        default: nil
        }
    }

    /// 再答一次要告诉服务端的是哪一句。
    var again: Outgoing.Again? {
        guard retryTarget != nil, let input = feed.lines.last.flatMap(question) else { return nil }
        return Outgoing.Again(input: input)
    }

    /// 没发成的那句拿走：用户要改了重发，或者不要了。
    mutating func discard(_ id: String) -> [Effect] {
        guard case .refused? = outbox.first(where: { $0.id == id })?.state else { return [] }
        outbox.removeAll { $0.id == id }
        return [.save]
    }

    // MARK: 服务端那一串

    mutating func watching(as sub: String) {
        feed.watch(as: sub)
        settledBefore = Set(outbox.filter { $0.state == .accepted }.map(\.id))
    }

    mutating func take(_ frame: ServerFrame) -> [Effect] {
        switch feed.take(frame) {
        case .ignored: return []
        case .rewatch: return [.watch]
        case .applied: return settle(fresh: false)
        case .snapshot(let first): return settle(fresh: first)
        case .gone:
            frozen = [:]; stops = []; removed = true
            // 从没发过的不用再试了，让用户拿回去
            for i in outbox.indices where outbox[i].state == .waiting { outbox[i].state = .refused(Problem(.talkRemoved)) }
            return [.save]
        }
    }

    /// 没人在看这段讨论，就不等它出现了：服务端收下了，下次打开的快照里有。
    mutating func forgetAccepted() -> [Effect] {
        let before = outbox.count
        outbox.removeAll { $0.state == .accepted && !$0.stopped }
        return outbox.count == before ? [] : [.save]
    }

    /// 有回音、却迟迟没在那一串里出现的。等一会儿还这样，就重订一次。
    var overdue: Set<String> { Set(outbox.filter { $0.state == .accepted }.map(\.id)) }

    /// fresh：刚重订过，拿到的是最新的整份。
    private mutating func settle(fresh: Bool) -> [Effect] {
        exists = true; removed = false
        var effects: [Effect] = []
        if let branch = feed.summary?.activeBranchId { effects = learn(branch); self.branch = branch }
        let before = outbox
        putDown(fresh: fresh)
        frozen = frozen.filter { runningNow($0.key) == $0.value.runId }
        let asked = stops
        stops = stops.filter { target in active(target) || outbox.contains { $0.id == target.id || $0.again?.newRun == target.id } }
        if fresh { effects += stops.filter { target in !effects.contains(.stop(target)) }.map { .stop($0) } }
        if outbox != before || stops != asked { effects.append(.save) }
        return effects + [.send]
    }

    /// 在那一串里出现了的，从待发里放下。
    private mutating func putDown(fresh: Bool = false) {
        for item in outbox {
            // 重答的，要等回答换成了自己这一次；光是那句又排上了就放下的话，再也停不到它
            // 只有文件的那种没有回答，看它自己答完了没有
            let here = item.again.map { again in
                guard again.newRun != nil else { return false }
                if let answer = answer(to: again.input) { return answer.runId == again.newRun }
                return feed.lines.contains { if case .input(let input) = $0 { input.inputId == again.input && input.phase == .done } else { false } }
            } ?? feed.lines.contains { $0.id == item.id }
            // 有回音、整份里却没有的：被清掉了，或者在窗口上面。重答的那句还排着，就接着等
            let queued = item.again.map { active(StopTarget(type: .input, id: $0.input)) } ?? false
            let cleared = fresh && item.state == .accepted && settledBefore.contains(item.id) && !queued
            // 点过停的重答，等停有了回音再放下，不然连着停也一起忘了
            if (here || cleared) && !stops.contains(StopTarget(type: .retry, id: item.id)) { outbox.removeAll { $0.id == item.id } }
        }
    }

    // MARK: 画面

    enum Row: Equatable, Sendable, Identifiable {
        case asked(Asked), answered(Answered)
        var id: String { switch self { case .asked(let asked): asked.id; case .answered(let answered): answered.id } }
    }

    /// 界面只画这个：服务端说的，加上还没送到的。
    var rows: [Row] {
        let again = Set(outbox.filter { !$0.stopped }.compactMap(\.again?.input))
        /// 正在再答一次的，先当成在路上；没答应的，说明为什么。
        func retried(_ phase: Phase, _ problem: Problem?, _ inputs: [String]) -> (Phase, Problem?) {
            guard phase == .failed || phase == .stopped else { return (phase, problem) }
            if inputs.contains(where: again.contains) { return (.sending, nil) }
            if let refusal, inputs.contains(refusal.input) { return (phase, refusal.problem) }
            return (phase, problem)
        }
        var rows: [Row] = feed.lines.compactMap { line in
            switch line {
            case .input(let input):
                var asked = Asked(input); (asked.phase, asked.problem) = retried(asked.phase, asked.problem, [asked.id])
                return .asked(asked)
            case .answer(let answer):
                if let frozen = frozen[answer.answerId] { return .answered(Answered(frozen)) }
                var answered = Answered(answer); (answered.phase, answered.problem) = retried(answered.phase, answered.problem, answered.questions)
                return .answered(answered)
            case .unknown: return nil
            }
        }
        let known = Set(rows.map(\.id))
        for item in outbox where item.again == nil && !known.contains(item.id) {
            var asked = Asked(id: item.id, text: item.text, files: item.files ?? [], phase: item.stopped ? .stopped : .sending, at: item.at)
            if case .refused(let problem) = item.state {
                asked.phase = .failed; asked.problem = problem; asked.unsent = true
                if let i = item.after == "" ? -1 : rows.lastIndex(where: { $0.id == item.after }) { rows.insert(.asked(asked), at: i + 1); continue }
            }
            rows.append(.asked(asked))
        }
        return rows
    }

    // MARK: 小工具

    @discardableResult private mutating func change(_ id: String, _ edit: (inout Outgoing) -> Void) -> Bool {
        guard let i = outbox.firstIndex(where: { $0.id == id }) else { return false }
        edit(&outbox[i]); return true
    }
    /// 撤下，文字还给用户。
    private mutating func giveBack(_ item: Outgoing) -> [Effect] {
        outbox.removeAll { $0.id == item.id }
        return [.save, .giveBack(item)]
    }
    private mutating func stopping(_ type: StopTargetType, _ id: String) -> [Effect] {
        let target = StopTarget(type: type, id: id)
        if !stops.contains(target) { stops.append(target) }
        return [.stop(target)]
    }
    /// 服务端那边还在排队，或者还在答。
    private func active(_ target: StopTarget) -> Bool {
        feed.lines.contains { line in
            switch line {
            case .input(let input): target.type == .input && input.inputId == target.id && Phase(input.phase).active
            case .answer(let answer): target.type == .run && answer.runId == target.id && answer.phase == .running
            case .unknown: false
            }
        }
    }
    /// 她还在答，或者还有排着的。
    var isBusy: Bool { feed.lines.contains { switch $0 { case .input(let input): Phase(input.phase).active; case .answer(let answer): answer.phase == .running; case .unknown: false } } }
    /// 一行是在答哪一句，或者它自己就是。她主动说的没有。
    private func question(of line: ShionProtocol.Line) -> String? {
        switch line { case .input(let input): input.inputId; case .answer(let answer): answer.inputIds.last; case .unknown: nil }
    }
    private func answer(to input: String) -> Answer? {
        for case .answer(let answer) in feed.lines.reversed() where answer.inputIds.contains(input) { return answer }
        return nil
    }
    /// 一句话没答成，画在回答那一行上；连回答都还没有的，画在它自己上。
    private func row(of input: String) -> String { answer(to: input)?.answerId ?? input }
    /// 这一行正在答的是哪次运行。
    private func runningNow(_ id: String) -> String? {
        if case .answer(let answer)? = feed.lines.last(where: { $0.id == id }), answer.phase == .running { answer.runId } else { nil }
    }
}
