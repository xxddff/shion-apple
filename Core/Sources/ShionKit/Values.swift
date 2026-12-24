import Foundation
import ShionProtocol

/// 哪里不对。界面按 `code` 翻成三种语言，`params` 填进句子里；不认识的 `code` 给一句通用的。
public typealias Problem = ShionProtocol.Problem
public typealias Model = ShionProtocol.Model
/// 一处出处：依据哪一份、哪一处的哪句原文。`found` 是假的，就是原文里没找到这句，照样画，写明没对上。
public typealias Cite = ShionProtocol.Cite
/// Shion 自己录的一段是怎么录的：几点开始的，录了哪几路，中途合过几次盖子。
public typealias RecordingInfo = ShionProtocol.RecordingInfo
public typealias RecordingSource = ShionProtocol.RecordingSource
public typealias RecordingSleep = ShionProtocol.RecordingSleep
/// 一份录音转出来的字，一段一段，按时间排。两路同时说话的，段落会交叠。时间都是文件里的第几毫秒，拿去放就行。
public typealias Transcript = ShionProtocol.Transcript
public typealias TranscriptSegment = ShionProtocol.TranscriptSegment
/// 转写到哪一步。`failed` 才有 `problem`。
public typealias TranscriptStatus = ShionProtocol.TranscriptStatus
public typealias TranscriptState = ShionProtocol.TranscriptState
/// 本机存 JSON 也用协议那一套：时间留到毫秒，读的时候整秒的也认。
public typealias Wire = ShionProtocol.Wire
/// 她打开过的一个网页，和是几时读到的。
public typealias OpenedPage = ShionProtocol.OpenedPage

/// 一句提问或一段回答走到哪一步。
public enum Phase: Equatable, Sendable {
    /// 只有本机才有：说了，还没确定送到。
    case sending
    case queued, running, done, stopped, failed
    /// 服务端更新之后才有的状态，这一版不认识。照样显示内容，不下结论。
    case unknown
}

/// 用户说的一句话。
public struct Asked: Identifiable, Equatable, Sendable {
    public let id: String
    /// 有文件的时候，字可以是空的。
    public var text: String, files: [Attached] = [], phase: Phase, at: Date
    /// 没发成，或者没答成的原因。界面按 `code` 翻成三种语言。
    public var problem: Problem?
    /// 服务端没收，只在这台 Mac 上：可以再发一次，也可以放回输入框。
    public var unsent = false
}

/// 一句话里带的一份文件。
public struct Attached: Codable, Equatable, Sendable, Identifiable {
    /// 内容的 SHA-256，服务端按它认。内容一样、名字不同的，可以一起带。
    public let hash: String
    public var id: String { hash + "/" + name }
    public var name: String, mediaType: String, size: Int
    /// 存下了，但这一次她没读到里面写了什么。
    public var unread = false
    /// 录音只读进去前面一部分的，读到第几毫秒。
    public var readUntilMs: Int?
    /// 录音有多长。量出来之前空着。
    public var durationMs: Int?
    /// Shion 自己录的才有。
    public var recording: RecordingInfo?
    /// 空着的不用转，或者服务端没开转写。
    public var transcript: TranscriptStatus?
    /// 模型读不了原件时另转的一份，只给模型看，比如 HEIC 转的 JPEG。看的、打开的、存下来的都是原件。
    var readable: ReadableImage?
    /// 本机要留着的几份。
    var kept: [String] { [hash] + (readable.map { [$0.id] } ?? []) }
    /// 转写要的是哪几路。同一个文件也可能当普通音频拖进来过，那份不分左右。
    var voices: TranscriptSource { switch recording?.sources { case nil: .mixed; case [.microphone]: .microphone; case [.computer]: .computer; default: .both } }
}

extension Attached {
    /// 一条出处指着的原件，拿给 `Shion.file(_:)` 就取得回来。带着它的那句提问没翻出来也不要紧。
    public init(_ cite: Cite) {
        if cite.url != nil { self.init(page: cite.fileId, cite.name) } else { self.init(hash: cite.fileId, name: cite.name, mediaType: Depot.mediaType(of: cite.name), size: 0) }
    }
    /// 她打开过的网页，当时读到的那一版。
    public init(_ page: OpenedPage) { self.init(page: page.fileId, page.name) }
    /// 存的是文字。标题里常带点，不加后缀会被当成别的文件打开。
    private init(page id: String, _ title: String) { self.init(hash: id, name: title + ".txt", mediaType: "text/plain", size: 0) }
}

extension RecordingInfo {
    /// 文件里的第几毫秒，是那天的几点几分。合着盖子的那一阵没录进去，要加上。
    public func clock(at ms: Int) -> Date {
        startedAt.addingTimeInterval((sleeps ?? []).filter { $0.atMs <= ms }.reduce(Double(ms)) { $0 + Double($1.ms) } / 1000)
    }
}

