import Foundation
import Testing
@testable import ShionMacSystem

/// 真的文件夹，真的存盘。停笔算半秒。
@MainActor @Suite struct FolderWatchTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "shion-folder-" + UUID().uuidString), root: URL
    private let files = FileManager.default

    init() throws {
        root = base.appending(path: "论文")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func write(_ text: String, to path: String, _ options: Data.WritingOptions = []) throws {
        let file = root.appending(path: path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: options)
    }

    @Test func followsAFileThroughItsLife() async throws {
        defer { try? files.removeItem(at: base) }
        try write("第一稿", to: "第三章/稿子.txt"); try write("", to: "空的.txt"); try write("锁", to: "~$稿子.docx"); try write("藏着的", to: ".DS_Store")
        let watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(1) == ["新 第三章/稿子.txt"])
        let first = try #require(watch.folder.files["第三章/稿子.txt"])
        #expect(first.size == 9 && first.sha256 == "0beb181d05904bfd4cf96cf4f52b94dd574e56252e74aa50b554cfd79cd0c931")
        #expect(abs(first.modified.timeIntervalSinceNow) < 60)
        #expect(watch.folder.url?.lastPathComponent == "论文")
        // 没有变化就不出声
        let heard = watch.heard
        try await Task.sleep(for: .seconds(2))
        #expect(watch.heard == heard)

        for i in 1...4 { try write("改到第 \(i) 遍", to: "第三章/稿子.txt"); try await Task.sleep(for: .milliseconds(100)) }
        #expect(await watch.next(1) == ["改 第三章/稿子.txt"])
        #expect(watch.folder.files["第三章/稿子.txt"]?.size == Data("改到第 4 遍".utf8).count)

        try files.moveItem(at: root.appending(path: "第三章"), to: root.appending(path: "第3章"))
        #expect(await watch.next(1) == ["搬 第三章/稿子.txt → 第3章/稿子.txt"])
        // 改了名又接着写，还是同一份
        try files.moveItem(at: root.appending(path: "第3章/稿子.txt"), to: root.appending(path: "第3章/定稿.txt")); try write("定稿", to: "第3章/定稿.txt")
        #expect(await watch.next(2) == ["搬 第3章/稿子.txt → 第3章/定稿.txt", "改 第3章/定稿.txt"])
        try files.removeItem(at: root.appending(path: "第3章"))
        #expect(await watch.next(1) == ["没 第3章/定稿.txt"])
    }

    /// 软件存盘的几种办法都是新的一版；从别处拿来换上的，另外报。
    @Test func tellsSavingFromSwapping() async throws {
        defer { try? files.removeItem(at: base) }
        let other = base.appending(path: "下载/稿子.txt"), draft = root.appending(path: "稿子.txt")
        try files.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("下一周的".utf8).write(to: other)
        try files.setAttributes([.modificationDate: Date.now - 3600], ofItemAtPath: other.path)
        try write("第一稿", to: "稿子.txt")
        let watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(1) == ["新 稿子.txt"])

        try write("第二稿", to: "稿子.txt")
        #expect(await watch.next(1) == ["改 稿子.txt"])
        try write("第三稿", to: "稿子.txt", .atomic)
        #expect(await watch.next(1) == ["改 稿子.txt"])
        let aside = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
        try Data("第四稿".utf8).write(to: aside.appending(path: "稿子.txt"))
        _ = try files.replaceItemAt(draft, withItemAt: aside.appending(path: "稿子.txt"))
        try files.removeItem(at: aside)
        #expect(await watch.next(1) == ["改 稿子.txt"])

        #expect(rename(other.path, draft.path) == 0)
        #expect(await watch.next(1) == ["换 稿子.txt"])
    }

    /// 同一包解压出来的，一样大、同一秒。对调了名字，或者换了地方，内容都不能记串。
    @Test func twinsAreNotMixedUp() async throws {
        defer { try? files.removeItem(at: base) }
        let packed = Date(timeIntervalSince1970: 1_700_000_000), one = root.appending(path: "一.png"), two = root.appending(path: "二.png")
        for name in ["一", "二"] {
            try write(name, to: name + ".png")
            try files.setAttributes([.creationDate: packed, .modificationDate: packed], ofItemAtPath: root.appending(path: name + ".png").path)
        }
        let watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(2) == ["新 一.png", "新 二.png"])
        let sha = watch.folder.files.mapValues(\.sha256)

        #expect(renamex_np(one.path, two.path, UInt32(RENAME_SWAP)) == 0)
        #expect(await watch.next(2) == ["改 一.png", "改 二.png"])
        #expect(watch.folder.files["二.png"]?.sha256 == sha["一.png"] && watch.folder.files["一.png"]?.sha256 == sha["二.png"])

        try files.createDirectory(at: root.appending(path: "扫描"), withIntermediateDirectories: true)
        for file in [one, two] { try files.moveItem(at: file, to: root.appending(path: "扫描/" + file.lastPathComponent)) }
        #expect(await watch.next(2) == ["搬 一.png → 扫描/一.png", "搬 二.png → 扫描/二.png"])
        #expect(watch.folder.files["扫描/二.png"]?.sha256 == sha["一.png"])
    }

    @Test func catchesUpAndFollowsTheFolderItself() async throws {
        defer { try? files.removeItem(at: base) }
        try write("一", to: "一.txt"); try write("二", to: "二.txt")
        var watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(2) == ["新 一.txt", "新 二.txt"])

        // 退出 App；没开着的时候文件夹改了名，里面也改过
        let saved = try JSONDecoder().decode(WatchedFolder.self, from: JSONEncoder().encode(watch.folder))
        let renamed = base.appending(path: "论文 2026"), moved = base.appending(path: "旧的/论文 2026")
        try files.moveItem(at: root, to: renamed)
        try Data("一一".utf8).write(to: renamed.appending(path: "一.txt"))
        watch = Watch(saved)
        #expect(await watch.next(1) == ["改 一.txt"])
        #expect(watch.folder.url?.lastPathComponent == "论文 2026")

        // 开着的时候整个搬走，接着看新地方。原来的名字又有了一个新文件夹，那是别的
        try write("别的", to: "别的.txt")
        try files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: renamed, to: moved)
        await watch.until { watch.folder.url?.path.contains("旧的") == true }
        try Data("三".utf8).write(to: moved.appending(path: "三.txt"))
        #expect(await watch.next(1) == ["新 三.txt"])
    }

    @Test func whatCannotBeOpenedIsNotGone() async throws {
        let locked = root.path + "/锁着"
        func mode(_ mode: Int, _ path: String) throws { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: path) }
        defer { try? mode(0o700, root.path); try? mode(0o700, locked); try? files.removeItem(at: base) }
        try write("一", to: "锁着/一.txt"); try write("二", to: "二.txt"); try write("三", to: "笔记.rtfd/TXT.rtf")
        let watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(2) == ["新 二.txt", "新 锁着/一.txt"])
        #expect(watch.last?.leftOut.mapValues(\.code) == ["笔记.rtfd": "is_package"])

        try mode(0, locked); try files.removeItem(at: root.appending(path: "二.txt"))
        #expect(await watch.next(1) == ["没 二.txt"])
        #expect(watch.last?.leftOut["锁着"]?.code == "read_denied")

        try write("四", to: "四.txt"); try mode(0, root.path)
        await watch.until { watch.last?.problem != nil }
        #expect(watch.last?.problem?.code == "read_denied")
        try mode(0o700, root.path); try mode(0o700, locked)
        #expect(await watch.next(1) == ["新 四.txt"])
        #expect(watch.last?.problem == nil && watch.folder.files.keys.sorted() == ["四.txt", "锁着/一.txt"])
    }

    @Test func aFolderInTheTrashIsNotEmpty() async throws {
        defer { try? files.removeItem(at: base) }
        try write("一", to: "一.txt")
        let watch = Watch(try WatchedFolder(root)), trash = base.appending(path: ".Trash")
        #expect(await watch.next(1) == ["新 一.txt"])
        try files.createDirectory(at: trash, withIntermediateDirectories: true)
        try files.moveItem(at: root, to: trash.appending(path: "论文"))
        await watch.until { watch.last?.problem != nil }
        #expect(watch.last?.problem?.code == "folder_missing" && watch.folder.files.count == 1)
        // 放回来就接着看
        try files.moveItem(at: trash.appending(path: "论文"), to: root)
        try write("二", to: "二.txt")
        #expect(await watch.next(1) == ["新 二.txt"])
        #expect(watch.last?.problem == nil && watch.folder.files.count == 2)
    }

    /// 访达拷大文件的时候，改动时间一直是老的，也可能中途停一下。
    @Test func waitsForACopyToFinish() async throws {
        defer { try? files.removeItem(at: base) }
        // 机器忙的时候，两次写之间也能隔上一秒
        let watch = Watch(try WatchedFolder(root), quiet: .seconds(3)), file = root.appending(path: "录像.mp4")
        await watch.until { watch.last != nil }
        for i in 1...10 {
            try Data(repeating: 7, count: i * 1000).write(to: file)
            try files.setAttributes([.modificationDate: Date.now - 86400], ofItemAtPath: file.path)
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(await watch.next(1) == ["新 录像.mp4"])
        #expect(watch.folder.files["录像.mp4"]?.size == 10000)
    }

    /// 刚存过，马上说得出有一份在等停笔，不是等满了才知道。
    @Test func saysRightAwayThatOneIsWaiting() async throws {
        defer { try? files.removeItem(at: base) }
        var updates = try WatchedFolder(root).watch(quiet: .seconds(60)).makeAsyncIterator()
        #expect(await updates.next()?.waiting == 0)
        try write("一", to: "一.txt")
        let saved = ContinuousClock.now
        #expect(await updates.next()?.waiting == 1)
        #expect(saved.duration(to: .now) < .seconds(10))
    }

    /// 用户说“现在就收”，或者正要问她这份稿子：不等停笔。
    @Test func takesEverythingRightAwayWhenAsked() async throws {
        defer { try? files.removeItem(at: base) }
        try write("一", to: "一.txt")
        var updates = try WatchedFolder(root).watch(quiet: .seconds(60)).makeAsyncIterator()
        let waiting = try #require(await updates.next())
        #expect(waiting.changes.isEmpty && waiting.waiting == 1)
        updates = waiting.folder.watch(quiet: .zero).makeAsyncIterator()
        #expect(await updates.next()?.changes.count == 1)
    }
}

/// 盯着，把收到的变化攒起来。
@MainActor private final class Watch {
    private(set) var last: FolderUpdate?, folder: WatchedFolder, heard = 0
    private var changes: [FolderChange] = [], task: Task<Void, Never>?

    init(_ folder: WatchedFolder, quiet: Duration = .milliseconds(500)) {
        self.folder = folder
        task = Task { [weak self] in
            for await update in folder.watch(quiet: quiet) { self?.last = update; self?.folder = update.folder; self?.changes += update.changes; self?.heard += 1 }
        }
    }
    deinit { task?.cancel() }

    /// 攒够 `count` 个，连同多出来的一起交。
    func next(_ count: Int) async -> [String] {
        await until { self.changes.count >= count }
        defer { changes = [] }
        return changes.map {
            switch $0 {
            case .added(let file): "新 \(file.path)"
            case .changed(let file): "改 \(file.path)"
            case .moved(let from, let file): "搬 \(from) → \(file.path)"
            case .replaced(let file): "换 \(file.path)"
            case .gone(let file): "没 \(file.path)"
            }
        }.sorted()
    }

    func until(_ met: () -> Bool) async {
        for _ in 0..<1500 { if met() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        Issue.record("等不到")
    }
}
