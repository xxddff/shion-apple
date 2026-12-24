import Testing
@testable import ShionMacSystem

/// 结果怎么折成字。数字都是照真机上看到的样子编的。
@Suite struct SettlingTests {
    private var settling = Settling(commas: ["，", "、", ", "])

    @Test mutating func laterWordsReplaceOnlyTheirOwnStretch() {
        #expect(settling.take(heard("明天", 0, 1), from: 0) == .pending("明天"))
        #expect(settling.take(heard("明天下午", 0, 2), from: 0) == .pending("明天下午"))
        // 苹果的文档说：没再变的那段，系统不一定重说一遍“定了”。接着往后说了，就当它定了，不能被后面的盖掉
        #expect(settling.take(heard("开", 2, 2.5), from: 0) == .pending("明天下午开"))
        #expect(settling.take(heard("开会。", 2, 3, final: true), from: 0) == .pending("明天下午开会。"))
        #expect(settling.take(heard("好", 3, 4), from: 0) == .pending("明天下午开会。好"))
        #expect(settling.settle() == .settled("明天下午开会。好"))
        #expect(settling.settle() == nil)
    }

    /// 前半句没再说，起点往后挪了；或者最后把整句又说了一遍。不丢字，也不重字。
    @Test mutating func aNewReadingOnlyReplacesWhatItCovers() {
        _ = settling.take(Reading(words: [Word(text: "明天", start: 0, end: 1.2, sure: 0.8), Word(text: "下", start: 1.2, end: 2.5, sure: 0.8)], start: 0, end: 2.5), from: 0)
        #expect(settling.take(heard("下午", 1.2, 3), from: 0) == .pending("明天下午"))
        #expect(settling.take(heard("开会", 3, 4), from: 0) == .pending("明天下午开会"))
        #expect(settling.take(heard("明天下午开会。", 0, 4, final: true), from: 0) == .pending("明天下午开会。"))
        #expect(settling.settle() == .settled("明天下午开会。"))
    }

