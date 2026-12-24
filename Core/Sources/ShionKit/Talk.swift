import Foundation
import Observation
import ShionProtocol

/// 讨论里的一行。字一段段来的时候，只有这一行通知界面，别的行不重画。
@MainActor @Observable public final class Line: Identifiable {
    public enum Content: Equatable, Sendable { case asked(Asked), answered(Answered) }
    public nonisolated let id: String
    public internal(set) var content: Content
    init(id: String, content: Content) { self.id = id; self.content = content }
}

/// 一段讨论。主窗和速问看的是同一段时，拿到的也是同一个。界面只读它、只调它的方法。
@MainActor @Observable public final class Talk: Identifiable {
    public nonisolated let id: String
    /// 还没说第一句的新讨论，这里是空的。
    public private(set) var head: TalkHead?
    /// 排好序、去过重。只有增减、换位置时才变；字变了是那一行自己变。
    public private(set) var lines: [Line] = []
    public private(set) var hasOlder = false
    /// 再往上服务端不给了，请用户去搜。
    public private(set) var olderLimited = false
    /// 现在点停，停的是哪一行。空着就画发送箭头。
    public private(set) var stopTarget: Line.ID?
    /// 哪一行能再答一次：最后那句没答成，或者被停了。没有就是空的。
    public private(set) var retryTarget: Line.ID?
    /// 还没说第一句的新讨论。`lines` 空着、这里又是 false，就是旧讨论，内容还没取到。
    public private(set) var isNew = false
    /// 整段没了：别处删了，或者没权限了。
    public private(set) var removed = false
    /// 整段打不开：服务端给的东西这一版读不懂，或者太大。`Shion.reconnect()` 会再试一次。
    public private(set) var problem: Problem?
    /// 改了就落盘，退出 App 还在。
    public var draft: Draft { didSet { if draft != oldValue { shion?.noteChanged(self) } } }
    /// 读到哪一行，重开时回到那里。
    public var reading: Line.ID? { didSet { if reading != oldValue { shion?.noteChanged(self) } } }
    /// 读到那一行的哪里，0 是开头，1 是结尾。一条回答有几屏长时要靠它。
    public var readingPart: Double? { didSet { if readingPart != oldValue { shion?.noteChanged(self) } } }

    /// 正在拷几份文件。拷好之前先不能发。
    public private(set) var attaching = 0
    /// 正在传的文件，按 `Attached.hash` 记各送到了多少字节。还没轮到的没有；传完的留着，等整句发出去才清掉。
    public private(set) var sent: [String: Int] = [:]

    @ObservationIgnored private(set) var state: TalkState
    @ObservationIgnored private weak var shion: Shion?
    /// 是哪一次配对时的讨论。
    @ObservationIgnored let pairing: Int
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// 正在传哪句话带的文件。
    @ObservationIgnored private var carrying: String?
    @ObservationIgnored private var lost = 0
    @ObservationIgnored private var unreadable = 0
    @ObservationIgnored private var seenThrough: Date?
    @ObservationIgnored private var isNarrow = false
    @ObservationIgnored private var askedOlder: (from: String?, done: [CheckedContinuation<Void, Never>])?

    init(state: TalkState, note: Note, head: TalkHead?, shion: Shion?) {
        id = state.session; self.state = state; self.head = head; self.shion = shion; pairing = shion?.pairing ?? 0
        draft = note.draft; reading = note.reading; readingPart = note.readingPart
        refresh()
    }

    /// 跟着讨论落盘的：没发出去的话，读到哪里。
    struct Note: Codable, Equatable, Sendable {
        var draft = Draft(), reading: String?, readingPart: Double?
        /// 还没说第一句的新讨论，分支号也是本机起的，要记着；是不是随手问的也记着。
        var newBranch: String?, quick: Bool?
    }
    var note: Note? {
        let note = Note(draft: draft, reading: reading, readingPart: readingPart, newBranch: state.isNew ? state.branch : nil, quick: state.isNew && state.isQuick ? true : nil)
        return note.draft == Draft() && note.reading == nil ? nil : note
    }

