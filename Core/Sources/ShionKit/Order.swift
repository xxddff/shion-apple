/// 一个订阅的规矩：只认现在这个号，序号一个接一个。讨论和目录共用。
///
/// 重订之后，旧的那一串接着算数，等新号的快照到了才换过去，这样字不会停一下再跳。
/// 换过去以后，旧号的一律不认，不管它从哪条连接迟到。
struct Order: Sendable {
    enum Step: Equatable { case apply, skip, rewatch }

    private var sub = "", last = -1
    private var wanted = "", isLost = false

    var waiting: Bool { wanted != sub }

    mutating func watch(as name: String) { wanted = name }
    /// 现在这一串对不上了，在新号的快照到之前都不认。
    mutating func lose() { isLost = true }

    mutating func step(sub name: String, n: Int, snapshot: Bool) -> Step {
        if waiting {
            if name == wanted {
                guard n == 0, snapshot else { return .rewatch }
                sub = wanted; last = 0; isLost = false
                return .apply
            }
            // 已经在重订了，旧的那一串就算断了，也不用再订一次
            guard !isLost, name == sub, n == last + 1 else { return .skip }
            last = n
            return .apply
        }
        guard !isLost, name == sub, n > last else { return .skip }
        guard n == last + 1 else { return .rewatch }
        last = n
        return .apply
    }

    /// 这个号是不是正在用、或者正在等的。`gone` 不看序号，只看这个。
    func owns(_ name: String) -> Bool { name == sub || name == wanted }
}
