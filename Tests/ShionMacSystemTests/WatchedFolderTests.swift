import Foundation
import Testing
@testable import ShionMacSystem

private let second = 1_000_000, minute = 60 * second, day = 1440 * minute
/// 早上九点。创建时间带零头，不是整秒，和这台 Mac 上新建的一样。
private let nine = 20_000 * day + 9 * 60 * minute, born = nine - 3 * day + 123_457

/// 假的文件夹：磁盘上有什么、读过谁，都在内存里。
private struct Desk {
    var folder = WatchedFolder(bookmark: Data())
    var disk: [String: (Seen, text: String)] = [:]
    var closed: [String] = []
    var reads: [String] = [], again: Int?, busy = 0
    /// 盘上发到几号了。
    private var number: UInt64 = 0

    /// 原地写，或者先写在旁边、写完马上换上来：created 给新的就是后一种。
    mutating func save(_ path: String, _ text: String, at now: Int, created: Int? = nil) {
        let old = disk[path]?.0
        number += 1
        disk[path] = (Seen(size: text.utf8.count, written: now, created: created ?? old?.created ?? now, touched: now,
                           placed: created == nil ? old?.placed ?? now : now + second, number: created == nil ? old?.number ?? number : number), text)
    }
    /// 从别处拿来：什么时候写的不变，什么时候放进来的变。
    mutating func put(_ path: String, _ file: (Seen, text: String), at now: Int) {
        number += 1
        disk[path] = file; disk[path]!.0.touched = now; disk[path]!.0.placed = now; disk[path]!.0.number = number
    }
    /// 在同一个文件夹里改名，不算重新放进来。
    mutating func rename(_ path: String, to new: String, at now: Int) {
        let file = disk.removeValue(forKey: path)!, folder = { ($0 as String).split(separator: "/").dropLast() }
        put(new, file, at: now)
        disk[new]!.0.number = file.0.number
        if folder(path) == folder(new) { disk[new]!.0.placed = file.0.placed }
    }

    mutating func look(at now: Int, unreadable: Set<String> = []) -> [String] {
        var reads: [String] = []
        let (changes, busy, again) = folder.take(disk.mapValues(\.0), closed: closed, now: now, quiet: 2 * minute) { path in
            reads.append(path)
            return unreadable.contains(path) ? nil : "sha:" + disk[path]!.text
        }
        self.reads = reads; self.again = again; self.busy = busy
        return changes.map {
            switch $0 {
            case .added(let file): "新 \(file.path)"
            case .changed(let file): "改 \(file.path) \(file.sha256.dropFirst(4))"
            case .moved(let from, let file): "搬 \(from) → \(file.path)"
            case .replaced(let file): "换 \(file.path) \(file.sha256.dropFirst(4))"
            case .gone(let file): "没 \(file.path)"
            }
        }
    }

    /// 里面有一份三天前写的稿子，已经收过。
    static func withDraft(created: Int = born) -> Desk {
        var desk = Desk()
        desk.save("稿子.docx", "第一稿", at: born, created: created)
        #expect(desk.look(at: nine) == ["新 稿子.docx"])
        return desk
    }
}

@Suite struct WatchedFolderTests {
    @Test func whatHasNotChangedIsNotReadAgain() throws {
        var desk = Desk.withDraft()
        #expect(desk.look(at: nine + day) == [] && desk.reads == [] && desk.again == nil)
        // 存成 JSON，重开 App 之后也一样
        desk.folder = try JSONDecoder().decode(WatchedFolder.self, from: JSONEncoder().encode(desk.folder))
        #expect(desk.look(at: nine + 2 * day) == [] && desk.reads == [])
        #expect(desk.folder.files["稿子.docx"]?.modified == Date(timeIntervalSince1970: Double(born) / 1e6))
    }

    @Test func manySavesMakeOneVersion() {
        var desk = Desk.withDraft()
        for i in 0..<10 {
            let now = nine + i * minute
            desk.save("稿子.docx", "改到第 \(i) 遍", at: now)
            #expect(desk.look(at: now + 30 * second) == [] && desk.reads == [] && desk.again == now + 2 * minute)
        }
        #expect(desk.look(at: desk.again!) == ["改 稿子.docx 改到第 9 遍"])
        #expect(desk.look(at: nine + day) == [])
    }

