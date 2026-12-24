import Testing
@testable import ShionMacSystem

/// 结果怎么折成字。数字都是照真机上看到的样子编的。
@Suite struct SettlingTests {
    private let three = ["，", "、", ", "]

    @Test func laterWordsReplaceOnlyTheirOwnStretch() {
        var settling = Settling(commas: ["，"])
        #expect(settling.take(heard("明天", 0, 1)) == [.pending("明天")])
        #expect(settling.take(heard("明天下午", 0, 2)) == [.pending("明天下午")])
        // 苹果的文档说：没再变的那段，系统不一定重说一遍“定了”。接着往后说了，就当它定了，不能被后面的盖掉
        #expect(settling.take(heard("开", 2, 2.5)) == [.settled("明天下午"), .pending("开")])
        #expect(settling.take(heard("开会。", 2, 3, final: true)) == [.settled("开会。")])
        #expect(settling.take(heard("好", 3, 4)) == [.pending("好")])
        #expect(settling.finish() == [.settled("好")])
    }

    /// 听错了的声响后来收回去：画着的要擦掉，也不留下一个孤零零的逗号。
    @Test func aRetractedNoiseLeavesNothing() {
        var settling = Settling(commas: ["，"])
        #expect(settling.take(heard("好", 0, 1, final: true)) == [.settled("好")])
        #expect(settling.pause(at: 1).isEmpty)
        #expect(settling.take(heard("嗯", 2, 3)) == [.pending("，嗯")])
        #expect(settling.take(heard("", 2, 3)) == [.pending("")])
        #expect(settling.take(heard("", 2, 3, final: true)).isEmpty)
        #expect(settling.finish().isEmpty)
        #expect(settling.take(heard("行", 4, 5, final: true)) == [.settled("，行")])
    }

    /// 停过的地方没有标点，下一段开头补一个；系统自己断开的不补，那可能在一句话中间。
    @Test func aPauseLeavesAComma() {
        var settling = Settling(commas: [", "])
        #expect(settling.take(heard("at three", 0, 2, final: true)) == [.settled("at three")])
        #expect(settling.take(heard(" I want", 2, 3, final: true)) == [.settled(" I want")])
        #expect(settling.pause(at: 3).isEmpty)
        #expect(settling.take(heard(" so", 4, 5)) == [.pending(", so")])
        #expect(settling.take(heard(" so.", 4, 5, final: true)) == [.settled(", so.")])
        #expect(settling.pause(at: 5).isEmpty)
        #expect(settling.take(heard(" OK", 6, 7, final: true)) == [.settled(" OK")])
    }

    /// 三种语言一起听：停下来才挑，挑最有把握的；挑中的那种，下一段先画它的。
    @Test func picksTheMostConfidentLanguageAtEachPause() {
        var settling = Settling(commas: three)
        #expect(settling.take(heard("还是楼上", 0, 2)) == [.pending("还是楼上")])
        #expect(settling.take(heard("明日の3時に", 0, 2), from: 1).isEmpty)
        #expect(settling.take(heard("Sanna", 0, 1.5), from: 2).isEmpty)
        #expect(settling.take(heard("明日の3時に会います", 0, 4, sure: 0.83, final: true), from: 1).isEmpty)
        #expect(settling.pause(at: 3).isEmpty)                      // 还有两种没定到这里
        #expect(settling.take(heard("还是楼上你那个阿姨吗？", 0, 4, sure: 0.21, final: true)) == [.pending("还是楼上你那个阿姨吗？")])
        #expect(settling.take(heard("まず", 4, 5), from: 1).isEmpty)      // 又开口了，这是下一段的
        #expect(settling.take(heard("Sanna", 0, 1.5, final: true), from: 2) == [.settled("明日の3時に会います", language: 1), .pending("、まず")])
        #expect(settling.take(heard("ま", 4, 5)).isEmpty)
        #expect(settling.take(heard("Many people", 4, 6, sure: 0.9, final: true), from: 2).isEmpty)
        #expect(settling.finish() == [.settled(", Many people", language: 2)])
    }

    /// 停得不够久，两句不同语言的话落在同一段里：各取听对的那半，一句也不丢。
    @Test func oneStretchMayHoldTwoLanguages() {
        var settling = Settling(commas: three)
        _ = settling.take(heard("对，我也做过一些", 0, 2, sure: 0.8, final: true))
        _ = settling.take(heard("怎样热的", 2.1, 3.2, sure: 0.2, final: true))
        _ = settling.take(heard("They took her ", 0, 2, sure: 0.3, final: true), from: 2)
        _ = settling.take(heard("generation task", 2.1, 3.2, sure: 0.9, final: true), from: 2)
        #expect(settling.finish() == [.settled("对，我也做过一些generation task")])

        _ = settling.take(heard("必要ありません", 5, 7, sure: 0.8, final: true), from: 1)
        _ = settling.take(heard("Alma ", 5, 7, sure: 0.2, final: true), from: 2)
        _ = settling.take(heard("Thanks", 7.6, 8, sure: 0.8, final: true), from: 2)
        #expect(settling.finish() == [.settled("必要ありません, Thanks", language: 1)])

        _ = settling.take(heard("爱人", 10, 12, sure: 0.2, final: true))
        _ = settling.take(heard("I like hot pot ", 10, 12, sure: 0.8, final: true), from: 2)
        _ = settling.take(heard("然后呢", 12.6, 13.6, sure: 0.9, final: true))
        #expect(settling.finish() == [.settled("I like hot pot，然后呢", language: 2)])
    }

    /// 一两个碰巧像别的语言的音，不换。
    @Test func aStrayWordStaysOut() {
        var settling = Settling(commas: three)
        _ = settling.take(heard("把 CSV", 0, 2, sure: 0.6, final: true))
        _ = settling.take(heard("转成", 2, 2.3, sure: 0.3, final: true))
        _ = settling.take(heard("John", 2, 2.3, sure: 0.9, final: true), from: 2)
        _ = settling.take(heard("JSON", 2.3, 3, sure: 0.6, final: true))
        #expect(settling.finish() == [.settled("把 CSV转成JSON")])
    }

    /// 真机上见过：听对的那种，定了却没说几分把握。不能因此输给听错的，也不能因此赢过听对的。
    @Test func unknownConfidenceCountsAsHalf() {
        var settling = Settling(commas: three)
        _ = settling.take(heard("就是你已经想好了吗？", 0, 3, final: true))
        _ = settling.take(heard("お茶、香港", 0, 3, sure: 0.32, final: true), from: 1)
        #expect(settling.finish() == [.settled("就是你已经想好了吗？")])
        _ = settling.take(heard("to the north", 3, 6, final: true))
        _ = settling.take(heard("To the north", 3, 6, sure: 0.72, final: true), from: 2)
        #expect(settling.finish() == [.settled("To the north", language: 2)])
    }

    private func heard(_ text: String, _ start: Double, _ end: Double, sure: Double? = nil, final: Bool = false) -> Reading {
        Reading(words: text.isEmpty ? [] : [Word(text: text, start: start, end: end, sure: sure)], start: start, end: end, isFinal: final)
    }
}
