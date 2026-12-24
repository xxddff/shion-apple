// 在真 Mac 上量事实，不用正式代码。用法：facts <哪几节，逗号隔开> <工作目录> [外接盘挂载点]
import CoreServices
import CryptoKit
import Foundation
import UniformTypeIdentifiers

setvbuf(stdout, nil, _IONBF, 0)
let sections = Set(CommandLine.arguments[1].split(separator: ",").map(String.init))
let root = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
let fm = FileManager.default
let start = Date()
func say(_ text: String) { print(text) }
func pause(_ seconds: Double) { usleep(useconds_t(seconds * 1e6)) }
func stamp() -> String { String(format: "%7.2f", Date().timeIntervalSince(start)) }

@discardableResult func sh(_ line: String, quiet: Bool = false) -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/bash"); process.arguments = ["-c", line]
    process.standardOutput = pipe; process.standardError = pipe
    try! process.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    process.waitUntilExit()
    if process.terminationStatus != 0, !quiet { say("      ！\(process.terminationStatus)：\(line.prefix(120)) → \(text.prefix(300))") }
    return text
}

// MARK: 一份文件的几样标记

struct Facts {
    var ino: UInt64, birth: Double, mtime: Double, ctime: Double, added: Double?, size: Int, flags: UInt32, sha: String, xattrs: [String]
}
func seconds(_ t: timespec) -> Double { Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
func facts(_ url: URL, hash: Bool = true) -> Facts? {
    var st = stat()
    guard lstat(url.path, &st) == 0 else { return nil }
    let added = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate?.timeIntervalSince1970
    var names = [CChar](repeating: 0, count: 4096)
    let n = listxattr(url.path, &names, 4096, XATTR_NOFOLLOW)
    let xattrs = n > 0 ? names[0..<n].split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) } : []
    let sha = hash ? SHA256.hash(data: (try? Data(contentsOf: url)) ?? Data()).prefix(4).map { String(format: "%02x", $0) }.joined() : ""
    return Facts(ino: st.st_ino, birth: seconds(st.st_birthtimespec), mtime: seconds(st.st_mtimespec), ctime: seconds(st.st_ctimespec), added: added, size: Int(st.st_size), flags: st.st_flags, sha: sha, xattrs: xattrs)
}
func gap(_ x: Double) -> String { abs(x) < 0.0005 ? "0" : abs(x) >= 100 ? String(format: "%.0fs", x) : String(format: "%.3fs", x) }

/// 先放一份三天前写的 v1，再用 `change` 动它一下，看几样标记各变没变。
func style(_ name: String, in base: URL, file: String = "稿子.txt", old: Bool = true, after target: String? = nil, _ change: (URL, URL) throws -> Void) {
    let dir = base.appendingPathComponent(String(UUID().uuidString.prefix(6)))
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(file)
    try! Data("第一稿\n".utf8).write(to: url)
    if old { sh("touch -t 202612200900.33 '\(url.path)'") }                // 改动时间往前拨，创建时间也会跟着往前
    pause(1.1)
    let before = facts(url)!, t0 = Date().timeIntervalSince1970
    do { try change(url, dir) } catch { say("      ！\(name)：\(error)") }
    let t1 = Date().timeIntervalSince1970
    let end = dir.appendingPathComponent(target ?? file)
    let rest = (try? fm.contentsOfDirectory(atPath: dir.path))?.filter { $0 != end.lastPathComponent && $0 != ".DS_Store" }.sorted() ?? []
    guard let after = facts(end) else { say("| \(name) | 找不到了 | 旁边：\(rest)"); return }
    let recent = { (t: Double?) -> String in t.map { $0 >= t0 - 0.01 && $0 <= t1 + 1 ? "这时" : $0 > t1 + 1 ? "将来" : "老的" } ?? "没有" }
    say("| \(name) | 编号\(before.ino == after.ino ? "同" : "变") | 创建\(abs(before.birth - after.birth) < 1e-6 ? "同" : "变成\(recent(after.birth))") | 改动\(abs(before.mtime - after.mtime) < 1e-6 ? "同" : recent(after.mtime)) | 状态\(abs(before.ctime - after.ctime) < 1e-6 ? "同" : recent(after.ctime)) | 放进\(before.added == after.added ? "同" : recent(after.added)) | 放进减改动 \(after.added.map { gap($0 - after.mtime) } ?? "无") | 内容\(before.sha == after.sha ? "同" : "变") | \(Set(after.xattrs).subtracting(before.xattrs).sorted()) | 旁边 \(rest)")
}

