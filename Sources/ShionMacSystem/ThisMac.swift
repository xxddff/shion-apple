import AppKit
import Network
import ShionKit
import SystemConfiguration

@MainActor public enum ThisMac {
    /// 配对时报给服务端的名字，用户在设备列表里认得出是哪台。
    public static var name: String { SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac" }
}

extension Shion {
    /// App 里用的那一个：凭据在钥匙串，草稿在“应用程序支持”，睡醒和换网络马上重连，退出前落盘。
    public static func onThisMac() -> Shion {
        let folder = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Shion")
        let shion = Shion(keys: LoginKeychain(), shelf: Shelf(folder: folder)) { HTTPServer(base: $0.address, token: $0.token, headers: $0.headers) }
        shion.followThisMac()
        return shion
    }

    func followThisMac() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnect() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        Task { [weak self] in
            var last: NWPath?
            for await path in NWPathMonitor() {
                // 开头那一次只是告诉现在是什么样
                if let last, last != path, path.status == .satisfied { self?.reconnect() }
                last = path
            }
        }
    }
}
