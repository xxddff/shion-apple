import Foundation
import ShionProtocol

/// 一台 Shion 服务端。App 里真的走网络，测试里换成假的。
public protocol Server: Sendable {
    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse
    /// 发的是第一次编好的原样字节：重发时一字不差，服务端才认得出是同一条。
    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted
    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult
    /// 最后那句没答成，再答一次。和发问一样，重发时一字不差。
    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted
    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary
    /// 把一段送到 `from` 那里，回那边已经有多少。空的一段就是问一句。
    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState
    /// 取一份回来，放到 `place`。
    func fetch(_ file: String, to place: URL) async throws(ServerError)
    /// 一份录音转出来的字。source：只要哪一路，`mixed` 是不分左右的。
    func transcript(_ file: String, source: String?) async throws(ServerError) -> Transcript
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus
    func connect() async throws(ServerError) -> any Connection
}

/// 一条长连接。收发都是一整条 JSON，不会给半条。
public protocol Connection: Sendable {
    func send(_ message: Data) async throws(ServerError)
    /// 断了就抛错，不会一直等下去。
    func receive() async throws(ServerError) -> Data
    /// 对方没有及时回应就抛错。
    func ping() async throws(ServerError)
    func close()
}

public enum ServerError: Error, Equatable, Sendable {
    /// 服务端看懂了、没答应。原样重发也不会成。
    case refused(status: Int, Problem)
    /// 这台设备的凭据失效了，要重新配对。
    case unpaired(Problem)
    /// 没连上、断了、超时，或者对方不是 Shion。可以再试。
    case unreachable(Problem)

    /// 给用户看的原因，界面按 `code` 翻译。
    public var problem: Problem {
        switch self { case .refused(_, let problem), .unpaired(let problem), .unreachable(let problem): problem }
    }
}