func plainStyles(in base: URL) {
    style("原地写", in: base) { url, _ in let h = try FileHandle(forWritingTo: url); try h.truncate(atOffset: 0); try h.write(contentsOf: Data("第二稿，长一点\n".utf8)); try h.close() }
    style("Data.write(.atomic)", in: base) { url, _ in try Data("第二稿，长一点\n".utf8).write(to: url, options: .atomic) }
    style("replaceItemAt（NSDocument 的办法）", in: base) { url, _ in
        let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        let new = temp.appendingPathComponent(url.lastPathComponent)
        try Data("第二稿，长一点\n".utf8).write(to: new)
        _ = try fm.replaceItemAt(url, withItemAt: new)
        say("      临时目录 \(temp.path)"); try? fm.removeItem(at: temp)
    }
    style("先写 .tmp 再换名（Word 的办法）", in: base) { url, dir in
        try Data("第二稿，长一点\n".utf8).write(to: dir.appendingPathComponent("Word Work File D_1.tmp"))
        rename(url.path, dir.path + "/Word Work File L_1.tmp"); rename(dir.path + "/Word Work File D_1.tmp", url.path); unlink(dir.path + "/Word Work File L_1.tmp")
    }
    style("mv 改名", in: base, after: "定稿.txt") { url, dir in sh("mv '\(url.path)' '\(dir.path)/定稿.txt'") }
    style("别处的一份 mv 过来盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/x && touch -t 202612221000 ../旁/x && sleep 1 && mv -f ../旁/x '\(url.path)'") }
    style("cp 盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/x && touch -t 202612221000 ../旁/x && cp ../旁/x '\(url.path)'") }
    style("cp -p 盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/x && touch -t 202612221000 ../旁/x && cp -p ../旁/x '\(url.path)'") }
    style("touch", in: base) { url, _ in sh("touch '\(url.path)'") }
}

// MARK: 甲　各种存盘方式

