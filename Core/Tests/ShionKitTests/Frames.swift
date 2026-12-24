import Foundation
@testable import ShionKit

// WebSocket 的帧（RFC 6455），只管字节，不碰网络。

enum Opcode: UInt8 { case more = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }

/// 客户端发出去的一帧。协议规定必须加掩码。
func clientFrame(_ opcode: Opcode, _ payload: some Collection<UInt8>, mask: [UInt8] = (0..<4).map { _ in .random(in: 0...255) }) -> [UInt8] {
    func bigEndian(_ count: Int) -> [UInt8] { (0..<count).reversed().map { UInt8(truncatingIfNeeded: payload.count >> ($0 * 8)) } }
    let size = switch payload.count {
    case ..<126: [0x80 | UInt8(payload.count)]
    case ...0xFFFF: [0x80 | 126] + bigEndian(2)
    default: [0x80 | 127] + bigEndian(8)
    }
    return [0x80 | opcode.rawValue] + size + mask + payload.enumerated().map { $1 ^ mask[$0 % 4] }
}

/// 把服务端发来的字节拼成一条条消息。字节在哪里断开都行，没收齐的先留着。
struct FrameReader {
    enum Event: Equatable { case message(Data), ping([UInt8]), pong([UInt8]), close([UInt8]) }

    var limit = 32 << 20                    // 和正式的连接一样
    private var bytes: [UInt8] = []         // 还没凑成一帧的
    private var message: [UInt8]?           // 分成几帧的消息，已经到的部分

    init(limit: Int = 32 << 20) { self.limit = limit }

    mutating func take(_ new: [UInt8]) throws(ServerError) -> [Event] {
        bytes += new
        var events: [Event] = [], start = 0
        while let frame = try nextFrame(at: start) {
            start = frame.payload.upperBound
            if let event = try finish(frame.opcode, isLast: frame.isLast, Array(bytes[frame.payload])) { events.append(event) }
        }
        bytes.removeFirst(start)
        return events
    }

    private func nextFrame(at start: Int) throws(ServerError) -> (opcode: Opcode, isLast: Bool, payload: Range<Int>)? {
        guard bytes.count >= start + 2 else { return nil }
        let first = bytes[start], short = Int(bytes[start + 1])
        guard first & 0x70 == 0, let opcode = Opcode(rawValue: first & 0x0F) else { throw .badFrame("不认识的帧") }
        guard short < 128 else { throw .badFrame("服务端不该加掩码") }
        let isLast = first & 0x80 != 0, isControl = opcode.rawValue >= 8
        guard !isControl || (isLast && short < 126) else { throw .badFrame("控制帧太长或者被分开了") }

        let extra = short == 126 ? 2 : short == 127 ? 8 : 0, body = start + 2 + extra
        guard bytes.count >= body else { return nil }
        // 先按 UInt64 算，再和上限比：长度写得再离谱也不会溢出
        let size = extra == 0 ? UInt64(short) : bytes[(start + 2)..<body].reduce(0) { $0 << 8 | UInt64($1) }
        guard isControl || size <= UInt64(limit - (message?.count ?? 0)) else { throw .badFrame("一条消息超过了 \(limit) 字节") }
        guard bytes.count >= body + Int(size) else { return nil }
        return (opcode, isLast, body..<(body + Int(size)))
    }

    private mutating func finish(_ opcode: Opcode, isLast: Bool, _ payload: [UInt8]) throws(ServerError) -> Event? {
        switch opcode {
        case .ping: return .ping(payload)
        case .pong: return .pong(payload)
        case .close: return .close(payload)
        case .binary: throw .badFrame("二进制消息")
        case .text where message != nil: throw .badFrame("上一条还没完，又来一条新的")
        case .more where message == nil: throw .badFrame("没有开头的后续片段")
        case .text, .more: break
        }
        message = message ?? []
        message?.append(contentsOf: payload)
        guard isLast, let whole = message else { return nil }
        message = nil
        // 汉字可能正好从两帧中间断开，所以要等整条拼好才能查
        guard String(validating: whole, as: UTF8.self) != nil else { throw .badFrame("不是 UTF-8 文字") }
        return .message(Data(whole))
    }
}

private extension ServerError {
    static func badFrame(_ why: String) -> ServerError { .unreachable(Problem(.notShion, ["why": why])) }
}
