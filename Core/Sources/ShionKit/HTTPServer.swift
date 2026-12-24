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

    public func connect() async throws(ServerError) -> any Connection {
        let request = try request(to: "ws", socket: true)
        do {
            guard let openSocket else { return try await WebSocketConnection.open(request) }
            return try await openSocket(request)
        } catch .unpaired {
            throw try await confirmed()
        }
    }

    /// 握手回了 401，但 WebSocket 看不到正文，不知道是 Shion 说的，还是前面的代理说的；当成配对失效会把凭据丢掉。
    /// 所以再发一个空的提问：服务端先认人，后看内容，认得就嫌它不对（400），不认得就回一份写明原因的 401。
    private func confirmed() async throws(ServerError) -> ServerError {
        do {
            let _: Accepted = try await post(Data("{}".utf8), to: "sessions/pairing-check/inputs")
        } catch .refused { return .notShion(401) }
        catch { return error }
        return .notShion(401)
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
        parts.percentEncodedPath += "/api/v1/" + path
        parts.query = nil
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

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.bare
        configuration.timeoutIntervalForResource = 60       // 一点一点拖着不给完的，一分钟也算超时
        return URLSession(configuration: configuration, delegate: StayPut(), delegateQueue: nil)
    }()

    // MARK: - 看回应

    /// 正文只有解得开才算数。代理自己回的 401、404 不是 Shion 说的，不能当真：当成没配对会把凭据丢掉。
    private static func answer<Answer: Decodable>(status: Int, body: Data) throws(ServerError) -> Answer {
        if 200..<300 ~= status, let answer = try? Wire.decode(Answer.self, from: body) { return answer }
        let problem = try? Wire.decode(Problem.self, from: body)
        switch (status, problem) {
        case (408, _), (425, _), (429, _): throw .unreachable(Problem(.serverFault, ["status": "\(status)"]))
        case (401, let problem?): throw .unpaired(problem)
        case (400..<500, let problem?): throw .refused(status: status, problem)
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
