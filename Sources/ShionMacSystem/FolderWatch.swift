import AppKit
import CryptoKit
import ShionKit

/// 盯着文件夹时交出来的一次消息。
public struct FolderUpdate: Equatable, Sendable {
    public var changes: [FolderChange] = []
    /// `changes` 都办妥了再存，下次从这里接着看。
    public var folder: WatchedFolder
    /// 刚动过、等停笔再收的有几份。
    public var waiting = 0
    /// 里面没收的几份，和为什么。
    public var leftOut: [String: Problem] = [:]
    /// 整个文件夹现在看不了。会自己一直再试，好了就空下来。
    public var problem: Problem?
}

/// `rawValue` 就是 `Problem.code`。
public enum FolderProblem: String, CaseIterable, Sendable {
    case missing = "folder_missing"             // 找不到文件夹：硬盘没接上，网络盘断了，或者删了
    case denied = "read_denied"                 // 系统不让读，可能是整个文件夹，也可能是里面的一份
    case notDownloaded = "not_downloaded"       // 还在云端，没下载到这台 Mac
    case isPackage = "is_package"               // 看着是一份文件，其实是文件夹，比如 .rtfd
}

extension WatchedFolder {
    /// 用户在系统的面板里选的那个。
    public init(_ url: URL) throws { self.init(bookmark: try url.bookmarkData()) }

    /// 上次看到它在哪里，里面的文件从这里找。只读书签里记着的，不碰磁盘，拔掉的盘也说得出名字。
    public var url: URL? { URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path.map { URL(filePath: $0, directoryHint: .isDirectory) } }

    /// 开始盯：先补上 App 没开着时的变化，以后停笔 `quiet` 收一版。不再取下一条（退出循环、取消 Task）就停。
    public func watch(quiet: Duration = .seconds(120)) -> AsyncStream<FolderUpdate> {
        AsyncStream { out in
            let bell = DispatchSemaphore(value: 0)
            // 读盘会卡住，网络盘断了能卡很久，所以单独占一个线程。别处只叫它的 cancel，那是哪个线程都能叫的
            nonisolated(unsafe) let thread = Thread { keepWatch(quiet / .seconds(1), bell, out) }
            thread.qualityOfService = .utility
            out.onTermination = { _ in thread.cancel(); bell.signal() }
            thread.start()
        }
    }

    private func keepWatch(_ quiet: Double, _ bell: DispatchSemaphore, _ out: AsyncStream<FolderUpdate>.Continuation) {
        // 还在云端的文件一读就会下载。在这个线程上关掉，读到就报错，不替用户下
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        // 盘拔掉、插上的时候，盘上的文件夹自己什么动静都没有
        let center = NSWorkspace.shared.notificationCenter
        let disks = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { center.addObserver(forName: $0, object: nil, queue: nil) { _ in bell.signal() } }
        defer { disks.forEach(center.removeObserver) }

        var folder = self, last: FolderUpdate?, stirrings: Stirrings?
        while !Thread.current.isCancelled {
            let wait: Double? = autoreleasepool {
                var update = FolderUpdate(folder: folder), wait: Double? = max(1, quiet / 2)        // 看不了就过一会儿再试
                do {
                    let root = try folder.locate()
                    // 先听着再扫，扫的时候改的才不会漏
                    if stirrings?.path != root.path { stirrings = Stirrings(in: root.path, atMostEvery: min(5, quiet / 4), bell) }
                    var look = Look()
                    try look.around(root)
                    let started = Date.now
                    var isCut = false
                    let (changes, busy, again) = folder.take(look.seen, closed: look.closed, now: started.micros, quiet: Int(quiet * 1e6)) { path in
                        // 头一回连上可能有几万份要读，隔几秒先交一次，中途退出也不用从头来
                        if Thread.current.isCancelled || started.timeIntervalSinceNow < -5 { isCut = true }
                        return isCut ? nil : look.read(path, in: root)
                    }
                    update.changes = changes; update.waiting = busy; update.leftOut = look.leftOut
                    wait = isCut ? 0 : again.map { Double($0) / 1e6 - Date.now.timeIntervalSince1970 }
                    // 网络盘上，别的电脑在子文件夹里改了什么，系统不来说一声，隔一阵自己看一遍
                    if try root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == false { wait = min(wait ?? .infinity, max(1, quiet * 5)) }
                } catch {
                    update.problem = Problem(FolderProblem(error))
                    stirrings = nil         // 盘插回来，还在老地方，也得重新听
                }
                update.folder = folder
                if !update.changes.isEmpty || update != last { out.yield(update) }
                update.changes = []; last = update
                return wait
            }
            _ = bell.wait(wallTimeout: wait.map { .now() + max(0, $0) } ?? .distantFuture)
        }
    }