    /// 标点不占时间，换语言的地方也跟着前一个字。
    @Test mutating func punctuationStaysWithTheWordBefore() {
        _ = settling.take(Reading(words: [Word(text: "必要ありません", start: 0, end: 2, sure: 0.9), Word(text: "。", start: 2, end: 2, sure: nil)], start: 0, end: 2, isFinal: true), from: 1)
        _ = settling.take(heard("Thanks", 2, 4, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled("必要ありません。Thanks", language: 1))
    }

    /// 停了以后又开口：那几个字下一句会从头重新听，这一句里的不要，不然就重了。
    @Test mutating func wordsPastTheCutBelongToTheNextSentence() {
        _ = settling.take(heard("预算定下来", 0, 2, final: true), from: 0)
        _ = settling.take(heard("然", 3.4, 3.6, final: true), from: 0)
        #expect(settling.settle(before: 2.2) == .settled("预算定下来"))
        #expect(settling.take(heard("然后", 3.4, 4), from: 0) == .pending("，然后"))
    }

    /// 两句之间没有标点就补一个；自己带着标点的不补。
    @Test mutating func sentencesAreJoinedWithAComma() {
        _ = settling.take(heard("at three", 0, 2, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled("at three", language: 2))
        #expect(settling.take(heard(" I want", 4, 5), from: 2) == .pending(", I want"))
        _ = settling.take(heard(" I want it.", 4, 5, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled(", I want it.", language: 2))
        #expect(settling.take(heard(" OK", 7, 8), from: 2) == .pending(" OK"))
        _ = settling.take(heard(" OK", 7, 8, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled(" OK", language: 2))
        _ = settling.take(heard("，我现在", 10, 11, sure: 0.9, final: true), from: 0)
        #expect(settling.settle() == .settled("，我现在"))
    }

    /// 听错了的声响后来收回去：画着的要擦掉，也不留下一个孤零零的逗号。
    @Test mutating func aRetractedNoiseLeavesNothing() {
        _ = settling.take(heard("好", 0, 1, final: true), from: 0)
        #expect(settling.settle() == .settled("好"))
        #expect(settling.take(heard("嗯", 2, 3), from: 0) == .pending("，嗯"))
        #expect(settling.take(heard("", 2, 3), from: 0) == .pending(""))
        #expect(settling.settle() == nil)
        #expect(settling.take(heard("行", 4, 5), from: 0) == .pending("，行"))
    }

    /// 三种语言一起听：没定的时候先画上一句那种的，一句完了留最有把握的。
    @Test mutating func keepsTheMostConfidentLanguage() {
        #expect(settling.take(heard("还是楼上", 0, 2), from: 0) == .pending("还是楼上"))
        #expect(settling.take(heard("明日の3時に", 0, 2), from: 1) == nil)
        _ = settling.take(heard("明日の3時に会います", 0, 4, sure: 0.83, final: true), from: 1)
        _ = settling.take(heard("还是楼上你那个阿姨吗？", 0, 4, sure: 0.21, final: true), from: 0)
        _ = settling.take(heard("Sanna", 0, 1.5, sure: 0, final: true), from: 2)
        #expect(settling.settle() == .settled("明日の3時に会います", language: 1))
        #expect(settling.take(heard("只有三个", 6, 7), from: 0) == nil)
        #expect(settling.take(heard("まず", 6, 7), from: 1) == .pending("、まず"))
    }

    /// 一句里换了语言：各取听对的那半，一个字也不丢。
    @Test mutating func oneSentenceMayHoldTwoLanguages() {
        _ = settling.take(heard("对，我也做过一些", 0, 2, sure: 0.8, final: true), from: 0)
        _ = settling.take(heard("怎样热的", 2.1, 3.2, sure: 0.2, final: true), from: 0)
        _ = settling.take(heard("They took her ", 0, 2, sure: 0.3, final: true), from: 2)
        _ = settling.take(heard("generation task", 2.1, 3.2, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled("对，我也做过一些generation task"))

        _ = settling.take(heard("。必要ありません", 5, 7, sure: 0.8, final: true), from: 1)
        _ = settling.take(heard("Alma ", 5, 7, sure: 0.2, final: true), from: 2)
        _ = settling.take(heard("Thanks", 7.6, 8, sure: 0.8, final: true), from: 2)
        #expect(settling.settle() == .settled("。必要ありません, Thanks", language: 1))

        _ = settling.take(heard("爱人", 10, 12, sure: 0.2, final: true), from: 0)
        _ = settling.take(heard("I like hot pot ", 10, 12, sure: 0.8, final: true), from: 2)
        _ = settling.take(heard("然后呢", 12.6, 13.6, sure: 0.9, final: true), from: 0)
        #expect(settling.settle() == .settled(", I like hot pot，然后呢", language: 2))
    }

    /// 一两个碰巧像别的语言的音，不换。
    @Test mutating func aStrayWordStaysOut() {
        _ = settling.take(heard("把 CSV", 0, 2, sure: 0.6, final: true), from: 0)
        _ = settling.take(heard("转成", 2, 2.3, sure: 0.3, final: true), from: 0)
        _ = settling.take(heard("John", 2, 2.3, sure: 0.9, final: true), from: 2)
        _ = settling.take(heard("JSON", 2.3, 3, sure: 0.6, final: true), from: 0)
        #expect(settling.settle() == .settled("把 CSV转成JSON"))
    }

    /// 真机上见过：听对的那种，定了却没说几分把握。不能因此输给听错的，也不能因此赢过听对的。
    @Test mutating func unknownConfidenceCountsAsHalf() {
        _ = settling.take(heard("就是你已经想好了吗？", 0, 3, final: true), from: 0)
        _ = settling.take(heard("お茶、香港", 0, 3, sure: 0.32, final: true), from: 1)
        #expect(settling.settle() == .settled("就是你已经想好了吗？"))
        _ = settling.take(heard("to the north", 3, 6, final: true), from: 0)
        _ = settling.take(heard("To the north", 3, 6, sure: 0.72, final: true), from: 2)
        #expect(settling.settle() == .settled("To the north", language: 2))
    }

    /// 没什么把握，可听到字的只有这一种，或者都没把握：画出来过的不能悄悄没了，留最像的那种。
    @Test(arguments: [0, 0.12, 0.19]) mutating func unsureWordsAreKept(sure: Double) {
        #expect(settling.take(heard("把灯关一下", 0, 8, sure: sure, final: true), from: 0) == .pending("把灯关一下"))
        #expect(settling.settle() == .settled("把灯关一下"))
        #expect(settling.take(heard("好", 10, 11), from: 0) == .pending("，好"))
        _ = settling.take(heard("好", 10, 14, sure: sure, final: true), from: 0)
        _ = settling.take(heard("ほう", 10, 14, sure: sure / 2 - 0.1, final: true), from: 1)
        #expect(settling.settle() == .settled("，好"))
    }

    /// 断在真停下来的地方，不断在一个字中间的小缺口。
    @Test func cutsWhereItIsReallyQuiet() {
        #expect([80, 90, 0, 90, 80, 10, 5, 10, 70].quietest == 6)
        #expect([5, 90].quietest == nil)
    }

    private func heard(_ text: String, _ start: Double, _ end: Double, sure: Double? = nil, final: Bool = false) -> Reading {
        Reading(words: text.isEmpty ? [] : [Word(text: text, start: start, end: end, sure: sure)], start: start, end: end, isFinal: final)
    }
}