if sections.contains("styles") {
    let base = root.appendingPathComponent("styles")
    say("\n######## 各种动法之后，几样标记各变没变（本机 APFS）"); plainStyles(in: base)
    style("vim 默认", in: base) { url, _ in sh("vim -u NONE -es -c '%s/第一稿/第二稿，长一点/' -c 'wq' '\(url.path)' < /dev/null; true") }
    style("vim 自带的设置", in: base) { url, _ in sh("vim -es -c '%s/第一稿/第二稿，长一点/' -c 'wq' '\(url.path)' < /dev/null; true") }
    style("文本编辑（真的开、改、存、关）", in: base) { url, _ in
        sh("osascript -e 'tell application \"TextEdit\"' -e 'open POSIX file \"\(url.path)\"' -e 'delay 1' -e 'set text of front document to \"第二稿，长一点\"' -e 'save front document' -e 'delay 1' -e 'close front document' -e 'end tell'"); pause(0.5)
    }
    style("文本编辑只打开看看", in: base) { url, _ in sh("osascript -e 'tell application \"TextEdit\"' -e 'open POSIX file \"\(url.path)\"' -e 'delay 2' -e 'close front document' -e 'end tell'"); pause(0.5) }
    style("访达双击打开看看", in: base) { url, _ in sh("open '\(url.path)'"); pause(3); sh("osascript -e 'tell application \"TextEdit\" to close front document'"); pause(0.5) }
    style("访达改名", in: base, after: "定稿.txt") { url, _ in sh("osascript -e 'tell application \"Finder\" to set name of (POSIX file \"\(url.path)\" as alias) to \"定稿.txt\"'") }
    style("只改大小写", in: base, file: "Draft.txt", after: "draft.txt") { url, dir in sh("mv '\(url.path)' '\(dir.path)/draft.txt'"); say("      目录里的名字：\((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])") }
    style("搬进子文件夹", in: base, after: "旧/稿子.txt") { url, dir in sh("mkdir '\(dir.path)/旧'; osascript -e 'tell application \"Finder\" to move (POSIX file \"\(url.path)\" as alias) to (POSIX file \"\(dir.path)/旧\" as alias)'") }
    style("上级文件夹改名", in: base, after: "新名/稿子.txt") { url, dir in sh("cd '\(dir.path)' && mkdir 旧名 && mv 稿子.txt 旧名/ && sleep 1.1"); let a = facts(dir.appendingPathComponent("旧名/稿子.txt"))!; sh("cd '\(dir.path)' && mv 旧名 新名"); let b = facts(dir.appendingPathComponent("新名/稿子.txt"))!; say("      只看改上级名字这一步：状态时间\(a.ctime == b.ctime ? "没变" : "变了")，放进时间\(a.added == b.added ? "没变" : "变了")") }
    style("访达就地复制一份，看那份副本", in: base, after: "稿子 copy.txt") { url, dir in
        sh("osascript -e 'tell application \"Finder\" to duplicate (POSIX file \"\(url.path)\" as alias)'"); pause(0.5)
        say("      目录里：\((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])")
    }
    for (name, verb) in [("访达搬来替换（同一块盘）", "move"), ("访达拷来替换（同一块盘）", "duplicate")] {
        style(name, in: base) { url, dir in
            sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/稿子.txt && touch -t 202612221000 ../旁/稿子.txt && sleep 1; osascript -e 'tell application \"Finder\" to \(verb) (POSIX file \"\(dir.deletingLastPathComponent().path)/旁/稿子.txt\" as alias) to (POSIX file \"\(dir.path)\" as alias) with replacing'"); pause(0.5)
        }
    }
    style("rsync -a 盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/稿子.txt && touch -t 202612221000 ../旁/稿子.txt && rsync -a ../旁/稿子.txt ./") }
    style("ditto 盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/稿子.txt && touch -t 202612221000 ../旁/稿子.txt && ditto ../旁/稿子.txt ./稿子.txt") }
    style("unzip -o 盖掉", in: base) { url, dir in sh("cd '\(dir.path)' && mkdir -p ../旁 && echo 别处的一份 > ../旁/稿子.txt && touch -t 202612221000 ../旁/稿子.txt && (cd ../旁 && zip -q ../x.zip 稿子.txt) && unzip -oq ../x.zip && rm ../x.zip") }
    style("git checkout 换成旧版", in: base) { url, dir in sh("cd '\(dir.path)' && git init -q . && git add . && git -c user.name=a -c user.email=a@example.com commit -qm 1 && echo 第二稿 > 稿子.txt && sleep 1.1 && git checkout -q -- 稿子.txt && rm -rf .git") }
    style("加标签", in: base) { url, _ in sh("xattr -w com.example.tag 1 '\(url.path)'") }
    style("删掉重建", in: base) { url, _ in unlink(url.path); try Data("第二稿，长一点\n".utf8).write(to: url) }

    say("\n######## 解压出来的一堆")
    let zipped = base.appendingPathComponent("zip"); try! fm.createDirectory(at: zipped, withIntermediateDirectories: true)
    sh("cd '\(zipped.path)' && mkdir 讲义 && for i in 1 2 3; do echo $i > 讲义/$i.pdf; done; touch -t 202612010900 讲义/*; zip -qr 讲义.zip 讲义; rm -r 讲义; open 讲义.zip"); pause(5)
    for i in 1...3 { if let f = facts(zipped.appendingPathComponent("讲义/\(i).pdf")) { say("系统自带的解压 \(i).pdf：创建 \(f.birth) 改动 \(f.mtime) 状态 \(gap(f.ctime - Date().timeIntervalSince1970)) 放进 \(gap((f.added ?? 0) - Date().timeIntervalSince1970)) \(f.xattrs)") } }

    say("\n######## 看着是一个文件、其实是文件夹的")
    for name in ["笔记.rtfd", "论文.pages", "数据.numbers", "讲稿.key", "讲义.pdf.download", "普通", "工程.xcodeproj", "书.epub", "长篇.scriv"] {
        let dir = base.appendingPathComponent(name); try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let v = try! URL(fileURLWithPath: dir.path).resourceValues(forKeys: [.isPackageKey, .isDirectoryKey, .isRegularFileKey, .contentTypeKey])
        say("\(name)：isPackage \(v.isPackage ?? false)，isDirectory \(v.isDirectory ?? false)，类型 \(v.contentType?.identifier ?? "?")")
    }
}

