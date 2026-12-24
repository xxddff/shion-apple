import Foundation
import Synchronization

/// 等一个结果，只认先到的那个：办成了、超时、取消、断线，后到的都不算。
/// 系统的回调有时来两次，有时一次也不来，在这里收口，就不会恢复两次，也不会没人恢复。
final class Once<Value: Sendable>: Sendable {
    private struct State {
        var result: Result<Value, ServerError>?
        var waiting: CheckedContinuation<Result<Value, ServerError>, Never>?
    }
    private let state = Mutex(State())

    /// 返回自己是不是先到的那个。
    @discardableResult
    func finish(_ result: Result<Value, ServerError>) -> Bool {
        var waiting: CheckedContinuation<Result<Value, ServerError>, Never>?
        let isFirst = state.withLock { state in
            guard state.result == nil else { return false }
            state.result = result
            swap(&waiting, &state.waiting)
            return true
        }
        waiting?.resume(returning: result)
        return isFirst
    }

    /// 同时只能有一处在等。
    func value() async throws(ServerError) -> Value {
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                let result = state.withLock { state in
                    if state.result == nil { state.waiting = waiting }
                    return state.result
                }
                if let result { waiting.resume(returning: result) }
            }
        } onCancel: {
            finish(.failure(.cancelled))
        }
        return try result.get()
    }
}

/// 一条连接的账：断没断、谁在等、收到了什么。真正收发的在外面，正式的连接和测试用的共用这一份。
final class Mailbox: Sendable {
    private struct State {
        var ended: ServerError?
        var unread: [Data] = []
        var readers: [Once<Data>] = []
        var waits: [ObjectIdentifier: @Sendable (ServerError) -> Void] = [:]
    }
    private let state = Mutex(State())

    /// 收到一整条。有人在等就交给他，没人等就留给下一次 receive。
    func arrive(_ message: Data) {
        while true {
            let reader = state.withLock { state -> Once<Data>? in
                guard state.ended == nil else { return nil }
                guard !state.readers.isEmpty else { state.unread.append(message); return nil }
                return state.readers.removeFirst()
            }
            guard let reader else { return }
            if reader.finish(.success(message)) { return }
            // 他正好在这时取消了。消息不能丢，再找下一个
        }
    }

    func receive() async throws(ServerError) -> Data {
        let reader = Once<Data>()
        state.withLock { state in
            if !state.unread.isEmpty { reader.finish(.success(state.unread.removeFirst())) }
            else if let ended = state.ended { reader.finish(.failure(ended)) }
            else { state.readers.append(reader) }
        }
        defer { state.withLock { $0.readers.removeAll { $0 === reader } } }
        return try await reader.value()
    }

    /// 开始一件事，等它办完。已经断了就不开始；中途断线、取消、过了时限，都马上报错。
    func wait<Value: Sendable>(for once: Once<Value> = Once(), atMost limit: Duration? = nil, _ start: (Once<Value>) -> Void) async throws(ServerError) -> Value {
        let key = ObjectIdentifier(once)
        let ended = state.withLock { state in
            if state.ended == nil { state.waits[key] = { once.finish(.failure($0)) } }
            return state.ended
        }
        if let ended { throw ended }
        defer { state.withLock { $0.waits[key] = nil } }
        start(once)
        let timer = limit.map { limit in
            Task { try await Task.sleep(for: limit); once.finish(.failure(.timedOut)) }
        }
        defer { timer?.cancel() }
        return try await once.value()
    }

    /// 到此为止：在等的全部报错，以后来的也报同一个错。断线之前收齐的还能取走，自己关的就不要了。
    func end(_ reason: ServerError, dropUnread: Bool = false) {
        let (readers, waits) = state.withLock { state in
            if dropUnread { state.unread = [] }
            state.ended = state.ended ?? reason
            defer { state.readers = []; state.waits = [:] }
            return (state.readers, state.waits.values)
        }
        for reader in readers { reader.finish(.failure(reason)) }
        for fail in waits { fail(reason) }
    }
}
