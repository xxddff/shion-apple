import Foundation
import ShionProtocol
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// HTTP 和 WebSocket 共用的：会话怎么设，出了错怎么说。

extension URLSessionConfiguration {
    /// 不存 cookie、缓存和密码。每次带什么，只看 HTTPServer 写了什么。
    static var bare: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return configuration
    }
}

/// 原因里只写状态码和错误编号。系统给的错误说明里有网址，不能直接抄过来。
extension ServerError {
    static let cancelled = ServerError.unreachable(Problem(.connectionLost))
    static let timedOut = ServerError.unreachable(Problem(.timedOut))

    /// 回应不是 Shion 给的，只能看状态码猜。
    static func notShion(_ status: Int) -> ServerError {
        let reason: LocalProblem = switch status {
        case 300..<400, 401, 403: .signInRequired       // 前面有代理，要先登录
        case 501, 505: .notShion                        // 别的网页服务，不认得这样的请求
        case 500...: .serverFault
        default: .notShion
        }
        return .unreachable(Problem(reason, ["status": "\(status)"]))
    }

    /// WebSocket 握手没成。URLSession 不给正文，看不出 401 是 Shion 说的还是前面的代理说的，当成配对失效会把凭据丢掉。
    /// 所以只认协议里定下的这一整句：代理的登录区域也可能就叫 Shion，光看名字不行。认不出的都留着配对。
    /// - Parameter challenge: `WWW-Authenticate` 的值。几家的要求可以写在一个头里。
    static func handshake(_ status: Int, challenge: String?) -> ServerError {
        status == 401 && challenge?.contains(#"Bearer realm="shion", error="invalid_token""#) == true ? .unpaired(Problem(.unpaired)) : .notShion(status)
    }

    static func unreachable(because error: (any Error)?) -> ServerError {
        guard let error else { return .unreachable(Problem(.connectionLost)) }
        let problem = switch (error as? URLError)?.code {
        case .cancelled, .networkConnectionLost: Problem(.connectionLost)
        case .timedOut: Problem(.timedOut)
        case .notConnectedToInternet: Problem(.networkOffline)
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: Problem(.serverNotFound)
        case .appTransportSecurityRequiresSecureConnection: Problem(.httpsRequired)
        case .secureConnectionFailed: Problem(.notEncrypted)
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid: Problem(.certificateUntrusted)
        default: Problem(.connectionLost, ["error": "\((error as NSError).domain) \((error as NSError).code)"])
        }
        return .unreachable(problem)
    }
}