// MARK: 乙　大文件拷进来的时候

if sections.contains("copy"), CommandLine.arguments.count > 3 {
    say("\n######## 访达从别的盘拷一个大文件进来，边拷边看")
    let disk = URL(fileURLWithPath: CommandLine.arguments[3]), into = root.appendingPathComponent("copy"); try! fm.createDirectory(at: into, withIntermediateDirectories: true)
    sh("dd if=/dev/urandom of='\(disk.path)/录像.mp4' bs=1m count=1500 2>/dev/null; touch -t 202612010900 '\(disk.path)/录像.mp4'; sync")
    let target = into.appendingPathComponent("录像.mp4")
    let copying = Process(); copying.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    copying.arguments = ["-e", "tell application \"Finder\" to duplicate (POSIX file \"\(disk.path)/录像.mp4\" as alias) to (POSIX file \"\(into.path)\" as alias)"]
    try! copying.run()
    var last = "", stale = 0.0
    while copying.isRunning {
        if let f = facts(target, hash: false) {
            stale = max(stale, Date().timeIntervalSince1970 - f.ctime)
            let line = "大小 \(f.size / 1_000_000)MB 创建 \(Int(f.birth)) 改动 \(Int(f.mtime)) 状态 \(gap(f.ctime - Date().timeIntervalSince1970)) \(f.xattrs) 标志 \(String(f.flags, radix: 16))"
            if line != last { say("\(stamp()) \(line)"); last = line }
        } else if last != "没有" { say("\(stamp()) 还没有这个名字，目录里：\((try? fm.contentsOfDirectory(atPath: into.path)) ?? [])"); last = "没有" }
        pause(0.1)
    }
    if let f = facts(target, hash: false) { say("拷完：大小 \(f.size / 1_000_000)MB 创建 \(Int(f.birth)) 改动 \(Int(f.mtime)) 状态 \(gap(f.ctime - Date().timeIntervalSince1970)) 放进 \(gap((f.added ?? 0) - Date().timeIntervalSince1970))；拷的时候状态时间最久 \(gap(stale)) 没动") }
}

// MARK: 丙　FSEvents

final class Watch {
    var stream: FSEventStreamRef?, name: String, count = 0
    init(_ path: String, latency: Double, name: String, flags: Int = kFSEventStreamCreateFlagWatchRoot) {
        self.name = name
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, n, paths, flags, _ in
            let me = Unmanaged<Watch>.fromOpaque(info!).takeUnretainedValue()
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            me.count += 1
            say("  \(stamp()) [\(me.name)] " + (0..<n).prefix(6).map { "\(String(cString: list[$0]).split(separator: "/").suffix(3).joined(separator: "/")) 标志 0x\(String(flags[$0], radix: 16))" }.joined(separator: "；") + (n > 6 ? "……共 \(n) 条" : ""))
        }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags))
        FSEventStreamSetDispatchQueue(stream!, DispatchQueue(label: name))
        say("  \(stamp()) [\(name)] 开始 \(FSEventStreamStart(stream!))")
    }
    func stop() { FSEventStreamStop(stream!); FSEventStreamInvalidate(stream!); FSEventStreamRelease(stream!) }
}

