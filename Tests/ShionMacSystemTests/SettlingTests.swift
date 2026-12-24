import Testing
@testable import ShionMacSystem

/// 结果怎么折成字。数字都是照真机上看到的样子编的。
@Suite struct SettlingTests {
    @Test func laterWordsReplaceOnlyTheirOwnStretch() {
        var settling = Settling(commas: ["，"])
        #expect(settling.take(Reading(words: "明天", start: 0, end: 1)) == [.pending("明天")])
        #expect(settling.take(Reading(words: "明天下午", start: 0, end: 2)) == [.pending("明天下午")])
        // 苹果的文档说：没再变的那段，系统不一定重说一遍“定了”。接着往后说了，就当它定了，不能被后面的盖掉
        #expect(settling.take(Reading(words: "开", start: 2, end: 2.5)) == [.settled("明天下午"), .pending("开")])
        #expect(settling.take(Reading(words: "开会。", start: 2, end: 3, isFinal: true)) == [.settled("开会。")])
        #expect(settling.take(Reading(words: "好", start: 3, end: 4)) == [.pending("好")])
        #expect(settling.finish() == [.settled("好")])
    }

    /// 听错了的声响后来收回去：画着的要擦掉，也不留下一个孤零零的逗号。
    @Test func aRetractedNoiseLeavesNothing() {
        var settling = Settling(commas: ["，"])
        #expect(settling.take(Reading(words: "好", start: 0, end: 1, isFinal: true)) == [.settled("好")])
        #expect(settling.pause(at: 1).isEmpty)
        #expect(settling.take(Reading(words: "嗯", start: 2, end: 3)) == [.pending("，嗯")])
        #expect(settling.take(Reading(words: "", start: 2, end: 3)) == [.pending("")])
        #expect(settling.take(Reading(words: "", start: 2, end: 3, isFinal: true)).isEmpty)
        #expect(settling.finish().isEmpty)
        #expect(settling.take(Reading(words: "行", start: 4, end: 5, isFinal: true)) == [.settled("，行")])
    }

    /// 停过的地方没有标点，下一段开头补一个；系统自己断开的不补，那可能在一句话中间。
    @Test func aPauseLeavesAComma() {
        var settling = Settling(commas: [","])
        #expect(settling.take(Reading(words: "at three", start: 0, end: 2, isFinal: true)) == [.settled("at three")])
        #expect(settling.take(Reading(words: " I want", start: 2, end: 3, isFinal: true)) == [.settled(" I want")])
        #expect(settling.pause(at: 3).isEmpty)
        #expect(settling.take(Reading(words: " so", start: 4, end: 5)) == [.pending(", so")])
        #expect(settling.take(Reading(words: " so.", start: 4, end: 5, isFinal: true)) == [.settled(", so.")])
        #expect(settling.pause(at: 5).isEmpty)
        #expect(settling.take(Reading(words: " OK", start: 6, end: 7, isFinal: true)) == [.settled(" OK")])
    }

    /// 三种语言一起听：停下来才挑，挑最有把握的；挑中的那种，下一段先画它的。
    @Test func picksTheMostConfidentLanguageAtEachPause() {
        var settling = Settling(commas: ["，", "、", ","])
        #expect(settling.take(Reading(words: "还是楼上", start: 0, end: 2)) == [.pending("还是楼上")])
        #expect(settling.take(Reading(words: "明日の3時に", start: 0, end: 2), from: 1).isEmpty)
        #expect(settling.take(Reading(words: "Sanna", start: 0, end: 1.5), from: 2).isEmpty)
        #expect(settling.take(Reading(words: "明日の3時に会います", start: 0, end: 4, sure: 0.83, isFinal: true), from: 1).isEmpty)
        #expect(settling.pause(at: 3).isEmpty)                      // 还有两种没定到这里
        #expect(settling.take(Reading(words: "还是楼上你那个阿姨吗？", start: 0, end: 4, sure: 0.21, isFinal: true)) == [.pending("还是楼上你那个阿姨吗？")])
        #expect(settling.take(Reading(words: "まず", start: 4, end: 5), from: 1).isEmpty)      // 又开口了，这是下一段的
        #expect(settling.take(Reading(words: "Sanna", start: 0, end: 1.5, isFinal: true), from: 2) == [.settled("明日の3時に会います", language: 1), .pending("、まず")])
        #expect(settling.take(Reading(words: "ま", start: 4, end: 5)).isEmpty)
        #expect(settling.take(Reading(words: "Many people", start: 4, end: 6, sure: 0.9, isFinal: true), from: 2).isEmpty)
        #expect(settling.finish() == [.settled(",Many people", language: 2)])
    }

    /// 真机上见过：听对的那种，定了却没说几分把握。不能因此输给听错的。
    @Test func unknownConfidenceStillBeatsAWrongGuess() {
        var settling = Settling(commas: ["，", "、", ","])
        #expect(settling.take(Reading(words: "就是你已经想好了吗？", start: 0, end: 3, isFinal: true)) == [.pending("就是你已经想好了吗？")])
        #expect(settling.take(Reading(words: "お茶、香港", start: 0, end: 3, sure: 0.32, isFinal: true), from: 1).isEmpty)
        #expect(settling.finish() == [.settled("就是你已经想好了吗？")])
        #expect(settling.take(Reading(words: "to the north", start: 3, end: 6, isFinal: true)) == [.pending("to the north")])
        #expect(settling.take(Reading(words: "To the north", start: 3, end: 6, sure: 0.72, isFinal: true), from: 2).isEmpty)
        #expect(settling.finish() == [.settled("To the north", language: 2)])
    }
}
