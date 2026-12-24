import Foundation
import ShionProtocol

/// 用户说了、服务端那一串里还没出现的一句话。落盘，重开 App 还在。
struct Outgoing: Codable, Equatable, Sendable, Identifiable {
    enum State: Codable, Equatable, Sendable {
        case waiting            // 还没发过
        case sending            // 正在路上
        case unsure             // 发过，没有回音，可能到了也可能没到
        case accepted           // 有回音了，等它在那一串里出现
        case refused(Problem)   // 服务端没答应，留着让用户改
    }
    let id: String
    let text: String
    /// 第一次发的时候定下的原样字节，重发时一字不差。
    private(set) var body: Data
    let at: Date
    /// 说这句话时最后一行是哪行。没发成的留在原处，不跟着往下跑。空字串是开头第一句；没有就是那时还没看到前面的，放在最后。
    let after: String?
    var state = State.waiting
    var stopped = false

    /// 发的时候选的那些，都在原样的字节里。
    var ask: Ask? { try? Wire.decode(Ask.self, from: body) }
    /// 头一次要发了，定下字节：写的时候不知道分支的补上，要不要由它来新建讨论。发过的不能再动。
    mutating func settle(branch: String, creates: Bool) {
        guard state == .waiting, var ask else { return }
        if ask.branchId.isEmpty { ask.branchId = branch }
        ask.create = creates ? true : nil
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
    }

    let session: String
    /// 空着就是还不知道：断着网打开旧讨论，要等目录或者快照来了才知道。
    private(set) var branch: String
    private(set) var feed = TalkFeed()
    private(set) var outbox: [Outgoing]
    /// 点了停、还没有回音的。断过线就在新快照到的时候再说一遍。
    private(set) var stops: [StopTarget]
    /// 点停那一刻的样子。停下之前服务端还会送几个字来，不再往上画。
    private var frozen: [String: Answered] = [:]
    /// 这次订阅之前就有回音的：快照里要是没有它们，就真的没有了。
    private var settledBefore = Set<String>()
    /// 服务端有这段讨论。本机新起的、第一句还没送到的，这里是假的。
    private var exists: Bool
    /// 别处删了，或者没权限了。
    private(set) var removed = false

    init(session: String, branch: String, isNew: Bool, outbox: [Outgoing] = [], stops: [StopTarget] = []) {
        self.session = session; self.branch = branch; self.stops = stops; exists = !isNew
        // 上次关掉时正在路上的，不知道到了没有
        self.outbox = outbox.map { var item = $0; if item.state == .sending { item.state = .unsure }; return item }
    }

    /// 服务端还不知道有这段讨论：第一句话要带上“新建”，也先不订阅，不然会收到“没有”。
    var isNew: Bool { !exists }

    // MARK: 说一句

    mutating func ask(_ item: Outgoing) -> [Effect] {
        outbox.append(item)
        return [.save, .send]
    }

    /// 该发的下一句。一句有了回音再发下一句，不然先后会颠倒。
    var next: Outgoing? {
        guard !branch.isEmpty, !outbox.contains(where: { $0.state == .sending }) else { return nil }
        // 第一句发过、没有回音，又点了停：讨论建没建成还不知道，后面的等停的结果
        if !exists, outbox.contains(where: \.stopped) { return nil }
        return outbox.first { ($0.state == .waiting || $0.state == .unsure) && !$0.stopped }
    }

    enum Reply: Equatable, Sendable { case accepted, refused(Problem), lost }

    /// 取出该发的，记成在路上。前面的可能撤下了，也可能没被答应，所以由谁来新建讨论，轮到谁发才定。
    mutating func sendNext() -> Outgoing? {
        guard let item = next, let i = outbox.firstIndex(where: { $0.id == item.id }) else { return nil }
        outbox[i].settle(branch: branch, creates: !exists)
        outbox[i].state = .sending
        return outbox[i]
    }

