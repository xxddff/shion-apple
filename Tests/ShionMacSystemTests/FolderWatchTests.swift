import Foundation
import Testing
@testable import ShionMacSystem

/// 真的文件夹，真的存盘。停笔算半秒。
@Suite(.timeLimit(.minutes(2))) struct FolderWatchTests {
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
        var watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(1) == ["新 第三章/稿子.txt"])
        let first = try #require(watch.folder.files["第三章/稿子.txt"])
        #expect(first.size == 9 && first.sha256 == "0beb181d05904bfd4cf96cf4f52b94dd574e56252e74aa50b554cfd79cd0c931")
        #expect(abs(first.modified.timeIntervalSinceNow) < 60)

        for i in 1...4 { try write("改到第 \(i) 遍", to: "第三章/稿子.txt"); try await Task.sleep(for: .milliseconds(100)) }
        #expect(await watch.next(1) == ["改 第三章/稿子.txt"])
        #expect(watch.folder.files["第三章/稿子.txt"]?.size == Data("改到第 4 遍".utf8).count)

        try files.moveItem(at: root.appending(path: "第三章"), to: root.appending(path: "第3章"))
        #expect(await watch.next(1) == ["搬 第三章/稿子.txt → 第3章/稿子.txt"])
        try files.removeItem(at: root.appending(path: "第3章"))
        #expect(await watch.next(1) == ["没 第3章/稿子.txt"])
    }

    /// 软件存盘的几种办法都是新的一版；从别处拿来换上的，另外报。
    @Test func tellsSavingFromSwapping() async throws {
        defer { try? files.removeItem(at: base) }
        let other = base.appending(path: "下载/稿子.txt")
        try files.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("下一周的".utf8).write(to: other)
        try files.setAttributes([.modificationDate: Date.now - 3600], ofItemAtPath: other.path)
        try write("第一稿", to: "稿子.txt")
        var watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(1) == ["新 稿子.txt"])

        try write("第二稿", to: "稿子.txt")
        #expect(await watch.next(1) == ["改 稿子.txt"])
        try write("第三稿", to: "稿子.txt", .atomic)
        #expect(await watch.next(1) == ["改 稿子.txt"])
        let aside = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
        try Data("第四稿".utf8).write(to: aside.appending(path: "稿子.txt"))
        _ = try files.replaceItemAt(root.appending(path: "稿子.txt"), withItemAt: aside.appending(path: "稿子.txt"))
        try files.removeItem(at: aside)
        #expect(await watch.next(1) == ["改 稿子.txt"])

        #expect(rename(other.path, root.appending(path: "稿子.txt").path) == 0)
        #expect(await watch.next(1) == ["换 稿子.txt"])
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

        // 开着的时候整个搬走，接着看新地方
        try files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: renamed, to: moved)
        try await Task.sleep(for: .seconds(1))
        try Data("三".utf8).write(to: moved.appending(path: "三.txt"))
        #expect(await watch.next(1) == ["新 三.txt"])
    }

    @Test func aFolderOutOfReachIsNotEmpty() async throws {
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path + "/锁着"); try? files.removeItem(at: base) }
        try write("一", to: "锁着/一.txt"); try write("二", to: "二.txt")
        try files.createDirectory(at: root.appending(path: "笔记.rtfd"), withIntermediateDirectories: true); try write("三", to: "笔记.rtfd/TXT.rtf")
        var watch = Watch(try WatchedFolder(root))
        #expect(await watch.next(2) == ["新 二.txt", "新 锁着/一.txt"])
        #expect(watch.last?.leftOut.mapValues(\.code) == ["笔记.rtfd": "is_package"])

        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path + "/锁着")
        try files.removeItem(at: root.appending(path: "二.txt"))
        #expect(await watch.next(1) == ["没 二.txt"])
        #expect(watch.last?.leftOut["锁着"]?.code == "folder_denied" && watch.folder.files.keys.sorted() == ["锁着/一.txt"])

        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path + "/锁着")
        try files.removeItem(at: root)
        while watch.last?.problem == nil { _ = await watch.step() }
        #expect(watch.last?.problem?.code == "folder_missing" && watch.folder.files.keys.sorted() == ["锁着/一.txt"])
    }
}

/// 一条条收，记下最后那次。
private struct Watch {
    private var updates: AsyncStream<FolderUpdate>.Iterator
    private(set) var last: FolderUpdate?, folder: WatchedFolder

    init(_ folder: WatchedFolder) { self.folder = folder; updates = folder.watch(quiet: .milliseconds(500)).makeAsyncIterator() }

    mutating func step() async -> [FolderChange] {
        guard let update = await updates.next() else { return [] }
        last = update; folder = update.folder
        return update.changes
    }

    /// 收够 `count` 个变化为止。
    mutating func next(_ count: Int) async -> [String] {
        var changes: [FolderChange] = []
        while changes.count < count { changes += await step() }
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
}
