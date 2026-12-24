import Foundation
import Observation
import ShionProtocol

/// 这台 Mac 的钥匙：连哪台服务端，用什么凭据。App 把它放进钥匙串。
public struct Access: Codable, Equatable, Sendable {
    public var address: URL, token: String
    /// 服务端前面的代理要的头，没有就空着。
    public var headers: [String: String]
    public init(address: URL, token: String, headers: [String: String] = [:]) { self.address = address; self.token = token; self.headers = headers }

    /// Cloudflare Access 的那两项，都填了才算。
    public static func cloudflare(id: String, secret: String) -> [String: String] {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines), secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty || secret.isEmpty ? [:] : ["CF-Access-Client-Id": id, "CF-Access-Client-Secret": secret]
    }

    /// 用户填的地址。没写开头的，本机和局域网的多半没设 https，当成 http，别的当成 https；空的就是填得不对。
    public static func address(from typed: String) -> URL? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: typed.contains("://") ? typed : "https://" + typed),
              ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host(), !host.isEmpty else { return nil }
        return typed.contains("://") || !isNearby(host.lowercased()) ? url : URL(string: "http://" + typed)
    }

    /// 本机、局域网、VPN 里的地址，和只有一个词的机器名。`010.0.0.1`、`0x08080808` 这样写的数字，系统会连到外面去，不算。
    private static func isNearby(_ host: String) -> Bool {
        if host.contains(":") { return host == "::1" || ["fe80", "fc", "fd"].contains(where: host.hasPrefix) }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let n = parts.compactMap { part in UInt8(part).flatMap { String($0) == part ? $0 : nil } }
        guard parts.count == 4, n.count == 4 else {
            return !parts.contains("") && (parts.count == 1 || parts.last == "local") && host.wholeMatch(of: /[0-9]+|0x[0-9a-f]+/) == nil
        }
        return switch (n[0], n[1]) { case (127, _), (10, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): true; default: false }
    }
}
public protocol Keys: Sendable {
    func load() throws -> Access?
    func save(_ access: Access?) throws
}

/// 测试里要换掉的三样：等一会儿、起编号、看时间。
public struct Tools: Sendable {
    public var sleep: @Sendable (Duration) async -> Void
    public var newID: @Sendable () -> String
    public var now: @Sendable () -> Date
    /// 用户现在在哪个时区，IANA 的名字。出门在外也跟着变。
    var timeZone: @Sendable () -> String? = { TimeZone.autoupdatingCurrent.name }
    /// 模型读不了的图，转一份放到第三个参数那里，回转成了哪一种；不用转、转不了的回空的。
    var convert: @Sendable (_ file: URL, _ mediaType: String, _ place: URL) -> ReadableImageMediaType? = Picture.convert
    public init(sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
                newID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
                now: @escaping @Sendable () -> Date = { .now }) {
        self.sleep = sleep; self.newID = newID; self.now = now
    }
}

extension TimeZone {
    /// 只知道差几小时、没有名字的（`GMT+09:00`）给空的：服务端认不得，还会把整句退回来。
    var name: String? { identifier.wholeMatch(of: /[A-Za-z][\w+-]*(\/[\w+-]+)*/.asciiOnlyWordCharacters()) != nil && !identifier.hasPrefix("GMT+") && !identifier.hasPrefix("GMT-") ? identifier : nil }
}

/// 整个 App 一个：连接、讨论列表、正在看的那几段。
@MainActor @Observable public final class Shion {
    /// 讨论画在哪里。没在看的不订阅。
    public enum Place: String, CaseIterable, Sendable { case main, quick }

    public private(set) var link: LinkState = .unpaired()
    public private(set) var serverAddress: URL?
    /// 从新到旧。
    public private(set) var talks: [TalkHead] = []
    public private(set) var models: [Model] = []
    /// 菜单栏图标上那个数：等用户动手的有几件，服务端算好。
    public private(set) var pendingActionCount = 0
    /// 本机出了事，比如草稿写不进磁盘。
    public private(set) var trouble: Problem?

