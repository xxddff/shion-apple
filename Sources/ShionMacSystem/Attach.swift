import AppKit

extension ThisMac {
    /// 用户点一下能带上的，每样一个按钮。选中的文字从系统的“服务”来，见 `onSelection`。
    public enum Source: CaseIterable, Sendable {
        /// 系统的选取器出来，用户点一个窗口。
        case window
        /// 框一块。界面请用户按 ⌃⇧⌘4，框好就到；不想等了，取消这个任务。
        case area
        /// 正在看的网页。每个浏览器第一次会弹窗问用户。
        case page
        case clipboard
    }

    /// 去取一样。用户取消了就是空的。
    public static func attach(_ source: Source) async throws(AttachError) -> Attached? {
        switch source {
        case .window: try await Screen.window()
        case .area: try await Screen.area()
        case .page: try await Browser.page()
        case .clipboard: try Clipboard.read()
        }
    }

    /// 背后那些 App，从前到后。速问开着时最前面的 App 是自己，所以按窗口的前后找。
    static var appsBehind: [NSRunningApplication] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.filter { $0[kCGWindowLayer] as? Int == 0 }
            .compactMap { ($0[kCGWindowOwnerPID] as? pid_t).flatMap(NSRunningApplication.init(processIdentifier:)) }
            .filter { $0 != .current }
    }
}