if sections.contains("events") {
    say("\n######## FSEvents：只当叫醒用，每个目录一条，加上看着根目录")
    let base = root.appendingPathComponent("events"), dir = base.appendingPathComponent("论文"); try! fm.createDirectory(at: dir.appendingPathComponent("第三章"), withIntermediateDirectories: true)
    pause(1)
    let fast = Watch(dir.path, latency: 0.5, name: "半秒"), slow = Watch(dir.path, latency: 20, name: "二十秒"), missing = Watch(base.path + "/还没有的", latency: 0.5, name: "还没有的")
    pause(1)
    say("  \(stamp()) 每秒存一次，存五次"); for i in 0..<5 { try! Data("第 \(i) 遍".utf8).write(to: dir.appendingPathComponent("第三章/稿子.txt")); pause(1) }
    say("  \(stamp()) 开着文件一直写三秒，最后才关")
    let long = open(dir.path + "/录音.m4a", O_CREAT | O_WRONLY, 0o644); for _ in 0..<6 { write(long, "啊啊啊啊", 12); pause(0.5) }; say("  \(stamp()) 现在关"); close(long); pause(2)
    say("  \(stamp()) 加一个扩展属性"); sh("xattr -w com.example.tag 1 '\(dir.path)/录音.m4a'"); pause(1.5)
    say("  \(stamp()) 造出“还没有的”"); try! fm.createDirectory(at: base.appendingPathComponent("还没有的"), withIntermediateDirectories: true); pause(1.5)
    say("  \(stamp()) 再往里写"); try! Data("一".utf8).write(to: base.appendingPathComponent("还没有的/一.txt")); pause(1.5)
    say("  \(stamp()) 根目录改名"); rename(dir.path, base.path + "/论文 2"); pause(1.5)
    say("  \(stamp()) 改名之后往里写"); try! Data("二".utf8).write(to: base.appendingPathComponent("论文 2/二.txt")); pause(1.5)
    say("  \(stamp()) 上级目录改名"); rename(base.path, root.path + "/events2"); pause(1.5)
    say("  \(stamp()) 改回去"); rename(root.path + "/events2", base.path); rename(base.path + "/论文 2", dir.path); pause(1.5)
    say("  \(stamp()) 改回去之后往里写"); try! Data("三".utf8).write(to: dir.appendingPathComponent("三.txt")); pause(1.5)
    say("  \(stamp()) 整个删掉"); try! fm.removeItem(at: dir); pause(1.5)
    pause(max(0, 22 - 2)); [fast, slow, missing].forEach { $0.stop() }
    say("  二十秒的那条一共叫了 \(slow.count) 次")
}

// MARK: 丁　书签

func resolve(_ data: Data, _ label: String) {
    var stale = false
    let t = Date()
    do {
        let url = try URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
        say("  \(label)：找到 \(url.path)，要重做 \(stale)，里面 \((try? fm.contentsOfDirectory(atPath: url.path)) ?? ["读不了"])，用了 \(String(format: "%.1f", Date().timeIntervalSince(t) * 1000)) 毫秒")
    } catch { let e = error as NSError; say("  \(label)：找不到，\(e.domain) \(e.code) \((e.userInfo[NSUnderlyingErrorKey] as? NSError).map { "\($0.domain) \($0.code)" } ?? "")，用了 \(String(format: "%.1f", Date().timeIntervalSince(t) * 1000)) 毫秒") }
}

