import Foundation
import ShionKit
import Testing
@testable import ShionMacSystem

/// 听写自己的规矩，识别是假的。
@MainActor @Suite struct DictationTests {
    private let desk = Desk()
    private let zh = Locale(identifier: "zh-Hans"), ja = Locale(identifier: "ja"), en = Locale(identifier: "en")

    @Test func wordsArePendingUntilSettled() async throws {
        let dictation = desk.dictation
        dictation.start(in: [zh]) { desk.heard.append($0) }
        #expect(dictation.state == .preparing)
        desk.say(.downloading)
        try await until { dictation.state == .downloading }
        desk.say(.listening, .pending("明天"), .pending("明天下午"))
        try await until { dictation.pending == "明天下午" }
        #expect(dictation.state == .listening && desk.heard.isEmpty)
        desk.say(.settled("明天下午三点"), .pending("开"))
        try await until { dictation.pending == "开" }
        #expect(desk.heard == ["明天下午三点"])

        dictation.stop()
        #expect(dictation.state == .finishing && desk.recognizers[0].finished)
        desk.say(.settled("开会。"))
        desk.recognizers[0].out.finish()
        try await until { dictation.state == .off }
        #expect(desk.heard == ["明天下午三点", "开会。"] && dictation.pending.isEmpty && dictation.problem == nil)
    }

    /// 收尾卡住时再点一次、识别中途出错，没定的那几个字都要留下。
    @Test(arguments: [true, false]) func unsettledWordsAreKept(stuck: Bool) async throws {
        let dictation = desk.dictation
        dictation.start(in: [ja]) { desk.heard.append($0) }
        desk.say(.listening, .settled("資料は"), .pending("明日"))
        try await until { dictation.pending == "明日" }
        if stuck { dictation.stop(); dictation.stop() } else { desk.recognizers[0].out.finish(throwing: NSError(domain: "SFSpeechErrorDomain", code: 7)) }
        try await until { dictation.state == .off }
        #expect(desk.heard == ["資料は", "明日"] && dictation.pending.isEmpty)
        #expect(dictation.problem == (stuck ? nil : Problem(code: "dictation_failed", params: ["reason": "SFSpeechErrorDomain 7"])))
    }

    @Test func stopsByItselfWhenNobodySpeaks() async throws {
        let dictation = desk.dictation
        dictation.start(in: [en]) { desk.heard.append($0) }
        desk.say(.listening)
        try await until { desk.naps.count == 1 }
        desk.say(.pending("so"))
        try await until { desk.naps.count == 2 }
        #expect(desk.naps == [.seconds(30), .seconds(30)])
        desk.wake(0)                                        // 说过话以后，前一次数的不算
        await settle()
        #expect(dictation.state == .listening)
        desk.wake(1)
        try await until { dictation.state == .finishing }
        dictation.stop()
        #expect(desk.heard == ["so"] && dictation.problem == nil)
    }

    /// 系统收尾时卡住了：三秒以后自己收场，画着的字留下。收尾途中又来了字，也不重新等。
    @Test func finishingDoesNotWaitForever() async throws {
        let dictation = desk.dictation
        dictation.start(in: [zh]) { desk.heard.append($0) }
        desk.say(.listening, .pending("明天"))
        try await until { dictation.pending == "明天" && desk.naps.count == 2 }
        dictation.stop()
        desk.say(.pending("明天下午"))
        try await until { dictation.pending == "明天下午" && desk.naps.count == 3 }
        #expect(desk.naps.last == .seconds(3) && dictation.state == .finishing)
        desk.wake(2)
        try await until { dictation.state == .off }
        #expect(desk.heard == ["明天下午"] && dictation.problem == nil)
    }

    /// 屋里一直有点声响、没有字，也照样半分钟就停，不重新数。
    @Test func saysSoWhenNothingWasHeard() async throws {
        let dictation = desk.dictation
        dictation.start(in: [en]) { desk.heard.append($0) }
        desk.say(.listening)
        try await until { desk.naps.count == 1 }
        desk.say(.pending(""), .pending(""))
        await settle()
        #expect(desk.naps.count == 1)
        desk.wake(0)
        try await until { dictation.state == .off }
        #expect(dictation.problem?.code == "dictation_nothing_heard" && desk.heard.isEmpty)
        dictation.start(in: [en]) { _ in }
        #expect(dictation.problem == nil)
    }

    /// 还没开始听就不要了，马上又开一次：前一次剩下的字、收的场，都碰不到后一次。
    @Test func anAbandonedOneCannotTouchTheNext() async throws {
        let dictation = desk.dictation
        dictation.start(in: [zh]) { desk.heard.append("旧的" + $0) }
        desk.say(.downloading)
        try await until { dictation.state == .downloading }
        desk.say(.listening, .pending("迟到的"))              // 已经在路上了
        dictation.stop()
        #expect(dictation.state == .off)
        dictation.start(in: [zh]) { desk.heard.append($0) }
        try await until { desk.recognizers[0].dropped }     // 前一次真的放手了，麦克风也就关了
        await settle()
        #expect(dictation.state == .preparing && dictation.pending.isEmpty && dictation.problem == nil && desk.heard.isEmpty)
        desk.say(.listening, .settled("新的"))
        try await until { desk.heard == ["新的"] }
    }

    /// 上次说的是日文，下次开始时日文排最前面：第一句还没定，就先画对了。
    @Test func remembersWhichLanguageWasSpoken() async throws {
        let dictation = desk.dictation
        dictation.start(in: [zh, ja, en]) { desk.heard.append($0) }
        desk.say(.listening, .settled("資料は", language: 1))
        try await until { dictation.language == ja }
        dictation.stop(); dictation.stop()
        dictation.start(in: [zh, ja, en]) { desk.heard.append($0) }
        #expect(desk.asked == [[zh, ja, en], [ja, zh, en]])
        desk.say(.listening, .settled("好", language: 1))    // 第几种，按排过的次序数
        try await until { dictation.language == zh }
    }

    private func until(_ met: () -> Bool) async throws {
        for _ in 0..<400 { if met() { return }; try await Task.sleep(for: .milliseconds(5)) }
        Issue.record("等不到")
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(50)) }
}

/// 一台听写机，它的识别和闹钟都由测试说了算。
@MainActor private final class Desk {
    final class FakeRecognizer: Recognizer {
        let steps: AsyncThrowingStream<Hearing, any Error>, out: AsyncThrowingStream<Hearing, any Error>.Continuation
        private(set) var finished = false, dropped = false
        init() {
            (steps, out) = AsyncThrowingStream.makeStream(of: Hearing.self)
            out.onTermination = { [weak self] end in if case .cancelled = end { Task { @MainActor in self?.dropped = true } } }
        }
        func finish() { finished = true }
    }
    private(set) var recognizers: [FakeRecognizer] = [], asked: [[Locale]] = [], naps: [Duration] = []
    var heard: [String] = []
    private var sleepers: [CheckedContinuation<Void, Never>] = []
    private(set) lazy var dictation = Dictation(tools: Tools(sleep: { [weak self] in await self?.nap($0) })) { [unowned self] languages in
        asked.append(languages); recognizers.append(FakeRecognizer())
        return recognizers.last!
    }

    func say(_ steps: Hearing...) { steps.forEach { recognizers.last?.out.yield($0) } }
    private func nap(_ duration: Duration) async { await withCheckedContinuation { naps.append(duration); sleepers.append($0) } }
    func wake(_ i: Int) { sleepers[i].resume() }
}
