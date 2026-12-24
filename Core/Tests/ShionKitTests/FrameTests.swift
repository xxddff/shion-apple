import Foundation
import Testing
@testable import ShionKit

/// 测试用的客户端自己也要靠得住。前几组字节是 RFC 6455 第 5.7 节的例子。
@Suite struct FrameTests {
    static let hello = Array("Hello".utf8), text = "报名表📝e\u{301}"

    /// 服务端发来的帧，不加掩码。
    static func frame(_ first: UInt8, _ payload: some Collection<UInt8>) -> [UInt8] {
        let count = payload.count
        let size = count < 126 ? [UInt8(count)] : count < 65536 ? [126, UInt8(count >> 8), UInt8(count & 255)] : [127] + (0..<8).reversed().map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) }
        return [first] + size + payload
    }

    /// RFC 里的例子。
    @Test func examples() throws {
        #expect(clientFrame(.text, Self.hello, mask: [0x37, 0xFA, 0x21, 0x3D]) == [0x81, 0x85, 0x37, 0xFA, 0x21, 0x3D, 0x7F, 0x9F, 0x4D, 0x51, 0x58])
        var reader = FrameReader()
        #expect(try reader.take([0x81, 0x05] + Self.hello) == [.message(Data(Self.hello))])
        #expect(try reader.take([0x01, 0x03, 0x48, 0x65, 0x6C]) == [])
        #expect(try reader.take([0x89, 0x05] + Self.hello) == [.ping(Self.hello)])
        #expect(try reader.take([0x80, 0x02, 0x6C, 0x6F]) == [.message(Data(Self.hello))])
    }

    /// 长度的三种写法。
    @Test(arguments: [0, 125, 126, 65535, 65536, 200_000]) func lengths(count: Int) throws {
        let payload = [UInt8](repeating: 0x61, count: count)
        var reader = FrameReader()
        #expect(try reader.take(Self.frame(0x81, payload)) == [.message(Data(payload))])
        let sent = clientFrame(.text, payload, mask: [0, 0, 0, 0])
        #expect(sent == [0x81, Self.frame(0x81, payload)[1] | 0x80] + Self.frame(0x81, payload).dropFirst(2).prefix(sent.count - 6 - count) + [0, 0, 0, 0] + payload)
    }

    /// 不管从哪里断开，结果都一样。
    @Test func anySplit() throws {
        let bytes = Array(Self.text.utf8)
        // 一条分成三片，中间插 ping 和 pong，后面再跟一条完整的和关闭
        let stream = Self.frame(0x01, bytes[..<4]) + Self.frame(0x89, [1]) + Self.frame(0x00, bytes[4..<11]) + Self.frame(0x8A, []) + Self.frame(0x80, bytes[11...])
            + Self.frame(0x81, bytes) + Self.frame(0x88, [0x03, 0xE8])
        let expected: [FrameReader.Event] = [.ping([1]), .pong([]), .message(Data(bytes)), .message(Data(bytes)), .close([0x03, 0xE8])]
        for size in 1...stream.count {
            var reader = FrameReader(), events: [FrameReader.Event] = []
            for start in stride(from: 0, to: stream.count, by: size) { events += try reader.take(Array(stream[start..<min(start + size, stream.count)])) }
            #expect(events == expected, "每次 \(size) 个字节")
        }
    }

    /// 不合规的都报错。
    @Test(arguments: [
        ("二进制", [0x82, 0x01, 0x00]), ("加了掩码", [0x81, 0x85, 1, 2, 3, 4]), ("保留位", [0xC1, 0x00]), ("没见过的种类", [0x83, 0x00]),
        ("没有开头的后续", [0x80, 0x00]), ("上一条没完又来一条", [0x01, 0x00, 0x81, 0x00]), ("分开的 ping", [0x09, 0x00]), ("太长的 ping", [0x89, 126, 0, 200]),
        ("不是 UTF-8", [0x81, 0x01, 0xFF]), ("半个汉字就结束", [0x81, 0x02, 0xE6, 0x8A]), ("超过上限", [0x81, 0x65]), ("加起来超过上限", [0x01, 0x01, 0x61, 0x80, 0x64]),
        ("长得离谱", [0x81, 127, 255, 255, 255, 255, 255, 255, 255, 255]),
    ] as [(String, [UInt8])]) func violations(name: String, bytes: [UInt8]) async {
        #expect(await failure { var reader = FrameReader(limit: 100); return try reader.take(bytes) }?.isUnreachable == true)
    }
}
