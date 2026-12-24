import Foundation
import ShionProtocol
import Synchronization
@testable import ShionKit

/// 内存里的服务端。只做协议要求的那几样，测试可以让它断线、丢回音、说听不懂的话。
actor FakeServer: Server {
    private(set) var lines: [String: [ShionProtocol.Line]] = [:]
    private(set) var heads: [String: SessionSummary] = [:]
    private(set) var bodies: [Data] = []                 // 收到的每一次发问，原样
    private(set) var retries: [Data] = [], reads: [Read] = []
    private(set) var connects = 0, subscribes: [SubscribeSession] = []
    private(set) var started = Set<String>()                 // 真开始过的重答
    private var cancelled = Set<String>(), live: FakeConnection?, watching: (sub: String, session: String, n: Int)?, index: (sub: String, n: Int)?
    private(set) var stuck = 0, held = 0                 // 卡在半路的连接、扣着没回的发问
    var dropsAsks = false                               // 发问没送到，那边也不知道
    var offers = [("m1", true), ("m2", true)]            // 有哪些模型，能不能用
    var windowLimit = Int.max, tooLarge = Set<String>()  // 一份最多几行，超了就关连接；怎么取都超的是哪几段
    var up = true, hangs = false, holds = false, slowReplies = false, deaf = false, losesReplies = false, answersAtOnce = true, version = 1, garbles = 0, refuses: Problem?, pageLimit = 50, revoked = false

    func set(_ change: @Sendable (isolated FakeServer) -> Void) { change(self) }

    // MARK: Server

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        if hangs { throw .unreachable(Problem(.connectionLost)) }
        guard code == "对的码" else { throw .refused(status: 403, Problem(code: "pairing_code_invalid", params: [:])) }
        return PairResponse(deviceId: "d1", deviceToken: "t1")
    }

    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        bodies.append(body)
        if dropsAsks { throw .unreachable(Problem(.connectionLost)) }
        if holds {
            held += 1; defer { held -= 1 }
            while holds { try? await Task.sleep(for: .milliseconds(1)) }
        }
        if revoked { throw .unpaired(Problem(.unpaired)) }
        guard let ask = try? Wire.decode(Ask.self, from: body) else { throw .unreachable(Problem(.notShion)) }
        if ask.branchId.isEmpty || ask.timeZone?.contains(":") == true { throw .refused(status: 400, Problem(code: "invalid_request", params: [:])) }
        if let head = heads[session], head.activeBranchId != ask.branchId { throw .refused(status: 409, Problem(code: "branch_changed", params: [:])) }
        if let refuses { throw .refused(status: 409, refuses) }
        if let head = heads[session], head.modelId != ask.modelId, lines[session]?.contains(where: { if case .answer(let a) = $0 { a.phase == .running } else { false } }) == true { throw .refused(status: 409, Problem(code: "model_busy", params: [:])) }
        let known = lines[session]?.contains { $0.id == ask.inputId } ?? false
        if !known {
            guard heads[session] != nil || ask.create == true else { throw .refused(status: 404, Problem(code: "unavailable", params: [:])) }
            if let missing = ask.files?.flatMap({ [$0.id] + ($0.readable.map { [$0.id] } ?? []) }).first(where: { !whole.contains($0) }) { throw .refused(status: 409, Problem(code: "file_missing", params: ["fileId": missing])) }
            let given = ask.files?.map { InputFile(id: $0.id, name: $0.name, mediaType: $0.mediaType, size: files[$0.id]!.count, unread: understands ? nil : true) }
            let quiet = given != nil && ask.text.isEmpty && !understands        // 只有读不了的文件：收下就完了，不答
            heads[session] = SessionSummary(sessionId: session, title: heads[session]?.title, activeBranchId: ask.branchId, origin: .user, modelId: ask.modelId, state: .running, unread: false, needsAction: false, updatedAt: .wholeMillisecond)
            let stopped = cancelled.contains(ask.inputId)
            lines[session, default: []].append(.input(Input(inputId: ask.inputId, text: ask.text, files: given, phase: stopped ? .stopped : quiet ? .done : .running, at: .wholeMillisecond)))
            pushIndex(.summary(heads[session]!)); push(session, lines[session]!.last!)
            if answersAtOnce, !stopped, !quiet { begin(session, for: ask.inputId); say(session, "收到"); finish(session) }
        }
        while slowReplies { try? await Task.sleep(for: .milliseconds(1)) }       // 画面先到，回音晚到
        if losesReplies { throw .unreachable(Problem(.timedOut)) }
        return Accepted(sessionId: session, branchId: ask.branchId, inputId: ask.inputId, phase: .running, deduplicated: known)
    }

    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if stop.target.type == .retry, !started.contains(stop.target.id) {
            cancelled.insert(stop.target.id)
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .cancelledBeforeStart)
        }
        if stop.target.type == .input, lines[session]?.contains(where: { $0.id == stop.target.id }) != true {
            cancelled.insert(stop.target.id)
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .cancelledBeforeStart)
        }
        // 停过的、答完的再停一次，什么都不动
        if stop.target.type == .input, case .input(let input)? = lines[session]?.first(where: { $0.id == stop.target.id }), input.phase != .queued, input.phase != .running {
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: false, outcome: input.phase == .stopped ? .alreadyStopped : .alreadyFinished)
        }
        if stop.target.type == .input, let i = lines[session]?.firstIndex(where: { $0.id == stop.target.id }), case .input(var input)? = lines[session]?[i],
           !lines[session]!.contains(where: { if case .answer(let a) = $0 { a.inputIds.contains(input.inputId) } else { false } }) {
            input.phase = .stopped; lines[session]![i] = .input(input); push(session, .input(input))
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .withdrawn)
        }
        finish(session, .stopped)
        return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .stopping)
    }

    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        let known = retries.contains(body)
        retries.append(body)
        while slowReplies { try? await Task.sleep(for: .milliseconds(1)) }
        guard let retry = try? Wire.decode(Retry.self, from: body) else { throw .unreachable(Problem(.notShion)) }
        if let refuses { throw .refused(status: 409, refuses) }
        if cancelled.contains(retry.requestId) { return Accepted(sessionId: session, branchId: retry.branchId, inputId: retry.inputId, phase: .stopped, deduplicated: false) }
        if !known {
            started.insert(retry.requestId)
            for (i, line) in (lines[session] ?? []).enumerated() {
                switch line {
                case .input(var input) where input.inputId == retry.inputId: input.phase = .running; input.problem = nil; lines[session]![i] = .input(input); push(session, .input(input))
                case .answer(var answer) where answer.inputIds == [retry.inputId]:
                    answer.phase = .running; answer.runId += "+"; answer.problem = nil; answer.blocks = [.text(TextBlock(id: "b", text: ""))]
                    lines[session]![i] = .answer(answer); push(session, .answer(answer))
                default: break
                }
            }
            if answersAtOnce { say(session, "重答"); finish(session) }
        }
        if losesReplies { throw .unreachable(Problem(.timedOut)) }
        let run = (lines[session] ?? []).compactMap { if case .answer(let answer) = $0, answer.inputIds == [retry.inputId] { answer.runId } else { nil } }.last
        return Accepted(sessionId: session, branchId: retry.branchId, inputId: retry.inputId, phase: .running, runId: run, deduplicated: known)
    }

    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        reads.append(read)
        guard let head = heads[session] else { throw .refused(status: 404, Problem(code: "unavailable", params: [:])) }
        if read.seenThrough.milliseconds == head.updatedAt.milliseconds { change(session) { $0.unread = false } }
        return heads[session]!
    }

    /// 改这段讨论的摘要，两个订阅都告诉。
    func change(_ session: String, _ edit: @Sendable (inout SessionSummary) -> Void) {
        guard var head = heads[session] else { return }
        edit(&head); heads[session] = head
        pushIndex(.summary(head))
        guard var now = watching, now.session == session else { return }
        now.n += 1; watching = now
        send(.put(Put(sub: now.sub, n: now.n, item: .summary(head))))
    }

    // 文件：照真的那样一段段接。stall：收到多少字节以后就卡住不动；understands：读得了里面的内容
    private(set) var files: [String: Data] = [:], whole = Set<String>()
    var stall = Int.max, understands = false, fileLimit = Int.max
    func lose(_ file: String) { files[file] = nil; whole.remove(file) }
    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if revoked { throw .unpaired(Problem(.unpaired)) }
        if size > fileLimit { throw .refused(status: 413, Problem(code: "file_too_large", params: [:])) }
        while (files[file]?.count ?? 0) >= stall { try? await Task.sleep(for: .milliseconds(1)); if Task.isCancelled { throw .cancelled } }
        var had = files[file] ?? Data()
        if from == had.count { had += part; files[file] = had }
        if had.count == size { whole.insert(file) }
        return UploadState(received: had.count, complete: had.count == size)
    }
    var transcripts: [String: Transcript] = [:]
    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript {
        guard let one = transcripts[file + "?" + source.raw] else { throw .refused(status: 404, Problem(code: "transcript_missing", params: [:])) }
        return one
    }
    private(set) var transcribed: [(file: String, request: TranscriptRequest)] = []
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus {
        transcribed.append((file, request))
        return TranscriptStatus(state: .queued)
    }
    var slowFetch = false
    private(set) var fetching = 0
    func fetch(_ file: String, to place: URL) async throws(ServerError) {
        fetching += 1; defer { fetching -= 1 }
        while slowFetch { try? await Task.sleep(for: .milliseconds(1)) }
        guard let data = files[file] else { throw .refused(status: 404, Problem(code: "file_missing", params: [:])) }
        do { try data.write(to: place) } catch { throw .unreachable(Problem(.disk)) }
    }

    func connect() async throws(ServerError) -> any Connection {
        connects += 1
        if revoked { throw .unpaired(Problem(code: "unpaired", params: [:])) }
        if hangs {
            stuck += 1; defer { stuck -= 1 }
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
            throw .unreachable(Problem(.connectionLost))
        }
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        let connection = FakeConnection(server: self)
        live = connection; watching = nil; index = nil
        return connection
    }

    // MARK: 测试里推着它走

    func seed(_ session: String, turns: Int) {
        heads[session] = SessionSummary(sessionId: session, title: "旧讨论", activeBranchId: "b1", origin: .user, modelId: "m1", state: .idle, unread: false, needsAction: false, updatedAt: .wholeMillisecond)
        lines[session] = (0..<turns).flatMap { i -> [ShionProtocol.Line] in [
            .input(Input(inputId: "\(session)-q\(i)", text: "第\(i)问", phase: .done, at: .wholeMillisecond)),
            .answer(Answer(answerId: "\(session)-a\(i)", runId: "r\(i)", inputIds: ["\(session)-q\(i)"], modelId: "m1", blocks: [.text(TextBlock(id: "b", text: "第\(i)答"))], phase: .done, at: .wholeMillisecond))
        ] }
    }
    func begin(_ session: String, for input: String) {
        let answer = Answer(answerId: "a-" + input, runId: "r-" + input, inputIds: [input], modelId: "m1", blocks: [.text(TextBlock(id: "b", text: ""))], phase: .running, at: .wholeMillisecond)
        lines[session]?.append(.answer(answer)); push(session, .answer(answer))
    }
    func say(_ session: String, _ text: String) {
        guard case .answer(var answer)? = lines[session]?.last, case .text(var block)? = answer.blocks.last else { return }
        block.text += text; answer.blocks[answer.blocks.count - 1] = .text(block)
        lines[session]![lines[session]!.count - 1] = .answer(answer)
        guard var now = watching, now.session == session else { return }
        now.n += 1; watching = now
        send(.append(Append(sub: now.sub, n: now.n, answerId: answer.answerId, blockId: block.id, text: text)))
    }
    func finish(_ session: String, _ phase: AnswerPhase = .done) {
        for (i, line) in (lines[session] ?? []).enumerated() {
            switch line {
            case .answer(var answer) where answer.phase == .running: answer.phase = phase; answer.problem = phase == .failed ? Problem(code: "provider_unavailable", params: [:]) : nil; lines[session]![i] = .answer(answer); push(session, .answer(answer))
            case .input(var input) where input.phase == .running || input.phase == .queued: input.phase = phase == .done ? .done : phase == .failed ? .failed : .stopped; lines[session]![i] = .input(input); push(session, .input(input))
            default: break
            }
        }
    }
    func drop() { live?.close(); live = nil; watching = nil; index = nil }
    func revoke() { revoked = true; if let index { send(.gone(Gone(sub: index.sub, n: index.n + 1, reason: .revoked))) } }
    func forbid(_ session: String) { lines[session] = nil; heads[session] = nil; if let watching { send(.gone(Gone(sub: watching.sub, n: watching.n + 1, reason: .unavailable))) } }
    func rawPush(_ text: String) { live?.deliver(Data(text.utf8)) }
    var currentSub: String? { watching?.sub }

    // MARK: 长连接

    fileprivate func heard(_ data: Data) {
        guard let frame = try? Wire.decode(ClientFrame.self, from: data) else { return }
        switch frame {
        case .subscribeIndex(let ask):
            index = (ask.sub, 0)
            let models = offers.map { id, available in
                Model(id: id, name: id, provider: "Demo", account: "授课", billing: "api", supportsImages: false, efforts: id == "m1" ? ["low", "high"] : ["low"], available: available,
                      problem: available ? nil : Problem(code: "account_unavailable", params: ["account": "授课"]))
            }
            var value = Bootstrap(serverVersion: "0", models: models, sessions: Array(heads.values), pendingActionCount: 2)
            if version != 1, let other = try? Wire.decode(Bootstrap.self, from: Data(String(decoding: Wire.encode(value), as: UTF8.self).replacing(#""protocolVersion":1"#, with: #""protocolVersion":\#(version)"#).utf8)) { value = other }
            send(.snapshot(Snapshot(sub: ask.sub, n: 0, value: .index(value))))
        case .subscribeSession(let ask):
            subscribes.append(ask)
            if deaf { return }                      // 收到了，一直不给快照
            if garbles > 0 { garbles -= 1; watching = nil; live?.deliver(Data(#"{"sub":"\#(ask.sub)","n":0,"type":"snapshot","value":"坏了"}"#.utf8)); return }
            guard let all = lines[ask.sessionId], let head = heads[ask.sessionId] else { send(.gone(Gone(sub: ask.sub, n: 0, reason: .unavailable))); return }
            var from = max(0, all.count - 4)
            if let id = ask.from, let i = all.firstIndex(where: { $0.id == id }) { from = min(from, max(max(0, all.count - pageLimit), i - (ask.older ?? 0))) }
            guard all.count - from <= windowLimit, !tooLarge.contains(ask.sessionId) else { live?.fail(Problem(.connectionLost, ["close": "1009"])); live = nil; index = nil; return }
            watching = (ask.sub, ask.sessionId, 0)
            send(.snapshot(Snapshot(sub: ask.sub, n: 0, value: .session(SessionView(summary: head, lines: Array(all[from...]), hasOlder: from > 0)))))
        case .unsubscribe(let ask): if watching?.sub == ask.sub { watching = nil }
        case .unknown: break
        }
    }
    private func push(_ session: String, _ line: ShionProtocol.Line) {
        guard var now = watching, now.session == session else { return }
        now.n += 1; watching = now
        let item: PutItem = switch line { case .input(let l): .input(l); case .answer(let l): .answer(l); case .unknown(let t): .unknown(t) }
        send(.put(Put(sub: now.sub, n: now.n, item: item)))
    }
    private func pushIndex(_ item: PutItem) {
        guard var now = index else { return }
        now.n += 1; index = now
        send(.put(Put(sub: now.sub, n: now.n, item: item)))
    }
    private func send(_ frame: ServerFrame) { if let data = try? Wire.encode(frame) { live?.deliver(data) } }
}

final class FakeConnection: Connection {
    private let server: FakeServer, stream: AsyncStream<Data>, input: AsyncStream<Data>.Continuation
    private let reader: Reader
    actor Reader { var next: AsyncStream<Data>.Iterator; init(_ s: AsyncStream<Data>) { next = s.makeAsyncIterator() }; func read() async -> Data? { var i = next; let d = await i.next(isolation: self); next = i; return d } }
    init(server: FakeServer) { self.server = server; (stream, input) = AsyncStream.makeStream(); reader = Reader(stream) }
    func deliver(_ data: Data) { input.yield(data) }
    func send(_ message: Data) async throws(ServerError) { await server.heard(message) }
    func receive() async throws(ServerError) -> Data { guard let data = await reader.read() else { throw .unreachable(why.withLock { $0 } ?? Problem(.connectionLost)) }; return data }
    private let why = Mutex<Problem?>(nil)
    func fail(_ problem: Problem) { why.withLock { $0 = problem }; close() }
    func ping() async throws(ServerError) {}
    func close() { input.finish() }
}

final class MemoryKeys: Keys, @unchecked Sendable {
    private let lock = NSLock(); private var access: Access?
    /// 存不进去，像用户在系统的询问里点了拒绝。
    var broken = false
    /// 放了它，读就卡在那里，直到测试放行：系统的询问还在屏幕上。
    var gate: DispatchSemaphore?
    init(_ access: Access?) { self.access = access }
    func load() throws -> Access? { gate?.wait(); if broken { throw CocoaError(.fileReadNoPermission) }; return lock.withLock { access } }
    func save(_ access: Access?) throws { if broken { throw CocoaError(.fileWriteNoPermission) }; lock.withLock { self.access = access } }
}

extension Date {
    /// 线上的时间只到毫秒，服务端自己记的也是，所以比的是毫秒数。
    var milliseconds: Int { Int((timeIntervalSince1970 * 1000).rounded()) }
    static var wholeMillisecond: Date { Date(timeIntervalSince1970: Double(Date.now.milliseconds) / 1000) }
}