    // MARK: 用户做的事

    /// 这句话会用哪个模型：这次选的，没选就沿用这段讨论的，新讨论沿用上次选的，从没选过就用服务端列的第一个。
    public var model: String? { draft.model ?? head?.model ?? shion?.choice.model ?? shion?.firstModel }

    /// 思考强度，空的就是模型的默认。没选过时，新讨论沿用上次选的；选了默认，就不再沿用。
    /// 换了模型、新的那个没有这一档，也是默认。
    public var effort: String? {
        get {
            let wanted = draft.effort ?? (draft.model == nil && head == nil ? shion?.choice.effort : nil)
            guard let wanted, !wanted.isEmpty else { return nil }
            guard let found = shion?.models.first(where: { $0.id == model }) else { return wanted }
            return found.efforts.contains(wanted) ? wanted : nil
        }
        set { draft.effort = newValue ?? "" }
    }

    /// 现在发不出去的原因。空着就能发。
    public var sendProblem: Problem? {
        if removed { return Problem(.talkRemoved) }
        if case .unpaired? = shion?.link { return Problem(.notPaired) }
        // 连着、目录却是空的，是服务端一个也没配，以前选过也没用
        if shion?.link == .online, shion?.models.isEmpty == true { return Problem(.noModels) }
        guard let model else { return Problem(.modelMissing) }
        // 目录还没取到时先不拦，发到服务端再说
        guard let models = shion?.models, !models.isEmpty else { return nil }
        guard let found = models.first(where: { $0.id == model }) else { return Problem(.modelUnknown, ["modelId": model]) }
        return found.available ? nil : found.problem ?? Problem(.modelUnavailable, ["modelId": model])
    }

    /// 带上一份文件。先拷一份自己的，拷好、算好编号才进草稿；读不了就说为什么，草稿不动。
    @discardableResult public func attach(_ file: URL) async -> Problem? {
        await attach(file.lastPathComponent, nil) { try Depot.copy(file, to: $0) }
    }
    /// 截图、粘贴来的图：没有原件的。
    @discardableResult public func attach(_ data: Data, name: String, mediaType: String) async -> Problem? {
        await attach(name, mediaType) { try data.write(to: $0) }
    }
    /// Shion 自己录的一段。给空的，就是草稿也写在磁盘上了，录音文件夹里的那份才能删；没写成的给 `disk`，那份要留着。
    @discardableResult public func attach(_ file: URL, name: String, recording: RecordingInfo) async -> Problem? {
        await attach(name, "audio/mp4", recording) { try Depot.copy(file, to: $0) }
    }
    /// 要带的还没到手：拖进来的在取地址，窗口在选，好几份在一份份拷。做完之前发不出去，切去别的讨论也不收起，回来都在。
    public func preparing<Result, Failure: Error>(_ work: () async throws(Failure) -> Result) async throws(Failure) -> Result {
        attaching += 1
        defer { attaching -= 1; shion?.rest(self) }
        return try await work()
    }
    private func attach(_ name: String, _ mediaType: String?, _ recording: RecordingInfo? = nil, _ put: @escaping @Sendable (URL) throws -> Void) async -> Problem? {
        guard let shion else { return nil }
        let depot = shion.depot
        attaching += 1
        defer { attaching -= 1; shion.rest(self) }
        do {
            let (hash, size) = try await depot.take(put), mediaType = mediaType.map(Depot.clean(mediaType:)) ?? Depot.mediaType(of: name)
            let file = Attached(hash: hash, name: Depot.clean(name), mediaType: mediaType, size: size, recording: recording, readable: await depot.readable(hash, mediaType, shion.tools.convert))
            if !draft.files.contains(where: { $0.id == file.id }) { draft.files.append(file) }
            return recording == nil || shion.wrote(self) ? nil : Problem(.disk, ["name": name])
        } catch { return Problem((error as? CocoaError)?.code == .fileWriteOutOfSpace ? .disk : .fileUnreadable, ["name": name]) }
    }

