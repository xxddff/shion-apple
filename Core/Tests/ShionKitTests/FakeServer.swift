import Foundation
import ShionProtocol
@testable import ShionKit

/// 内存里的服务端。只做协议要求的那几样，测试可以让它断线、丢回音、说听不懂的话。
actor FakeServer: Server {
    private(set) var lines: [String: [ShionProtocol.Line]] = [:]
    private(set) var heads: [String: SessionSummary] = [:]
    private(set) var bodies: [Data] = []                 // 收到的每一次发问，原样
    private(set) var connects = 0, subscribes: [SubscribeSession] = []
    private var cancelled = Set<String>(), live: FakeConnection?, watching: (sub: String, session: String, n: Int)?, index: (sub: String, n: Int)?
    private(set) var stuck = 0, held = 0                 // 卡在半路的连接、扣着没回的发问
    var dropsAsks = false                               // 发问没送到，那边也不知道
    var up = true, hangs = false, holds = false, slowReplies = false, deaf = false, losesReplies = false, answersAtOnce = true, version = 1, garbles = 0, refuses: Problem?, pageLimit = 50, revoked = false

    func set(_ change: @Sendable (isolated FakeServer) -> Void) { change(self) }

    // MARK: Server

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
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
        if ask.branchId.isEmpty { throw .refused(status: 400, Problem(code: "invalid_request", params: [:])) }
        if let head = heads[session], head.activeBranchId != ask.branchId { throw .refused(status: 409, Problem(code: "branch_changed", params: [:])) }
        if let refuses { throw .refused(status: 409, refuses) }
        let known = lines[session]?.contains { $0.id == ask.inputId } ?? false
        if !known {
            guard heads[session] != nil || ask.create == true else { throw .refused(status: 404, Problem(code: "unavailable", params: [:])) }
            heads[session] = SessionSummary(sessionId: session, title: heads[session]?.title, activeBranchId: ask.branchId, origin: .user, modelId: ask.modelId, state: .running, unread: false, needsAction: false, updatedAt: .now)
            let stopped = cancelled.contains(ask.inputId)
            lines[session, default: []].append(.input(Input(inputId: ask.inputId, text: ask.text, phase: stopped ? .stopped : .running, at: .now)))
            pushIndex(.summary(heads[session]!)); push(session, lines[session]!.last!)
            if answersAtOnce, !stopped { begin(session, for: ask.inputId); say(session, "收到"); finish(session) }
        }
        while slowReplies { try? await Task.sleep(for: .milliseconds(1)) }       // 画面先到，回音晚到
        if losesReplies { throw .unreachable(Problem(.timedOut)) }
        return Accepted(sessionId: session, branchId: ask.branchId, inputId: ask.inputId, phase: .running, deduplicated: known)
    }

    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if stop.target.type == .input, lines[session]?.contains(where: { $0.id == stop.target.id }) != true {
            cancelled.insert(stop.target.id)
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .cancelledBeforeStart)
        }
        if stop.target.type == .input, let i = lines[session]?.firstIndex(where: { $0.id == stop.target.id }), case .input(var input)? = lines[session]?[i], input.phase == .queued || input.phase == .running,
           !lines[session]!.contains(where: { if case .answer(let a) = $0 { a.inputIds.contains(input.inputId) } else { false } }) {
            input.phase = .stopped; lines[session]![i] = .input(input); push(session, .input(input))
            return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .withdrawn)
        }
        finish(session, .stopped)
        return StopResult(requestId: stop.requestId, target: stop.target, stopApplied: true, outcome: .stopping)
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
        heads[session] = SessionSummary(sessionId: session, title: "旧讨论", activeBranchId: "b1", origin: .user, modelId: "m1", state: .idle, unread: false, needsAction: false, updatedAt: .now)
        lines[session] = (0..<turns).flatMap { i -> [ShionProtocol.Line] in [
            .input(Input(inputId: "\(session)-q\(i)", text: "第\(i)问", phase: .done, at: .now)),
            .answer(Answer(answerId: "\(session)-a\(i)", runId: "r\(i)", inputIds: ["\(session)-q\(i)"], modelId: "m1", blocks: [.text(TextBlock(id: "b", text: "第\(i)答"))], phase: .done, at: .now))
        ] }
    }
    func begin(_ session: String, for input: String) {
        let answer = Answer(answerId: "a-" + input, runId: "r-" + input, inputIds: [input], modelId: "m1", blocks: [.text(TextBlock(id: "b", text: ""))], phase: .running, at: .now)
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
            case .answer(var answer) where answer.phase == .running: answer.phase = phase; lines[session]![i] = .answer(answer); push(session, .answer(answer))
            case .input(var input) where input.phase == .running || input.phase == .queued: input.phase = phase == .done ? .done : .stopped; lines[session]![i] = .input(input); push(session, .input(input))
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
            let models = ["m1": ["low", "high"], "m2": ["low"]].sorted { $0.key < $1.key }.map { id, efforts in
                Model(id: id, name: id, provider: "Demo", account: "授课", billing: "api", supportsImages: false, efforts: efforts, available: true)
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
    func receive() async throws(ServerError) -> Data { guard let data = await reader.read() else { throw .unreachable(Problem(.connectionLost)) }; return data }
    func ping() async throws(ServerError) {}
    func close() { input.finish() }
}

final class MemoryKeys: Keys, @unchecked Sendable {
    private let lock = NSLock(); private var access: Access?
    init(_ access: Access?) { self.access = access }
    func load() throws -> Access? { lock.withLock { access } }
    func save(_ access: Access?) throws { lock.withLock { self.access = access } }
}
