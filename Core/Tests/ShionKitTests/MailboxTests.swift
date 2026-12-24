import Foundation
import Testing
@testable import ShionKit

/// 等待和断线的规矩，不用网络就能测。
@Suite struct MailboxTests {
    /// 只认先到的那个结果。
    @Test func firstWins() async throws {
        let once = Once<Int>()
        #expect(once.finish(.success(1)))
        #expect(!once.finish(.success(2)))
        #expect(!once.finish(.failure(.timedOut)))
        #expect(try await once.value() == 1)
    }

    /// 断线之前收齐的，按次序取完才报错。
    @Test func unreadSurvivesDrop() async throws {
        let mail = Mailbox()
        for text in ["一", "二"] { mail.arrive(Data(text.utf8)) }
        mail.end(.unreachable(Problem(.connectionLost)))
        mail.end(.timedOut)
        mail.arrive(Data("断线之后的不要".utf8))
        #expect(try await mail.receive() == Data("一".utf8))
        #expect(try await mail.receive() == Data("二".utf8))
        #expect(await failure { try await mail.receive() } == .unreachable(Problem(.connectionLost)))
    }

    /// 自己关的，没取的也不要了。
    @Test func closeDropsUnread() async {
        let mail = Mailbox()
        mail.arrive(Data("一".utf8))
        mail.end(.unreachable(Problem(.connectionLost)))
        mail.end(.timedOut, dropUnread: true)
        #expect(await failure { try await mail.receive() } == .unreachable(Problem(.connectionLost)))
    }

    /// 断了以后不再开始新的事。
    @Test func nothingStartsAfterEnd() async {
        let mail = Mailbox()
        mail.end(.unreachable(Problem(.connectionLost)))
        // 就算这件事自己办得成，也不能说成了
        #expect(await failure { try await mail.wait { (once: Once<Void>) in Issue.record("不该开始"); once.finish(.success(())) } } == .unreachable(Problem(.connectionLost)))
    }

    /// 先取消再等，也马上返回。
    @Test func cancelledBeforeWaiting() async {
        let waiting = Task {
            while !Task.isCancelled { await Task.yield() }
            return await failure { try await Mailbox().receive() }
        }
        waiting.cancel()
        #expect(await waiting.value == .cancelled)
    }

    /// 取消和到达撞在一起，每条消息正好给一个人。
    @Test func race() async {
        for _ in 0..<300 {
            let mail = Mailbox(), sent = (0..<20).map { Data("\($0)".utf8) }
            let readers = sent.map { _ in Task { try? await mail.receive() } }
            async let arriving: Void = { for message in sent { mail.arrive(message) } }()
            async let cancelling: Void = { for reader in readers.shuffled().prefix(10) { reader.cancel() } }()
            _ = await (arriving, cancelling)
            var got: [Data] = []
            for reader in readers { if let message = await reader.value { got.append(message) } }
            mail.end(.unreachable(Problem(.connectionLost)))
            while let message = try? await mail.receive() { got.append(message) }      // 取消了的人没拿走的，应当还留着
            #expect(got.count == sent.count && Set(got) == Set(sent))
        }
    }

    /// 断线和取消撞在一起，每次等待都只有一个结果。
    @Test func endRace() async {
        for _ in 0..<300 {
            let mail = Mailbox()
            let waits = (0..<20).map { _ in Task { await failure { try await mail.wait(atMost: .milliseconds(1)) { (_: Once<Void>) in } } } }
            async let cancelling: Void = { for wait in waits.shuffled() { wait.cancel() } }()
            mail.end(.unreachable(Problem(.connectionLost)))
            await cancelling
            for wait in waits { #expect(await wait.value?.isUnreachable == true) }
        }
    }
}