    @Test func waitsForTheLastOneStillBeingWritten() {
        var desk = Desk()
        desk.save("甲.docx", "甲", at: nine); desk.save("乙.docx", "乙", at: nine + minute)
        #expect(desk.look(at: nine + minute) == [] && desk.busy == 2 && desk.again == nine + 3 * minute)
        #expect(desk.look(at: nine + 2 * minute) == ["新 甲.docx"] && desk.busy == 1 && desk.again == nine + 3 * minute)
        #expect(desk.look(at: nine + 3 * minute) == ["新 乙.docx"] && desk.busy == 0 && desk.again == nil)
    }

    @Test func aFileStillBeingCopiedInWaitsEvenIfItLooksOld() {
        var desk = Desk()
        desk.put("录像.mp4", (Seen(size: 6, written: born, created: born, touched: 0, placed: 0), "拷了一半"), at: nine)
        #expect(desk.look(at: nine + minute) == [] && desk.again == nine + 2 * minute)
        desk.put("录像.mp4", (Seen(size: 9, written: born, created: born, touched: 0, placed: 0), "拷完了"), at: nine + 90 * second)
        #expect(desk.look(at: nine + 210 * second) == ["新 录像.mp4"])
    }

    @Test func savingTheSameWordsAgainIsNotAVersion() {
        var desk = Desk.withDraft()
        desk.save("稿子.docx", "第一稿", at: nine)
        #expect(desk.look(at: nine + 2 * minute) == [] && desk.reads == ["稿子.docx"])
        #expect(desk.look(at: nine + day) == [] && desk.reads == [])
    }

    /// 三种存法：原地写；写在旁边再换上来，创建时间照抄；写在旁边再换上来，创建时间是新的。
    @Test(arguments: [nil, born, nine + 7]) func everyWayOfSavingIsANewVersion(created: Int?) {
        var desk = Desk.withDraft()
        desk.save("稿子.docx", "第二稿", at: nine, created: created)
        #expect(desk.look(at: nine + 2 * minute) == ["改 稿子.docx 第二稿"])
        // 换成了新的创建时间，以后照样认得
        desk.rename("稿子.docx", to: "定稿.docx", at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == ["搬 稿子.docx → 定稿.docx"])
    }

    @Test func anotherFileUnderTheSameNameIsAskedAboutOnce() {
        var desk = Desk.withDraft()
        desk.put("稿子.docx", (Seen(size: 9, written: nine - minute, created: nine - minute + 5, touched: 0, placed: 0), "下一周的"), at: nine + second)
        #expect(desk.look(at: nine + 3 * minute) == ["换 稿子.docx 下一周的"])
        #expect(desk.look(at: nine + day) == [])
        desk.save("稿子.docx", "接着改", at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == ["改 稿子.docx 接着改"])
        // 在这里另写了一份，改成它的名字，那就是用户自己定的新稿
        desk = .withDraft()
        desk.save("稿子 新.docx", "新稿", at: nine); desk.save("稿子 新.docx", "新稿改过", at: nine + minute)
        #expect(desk.look(at: nine + 3 * minute) == ["新 稿子 新.docx"])
        desk.rename("稿子 新.docx", to: "稿子.docx", at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == ["改 稿子.docx 新稿改过"])
        // 拿来的是同一份的旧版，或者一字不差的一份，就不用问
        desk = .withDraft()
        desk.put("稿子.docx", (Seen(size: 9, written: born - day, created: born, touched: 0, placed: 0), "更早的稿"), at: nine)
        #expect(desk.look(at: nine + 2 * minute) == ["改 稿子.docx 更早的稿"])
        desk.put("稿子.docx", (Seen(size: 9, written: born - 2 * day, created: 5, touched: 0, placed: 0), "更早的稿"), at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == [])
    }

    @Test func renamingAFolderReadsNothing() {
        var desk = Desk()
        for i in 1...3 { desk.save("第3周/讲义\(i).pdf", "讲义\(i)", at: born + i) }
        _ = desk.look(at: nine)
        for i in 1...3 { desk.rename("第3周/讲义\(i).pdf", to: "第三周/讲义\(i).pdf", at: nine) }
        #expect(desk.look(at: nine + minute) == [])
        #expect(desk.look(at: nine + 2 * minute) == (1...3).map { "搬 第3周/讲义\($0).pdf → 第三周/讲义\($0).pdf" } && desk.reads == [])
        #expect(desk.look(at: nine + 4 * minute) == [] && desk.again == nil && desk.folder.files.count == 3)
    }