if sections.contains("bookmarks") {
    say("\n######## 书签")
    let base = root.appendingPathComponent("bookmarks"), dir = base.appendingPathComponent("论文"); try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try! Data("一".utf8).write(to: dir.appendingPathComponent("原来的.txt"))
    let data = try! dir.bookmarkData(); say("  书签 \(data.count) 字节")
    resolve(data, "没动过")
    rename(dir.path, base.path + "/论文 2026"); resolve(data, "改了名")
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true); try! Data("二".utf8).write(to: dir.appendingPathComponent("后来的.txt")); resolve(data, "改了名，原来的名字又新建了一个")
    try! fm.removeItem(at: dir); try! fm.createDirectory(at: root.appendingPathComponent("搬家"), withIntermediateDirectories: true); rename(base.path + "/论文 2026", root.path + "/搬家/论文 2026"); resolve(data, "搬到了别的文件夹")
    sh("osascript -e 'tell application \"Finder\" to delete (POSIX file \"\(root.path)/搬家/论文 2026\" as alias)'"); pause(1); resolve(data, "扔进了废纸篓")
    sh("rm -rf ~/.Trash/论文*"); resolve(data, "彻底删了")
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true); try! Data("三".utf8).write(to: dir.appendingPathComponent("重建的.txt")); resolve(data, "删了，原来的地方又建了一个")

    say("  —— 外接盘")
    let image = root.path + "/盘.dmg"
    sh("hdiutil create -quiet -size 60m -fs APFS -volname 外接盘 '\(image)' && hdiutil attach -quiet '\(image)' && mkdir -p '/Volumes/外接盘/论文' && echo 一 > '/Volumes/外接盘/论文/盘上的.txt'")
    let onDisk = URL(fileURLWithPath: "/Volumes/外接盘/论文"), whole = URL(fileURLWithPath: "/Volumes/外接盘")
    let data2 = try! onDisk.bookmarkData(), data3 = try! whole.bookmarkData()
    resolve(data2, "盘上的文件夹"); resolve(data3, "整块盘")
    let watch = Watch(onDisk.path, latency: 0.5, name: "盘上的"), all = Watch(whole.path, latency: 0.5, name: "整块盘"); pause(1)
    say("  \(stamp()) 正常推出"); sh("hdiutil detach '/Volumes/外接盘'"); pause(2); resolve(data2, "推出以后"); resolve(data3, "推出以后，整块盘"); say("  /Volumes 里：\((try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? [])")
    say("  \(stamp()) 再插上"); sh("hdiutil attach -quiet '\(image)'"); pause(2); resolve(data2, "再插上以后")
    say("  \(stamp()) 插上以后往里写"); try? Data("二".utf8).write(to: onDisk.appendingPathComponent("二.txt")); pause(2)
    say("  \(stamp()) 硬拔"); sh("hdiutil detach -force '/Volumes/外接盘'"); pause(2); resolve(data2, "硬拔以后")
    say("  留下一个同名的空文件夹（硬拔有时会这样）"); sh("sudo mkdir -p '/Volumes/外接盘/论文'"); resolve(data2, "只有同名的空文件夹"); resolve(data3, "只有同名的空文件夹，整块盘");
    sh("hdiutil attach -quiet '\(image)'"); pause(2); say("  再插上，/Volumes 里：\((try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? [])"); resolve(data2, "名字被占，盘挂到了别处"); resolve(data3, "名字被占，整块盘")
    watch.stop(); all.stop()
    sh("hdiutil detach -force '/Volumes/外接盘 1'; sudo rm -rf '/Volumes/外接盘'")
    sh("hdiutil create -quiet -size 60m -fs APFS -volname 外接盘 '\(root.path)/另一块.dmg' && hdiutil attach -quiet '\(root.path)/另一块.dmg' && mkdir -p '/Volumes/外接盘/论文' && echo 别的 > '/Volumes/外接盘/论文/另一块盘的.txt'"); resolve(data2, "另一块同名的盘，也有同名的文件夹"); sh("hdiutil detach -force '/Volumes/外接盘'")
    var known: [String: Any] = [:]
    if let v = URL.resourceValues(forKeys: [.volumeNameKey, .pathKey, .volumeURLKey, .volumeUUIDStringKey], fromBookmarkData: data2) { known = v.allValues.reduce(into: [:]) { $0[$1.key.rawValue] = $1.value } }
    say("  不找，直接从书签里读：\(known)")
}

// MARK: 戊　扫一万个文件、算一个大文件

func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
    let c = cpu(), t = Date(); let value = try work()
    say("  \(name)：\(String(format: "%.1f", Date().timeIntervalSince(t) * 1000)) 毫秒，处理器 \(String(format: "%.1f", (cpu() - c) * 1000)) 毫秒"); return value
}
func footprint() -> Double { var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Double(info.phys_footprint) / 1e6 }