    /// 连上了。点了停、还没有回音的再说一遍：没在看的、还没建成的讨论，等不到新快照来提醒。
    func online() -> [Effect] { stops.map { .stop($0) } }

    /// 回音只管还要不要重发，不动画面；等那一串里出现了，才从待发里拿掉。
    mutating func replied(_ id: String, _ reply: Reply) -> [Effect] {
        guard let item = outbox.first(where: { $0.id == id }) else { return [] }
        // 停的回音先到，已经知道它到了：这边迟到的“没回音”“没答应”不能再改回去
        guard item.state == .sending || reply == .accepted else { return [] }
        switch reply {
        case .accepted: return arrived(id)
        case .refused(let problem):
            if item.stopped { return giveBack(item) + [.send] }
            change(id) { $0.state = .refused(problem) }
            return [.save, .send]
        case .lost:
            change(id) { $0.state = .unsure }
            return [.save, .send]
        }
    }

    /// 服务端收下了这一句。第一句收下，讨论也就建成了，可以订阅了。
    private mutating func arrived(_ id: String) -> [Effect] {
        change(id) { $0.state = .accepted }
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
        if let line = feed.lines.last(where: { $0.id == id }) {
            switch line {
            case .answer(let answer) where answer.phase == .running:
                var now = Answered(answer); now.phase = .stopped
                frozen[id] = now
                return stopping(.run, answer.runId) + [.save]
            case .input(let input) where Phase(input.phase).active:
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
        guard target.type == .input, let item = outbox.first(where: { $0.id == target.id }) else { return [.save] }
        if never { return giveBack(item) + [.send] }
        return arrived(item.id)         // 停得到它，就是收到过了
    }

    /// 输入框旁边的停止按钮，现在停的是哪一行。
    var stopTarget: String? {
        if let answer = feed.lines.last(where: { if case .answer(let a) = $0 { a.phase == .running && frozen[a.answerId] == nil } else { false } }) { return answer.id }
        if let input = feed.lines.last(where: { if case .input(let i) = $0 { Phase(i.phase).active } else { false } }) { return input.id }
        return outbox.last { !$0.stopped && [.waiting, .sending, .unsure, .accepted].contains($0.state) }?.id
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
        for item in before {
            let here = feed.lines.contains { $0.id == item.id }
            // 有回音、整份里却没有的：被清掉了，或者在窗口上面
            let cleared = fresh && item.state == .accepted && settledBefore.contains(item.id)
            if here || cleared { outbox.removeAll { $0.id == item.id } }
        }
        frozen = frozen.filter { running($0.key) }
        let asked = stops
        stops = asked.filter { target in active(target) || outbox.contains { $0.id == target.id } }
        if fresh { effects += stops.filter { target in !effects.contains(.stop(target)) }.map { .stop($0) } }
        if outbox != before || stops != asked { effects.append(.save) }
        return effects + [.send]
    }

    // MARK: 画面

    enum Row: Equatable, Sendable, Identifiable {
        case asked(Asked), answered(Answered)
        var id: String { switch self { case .asked(let asked): asked.id; case .answered(let answered): answered.id } }
    }

    /// 界面只画这个：服务端说的，加上还没送到的。
    var rows: [Row] {
        var rows: [Row] = feed.lines.compactMap { line in
            switch line {
            case .input(let input): .asked(Asked(input))
            case .answer(let answer): .answered(frozen[answer.answerId] ?? Answered(answer))
            case .unknown: nil
            }
        }
        let known = Set(rows.map(\.id))
        for item in outbox where !known.contains(item.id) {
            var asked = Asked(id: item.id, text: item.text, phase: item.stopped ? .stopped : .sending, at: item.at)
            if case .refused(let problem) = item.state {
                asked.phase = .failed; asked.problem = problem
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
    private func running(_ id: String) -> Bool {
        if case .answer(let answer)? = feed.lines.last(where: { $0.id == id }) { answer.phase == .running } else { false }
    }
}