/// 她的一段回答。中途插话之后，后半段是新的一行。
public struct Answered: Identifiable, Equatable, Sendable {
    public let id: String
    public var questions: [String]
    public var model: String, blocks: [Block], phase: Phase, at: Date
    public var problem: Problem?
}

public struct Block: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(String)
        /// 查了一次。界面按语言写“正在查……”“查了……”，不停在那里一动不动。
        case search(Search)
        /// 这一版还不认识的东西：只显示它自带的那句话，不给按钮。
        case unknown(type: String, fallback: String)
    }
    public let id: String
    public var kind: Kind
    /// 这段文字里的出处。正文里写作 `[^a]`，a 就是它的 `mark`；没列在这里的 `[^…]` 是普通的字。
    public var cites: [Cite] = []
}

/// 一条出处，和正文里指着它的那几个小标。
public struct Source: Equatable, Sendable {
    public var marks: [String]
    public let cite: Cite
}

extension Answered {
    public func sources(shown: (Block) -> [String]) -> [Source] { blocks.sources(shown: shown) }
}
extension [Block] {
    /// 整条回答的出处，按读到的次序，第几条就是第几号。同一处再引一次还是那一条，中间查过资料也不重新排。
    ///
    /// shown 说一段文字里画出了哪几个小标，依次给出来，用 `Prose.marks`。只写在代码、公式里没画出来的，排在最后，不占前面的号。
    public func sources(shown: (Block) -> [String]) -> [Source] {
        let cites = flatMap(\.cites), marks = filter { !$0.cites.isEmpty }.flatMap(shown)
        return (marks.compactMap { mark in cites.first { $0.mark == mark } } + cites).reduce(into: []) { sources, cite in
            guard let i = sources.firstIndex(where: { $0.cite.isSamePlace(as: cite) }) else { return sources.append(Source(marks: [cite.mark], cite: cite)) }
            if !sources[i].marks.contains(cite.mark) { sources[i].marks.append(cite.mark) }
        }
    }
}

private extension Cite {
    func isSamePlace(as other: Cite) -> Bool { var other = other; other.mark = mark; return self == other }
}

/// 用什么查了什么，或者打开了哪个网页。查到了不等于打开看过，`opened` 有了才算读过。
public struct Search: Equatable, Sendable {
    /// `stopped`：停的时候还没查完。`failed` 之后她照样可能接着答。
    public enum State: Equatable, Sendable { case running, done, failed, stopped, unknown }
    public var query: String, tool: String, state: State
    /// 有的，是打开这个网页，不是搜索。
    public var url: URL?
    /// 读到的那一版，她没引用也看得到。交给 `Attached(_:)` 再用 `Shion.file(_:)` 打开，网页后来改了、没了也还在。
    public var opened: OpenedPage?
    /// 为什么没查成。
    public var problem: Problem?
}

extension Cite {
    /// 出处在哪个网页上。原件是当时读到的那一版，这里是现在的网页，两个分开给。
    public var link: URL? { url.flatMap(URL.init(web:)) }
}
extension URL {
    /// 只认 http 和 https，别的写法点下去会打开别的程序；里面夹着用户名密码的也不要。
    init?(web text: String) {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false, url.user() == nil, url.password() == nil else { return nil }
        self = url
    }
}

/// 讨论列表里的一行。
public struct TalkHead: Identifiable, Equatable, Sendable {
    /// 谁起的：用户按 ⌘N、随手问，或者她自己。
    public enum Origin: Equatable, Sendable { case user, quick, shion, unknown }
    public let id: String
    public var title: String?
    public var origin: Origin, unread: Bool, needsAction: Bool, busy: Bool
    /// 随手问的过了半天收进“更早”，照样搜得到。这台 Mac 上还有没发出去的话的不收。
    public var folded: Bool
    public var model: String, updated: Date
}

/// 还没发出去的一句话，和它要用的选择。
public struct Draft: Codable, Equatable, Sendable {
    public var text = ""
    /// 用 `Talk.attach` 加，拷好了才在这里；不要的直接从这里拿掉。
    public var files: [Attached] = []
    /// 空着就沿用这段讨论的；新讨论沿用上次选的。`effort` 是空字串，就是选了默认，界面用 `Talk.effort` 来设。
    public var model: String?, effort: String?
    public var withoutMemory = false
    public init() {}
    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) && files.isEmpty }
}
extension Draft {
    /// 旧文件里没有的字段照样读得出来，更新以后草稿不会丢。
    public init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        text = try all.decode(String.self, forKey: .text); files = try all.decodeIfPresent([Attached].self, forKey: .files) ?? []
        model = try all.decodeIfPresent(String.self, forKey: .model); effort = try all.decodeIfPresent(String.self, forKey: .effort)
        withoutMemory = try all.decodeIfPresent(Bool.self, forKey: .withoutMemory) ?? false
    }
}