    /// 发出去，立刻出现在 `lines` 里。steering：她正在答的时候插一句，不等答完。
    public func send(steering: Bool = false) {
        guard !draft.isEmpty, attaching == 0, sendProblem == nil, let model, let shion, shion.isCurrent(self) else { return }
        let effort = effort
        ask(draft.text.trimmingCharacters(in: .whitespacesAndNewlines), draft.files, model: model, effort: effort, withoutMemory: draft.withoutMemory, steering: steering)
        shion.chose(model: model, effort: effort)
        draft.text = ""; draft.files = []; draft.withoutMemory = false
    }

    private func ask(_ text: String, _ files: [Attached], model: String, effort: String?, withoutMemory: Bool, steering: Bool) {
        guard let shion else { return }
        let ask = Ask(branchId: state.branch, inputId: shion.tools.newID(), text: text,
                      files: files.isEmpty ? nil : files.map { AskFile(id: $0.hash, name: $0.name, mediaType: $0.mediaType, readable: $0.readable, recording: $0.recording) }, timeZone: shion.tools.timeZone(), modelId: model,
                      effort: effort, withoutMemory: withoutMemory ? true : nil, whenBusy: steering ? .steer : nil)
        guard let body = try? Wire.encode(ask) else { return }
        perform(state.ask(Outgoing(id: ask.inputId, text: text, files: files.isEmpty ? nil : files, body: body, at: shion.tools.now(), after: lines.last?.id ?? (state.isNew ? "" : nil))))
        shion.asked(self)
    }

    /// 送到了多少。返回还要不要接着送：点了停，就不是在传它了。
    func progressed(_ file: String, to count: Int, for item: String) -> Bool {
        guard carrying == item else { return false }
        sent[file] = count
        return true
    }

    /// 停一行：正在答的、在排队的、还没送到的都行。
    public func stop(_ line: Line.ID) { perform(state.stop(line)) }

    /// 再来一次。没发成的那句，用现在选的模型再发；没答成、被停了的，让服务端再答一次。
    public func retry(_ line: Line.ID) {
        if line == retryTarget, let again = state.again, let shion {
            let retry = Retry(requestId: shion.tools.newID(), branchId: state.branch, inputId: again.input)
            guard let body = try? Wire.encode(retry) else { return }
            perform(state.ask(Outgoing(id: retry.requestId, text: "", body: body, at: shion.tools.now(), after: nil, again: again)))
            return
        }
        guard let item = refused(line), let model, sendProblem == nil else { return }
        perform(state.discard(line))
        ask(item.text, item.files ?? [], model: model, effort: effort, withoutMemory: item.ask?.withoutMemory ?? false, steering: item.ask?.whenBusy == .steer)
    }

    /// 没发成的那句放回输入框。
    public func takeBack(_ line: Line.ID) {
        guard let item = refused(line) else { return }
        perform(state.discard(line) + [.giveBack(item)])
    }
    private func refused(_ line: Line.ID) -> Outgoing? {
        state.outbox.first { if $0.id == line, case .refused = $0.state { true } else { false } }
    }

    /// 用户看到最后了。窗口在前面、最后一行露出来时叫，又来了新的再叫；重复叫没关系。
    public func seen() {
        guard let summary = state.feed.summary, summary.unread, summary.updatedAt != seenThrough, let shion, shion.isCurrent(self), shion.connected else { return }
        let through = summary.updatedAt
        seenThrough = through
        let read = Read(requestId: shion.tools.newID(), branchId: state.branch, seenThrough: through)
        Task { [weak self] in
            guard let self, !(await shion.deliver(read, from: self)), seenThrough == through else { return }
            seenThrough = nil       // 没送到，下次看到再说
        }
    }