    /// 找到它现在在哪里。改过名、搬过家的，顺手把书签换成新的。
    private mutating func locate() throws -> URL {
        var isStale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale)
        // 扔进废纸篓的也找得到，那就是不要了
        if url.pathComponents.contains(where: { $0.hasPrefix(".Trash") }) { throw CocoaError(.fileNoSuchFile) }
        // 盘换个地方挂上的时候，系统不说书签旧了
        if isStale || url.path != self.url?.path, let fresh = try? url.bookmarkData() { bookmark = fresh }
        return url
    }
}

/// 从头到尾扫一遍。
private struct Look {
    var seen: [String: Seen] = [:], closed: [String] = [], leftOut: [String: Problem] = [:]

    mutating func around(_ folder: URL, _ prefix: String = "") throws {
        let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(Seen.keys), options: .skipsHiddenFiles)
        let names = Set(items.map(\.lastPathComponent))
        for item in items where !WatchedFolder.skips(item.lastPathComponent, beside: names) {
            let path = prefix + item.lastPathComponent
            guard let values = try? item.resourceValues(forKeys: Seen.keys) else { continue }
            if values.isPackage == true { leftOut[path] = Problem(.isPackage) }
            else if values.isDirectory == true {
                do { try around(item, path + "/") } catch { closed.append(path + "/"); leftOut[path] = Problem(FolderProblem(error)) }
            } else if values.isRegularFile == true { seen[path] = Seen(values) }
        }
    }

    /// 一块块读着算，多大的文件都不占内存。读的时候又被改了，就不作数。
    mutating func read(_ path: String, in root: URL) -> String? {
        do {
            let file = try FileHandle(forReadingFrom: root.appending(path: path))
            defer { try? file.close() }
            var hash = SHA256()
            while let part = try autoreleasepool(invoking: { try file.read(upToCount: 1 << 20) }), !part.isEmpty {
                if Thread.current.isCancelled { return nil }
                hash.update(data: part)
            }
            guard seen[path] == Seen(try root.appending(path: path).resourceValues(forKeys: Seen.keys)) else { return nil }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch {
            let reason = FolderProblem(error)
            if reason != .missing { leftOut[path] = Problem(reason) }
            return nil
        }
    }
}

private extension Seen {
    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey,
                                            .attributeModificationDateKey, .addedToDirectoryDateKey, .fileIdentifierKey]

    /// 有的盘不记创建时间，有的不记什么时候放进来的。
    init(_ values: URLResourceValues) {
        let written = values.contentModificationDate?.micros ?? 0
        self.init(size: values.fileSize ?? 0, written: written, created: values.creationDate?.micros ?? 0,
                  touched: values.attributeModificationDate?.micros ?? written, placed: values.addedToDirectoryDate?.micros ?? written, number: values.fileIdentifier ?? 0)
    }
}

private extension Date {
    var micros: Int { Int((timeIntervalSince1970 * 1e6).rounded()) }
}

private extension FolderProblem {
    init(_ error: any Error) {
        let error = error as NSError
        self = switch Int32((error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0) { case EDEADLK: .notDownloaded; case EPERM, EACCES: .denied; default: .missing }
    }
}

private extension Problem {
    init(_ reason: FolderProblem) { self.init(code: reason.rawValue, params: [:]) }
}

/// 文件夹里有动静就按一下铃。不看它说了什么：漏了、几样合成一样了都不要紧，反正要重扫一遍。
private final class Stirrings {
    let path: String
    private let bell: DispatchSemaphore, queue = DispatchQueue(label: "org.shion.folder"), stream: FSEventStreamRef

    init?(in path: String, atMostEvery latency: Double, _ bell: DispatchSemaphore) {
        self.path = path; self.bell = bell
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(bell).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard let stream = FSEventStreamCreate(nil, { _, bell, _, _, _, _ in Unmanaged<DispatchSemaphore>.fromOpaque(bell!).takeUnretainedValue().signal() }, &context,
                                               [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }
    deinit { queue.sync { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}