/// 这台 Mac 自己起的原因，`rawValue` 就是 `Problem.code`。服务端起的另有一套，写在协议里。
public enum LocalProblem: String, CaseIterable, Sendable {
    // 连不上
    case addressInvalid = "address_invalid"             // 地址不是 http:// 或 https:// 开头的
    case networkOffline = "network_offline"             // 这台 Mac 没联网
    case serverNotFound = "server_not_found"            // 地址不对，或者服务端没开着
    case timedOut = "timed_out"
    case signInRequired = "sign_in_required"            // 被转去了别处，多半是服务端前面的代理要先登录
    case httpsRequired = "https_required"               // 系统不让走不加密的 http
    case notEncrypted = "not_encrypted"                 // 按 https 连，对方却不会，多半是没设 https
    case certificateUntrusted = "certificate_untrusted" // https 的证书过不了
    case serverFault = "server_fault"                   // 服务端出错了，或者太忙，`status` 是状态码
    case notShion = "not_shion"                         // 有回应，但看不懂，对方可能不是 Shion
    case connectionLost = "connection_lost"             // 连上过，断了
    // 凭据
    case unpaired, revoked
    case notPaired = "not_paired"                     // 还没配对就想发
    // 本机
    case keychain, disk
    case keychainAsking = "keychain_asking"           // 系统正在问能不能读钥匙串，等用户答
    case fileUnreadable = "file_unreadable"           // 要传的文件读不了，或者没了
    // 讨论
    case unreadable                                     // 服务端给的东西这一版读不懂
    case windowTooLarge = "window_too_large"            // 最近一页就超过了服务端一次能给的
    case talkRemoved = "talk_removed"
    case modelMissing = "model_missing"                 // 还没连上过，不知道有哪些模型
    case noModels = "no_models"                         // 服务端一个模型也没配
    case modelUnknown = "model_unknown"                 // 目录里没有这个模型，`modelId` 是它
    case modelUnavailable = "model_unavailable"
}
extension Problem {
    public init(_ local: LocalProblem, _ params: [String: String] = [:]) { self.init(code: local.rawValue, params: params) }
}

/// 和服务端的连接。
public enum LinkState: Equatable, Sendable {
    /// 没配对，或者凭据失效了，带着原因。
    case unpaired(problem: Problem? = nil)
    case connecting, online
    /// 从什么时候断的，最近一次为什么没连上。一直在自己重试；睡醒、换网络时会断一下马上接上，
    /// 所以头两秒别急着告诉用户。
    case offline(since: Date, problem: Problem)
    /// 服务端说的话这一版听不懂了。
    case needsUpdate
}

// MARK: 从协议换成界面用的样子

extension Asked {
    init(_ input: Input) {
        // `unread` 空着是还没定读不读得到，先不说没读到
        let files = input.files?.map { Attached(hash: $0.id, name: $0.name, mediaType: $0.mediaType, size: $0.size, unread: $0.unread ?? false, readUntilMs: $0.readUntilMs,
                                                durationMs: $0.durationMs, recording: $0.recording, transcript: $0.transcript) }
        self.init(id: input.inputId, text: input.text, files: files ?? [], phase: Phase(input.phase), at: input.at, problem: input.problem)
    }
}
extension Answered {
    init(_ answer: Answer) {
        self.init(id: answer.answerId, questions: answer.inputIds, model: answer.modelId, blocks: answer.blocks.map(Block.init),
                  phase: Phase(answer.phase), at: answer.at, problem: answer.problem)
    }
}
extension Block {
    init(_ block: ShionProtocol.Block) {
        switch block {
        case .text(let text): self.init(id: text.id, kind: .text(text.text), cites: text.cites ?? [])
        case .search(let search): self.init(id: search.id, kind: .search(Search(search.data)))
        case .unknown(let other): self.init(id: other.id, kind: .unknown(type: other.type, fallback: other.fallbackText))
        }
    }
}
extension Search {
    init(_ data: SearchData) {
        let state: State = switch data.state { case .running: .running; case .done: .done; case .failed: .failed; case .stopped: .stopped; case .unknown: .unknown }
        self.init(query: data.query, tool: data.tool, state: state, url: data.url.flatMap(URL.init(web:)), opened: data.opened, problem: data.problem)
    }
}
extension Phase {
    init(_ phase: InputPhase) {
        self = switch phase { case .queued: .queued; case .running: .running; case .unknown: .unknown; case .done: .done; case .stopped: .stopped; case .failed: .failed }
    }
    init(_ phase: AnswerPhase) {
        self = switch phase { case .running: .running; case .unknown: .unknown; case .done: .done; case .stopped: .stopped; case .failed: .failed }
    }
    var active: Bool { self == .queued || self == .running }
}
extension TalkHead {
    init(_ summary: SessionSummary) {
        let origin: Origin = switch summary.origin { case .user: .user; case .quick: .quick; case .shion: .shion; case .unknown: .unknown }
        self.init(id: summary.sessionId, title: summary.title, origin: origin, unread: summary.unread, needsAction: summary.needsAction,
                  busy: summary.state == .running, folded: summary.folded ?? false, model: summary.modelId, updated: summary.updatedAt)
    }
}