    @ObservationIgnored let tools: Tools
    @ObservationIgnored private let keys: any Keys
    @ObservationIgnored private let root: Shelf
    @ObservationIgnored let depot: Depot
    @ObservationIgnored private let reach: @Sendable (Access) -> any Server
    @ObservationIgnored private var shelf: Shelf
    @ObservationIgnored private var server: (any Server)?
    @ObservationIgnored private var connection: (any Connection)?
    @ObservationIgnored private var staying: Task<Void, Never>?
    @ObservationIgnored private var trying: Task<Result<any Connection, ServerError>, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var hurry = false
    @ObservationIgnored private var isLaunching = false
    /// 每次配对换一个号。上一次配对留下的请求、重试和讨论，回来得再晚也只认得旧号，碰不到现在的。
    @ObservationIgnored private(set) var pairing = 0
    @ObservationIgnored private var index = IndexFeed()
    @ObservationIgnored private var unreadable = 0
    @ObservationIgnored private var open: [String: Talk] = [:]
    @ObservationIgnored private var subscribed: [String: String] = [:]       // 讨论 → 现在的订阅号
    private var showing: [Place: Talk] = [:]
    @ObservationIgnored private var lastQuick: (id: String, at: Date)?
    @ObservationIgnored private var unsaved: [String: Task<Void, Never>] = [:]
    /// 放下了的。同一段重新打开过，旧的那个就不算数了。
    @ObservationIgnored private var rested: [String: () -> Talk?] = [:]
    /// 没配对时写下、带进了这台的：在哪里写的，那时的编号，现在的编号。原件还没删。
    @ObservationIgnored private var carried: [(place: Place, from: String, to: String)] = []
    @ObservationIgnored private var rewriting: Task<Void, Never>?
    @ObservationIgnored private var unsent = Set<String>()                   // 有草稿、或者有话没送到的讨论
    private(set) var choice = Choice()
    /// 从没选过时用哪个：服务端列在最前面、现在能用的。一个都用不了也给第一个，好说出为什么。
    var firstModel: String? { (models.first(where: \.available) ?? models.first)?.id }

    struct Choice: Codable, Equatable, Sendable { var model: String?, effort: String? }

    public init(keys: any Keys, shelf: Shelf, tools: Tools = Tools(), reach: @escaping @Sendable (Access) -> any Server) {
        self.keys = keys; root = shelf; self.shelf = shelf.at(Self.loose); depot = shelf.depot; self.tools = tools; self.reach = reach
    }

    // MARK: 配对和连接

