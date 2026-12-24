import Foundation
import ShionProtocol
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 真正走网络的服务端：命令走 HTTP，变化走 WebSocket。
public struct HTTPServer: Server {
    /// 怎么打开 WebSocket。平时用系统自带的，测试里换成别的。
    public typealias OpenSocket = @Sendable (URLRequest) async throws(ServerError) -> any Connection

    private let base: URL
    private let token: String?
    private let headers: [String: String]
    private let timeout: TimeInterval
    private let openSocket: OpenSocket?

    /// - Parameters:
    ///   - base: 服务端地址，后面可以带路径。
    ///   - token: 这台设备的凭据。还没配对就是 nil，那时只能配对。
    ///   - headers: 每次都另外带上的头，给服务端前面的代理用。
    ///   - timeout: 多少秒没有动静算超时。
    public init(base: URL, token: String? = nil, headers: [String: String] = [:], timeout: TimeInterval = 20, openSocket: OpenSocket? = nil) {
        self.base = base
        self.token = token
        self.headers = headers
        self.timeout = timeout
        self.openSocket = openSocket
    }

    public func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        try await post(PairRequest(code: code, deviceName: deviceName), to: "pair", signed: false)
    }

    public func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        try await post(body, to: "sessions/\(Self.escaped(session))/inputs")
    }

    public func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        try await post(stop, to: "sessions/\(Self.escaped(session))/stop")
    }

    public func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        try await post(body, to: "sessions/\(Self.escaped(session))/retry")
    }

    public func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary {
        try await post(read, to: "sessions/\(Self.escaped(session))/read")
    }

    public func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        var request = try request(to: "files/\(Self.escaped(file))?from=\(from)&size=\(size)")
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.files.upload(for: request, from: part) } catch { throw .unreachable(because: error) }
        return try Self.answer(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    public func fetch(_ file: String, to place: URL) async throws(ServerError) {
        let request = try request(to: "files/\(Self.escaped(file))")
        let got: URL, response: URLResponse
        do { (got, response) = try await Self.files.download(for: request) } catch { throw .unreachable(because: error) }
        defer { try? FileManager.default.removeItem(at: got) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let said = try? FileHandle(forReadingFrom: got).read(upToCount: 64 << 10)
            _ = try Self.answer(status: status, body: said ?? Data()) as UploadState
            throw .notShion(status)
        }
        // 编号就是内容的 SHA-256：代理拿登录页来顶替的、半路坏了的，都过不了
        guard await Digest.matches(got, file) else { throw .notShion(status) }
        do { try Depot.put(at: place) { try FileManager.default.moveItem(at: got, to: $0) } } catch { throw .unreachable(Problem(.disk)) }
    }

    public func transcript(_ file: String, source: String?) async throws(ServerError) -> Transcript {
        try await load(try request(to: "files/\(Self.escaped(file))/transcript" + (source.map { "?source=" + Self.escaped($0) } ?? "")))
    }

    public func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus {
        try await post(request, to: "files/\(Self.escaped(file))/transcript")
    }

    public func connect() async throws(ServerError) -> any Connection {
        let request = try request(to: "ws", socket: true)
        guard let openSocket else { return try await WebSocketConnection.open(request) }
        return try await openSocket(request)
    }

    // MARK: - 发请求

    private func post<Answer: Decodable>(_ value: some Encodable, to path: String, signed: Bool = true) async throws(ServerError) -> Answer {
        guard let body = try? Wire.encode(value) else { throw .unreachable(Problem(.notShion)) }
        return try await post(body, to: path, signed: signed)
    }

    private func post<Answer: Decodable>(_ body: Data, to path: String, signed: Bool = true) async throws(ServerError) -> Answer {
        var request = try request(to: path, signed: signed)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await load(request)
    }

    private func load<Answer: Decodable>(_ request: URLRequest) async throws(ServerError) -> Answer {
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(for: request) } catch { throw .unreachable(because: error) }
        return try Self.answer(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    private func request(to path: String, socket: Bool = false, signed: Bool = true) throws(ServerError) -> URLRequest {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: true), parts.host?.isEmpty == false,
              let scheme = parts.scheme?.lowercased(), let socketScheme = ["http": "ws", "https": "wss"][scheme]
        else { throw .unreachable(Problem(.addressInvalid)) }
        parts.scheme = socket ? socketScheme : scheme
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        let pieces = path.split(separator: "?", maxSplits: 1)
        parts.percentEncodedPath += "/api/v1/" + pieces[0]
        parts.percentEncodedQuery = pieces.count > 1 ? String(pieces[1]) : nil
        parts.fragment = nil
        guard let url = parts.url else { throw .unreachable(Problem(.addressInvalid)) }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout       // 写在上一行的括号里，Linux 上不起作用
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if signed {
            guard let token else { throw .unpaired(Problem(.unpaired)) }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// 编号进路径之前先转义，里面有斜杠、问号也不会改掉地址。
    private static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }

    private static let session = opened(giveUpAfter: 60)            // 一点一点拖着不给完的，一分钟也算超时
    private static let files = opened(giveUpAfter: 60 * 60)         // 文件大，慢慢传是正常的；没有动静照样按请求的时限算
    private static func opened(giveUpAfter seconds: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.bare
        configuration.timeoutIntervalForResource = seconds
        return URLSession(configuration: configuration, delegate: StayPut(), delegateQueue: nil)
    }

    // MARK: - 看回应

    /// 正文只有解得开才算数。代理自己回的 401、404 不是 Shion 说的，不能当真：当成没配对会把凭据丢掉。
    /// 401 还要写明是配对失效，别的原因也留着凭据。
    private static func answer<Answer: Decodable>(status: Int, body: Data) throws(ServerError) -> Answer {
        if 200..<300 ~= status, let answer = try? Wire.decode(Answer.self, from: body) { return answer }
        let problem = try? Wire.decode(Problem.self, from: body)
        switch (status, problem) {
        case (408, _), (425, _), (429, _): throw .unreachable(Problem(.serverFault, ["status": "\(status)"]))
        case (401, let problem?) where ["unpaired", "revoked"].contains(problem.code): throw .unpaired(problem)
        case (400..<500, let problem?) where status != 401: throw .refused(status: status, problem)
        case (507, let problem?): throw .refused(status: status, problem)       // 服务器硬盘满了，再试也没用，要人去腾地方
        default: throw .notShion(status)
        }
    }
}

/// 打印出来不带凭据和额外的头。
extension HTTPServer: CustomStringConvertible {
    public var description: String { "HTTPServer(\(base.host() ?? ""))" }
}

/// 从不跟着跳转走：会跳转的多半是代理的登录页，凭据不能带过去。
private final class StayPut: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