if sections.contains("speed") {
    say("\n######## 扫一万个文件要多久")
    let base = root.appendingPathComponent("many")
    for d in 0..<100 { let dir = base.appendingPathComponent("文件夹\(d)"); try! fm.createDirectory(at: dir, withIntermediateDirectories: true); for i in 0..<100 { fm.createFile(atPath: dir.path + "/讲义\(i).pdf", contents: Data("\(d) \(i)".utf8)) } }
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey, .attributeModificationDateKey, .addedToDirectoryDateKey]
    func walk(_ dir: URL, _ keys: Set<URLResourceKey>, _ options: FileManager.DirectoryEnumerationOptions = .skipsHiddenFiles) throws -> Int {
        var n = 0
        for item in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: options) {
            let v = try item.resourceValues(forKeys: keys)
            if v.isDirectory == true { n += try walk(item, keys, options) } else if v.fileSize != nil { n += 1 }
        }
        return n
    }
    sh("sudo purge"); _ = try! measure("contentsOfDirectory，刚清掉缓存") { try walk(base, keys) }
    for i in 1...3 { let n = try! measure("contentsOfDirectory，第 \(i) 遍") { try walk(base, keys) }; if i == 1 { say("  一共 \(n) 个") } }
    _ = try! measure("contentsOfDirectory，不问是不是文件包") { try walk(base, keys.subtracting([.isPackageKey])) }
    _ = measure("enumerator") { var n = 0; for case let item as URL in fm.enumerator(at: base, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants])! { if (try? item.resourceValues(forKeys: keys))?.isRegularFile == true { n += 1 } }; return n }
    _ = measure("readdir 加 lstat") { () -> Int in var n = 0; for d in try! fm.contentsOfDirectory(atPath: base.path) { for f in try! fm.contentsOfDirectory(atPath: base.path + "/" + d) { var st = stat(); if lstat(base.path + "/" + d + "/" + f, &st) == 0 { n += 1 } } }; return n }

    say("\n######## 算一个 1 GB 文件的 SHA-256")
    let big = root.appendingPathComponent("大.bin"); sh("dd if=/dev/urandom of='\(big.path)' bs=1m count=1024 2>/dev/null; sudo purge")
    func hash(_ chunk: Int) throws -> SHA256.Digest { let h = try FileHandle(forReadingFrom: big); defer { try? h.close() }; var sha = SHA256(); while let part = try autoreleasepool(invoking: { try h.read(upToCount: chunk) }), !part.isEmpty { sha.update(data: part) }; return sha.finalize() }
    let before = footprint()
    _ = try! measure("一次读 1 MB，刚清掉缓存") { try hash(1 << 20) }; say("  内存 \(before) → \(footprint()) MB")
    _ = try! measure("一次读 1 MB，第二遍") { try hash(1 << 20) }
    for (name, qos) in [("utility", DispatchQoS.QoSClass.utility), ("background", .background)] { sh("sudo purge"); let done = DispatchSemaphore(value: 0); DispatchQueue.global(qos: qos).async { _ = try! measure("放在 \(name) 队列") { try hash(1 << 20) }; done.signal() }; done.wait() }
}

// MARK: 己　别的盘

