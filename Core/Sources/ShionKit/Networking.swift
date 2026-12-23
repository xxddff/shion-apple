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
        case 500...: .serverFault
        default: .notShion
        }
        return .unreachable(Problem(reason, ["status": "\(status)"]))
    }

    /// WebSocket 握手没成。URLSession 不给握手回应的正文，只能看状态码和是不是网页：代理拦下时回的是网页。
    static func handshake(_ status: Int, isPage: Bool) -> ServerError {
        status == 401 && !isPage ? .unpaired(Problem(.unpaired)) : .notShion(status)
    }

    static func unreachable(because error: (any Error)?) -> ServerError {
        guard let error else { return .unreachable(Problem(.connectionLost)) }
        let problem = switch (error as? URLError)?.code {
        case .cancelled, .networkConnectionLost: Problem(.connectionLost)
        case .timedOut: Problem(.timedOut)
        case .notConnectedToInternet: Problem(.networkOffline)
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: Problem(.serverNotFound)
        case .appTransportSecurityRequiresSecureConnection: Problem(.httpsRequired)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid: Problem(.certificateUntrusted)
        default: Problem(.connectionLost, ["error": "\((error as NSError).domain) \((error as NSError).code)"])
        }
        return .unreachable(problem)
    }
}