    /// App 启动时叫一次。配过对就开始连，上次没送到的接着送。
    ///
    /// 换了一版 App，系统会问能不能读钥匙串，用户答完才读得到。窗口先出来，不跟着等，也说清楚在等什么。
    public func launch() {
        guard staying == nil, !isLaunching, case .unpaired = link else { return }
        let before = link, keys = keys, tools = tools, now = pairing
        isLaunching = true; link = .connecting
        let telling = Task { [weak self] in
            await tools.sleep(.seconds(1))
            // 别盖掉别的事；等的时候重新配过对了，也不用再说
            if !Task.isCancelled, let self, pairing == now, trouble == nil { trouble = Problem(.keychainAsking) }
        }
        Task { [weak self] in
            let found = await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: Result { try keys.load() }) } }
            telling.cancel()
            guard let self else { return }
            isLaunching = false
            guard pairing == now else { return }         // 等的时候重新配过对了，旧的不要
            if trouble == Problem(.keychainAsking) { trouble = nil }
            link = before; begin(with: found)
        }
    }

    /// 和 `launch()` 一样，只是当场读凭据。预览、测试用，断开以后重连也用。
    public func start() {
        guard staying == nil, !isLaunching else { return }
        begin(with: Result { try keys.load() })
    }

    private func begin(with found: Result<Access?, any Error>) {
        flush()                                         // 等的时候写的字先存好，用着的文件才不会被清掉
        tidyFiles(cap: 1 << 30)
        do {
            guard let access = try found.get() else { return }
            stop()                                      // 等的时候打开的讨论不归这台管，发不出去：都放下，写的字带过去
            begin(access)
        } catch { trouble = Problem(.keychain) }
    }

    public func pair(address: URL, code: String, deviceName: String, headers: [String: String] = [:]) async throws(ServerError) {
        let reply: PairResponse
        do { reply = try await reach(Access(address: address, token: "", headers: headers)).pair(code: code, deviceName: deviceName) } catch {
            // 还没连上过，谈不上“断了，正在重新连”。隧道开着、服务端没开，就是这样
            throw error == .unreachable(Problem(.connectionLost)) ? .unreachable(Problem(.serverNotFound)) : error
        }
        let access = Access(address: address, token: reply.deviceToken, headers: headers)
        remember(access)
        stop()
        tidyFiles(cap: 0)
        begin(access)
    }

    /// 这台 Mac 不再连了。草稿留在磁盘上，再配上同一台还在。
    public func unpair() { forget(nil) }

    /// 立刻再连一次：用户点了重试，或者换了网络、刚睡醒。正在连的那一次也不等了，它多半卡在旧网络上。
    public func reconnect() {
        // 说过“要更新”之后循环已经停了，得从头来
        if link == .needsUpdate { stop() }
        if staying == nil { start(); return }
        hurry = true
        open.values.forEach { $0.tryAgain() }
        connection?.close(); trying?.cancel(); resting?.cancel()
    }

    /// 退出 App 之前叫一次，把还没落盘的写完。
    public func flush() { for id in unsaved.keys { save(id) }; shelf.retry(); settle() }

    var connected: Bool { connection != nil && link == .online }

    private func begin(_ access: Access) {
        pairing += 1
        serverAddress = access.address; server = reach(access)
        shelf = root.at(Self.folder(for: access.address))
        choice = shelf.read("choice") ?? Choice()
        link = .connecting
        for id in shelf.names(in: "outbox") { _ = talk(id); unsent.insert(id) }
        for id in shelf.names(in: "notes") where shelf.read("notes/" + id, as: Talk.Note.self)?.draft.isEmpty == false { unsent.insert(id) }
        if let id = shelf.read("last", as: String.self) {
            show(id == shelf.read("new-main", as: String.self) ? newTalk(in: .main) : talk(id), in: .main)
        }
        _ = bringLoose(to: .quick)
        if let talk = bringLoose(to: .main) { show(talk, in: .main) }
        staying = Task { [weak self] in await self?.stay() }
    }

    /// 一直连着：断了歇一会儿再连，直到不要了。
    private func stay() async {
        var failures = 0
        while !Task.isCancelled, let server {
            var reason = Problem(.connectionLost)
            do throws(ServerError) {
                hurry = false
                let attempt = Task { () async -> Result<any Connection, ServerError> in
                    do throws(ServerError) { return .success(try await server.connect()) } catch { return .failure(error) }
                }
                trying = attempt
                let fresh = try await attempt.value.get()
                guard !Task.isCancelled else { fresh.close(); return }
                connection = fresh
                try await listen(to: fresh) { failures = 0 }
            } catch {
                // 取消了就是已经不归这个循环管了：换了服务端，或者凭据被撤了
                guard !Task.isCancelled else { return }
                if case .unpaired(let problem) = error { forget(problem); return }
                reason = error.problem
            }
            guard !Task.isCancelled else { return }
            // 1009：有一份整的超过了服务端一次能给的，多半是还没等到的那份
            if reason.params["close"] == "1009" { open.values.filter { subscribed[$0.id] != nil && $0.state.feed.waiting }.forEach { $0.narrow() } }
            drop(reason)
            if link == .needsUpdate { return }
            if hurry { continue }
            failures += 1
            let wait = failures
            resting = Task { [tools] in await tools.sleep(Backoff.delay(after: wait)) }
            await resting?.value
        }
    }

    private func listen(to connection: any Connection, healthy: () -> Void) async throws(ServerError) {
        subscribeIndex()
        let beat = Task { [tools] in
            while !Task.isCancelled {
                await tools.sleep(.seconds(20))
                guard !Task.isCancelled else { return }
                do { try await connection.ping() } catch { connection.close(); return }
            }
        }
        defer { beat.cancel(); connection.close() }
        while true {
            let message = try await connection.receive()
            guard !Task.isCancelled else { return }
            take(message)
            if link == .needsUpdate { return }
            if link == .online { healthy() }
        }
    }

    private func drop(_ reason: Problem) {
        connection = nil; subscribed = [:]
        if case .offline(let since, _) = link { link = .offline(since: since, problem: reason) }
        else if link != .needsUpdate { link = .offline(since: tools.now(), problem: reason) }
        open.values.forEach { $0.offline() }
    }

    /// 这次配对到此为止，什么都不再做。测试里也当成退出 App。
    func stop() {
        flush()
        pairing += 1
        staying?.cancel(); staying = nil; trying?.cancel(); resting?.cancel(); connection?.close(); connection = nil
        open.values.forEach { $0.close() }
        subscribed = [:]; open = [:]; rested = [:]; showing = [:]; unsent = []; lastQuick = nil; index = IndexFeed(); server = nil; unreadable = 0
        talks = []; models = []; pendingActionCount = 0; serverAddress = nil; choice = Choice()
        // 原件还没删的，从这里起又是用户正在写的那份，不能再删
        shelf = root.at(Self.loose); carried = []
    }

    private func remember(_ access: Access?) {
        do { try keys.save(access); if trouble == Problem(.keychain) || trouble == Problem(.keychainAsking) { trouble = nil } } catch { trouble = Problem(.keychain) }
    }

    private func forget(_ problem: Problem?) {
        remember(nil)
        stop()
        link = .unpaired(problem: problem)
        tidyFiles(cap: 0)
    }

    /// 发过的、取回来看过的文件留着看得快，一共不超过 cap 个字节。草稿和待发的里用着的，哪台服务端的都不算在内，也不删。
    private func tidyFiles(cap: Int) {
        guard shelf.isAllWritten else { return }        // 有没写成的，磁盘上看不全是谁在用
        var used = Set<String>()
        for shelf in root.places.map(root.at) {
            for id in shelf.names(in: "notes") { used.formUnion(shelf.read("notes/" + id, as: Talk.Note.self)?.draft.files.flatMap(\.kept) ?? []) }
            for id in shelf.names(in: "outbox") { used.formUnion(shelf.read("outbox/" + id, as: Waiting.self)?.outbox.flatMap { $0.files ?? [] }.flatMap(\.kept) ?? []) }
        }
        depot.tidy(keeping: used, cap: cap)
    }

    /// 手上就有的，马上给，画缩略图用。没有就是空的，用 `file(_:)` 去取。名字是内容的编号，没有后缀。
    public func local(_ file: Attached) -> URL? { depot.has(file.hash) ? depot.place(of: file.hash) : nil }

    /// 一份文件，有名字有后缀，拿去看、拿去打开都行，改了也不影响留着的那份。手上没有就从服务端取。
    public func file(_ file: Attached) async throws(ServerError) -> URL {
        guard let place = depot.place(of: file.hash) else { throw .refused(status: 0, Problem(.fileUnreadable, ["name": file.name])) }
        if !depot.has(file.hash) {
            guard let server else { throw .unreachable(Problem(.notPaired)) }
            let now = pairing
            try await server.fetch(file.hash, to: place)
            // 取的时候换了服务端、解除了配对：留着看的都清过了，这份也不留
            guard now == pairing else { try? FileManager.default.removeItem(at: place); throw .cancelled }
        }
        do { return try await depot.named(file) } catch { throw .unreachable(Problem(.disk)) }
    }

    /// 一份录音转出来的字。没转完的给到手的那些，`transcript` 说转到哪了；它变了再取一次。
    public func transcript(of file: Attached) async throws(ServerError) -> Transcript {
        guard let server else { throw .unreachable(Problem(.notPaired)) }
        return try await server.transcript(file.hash, source: file.voices)
    }

    /// 用户点了“转写”或“重新转写”。只补没有的，转好了的、正在转的不会再收一次费；之后的进度照旧从 `Attached.transcript` 看。
    /// 上次是 `transcription_uncertain` 的，点之前先提醒可能重复收费。
    @discardableResult public func transcribe(_ file: Attached) async throws(ServerError) -> TranscriptStatus {
        guard let server else { throw .unreachable(Problem(.notPaired)) }
        return try await server.transcribe(file.hash, TranscriptRequest(requestId: tools.newID(), source: file.voices))
    }

    /// 没配对时写的字放这里，不和哪台服务端的混在一起。服务端的文件夹名都以 http 开头，不会重。
    private static let loose = "unpaired"

    /// 没配对时写下的，带进这台的新讨论。那边的新讨论已经写着别的，就留在原处，下次没配对时还在。
    private func bringLoose(to place: Place) -> Talk? {
        let loose = root.at(Self.loose)
        guard let id = loose.read("new-" + place.rawValue, as: String.self),
              let note = loose.read("notes/" + id, as: Talk.Note.self), !note.draft.isEmpty else { return nil }
        let talk = newTalk(in: place)
        guard talk.draft.isEmpty else { return nil }
        talk.draft = note.draft
        carried.append((place, id, talk.id))
        save(talk.id)
        return talk
    }

    /// 每台服务端自己一个文件夹，没送到的话不会跑到另一台去。写法不同的同一个地址算一台；
    /// 路径分大小写，Mac 的磁盘却不分，所以小写字母、数字以外的都写成编码。
    static func folder(for address: URL) -> String {
        let scheme = address.scheme?.lowercased() ?? "", port = address.port ?? (scheme == "http" ? 80 : 443)
        var path = address.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        return [scheme, address.host()?.lowercased() ?? "", String(port), path].map { part in
            part.utf8.map { byte in
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"): String(UnicodeScalar(byte))
                default: "_" + String(byte, radix: 16)
                }
            }.joined()
        }.joined(separator: "+")
    }

    // MARK: 样例回放

    /// 拿协议里的样例一步步喂，不连服务端。预览、截图和界面测试都用它，和真的走同一条路。
    /// 什么都不给就是还没配对的样子。steps：只喂前几行。正在看的那段放在 `.main`。
    public static func replay(_ jsonl: String = "", steps: Int = .max, address: URL? = nil) throws -> Shion {
        struct Step: Decodable { var step: String, key: String?, op: String?, sessionId: String?, status: Int?, body: JSONValue?, frame: JSONValue? }
        let shion = Shion(keys: NoKeys(), shelf: Shelf(folder: nil)) { _ in NoServer() }
        let lines = jsonl.split(separator: "\n").prefix(steps)
        guard !lines.isEmpty else { return shion }
        var asks: [String: (Talk, String)] = [:], calledOff = Set<String>()
        shion.link = .connecting; shion.serverAddress = address
        for line in lines {
            let step = try Wire.decode(Step.self, from: Data(line.utf8))
            switch step.step {
            case "send":
                switch try Wire.decode(ClientFrame.self, from: Wire.encode(step.frame ?? .null)) {
                case .subscribeIndex(let ask): shion.index.watch(as: ask.sub)
                case .subscribeSession(let ask):
                    let talk = shion.talk(ask.sessionId)
                    shion.showing[.main] = talk; shion.subscribed = [talk.id: ask.sub]
                    talk.watching(as: ask.sub)
                case .unsubscribe, .unknown: break
                }
            case "receive":
                shion.take(try Wire.encode(step.frame ?? .null))
                if shion.link == .connecting { shion.link = .online }       // 有的样例只有一段讨论，没有目录
            case "request" where step.op == "ask":
                guard let session = step.sessionId, let body = step.body, let key = step.key else { continue }
                let bytes = try Wire.encode(body), ask = try Wire.decode(Ask.self, from: bytes), talk = shion.talk(session)
                asks[key] = (talk, ask.inputId)
                if !talk.lines.contains(where: { $0.id == ask.inputId }) {
                    talk.replay(Outgoing(id: ask.inputId, text: ask.text, files: ask.files?.map { Attached(hash: $0.id, name: $0.name, mediaType: $0.mediaType, size: 0, recording: $0.recording) }, body: bytes, at: .now, after: talk.lines.last?.id))
                }
            case "request" where step.op == "stop":
                let stop = try Wire.decode(Stop.self, from: Wire.encode(step.body ?? .null))
                if stop.target.type == .retry { calledOff.insert(stop.target.id) }
            case "request" where step.op == "retry":
                guard let session = step.sessionId, let body = step.body, let key = step.key else { continue }
                let bytes = try Wire.encode(body), retry = try Wire.decode(Retry.self, from: bytes), talk = shion.talk(session)
                if calledOff.contains(retry.requestId) { continue }       // 停先到了，这边早就放下了
                asks[key] = (talk, retry.requestId)
                talk.replay(Outgoing(id: retry.requestId, text: "", body: bytes, at: .now, after: nil, again: talk.state.again))
            case "reply":
                guard let key = step.key, let (talk, input) = asks.removeValue(forKey: key), let status = step.status else { continue }
                let body = try Wire.encode(step.body ?? .null)
                talk.replay(input, status < 400 ? .accepted(run: (try? Wire.decode(Accepted.self, from: body))?.runId) : .refused(try Wire.decode(Problem.self, from: body)))
            default: break
            }
        }
        return shion
    }
    private struct NoKeys: Keys { func load() throws -> Access? { nil }; func save(_ access: Access?) throws {} }
    private struct NoServer: Server {
        func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse { throw .unreachable(Problem(.serverNotFound)) }
        func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .unreachable(Problem(.serverNotFound)) }
        func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult { throw .unreachable(Problem(.serverNotFound)) }
        func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted { throw .unreachable(Problem(.serverNotFound)) }
        func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary { throw .unreachable(Problem(.serverNotFound)) }
        func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState { throw .unreachable(Problem(.serverNotFound)) }
        func fetch(_ file: String, to place: URL) async throws(ServerError) { throw .unreachable(Problem(.serverNotFound)) }
        func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript { throw .unreachable(Problem(.serverNotFound)) }
        func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus { throw .unreachable(Problem(.serverNotFound)) }
        func connect() async throws(ServerError) -> any Connection { throw .unreachable(Problem(.serverNotFound)) }
    }

    // MARK: 收到的

    private struct Label: Decodable { var sub: String? }

    private func take(_ data: Data) {
        guard let frame = try? Wire.decode(ServerFrame.self, from: data), let sub = frame.sub else {
            // 至少看得出是给谁的，就只重订那一个
            let sub = (try? Wire.decode(Label.self, from: data))?.sub
            if let talk = open.values.first(where: { subscribed[$0.id] == sub && sub != nil }) { talk.garbled(); return }
            unreadable += 1
            if unreadable >= 3 { link = .needsUpdate; return }
            subscribeIndex(); open.values.filter { subscribed[$0.id] != nil }.forEach { subscribe($0) }
            return
        }
        if case .gone(let gone) = frame, gone.reason == .revoked { forget(Problem(.revoked)); return }
        if index.owns(sub) { takeIndex(frame); return }
        // 旧号的也递过去：重订时旧的那一串还接着画，认不认由它自己判断
        for talk in open.values where subscribed[talk.id] != nil { talk.take(frame) }
    }

    private func takeIndex(_ frame: ServerFrame) {
        switch index.take(frame) {
        case .ignored: return
        case .rewatch: subscribeIndex()
        case .gone: talks = []
        case .applied, .snapshot:
            unreadable = 0
            guard let value = index.value else { return }
            if value.protocolVersion != 1 { link = .needsUpdate; return }
            listTalks()
            if models != value.models { models = value.models }
            if pendingActionCount != value.pendingActionCount { pendingActionCount = value.pendingActionCount }
            for session in value.sessions { open[session.sessionId]?.listed(on: session.activeBranchId) }
            if link != .online {
                link = .online
                for id in Set(showing.values.map(\.id)) { if let talk = open[id] { subscribe(talk) } }
                open.values.forEach { $0.online() }
            }
        }
    }

    /// 随手问过了半天收起来，还有话没发出去的除外。
    private func listTalks() {
        let heads = index.heads.map { head in
            var head = head; if unsent.contains(head.id) { head.folded = false }; return head
        }
        if talks != heads { talks = heads }
    }
    private func noteUnsent(_ talk: Talk) {
        let has = !talk.draft.isEmpty || !talk.state.outbox.isEmpty
        guard has != unsent.contains(talk.id) else { return }
        if has { unsent.insert(talk.id) } else { unsent.remove(talk.id) }
        listTalks()
    }

    // MARK: 订阅

    private func subscribeIndex() {
        let sub = tools.newID()
        index.watch(as: sub)
        say(.subscribeIndex(SubscribeIndex(sub: sub)))
    }

    /// 换个新号订一段讨论，带上手上最早那一行。没在看的不订；还没建成的也不订，不然会收到“没有”。
    /// 返回订了没有。
    @discardableResult func subscribe(_ talk: Talk, older: Int? = nil) -> Bool {
        guard isCurrent(talk), connected, watched(talk), !talk.state.isNew, !talk.isTooLarge else { return false }
        if let old = subscribed[talk.id] { say(.unsubscribe(Unsubscribe(sub: old))) }
        let sub = tools.newID()
        subscribed[talk.id] = sub
        talk.watching(as: sub)
        let from = talk.from
        say(.subscribeSession(SubscribeSession(sub: sub, sessionId: talk.id, from: from, older: from == nil ? nil : older)))
        let overdue = talk.state.overdue
        if !overdue.isEmpty { Task { [weak talk, tools] in await tools.sleep(.seconds(3)); talk?.checkOverdue(overdue) } }
        return true
    }

    private func say(_ frame: ClientFrame) {
        guard let connection, let data = try? Wire.encode(frame) else { return }
        Task { do { try await connection.send(data) } catch { connection.close() } }
    }

    // MARK: 发出去

    /// 这段讨论是不是现在这次配对的。换过服务端、重新配过，手里还拿着的旧讨论就不是了。
    func isCurrent(_ talk: Talk) -> Bool { talk.pairing == pairing }

    /// 把一句话带的文件传完。都到了就是空的。
    func carry(_ item: Outgoing, from talk: Talk) async -> TalkState.Reply? {
        guard let server, isCurrent(talk) else { return .lost }
        do {
            for file in item.files ?? [] {
                guard let place = depot.place(of: file.hash) else { return .refused(Problem(.fileUnreadable, ["name": file.name])) }
                try await Carrier(server: server, tools: tools).carry(place, as: file.hash, name: file.name) { [weak talk] count in await talk?.progressed(file.hash, to: count, for: item.id) ?? false }
                // 原件到了，再传给模型看的那份
                if let copy = file.readable, let place = depot.place(of: copy.id) {
                    try await Carrier(server: server, tools: tools).carry(place, as: copy.id, name: file.name) { [weak talk] _ in await talk?.progressed(file.hash, to: file.size, for: item.id) ?? false }
                }
                guard talk.progressed(file.hash, to: file.size, for: item.id) else { return .lost }
            }
            return nil
        }
        catch .refused(_, let problem) { return .refused(problem) }
        catch .unpaired(let problem) { lostPairing(problem, of: talk); return .lost }
        catch { return .lost }
    }

    func deliver(_ item: Outgoing, from talk: Talk) async -> TalkState.Reply {
        guard let server, isCurrent(talk) else { return .lost }
        do {
            let accepted = if item.again == nil { try await server.ask(item.body, session: talk.id) } else { try await server.retry(item.body, session: talk.id) }
            let overdue: Set = [item.id]
            Task { [weak talk, tools] in await tools.sleep(.seconds(3)); talk?.checkOverdue(overdue) }
            return .accepted(run: accepted.runId)
        }
        catch .refused(_, let problem) { return .refused(problem) }
        catch .unpaired(let problem) { lostPairing(problem, of: talk); return .lost }
        catch { return .lost }
    }

    /// 没有回音就是空的。true：服务端没收到过那一句，以后收到也不答。
    func deliver(_ stop: Stop, from talk: Talk) async -> Bool? {
        guard let server, isCurrent(talk) else { return nil }
        do { return try await server.stop(stop, session: talk.id).outcome == .cancelledBeforeStart }
        catch .refused { return false }
        catch .unpaired(let problem) { lostPairing(problem, of: talk); return nil }
        catch { return nil }
    }
    private func lostPairing(_ problem: Problem, of talk: Talk) { if isCurrent(talk) { forget(problem) } }

    /// 真送到了才返回 true。不答应也算：再说一遍也没用。
    func deliver(_ read: Read, from talk: Talk) async -> Bool {
        guard let server, isCurrent(talk) else { return false }
        do { _ = try await server.read(read, session: talk.id); return true }
        catch .refused { return true }
        catch .unpaired(let problem) { lostPairing(problem, of: talk); return false }
        catch { return false }
    }

    // MARK: 讨论

    public func talk(_ id: String) -> Talk {
        if let talk = open[id] { return talk }
        let note = shelf.read("notes/" + id, as: Talk.Note.self) ?? Talk.Note()
        let waiting = shelf.read("outbox/" + id, as: Waiting.self)
        // 目录里有的，以目录为准；没有的，看本机记没记着它是新起的
        let summary = index.value?.sessions.first { $0.sessionId == id }, listed = summary?.activeBranchId
        let isNew = listed == nil && (waiting?.isNew ?? (note.newBranch != nil))
        return make(TalkState(session: id, branch: listed ?? waiting?.branch ?? note.newBranch ?? "", isNew: isNew, isQuick: isNew && (waiting?.isQuick ?? (note.quick == true)), outbox: waiting?.outbox ?? [], stops: waiting?.stops ?? []), note, summary.map(TalkHead.init))
    }

    /// 新讨论。上次在这里写了一半、还没发的，接着用那一段。
    public func newTalk(in place: Place) -> Talk {
        if let id = shelf.read("new-" + place.rawValue, as: String.self) {
            let talk = talk(id)
            if talk.state.isNew, talk.lines.isEmpty { return talk }
            rest(talk)
        }
        let id = tools.newID()
        keep(id, as: "new-" + place.rawValue)
        return make(TalkState(session: id, branch: tools.newID(), isNew: true, isQuick: place == .quick), Talk.Note())
    }

    /// 呼出速问时停在哪一段：刚问完几分钟、还在答、或者写了一半的，还是刚才那段；不然是新的一段。
    public func quickTalk() -> Talk {
        if let lastQuick {
            let talk = talk(lastQuick.id), latest = max(lastQuick.at, talk.head?.updated ?? .distantPast)
            if !talk.removed, talk.stopTarget != nil || !talk.draft.isEmpty || tools.now().timeIntervalSince(latest) < 5 * 60 { return talk }
            rest(talk)
        }
        return newTalk(in: .quick)
    }

    /// 告诉这里正在看哪一段。没在任何地方看的，不再跟着更新。主窗看着的那段，重开 App 还在。
    public func show(_ given: Talk?, in place: Place) {
        // 放下过的又拿来看，要重新登记，不然收不到新的
        let given = given.flatMap { isCurrent($0) ? $0 : nil }
        let talk = given.map { open[$0.id] ?? $0 }, before = showing[place]
        if let talk { open[talk.id] = talk }
        guard before !== talk else { return }
        showing[place] = talk
        if place == .main { keep(talk?.id, as: "last") }
        if let talk, subscribed[talk.id] == nil { subscribe(talk) }
        if let before, !watched(before) { leave(before) }
    }
    public func shown(in place: Place) -> Talk? { showing[place] }
    private func watched(_ talk: Talk) -> Bool { showing.values.contains { $0 === talk } }

    private func leave(_ talk: Talk) {
        if let sub = subscribed.removeValue(forKey: talk.id) { say(.unsubscribe(Unsubscribe(sub: sub))) }
        rest(talk)
    }

    /// 没人在看、也没有没办完的事，就放下。
    func rest(_ talk: Talk) {
        guard isCurrent(talk), open[talk.id] === talk, !watched(talk), !talk.unwatched() else { return }
        save(talk.id); open[talk.id] = nil; rested[talk.id] = { [weak talk] in talk }
    }

    private func make(_ state: TalkState, _ note: Talk.Note, _ head: TalkHead? = nil) -> Talk {
        let talk = Talk(state: state, note: note, head: head, shion: self)
        open[state.session] = talk; rested[state.session] = nil
        return talk
    }

    /// 说了一句。第一句说完，它就不再是“新的”那一格了。
    func asked(_ talk: Talk) {
        guard isCurrent(talk) else { return }
        if showing[.quick] === talk { lastQuick = (talk.id, tools.now()) }
        for place in Place.allCases where shelf.read("new-" + place.rawValue, as: String.self) == talk.id {
            keep(String?.none, as: "new-" + place.rawValue)
        }
    }

    // MARK: 落盘

    struct Waiting: Codable, Equatable, Sendable { var branch: String, isNew: Bool, isQuick: Bool, outbox: [Outgoing], stops: [StopTarget] }

    func saveOutbox(of talk: Talk) {
        guard isCurrent(talk) else { return }
        let state = talk.state
        let empty = state.outbox.isEmpty && state.stops.isEmpty
        noteUnsent(talk)
        keep(empty ? nil : Waiting(branch: state.branch, isNew: state.isNew, isQuick: state.isQuick, outbox: state.outbox, stops: state.stops), as: "outbox/" + talk.id)
    }

    /// 打字时不必每个字都写，停一小会儿再写。
    func noteChanged(_ talk: Talk) {
        // 放下的时候存过了，又有字进来：换讨论、收起速问，听写总是晚一步才收尾。当场再存一次，不然下次打开少半句
        if isCurrent(talk), open[talk.id] == nil, rested[talk.id]?() === talk { open[talk.id] = talk; save(talk.id); return rest(talk) }
        guard isCurrent(talk), unsaved[talk.id] == nil else { return }
        let id = talk.id
        unsaved[id] = Task { [weak self, tools] in
            await tools.sleep(.milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.save(id)
        }
    }
    /// 这段讨论的草稿现在就写下去，不等那半秒。返回写成了没有。
    func wrote(_ talk: Talk) -> Bool {
        guard isCurrent(talk), open[talk.id] === talk else { return false }
        save(talk.id); return shelf.isWritten("notes/" + talk.id)
    }

    private func save(_ id: String) {
        unsaved.removeValue(forKey: id)?.cancel()
        guard let talk = open[id] else { return }
        noteUnsent(talk)
        keep(talk.note, as: "notes/" + id)
    }

    func chose(model: String, effort: String?) {
        let now = Choice(model: model, effort: effort)
        guard now != choice else { return }
        choice = now
        keep(now, as: "choice")
    }

    private func keep(_ value: (some Encodable)?, as name: String) {
        try? shelf.write(value, to: name)
        settle()
    }
    /// 没写成的，隔几秒和退出前再写；都写成了，提示才消失。
    private func settle() {
        // 带过来的在这边写成了，找得回来了，才删没配对时的原件
        carried.removeAll { place, from, to in
            guard ["notes/" + to, "outbox/" + to, "new-" + place.rawValue].allSatisfy(shelf.isWritten) else { return false }
            for name in ["notes/" + from, "new-" + place.rawValue] { try? root.at(Self.loose).write(String?.none, to: name) }
            return true
        }
        guard !shelf.isAllWritten else { if trouble == Problem(.disk) { trouble = nil }; return }
        trouble = Problem(.disk)
        guard rewriting == nil else { return }
        rewriting = Task { [weak self, tools] in
            await tools.sleep(.seconds(5))
            guard let self else { return }
            rewriting = nil; shelf.retry(); settle()
        }
    }
}