if sections.contains("volumes") {
    for (kind, size) in [("ExFAT", "60m"), ("MS-DOS FAT32", "60m"), ("HFS+J", "60m")] {
        let image = root.path + "/\(kind.prefix(3)).dmg", name = "V" + kind.prefix(3).uppercased()
        sh("hdiutil create -quiet -size \(size) -fs '\(kind)' -volname \(name) '\(image)' && hdiutil attach -quiet '\(image)'")
        say("\n######## \(kind)，挂在 /Volumes/\(name)"); plainStyles(in: URL(fileURLWithPath: "/Volumes/\(name)/t"))
        let v = try? URL(fileURLWithPath: "/Volumes/\(name)").resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeUUIDStringKey])
        say("  本机的盘 \(v?.volumeIsLocal ?? false)，可移动 \(v?.volumeIsRemovable ?? false)，可推出 \(v?.volumeIsEjectable ?? false)，内置 \(String(describing: v?.volumeIsInternal))，编号 \(v?.volumeUUIDString ?? "没有")")
        let watch = Watch("/Volumes/\(name)", latency: 0.5, name: String(name)); pause(1); try? Data("一".utf8).write(to: URL(fileURLWithPath: "/Volumes/\(name)/一.txt")); pause(1.5); watch.stop()
        sh("hdiutil detach -force /Volumes/\(name)")
    }
}
if sections.contains("nets") {
    for path in CommandLine.arguments.dropFirst(4) {
        say("\n######## 网络盘 \(path)"); say(sh("mount | grep '\(path)'")); plainStyles(in: URL(fileURLWithPath: path).appendingPathComponent("t"))
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsLocalKey, .volumeUUIDStringKey, .volumeSupportsPersistentIDsKey]); say("  本机的盘 \(v?.volumeIsLocal ?? false)，编号 \(v?.volumeUUIDString ?? "没有")，编号长久 \(v?.volumeSupportsPersistentIDs ?? false)")
        let served = "/private/tmp/served/" + URL(fileURLWithPath: path).lastPathComponent
        try? Data("零".utf8).write(to: URL(fileURLWithPath: path + "/零.txt"))
        if let v = try? URL(fileURLWithPath: path + "/零.txt").resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .attributeModificationDateKey, .addedToDirectoryDateKey]) { say("  创建 \(String(describing: v.creationDate))，改动 \(String(describing: v.contentModificationDate))，状态 \(String(describing: v.attributeModificationDate))，放进 \(String(describing: v.addedToDirectoryDate))，现在 \(Date())") }
        let watch = Watch(path, latency: 0.5, name: URL(fileURLWithPath: path).lastPathComponent); pause(1)
        say("  \(stamp()) 从这边写"); try? Data("一".utf8).write(to: URL(fileURLWithPath: path + "/一.txt")); pause(2)
        say("  \(stamp()) 从那边写（当成别的电脑改的）"); sh("echo 二 > '\(served)/二.txt'"); pause(3)
        say("  这边看得到：\((try? fm.contentsOfDirectory(atPath: path)) ?? [])"); watch.stop()
        if let data = try? URL(fileURLWithPath: path + "/t").bookmarkData() { resolve(data, "网络盘上的文件夹"); sh("umount -f '\(path)' || sudo umount -f '\(path)'"); pause(1); resolve(data, "断开以后") }
    }
}
if sections.contains("eject") {
    say("\n######## 盯着的时候推出，会不会拖慢、推不出去")
    let image = root.path + "/推出.dmg"; try! fm.createDirectory(at: root, withIntermediateDirectories: true); sh("hdiutil create -quiet -size 60m -fs APFS -volname Eject '\(image)'")
    sh("hdiutil attach -quiet '\(image)'"); pause(12); sh("diskutil eject /Volumes/Eject")                // 头一次系统要建索引，不算
    for round in 1...6 { for (name, flags) in [("没人盯", -1), ("盯着，不看根目录", 0), ("盯着，也看根目录", kFSEventStreamCreateFlagWatchRoot)] {
        sh("hdiutil attach -quiet '\(image)' && mkdir -p /Volumes/Eject/论文 && echo \(round) > /Volumes/Eject/论文/一.txt"); pause(2)
        let watch = flags < 0 ? nil : Watch("/Volumes/Eject/论文", latency: 2, name: name, flags: flags); pause(1); let t = Date()
        let words = sh("diskutil eject /Volumes/Eject || { lsof /Volumes/Eject; sleep 2; echo 再推一次：; diskutil eject /Volumes/Eject || hdiutil detach -force /Volumes/Eject; }")
        say("  第 \(round) 轮，\(name)：\(String(format: "%.1f", Date().timeIntervalSince(t))) 秒，\(words)"); watch?.stop()
    } }
}

if sections.contains("dataless") {
    say("\n######## 不替用户下载：这个线程上关掉")
    say("  原来 \(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD))，关掉返回 \(setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF))，现在 \(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD))，SF_DATALESS 0x\(String(UInt32(SF_DATALESS), radix: 16))")
}
say("\n\(stamp()) 秒，完")