    @Test func renamedAndStillBeingWritten() {
        var desk = Desk.withDraft()
        desk.rename("稿子.docx", to: "定稿.docx", at: nine)
        for i in 1...5 {
            desk.save("定稿.docx", "改到第 \(i) 遍", at: nine + i * minute)
            #expect(desk.look(at: nine + i * minute) == [])
        }
        #expect(desk.look(at: nine + 7 * minute, unreadable: ["定稿.docx"]) == [])
        #expect(desk.look(at: nine + 8 * minute) == ["搬 稿子.docx → 定稿.docx", "改 定稿.docx 改到第 5 遍"])
    }

    @Test func filesUnzippedTogetherAreNotMixedUp() {
        var desk = Desk()
        let packed = nine - day
        desk.save("甲.pdf", "甲", at: packed); desk.save("乙.pdf", "乙的", at: packed)
        _ = desk.look(at: nine)
        desk.rename("甲.pdf", to: "丁.pdf", at: nine); desk.rename("乙.pdf", to: "丙.pdf", at: nine)
        #expect(desk.look(at: nine + 2 * minute) == ["搬 甲.pdf → 丁.pdf", "搬 乙.pdf → 丙.pdf"].sorted { $0.suffix(5) < $1.suffix(5) })
        desk.disk = [:]
        desk.put("戊.pdf", (Seen(size: 12, written: packed, created: packed, touched: 0, placed: 0), "同一包里的"), at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == ["新 戊.pdf"])
        #expect(desk.look(at: nine + day + 4 * minute) == ["没 丁.pdf", "没 丙.pdf"].sorted())
    }

    /// 一批扫描图常常一样大，又是同一包解压出来的，从外面看一模一样。时间是整秒的、带零头的都有。
    @Test(arguments: [nine - day, born]) func twinsFromOneArchiveKeepTheirOwnContents(packed: Int) {
        for _ in 1...20 {
            var desk = Desk()
            for name in ["一", "二", "三"] { desk.save("\(name).png", name, at: packed) }
            _ = desk.look(at: nine)
            desk.disk["三.png"] = nil
            for name in ["一", "二"] { desk.rename("\(name).png", to: "扫描/\(name).png", at: nine) }
            desk.put("扫描/四.png", (Seen(size: 3, written: packed, created: packed, touched: 0, placed: 0), "四"), at: nine)
            let changes = desk.look(at: nine + 2 * minute)
            #expect(changes.prefix(2) == ["搬 一.png → 扫描/一.png", "搬 二.png → 扫描/二.png"] && desk.reads == ["扫描/四.png"])
            // 整秒的不拿创建时间认，所以四是新的，不是三改了名
            #expect(changes.contains("新 扫描/四.png") == (packed % second == 0))
            #expect(desk.folder.files.filter { $0.key != "三.png" }.mapValues(\.sha256) == desk.disk.mapValues { "sha:" + $0.text })
        }
    }

    /// 批量改名，前一份的名字让后一份占了。大小、时间都一样，只有编号露馅。
    @Test func twinsThatTookEachOthersNames() {
        var desk = Desk()
        for name in ["一", "二", "三"] { desk.save("\(name).png", name, at: nine - day) }
        _ = desk.look(at: nine)
        for (old, new) in [("一", "零"), ("二", "一"), ("三", "二")] { desk.rename("\(old).png", to: "\(new).png", at: nine) }
        #expect(Set(desk.look(at: nine + 2 * minute)) == ["新 零.png", "改 一.png 二", "改 二.png 三"])
        #expect(desk.look(at: nine + 4 * minute) == ["没 三.png"])
    }

    /// 有的盘不给编号，那就都读一遍。
    @Test func withoutNumbersEverythingIsRead() {
        var desk = Desk()
        for name in ["一", "二"] { desk.save("\(name).png", name, at: nine - day); desk.disk["\(name).png"]!.0.number = 0 }
        _ = desk.look(at: nine)
        for name in ["一", "二"] { desk.rename("\(name).png", to: "扫描/\(name).png", at: nine) }
        #expect(desk.look(at: nine + 2 * minute) == ["新 扫描/一.png", "新 扫描/二.png"] && desk.reads.count == 2)
        // 从别处换进来一份，大小和改动时间碰巧一样，创建时间不一样
        desk.put("扫描/一.png", (Seen(size: 3, written: nine - day, created: nine - 2 * day, touched: 0, placed: 0), "三"), at: nine + day)
        desk.disk["扫描/一.png"]!.0.number = 0
        #expect(desk.look(at: nine + day + 2 * minute).contains("换 扫描/一.png 三"))
    }