    /// 往上再取一截。取到了、断线了、切走了都会回来。
    public func loadOlder() async {
        guard hasOlder, !olderLimited, let shion, shion.isCurrent(self), shion.connected else { return }
        await withCheckedContinuation { done in
            if askedOlder != nil { askedOlder?.done.append(done); return }
            askedOlder = (state.feed.oldest, [done])
            if !shion.subscribe(self, older: 50) { finishOlder() }
        }
    }

    // MARK: 从连接那边来的

    func watching(as sub: String) { state.watching(as: sub) }

    func take(_ frame: ServerFrame) {
        let before = state.feed.version, wasBusy = state.isBusy, effects = state.take(frame)
        if state.feed.version != before {
            unreadable = 0; problem = nil
            if isNarrow { isNarrow = false; olderLimited = state.feed.hasOlder }
            if let asked = askedOlder, !state.feed.waiting {
                olderLimited = state.feed.hasOlder && state.feed.oldest == asked.from
                finishOlder()
            }
        }
        perform(effects)
        if wasBusy, !state.isBusy { wake() }
    }

    /// 发给这段讨论的一帧解不开。重订一次；重订后还是解不开，就别再试了，告诉用户。
    func garbled() {
        unreadable += 1
        if unreadable >= 3 { problem = Problem(.unreadable); finishOlder(); return }
        shion?.subscribe(self)
    }

    /// 目录里有这段讨论。
    func listed(on branch: String) { let effects = state.listed(on: branch); if !effects.isEmpty { perform(effects) } }

    /// 连上了：等着的话马上接着发。
    func online() { wake(); perform(state.online()) }
    /// 歇着等重发的，现在就发。
    private func wake() { lost = 0; if lostWaiting { sending?.cancel(); sending = nil }; lostWaiting = false; pump() }
    func offline() { finishOlder() }
    /// 要的这一截太大，服务端给不了：退回最近一页，也不再往上要。最近一页也太大，就先不订了：一订，整条连接都会断。
    func narrow() {
        if from == nil { problem = Problem(.windowTooLarge) }
        isNarrow = true; finishOlder()
    }
    var isTooLarge: Bool { problem == Problem(.windowTooLarge) }
    func tryAgain() { if isTooLarge { problem = nil } }
    /// 重订时从哪一行要起。
    var from: String? { isNarrow ? nil : state.feed.oldest }
    /// 这次配对到此为止。
    func close() { sending?.cancel(); finishOlder() }
    @ObservationIgnored private var lostWaiting = false

    private func finishOlder() { let done = askedOlder?.done ?? []; askedOlder = nil; done.forEach { $0.resume() } }

    /// 没人在看了：收下了的不用再等。返回还有没有没办完的事。
    func unwatched() -> Bool { finishOlder(); perform(state.forgetAccepted()); return !state.outbox.isEmpty || !state.stops.isEmpty || attaching > 0 }

    /// 只给样例回放用：不走网络，直接当成说过了、有回音了。
    func replay(_ ask: Outgoing) { var ask = ask; ask.state = .sending; _ = state.ask(ask); refresh() }
    func replay(_ id: String, _ reply: TalkState.Reply) { _ = state.replied(id, reply); refresh() }

    // MARK: 照规则去做

    private func perform(_ effects: [TalkState.Effect]) {
        for effect in effects {
            switch effect {
            case .watch: shion?.subscribe(self)
            case .send: pump()
            case .stop(let target): stop(target)
            case .save: shion?.saveOutbox(of: self)
            case .hold: break
            case .giveBack(let item):
                // 正在传它的文件，或者没传成正歇着：马上停下，后面排着的接上
                if carrying == item.id || lostWaiting { sending?.cancel(); sending = nil; carrying = nil; sent = [:]; wake() }
                draft.text = [item.text, draft.text].filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
                draft.files = (item.files ?? []) + draft.files.filter { file in item.files?.contains { $0.id == file.id } != true }
                // 当时说了不用记忆的，放回来还是不用
                if item.ask?.withoutMemory == true { draft.withoutMemory = true }
            }
        }
        refresh()
    }

