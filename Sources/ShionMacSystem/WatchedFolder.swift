import Foundation

/// 连上的一个文件夹，和上次看到里面有什么。由调用者存着，下次从这里接着看。
public struct WatchedFolder: Codable, Equatable, Sendable {
    /// 系统的书签，文件夹改了名、搬了地方也找得到。
    var bookmark: Data
    /// 收过的，按从文件夹算起的路径，比如“第三周/讲义.pdf”。
    public internal(set) var files: [String: FolderFile] = [:]
    /// 上一轮就没看到的。
    var missing: Set<String> = []
}

/// 收下的一份文件。
public struct FolderFile: Codable, Equatable, Sendable {
    public let path: String, size: Int, sha256: String
    /// 从 1970 年算起的微秒。用整数，存成 JSON 再读回来才一点不差。
    let written: Int, created: Int, touched: Int
    public var modified: Date { Date(timeIntervalSince1970: Double(written) / 1_000_000) }
}

public enum FolderChange: Equatable, Sendable {
    case added(FolderFile)
    case changed(FolderFile)
    /// 改了名，或者在文件夹里换了地方。内容也改了的，紧跟着还有一个 `changed`。
    case moved(from: String, FolderFile)
    /// 名字没变，却是早就写好、从别处拿来换上的另一份。问过用户才能当成新的一版。
    case replaced(FolderFile)
    /// 不在了，给的是最后那次的样子。文件库里的不要动。
    case gone(FolderFile)
}

/// 这一轮扫到的一份，还没读内容。时间都是微秒。
struct Seen: Equatable, Sendable {
    var size: Int, written: Int, created: Int
    /// 最近一次动它，改名、搬进来也算。拷来的、解压出来的，改动时间是老的，停没停笔要看这个。
    var touched: Int
    /// 什么时候放进这个文件夹的。在同一个文件夹里改名不算。
    var placed: Int
}

extension WatchedFolder {
    /// 拿这一轮扫到的和上次的比，再记下新的样子。
    /// - closed: 这一轮打不开的子文件夹，里面的照旧，不算没了。
    /// - read: 给内容的 SHA-256。只有非读不可的才叫它；读不了就给空，下一轮再说。
    /// - Returns: 变化；刚动过、还在等停笔的有几份；最晚什么时候要再扫一轮。
    mutating func take(_ seen: [String: Seen], closed: [String] = [], now: Int, quiet: Int, read: (String) -> String?) -> (changes: [FolderChange], busy: Int, again: Int?) {
        var changes: [FolderChange] = [], waiting: [Seen] = [], busy = 0, again: Int?
        var lost = files.filter { path, _ in seen[path] == nil && !closed.contains(where: path.hasPrefix) }

        for (path, new) in seen.filter({ files[$0.key]?.looksLike($0.value) != true || files[$0.key]?.touched != $0.value.touched }).sorted(by: { $0.key < $1.key }) {
            let old = files[path]
            guard now - new.touched >= quiet else {
                // 只动过、大小和时间没变的，多半是打开看了看，不算在等停笔里。可也得再读一遍：同一批里一样大的几份，可能互相顶了名字
                if old?.looksLike(new) != true { busy += 1 }
                waiting.append(new); again = max(again ?? 0, new.touched + quiet)
                continue
            }

            // 新名字先看是不是搬来的：存盘、改名都不动创建时间。解压出来的几份常是同一个整秒，还可能一样大，得读了内容才认得准
            let born = old == nil ? lost.values.filter { $0.created == new.created } : [], isShared = new.created % 1_000_000 == 0
            var from = isShared ? nil : born.first { $0.looksLike(new) } ?? born.first
            guard let sha = from?.looksLike(new) == true ? from?.sha256 : read(path) else { waiting.append(new); continue }
            if isShared { from = born.first { $0.sha256 == sha } }

            let file = FolderFile(path: path, size: new.size, sha256: sha, written: new.written, created: new.created, touched: new.touched)
            files[path] = file
            if let from { files[from.path] = nil; lost[from.path] = nil; changes.append(.moved(from: from.path, file)) }
            guard let last = old ?? from else { changes.append(.added(file)); continue }
            // 软件存盘就算换了一个文件，也是刚写完就换上来；早就写好、后来才放进来的，是用户从别处拿来的
            let isAnother = last.created != new.created && new.placed - new.written > 10_000_000
            if last.sha256 != sha { changes.append(isAnother ? .replaced(file) : .changed(file)) }
        }

        // 头一轮没看到的先记着：可能正好撞上存盘换文件的那一下，也可能是改了名、还在接着写
        for (path, old) in lost.sorted(by: { $0.key < $1.key }) where missing.contains(path) && !waiting.contains(where: { $0.created == old.created }) {
            files[path] = nil; lost[path] = nil; changes.append(.gone(old))
        }
        missing = Set(lost.keys)
        if !missing.isEmpty { again = max(again ?? 0, now + quiet) }
        return (changes, busy, again)
    }

    /// 看名字就知道不用收的：占着文件的记号、没下完的、编译出来的。存盘时一闪而过的临时文件不用列，它们等不到停笔。
    static func skips(_ name: String, beside names: Set<String>) -> Bool {
        if name.hasPrefix("~$") || leftovers.contains(where: name.lowercased().hasSuffix) { return true }
        // 这两样也可能是实验数据，旁边有同名的 .aux 才是 LaTeX 编译出来的
        return [".log", ".out"].contains(where: name.hasSuffix) && names.contains(name.dropLast(4) + ".aux")
    }

    private static let leftovers = [
        "~", ".tmp", ".temp", ".crdownload", ".download", ".part", ".partial",
        ".aux", ".bbl", ".bcf", ".blg", ".dvi", ".fdb_latexmk", ".fls", ".idx", ".ilg", ".ind", ".lof", ".lot", ".nav", ".run.xml",
        ".snm", ".synctex", ".synctex.gz", ".toc", ".vrb", ".xdv",
    ]
}

private extension FolderFile {
    /// 大小和改动时间都没变。
    func looksLike(_ seen: Seen) -> Bool { size == seen.size && written == seen.written }
}