    /// 打开看看、加个标签、iCloud 腾空间把它移回云端，都只动了“状态”，不是新的一版，也不用再读。
    @Test func onlyLookingAtItChangesNothing() {
        var desk = Desk.withDraft()
        desk.disk["稿子.docx"]!.0.touched = nine + day
        #expect(desk.look(at: nine + day) == [] && desk.busy == 0 && desk.again == nil && desk.reads == [])
    }

    @Test func anEmptiedFileIsNeitherAVersionNorGone() {
        var desk = Desk.withDraft()
        desk.save("稿子.docx", "", at: nine); desk.save("刚建的.docx", "", at: nine)
        for i in 1...3 { #expect(desk.look(at: nine + i * 2 * minute) == [] && desk.busy == 0) }
        desk.save("稿子.docx", "重新写", at: nine + day)
        #expect(desk.look(at: nine + day + 2 * minute) == ["改 稿子.docx 重新写"])
    }

    /// 相机的卡、网络盘，时钟可能差好几个小时。
    @Test func aClockFarAheadDoesNotHoldEverythingUp() {
        var desk = Desk()
        desk.save("相机.jpg", "相机", at: nine + 9 * 60 * minute); desk.save("稿子.docx", "稿子", at: nine)
        #expect(desk.look(at: nine + minute) == ["新 相机.jpg"] && desk.again == nine + 2 * minute)
        #expect(desk.look(at: nine + 2 * minute) == ["新 稿子.docx"])
    }

    /// 日文的浊音有两种存法，看着一样。换了存法还是同一份，交出去的总是同一种。
    @Test func namesAreAlwaysSpelledTheSameWay() {
        var desk = Desk()
        let apart = "ガイド.pdf".decomposedStringWithCanonicalMapping, whole = "ガイド.pdf".precomposedStringWithCanonicalMapping
        desk.save(apart, "第一版", at: born)
        _ = desk.look(at: nine)
        #expect(desk.reads.first.map { Array($0.utf8) } == Array(apart.utf8))
        #expect(desk.folder.files[whole].map { Array($0.path.utf8) } == Array(whole.utf8))
    }

    @Test func aCopyIsAnotherFile() {
        var desk = Desk.withDraft()
        desk.put("稿子 副本.docx", desk.disk["稿子.docx"]!, at: nine)
        #expect(desk.look(at: nine + 2 * minute) == ["新 稿子 副本.docx"])
        // 旧稿改名留底，新稿用原来的名字：稿子还是那份稿子，留底的是另一份
        desk = .withDraft()
        desk.rename("稿子.docx", to: "稿子 旧.docx", at: nine); desk.save("稿子.docx", "第二稿", at: nine, created: nine)
        #expect(desk.look(at: nine + 2 * minute) == ["改 稿子.docx 第二稿", "新 稿子 旧.docx"].sorted { $0.dropFirst(2) < $1.dropFirst(2) })
    }

    @Test func goneOnlyAfterTwoLooks() {
        var desk = Desk.withDraft()
        let file = desk.disk.removeValue(forKey: "稿子.docx")!
        #expect(desk.look(at: nine) == [] && desk.again == nine + 2 * minute)
        desk.disk["稿子.docx"] = file
        #expect(desk.look(at: nine + 2 * minute) == [] && desk.again == nil)
        desk.disk = [:]
        // 刚看过一眼又看一眼，不算：软件可能删了旧的，正在写新的
        for i in 0...3 { #expect(desk.look(at: nine + day + i * second) == []) }
        #expect(desk.look(at: nine + day + 2 * minute) == ["没 稿子.docx"] && desk.again == nil && desk.folder.files.isEmpty)
        // “现在就收”的时候也一样
        desk = .withDraft()
        #expect(desk.folder.take([:], now: nine, quiet: 0) { _ in nil }.changes == [])
    }

    @Test func aFolderThatCannotBeOpenedKeepsItsFiles() {
        var desk = Desk()
        desk.save("第三周/讲义.pdf", "讲义", at: born); desk.save("目录.txt", "目录", at: born)
        _ = desk.look(at: nine)
        desk.disk = [:]; desk.closed = ["第三周/"]
        _ = desk.look(at: nine + day)
        #expect(desk.look(at: nine + 2 * day) == ["没 目录.txt"] && desk.again == nil)
        #expect(desk.folder.files.keys.sorted() == ["第三周/讲义.pdf"])
    }

    @Test func whatCannotBeReadIsTriedAgain() {
        var desk = Desk.withDraft()
        desk.save("稿子.docx", "第二稿", at: nine); desk.save("新的.docx", "新的", at: nine)
        #expect(desk.look(at: nine + 2 * minute, unreadable: ["稿子.docx", "新的.docx"]) == [])
        #expect(desk.look(at: nine + 3 * minute).sorted() == ["改 稿子.docx 第二稿", "新 新的.docx"].sorted())
    }

    /// 随便存、改名、拷贝、换掉、删掉，看的时机也随便。照着收到的变化一步步做，最后要和盘上一样。
    @Test func followingTheChangesGivesTheSameFolder() {
        for seed in 1...300 as ClosedRange<UInt64> {
            var dice = Dice(state: seed), desk = Desk(), library: [String: String] = [:], now = nine
            let names = ["甲.docx", "乙.docx", "丙/甲.docx", "丙/丁.docx"]
            func look(unreadable: Set<String> = []) {
                let disk = desk.disk
                let (changes, _, _) = desk.folder.take(disk.mapValues(\.0), now: now, quiet: 2 * minute) { unreadable.contains($0) ? nil : disk[$0]!.text }
                for change in changes {
                    switch change {
                    case .added(let file): #expect(library.updateValue(file.sha256, forKey: file.path) == nil)
                    case .changed(let file), .replaced(let file): #expect(library.updateValue(file.sha256, forKey: file.path) != file.sha256)
                    case .moved(let from, let file): #expect(library[file.path] == nil); library[file.path] = library.removeValue(forKey: from)
                    case .gone(let file): #expect(library.removeValue(forKey: file.path) != nil)
                    }
                }
            }
            for step in 0..<60 {
                now += dice.roll(200) * second + 1
                let path = names[dice.roll(4)], other = names[dice.roll(4)]
                switch dice.roll(9) {
                case 0, 1: desk.save(path, "第 \(step) 步", at: now)
                case 8: desk.put(path, (Seen(size: 3, written: nine, created: nine, touched: 0, placed: 0), "一样大 \(step)"), at: now)
                case 2: desk.save(path, "第 \(step) 步", at: now, created: now)
                case 3 where desk.disk[path] != nil && path != other: desk.rename(path, to: other, at: now)
                case 4 where path != other: desk.disk[path].map { desk.put(other, $0, at: now) }
                case 5: desk.put(path, (Seen(size: step + 1, written: now - day, created: now - day, touched: 0, placed: 0), "别处 \(step)"), at: now)
                case 6: desk.disk[path] = nil
                default: look(unreadable: [other])
                }
            }
            for _ in 1...3 { now += 3 * minute; look() }
            #expect(library == desk.disk.mapValues(\.text), "第 \(seed) 次")
            #expect(desk.folder.files.mapValues(\.sha256) == library && desk.folder.missing.isEmpty)
        }
    }

    @Test(arguments: [
        ("~$稿子.docx", true), ("~WRL0001.tmp", true), ("Word Work File D_12.TMP", true), ("稿子.docx", false), ("稿子.tex~", true),
        ("讲义.pdf.crdownload", true), ("讲义.pdf.download", true), ("讲义.pdf.part", true), ("讲义.part1.rar", false),
        ("论文.tex", false), ("论文.pdf", false), ("论文.bib", false), ("论文.aux", true), ("论文.synctex.gz", true), ("论文.run.xml", true), ("数据.gz", false),
        ("论文.log", true), ("论文.out", true), ("实验.log", false), ("slurm-12.out", false), ("tmp", false),
    ]) func leavesOutWhatOtherSoftwareLeavesBehind(name: String, skipped: Bool) {
        #expect(WatchedFolder.skips(name, beside: ["论文.tex", "论文.aux", "论文.log", "论文.out", "实验.log", "slurm-12.out"]) == skipped)
    }
}

/// 每次都一样的骰子，出了错能原样再来一遍。
private struct Dice {
    var state: UInt64
    mutating func roll(_ sides: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % sides
    }
}