    private func pump() {
        guard sending == nil, let shion, shion.isCurrent(self), shion.connected, state.next != nil else { return }
        sending = Task {
            // 轮到了才定是哪一句：刚才那句可能已经撤下了
            guard !Task.isCancelled else { return }
            guard let first = state.next else { sending = nil; return }
            let reply: TalkState.Reply, effects: [TalkState.Effect]
            // 先传它带的文件。这时还没问出去，点停就当场还给输入框
            if first.state == .waiting, first.files != nil { carrying = first.id }
            let trouble = carrying == nil ? nil : await shion.carry(first, from: self)
            guard !Task.isCancelled, shion.isCurrent(self) else { return }
            carrying = nil
            if let trouble { reply = trouble; effects = state.notCarried(first.id, trouble) }
            else {
                guard let item = state.sendNext() else { sending = nil; return }
                perform([.save])
                reply = await shion.deliver(item, from: self)
                guard !Task.isCancelled, shion.isCurrent(self) else { return }
                effects = state.replied(item.id, reply)
            }
            sent = [:]
            if reply == .lost || effects.contains(.hold) {
                lost += 1
                // 先记下来，歇一会儿再发；连上了、她答完了会提前叫醒
                perform(effects.filter { $0 != .send })
                lostWaiting = true
                await shion.tools.sleep(Backoff.delay(after: lost))
                guard !Task.isCancelled else { return }
                lostWaiting = false; sending = nil
                pump()
            } else {
                lost = 0; sending = nil
                perform(effects)
                pump()          // 画面里先出现过的，回音不再引出什么，后面排着的要自己接上
                shion.rest(self)
            }
        }
    }

    private func stop(_ target: StopTarget) {
        guard let shion else { return }
        let stop = Stop(requestId: shion.tools.newID(), branchId: state.branch, target: target)
        Task { [weak self] in
            for attempt in 1...4 {
                guard let self, shion.isCurrent(self), state.stops.contains(target) else { return }
                if let never = await shion.deliver(stop, from: self) { perform(state.stopAnswered(target, never: never)); shion.rest(self); return }
                await shion.tools.sleep(Backoff.delay(after: attempt))
            }
            // 还不行就等重连：新快照到了会再说一遍
        }
    }

    /// 有回音却迟迟没出现的，隔几秒重订一次。
    func checkOverdue(_ before: Set<String>) {
        guard shion?.isCurrent(self) == true, !state.feed.waiting, !state.overdue.isDisjoint(with: before) else { return }
        shion?.subscribe(self)
    }

    private func refresh() {
        let rows = state.rows, old = Dictionary(lines.map { ($0.id, $0) }) { first, _ in first }
        let new = rows.map { row in
            let content: Line.Content = switch row { case .asked(let asked): .asked(asked); case .answered(let answered): .answered(answered) }
            guard let line = old[row.id] else { return Line(id: row.id, content: content) }
            if line.content != content { line.content = content }
            return line
        }
        if new.map(\.id) != lines.map(\.id) { lines = new }
        if let summary = state.feed.summary { set(\.head, TalkHead(summary)) }
        set(\.isNew, state.isNew); set(\.hasOlder, state.feed.hasOlder); set(\.stopTarget, state.stopTarget); set(\.retryTarget, state.retryTarget); set(\.removed, state.removed)
    }
    /// 没变就不碰，免得界面白画一遍。
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<Talk, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

/// 失败之后歇多久再试：越来越久，最多半分钟。
enum Backoff {
    static func delay(after attempts: Int) -> Duration { .milliseconds(min(30_000, 500 << min(max(attempts, 1) - 1, 6))) }
}
