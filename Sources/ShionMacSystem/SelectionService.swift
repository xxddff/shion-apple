import AppKit

/// 系统“服务”菜单里的“问 Shion”：在别的 App 里选中文字，右键点它或按快捷键，那段文字就送到这里。
/// 叫什么、收什么写在 Info.plist 的 NSServices 里，三种语言的叫法在 ServicesMenu.strings。
@MainActor final class SelectionService: NSObject {
    private let take: (Attached) -> Void
    init(take: @escaping (Attached) -> Void) { self.take = take }

    /// 名字要和 Info.plist 里的 NSMessage 一样。
    @objc func askShion(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = board.string(forType: .string), !text.isEmpty else { return }
        take(Attached(content: .selection(text), app: ThisMac.appsBehind.first?.localizedName))
    }
}

extension ThisMac {
    /// 用户在别的 App 里点了“问 Shion”就叫 `take`。启动时登记一次；Shion 没开着会先被打开，登记完马上就来。
    public static func onSelection(_ take: @escaping @MainActor (Attached) -> Void) {
        NSApplication.shared.servicesProvider = SelectionService(take: take)
    }
}
