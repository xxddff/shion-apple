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

    /// 没定的也可能带着不占时间的标点，或者一个时刻也没有、只好算成整段：来几次都不能多出来。
    @Test mutating func repeatedReadingsAddNothing() {
        for text in ["我", "我们", "我们去"] {
            let words = [Word(text: "，", start: 2, end: 2, sure: 0.5), Word(text: text, start: 2, end: 4, sure: 0.5)]
            #expect(settling.take(Reading(words: words, start: 2, end: 4), from: 0) == .pending("，" + text))
        }
        #expect(settling.take(heard("我们去看", 2.5, 5, final: true), from: 0) == .pending("我们去看"))
        #expect(settling.settle() == .settled("我们去看"))
    }

    /// 真机上见过：中文的识别听了一整句英文，写出几个没有把握的词，时刻从头挤到一半。以前会在句首多出一截。
    @Test mutating func wordsWithoutConfidenceGoTogether() {
        let bare = [Word(text: "House", start: 0, end: 1.3), Word(text: "还是", start: 1.3, end: 1.5), Word(text: "four ", start: 1.5, end: 3), Word(text: "pro", start: 3, end: 5.5)]
        _ = settling.take(Reading(words: bare, start: 0, end: 13, isFinal: true), from: 0)
        _ = settling.take(heard("The hospital has followed protocol", 1.9, 11, sure: 0.8, final: true), from: 2)
        #expect(settling.settle() == .settled("The hospital has followed protocol", language: 2))
        // 只有它听到，就整份用它，说到哪里也按整份算
        _ = settling.take(Reading(words: bare, start: 20, end: 33, isFinal: true), from: 0)
        #expect(settling.settle() == .settled("，House还是four pro") && settling.end == 33)
    }

    /// 英文后面停一下接着说中文：识别还停在英文里，会写出一串不相干的英文，或者听丢开头。都不要，从停的地方重新听。
    @Test(arguments: [(0, "第十件事", 0.8), (2, "shit shit", 0.1)]) mutating func whatFollowsInAnotherLanguageIsHeardAgain(language: Int, words: String, sure: Double) {
        _ = settling.take(heard("Item number nine is the budget", 0, 2, sure: 0.9, final: true), from: 2)
        _ = settling.take(heard(words, 3, 5, sure: sure, final: true), from: language)
        #expect(settling.settle() == .settled("Item number nine is the budget", language: 2) && settling.end == 2)
        #expect(settling.take(heard("第十件事是", 3, 6), from: 0) == .pending("，第十件事是"))
        _ = settling.take(heard("第十件事是订会议室", 3, 6, sure: 0.9, final: true), from: 0)
        #expect(settling.settle() == .settled("，第十件事是订会议室") && settling.end == 6)
    }

    /// 停一下，换个语言说一个短词，紧接着就手动停：这个词也要重新听，恰好写出来一次。
    @Test mutating func aShortWordRightBeforeStopping() {
        // 1 秒说完「确认」，1.65 到 1.95 秒说「OK」，2 秒关。声音都给过了，后面不剩一秒
        let sound = (0..<20).map { Moment(start: Double($0) / 10, loudness: (10..<16).contains($0) ? 20 : 900) }
        _ = settling.take(heard("确认", 0, 1, sure: 0.9, final: true), from: 0)
        _ = settling.take(heard("OK", 1.65, 1.95, sure: 0.8, final: true), from: 2)
        #expect(settling.settle() == .settled("确认") && settling.end == 1 && settling.rest?.words == ", OK")
        let again = sound.next(after: 1, before: settling.rest?.start, given: 2, closed: true)
        #expect(again.map((1..<1.6).contains) == true)
        _ = settling.take(heard("OK", 1.65, 1.95, sure: 0.9, final: true), from: 2)
        #expect(settling.settle() == .settled(", OK", language: 2) && settling.rest == nil)
        #expect(sound.next(after: 1.95, before: nil, given: 2, closed: true) == nil)
    }

    /// 换了语言，没定的时候也很快改画对的那种，不等到这句说完。只多出一点不算：听错的也会写出些字来。
    @Test mutating func theLanguageBeingSpokenIsDrawn() {
        #expect(settling.take(heard("我的", 0, 1), from: 0) == .pending("我的"))
        #expect(settling.take(heard("What do you ", 0, 1), from: 2) == nil)
        #expect(settling.take(heard("What do you think of the plan", 0, 2), from: 2) == .pending("What do you think of the plan"))
        #expect(settling.take(heard("我的有点像", 0, 2), from: 0) == nil)
        #expect(settling.take(heard("プランはどう思いますか", 0, 2), from: 1) == nil)
    }

    /// 句号的时刻有的落在很后面，紧挨着下一句：还是前一句的，下一句照样重新听。
    @Test mutating func aLateFullStopStaysWithItsSentence() {
        let words = [Word(text: "会議です", start: 0, end: 2, sure: 0.9), Word(text: "。", start: 5, end: 5, sure: 0.9)]
        _ = settling.take(Reading(words: words, start: 0, end: 5, isFinal: true), from: 1)
        _ = settling.take(heard("第十件事", 5.1, 7, sure: 0.8, final: true), from: 0)
        #expect(settling.settle() == .settled("会議です。", language: 1) && settling.end == 2)
    }

    /// 停了一下还是同一种语言、也有把握，就接着写。句号的时刻落在很后面，也不算说到那里。
    @Test mutating func aPauseAloneChangesNothing() {
        let words = [Word(text: "我想先", start: 0, end: 1, sure: 0.8), Word(text: "把预算定下来", start: 2, end: 4, sure: 0.6), Word(text: "。", start: 9, end: 9, sure: 0.6)]
        _ = settling.take(Reading(words: words, start: 0, end: 9, isFinal: true), from: 0)
        #expect(settling.settle() == .settled("我想先把预算定下来。") && settling.end == 4)
        #expect(settling.settle() == nil && settling.end == nil)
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
        _ = settling.take(heard("Thanks", 7.5, 8, sure: 0.8, final: true), from: 2)
        #expect(settling.settle() == .settled("。必要ありません, Thanks", language: 1))

        _ = settling.take(heard("爱人", 10, 12, sure: 0.2, final: true), from: 0)
        _ = settling.take(heard("I like hot pot ", 10, 12, sure: 0.8, final: true), from: 2)
        _ = settling.take(heard("然后呢", 12.5, 13.5, sure: 0.9, final: true), from: 0)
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

    /// 说过话以后安静了一秒，才算说完。
    @Test func aSentenceEndsAfterAQuietSecond() {
        func end(_ sound: (count: Int, loudness: Int)...) -> Int? {
            var ending = Ending()
            return sound.flatMap { Array(repeating: $0.loudness, count: $0.count) }.firstIndex { ending.reached(with: $0) }
        }
        #expect(end((30, 5), (5, 900), (12, 30)) == 44)                 // 空三秒，说半秒，停住：安静的第十份就是
        #expect(end((8, 900), (9, 40), (8, 900), (9, 40)) == nil)       // 每次停不到一秒
        #expect(end((60, 200)) == nil)                                  // 没人说话，风扇一直响
        #expect(end((8, 700), (1, 9000), (20, 700)) == nil)             // 说话的时候桌子响了一下
    }

    /// 下一句从停顿里听起。要重新听的那个词很短、后面更安静，也不跳过它。
    @Test func theNextSentenceStartsInThePause() {
        // 说到 1 秒，停到 1.6 秒，再说 0.2 秒，后面更安静
        let sound = (0..<40).map { Moment(start: Double($0) / 10, loudness: (10..<16).contains($0) ? 30 : $0 < 18 ? 900 : 5) }
        func next(after time: Double, before words: Double? = nil, given: Double = 4, closed: Bool = false) -> Double? { sound.next(after: time, before: words, given: given, closed: closed) }
        #expect(next(after: 1, before: 1.6).map((1..<1.6).contains) == true)
        #expect(next(after: 2.1) == 2.2)
        #expect(next(after: 1.55, before: 1.6) == 1.55)                         // 停得太短，挑不出来，就从说完的地方起
        #expect(next(after: 3.5, closed: true) == nil)                          // 关了，都听过了，后面不剩一秒
        #expect(next(after: 3.5, given: 3.9, closed: true) == 3.6)              // 关之前还有没给过的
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