/// 讨论目录。和一段讨论守同样的规矩。
struct IndexFeed: Sendable {
    private(set) var value: Bootstrap?
    private var order = Order()

    /// 从新到旧；同一时刻的按编号排，免得位置跳来跳去。
    var heads: [TalkHead] { (value?.sessions ?? []).map(TalkHead.init).sorted { ($1.updated, $0.id) < ($0.updated, $1.id) } }

    mutating func watch(as sub: String) { order.watch(as: sub) }
    func owns(_ sub: String) -> Bool { order.owns(sub) }

    mutating func take(_ frame: ServerFrame) -> TalkFeed.Result {
        switch frame {
        case .snapshot(let snapshot):
            guard case .index(let new) = snapshot.value else { return .ignored }
            return apply(snapshot.sub, snapshot.n, snapshot: true, .snapshot(first: snapshot.n == 0)) { $0 = new }
        case .put(let put):
            guard case .summary(let summary) = put.item else { return .ignored }
            return apply(put.sub, put.n, .applied) { value in
                if let i = value?.sessions.firstIndex(where: { $0.sessionId == summary.sessionId }) { value?.sessions[i] = summary }
                else { value?.sessions.append(summary) }
            }
        case .gone: value = nil; return .gone
        case .append, .unknown: return .rewatch
        }
    }

    private mutating func apply(_ sub: String, _ n: Int, snapshot: Bool = false, _ result: TalkFeed.Result, change: (inout Bootstrap?) -> Void) -> TalkFeed.Result {
        switch order.step(sub: sub, n: n, snapshot: snapshot) {
        case .skip: return .ignored
        case .rewatch: return .rewatch
        case .apply: change(&value); return result
        }
    }
}

extension ServerFrame {
    var sub: String? {
        switch self {
        case .snapshot(let frame): frame.sub
        case .put(let frame): frame.sub
        case .append(let frame): frame.sub
        case .gone(let frame): frame.sub
        case .unknown: nil
        }
    }
}
