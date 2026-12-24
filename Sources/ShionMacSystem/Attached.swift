import Foundation
import ShionKit

/// 速问带上的一样东西：是什么、从哪来。发之前给用户看清楚带了什么，也能存进草稿。
public struct Attached: Codable, Equatable, Sendable {
    public enum Content: Codable, Equatable, Sendable {
        /// PNG，原来多大就多大。各家模型的上限不一样，要不要缩由服务端按模型定。
        case image(Data)
        /// 选中的那段。
        case selection(String)
        /// 整页正文。
        case page(String)
        /// 只有网址：正文这个浏览器不给。
        case address
        /// 剪贴板里的文字。
        case text(String)
        case files([URL])
    }
    public var content: Content
    /// 从哪个 App 来的，给用户看的名字。剪贴板里的不知道。
    public var app: String?
    /// 窗口或网页的标题。
    public var title: String?
    public var address: URL?
    public init(content: Content, app: String? = nil, title: String? = nil, address: URL? = nil) {
        self.content = content; self.app = app; self.title = title; self.address = address
    }
}

/// 没带成。用户自己取消的不算。
public struct AttachError: Error, Equatable, Sendable {
    /// `rawValue` 就是 `Problem.code`。带 `app` 的，`params` 里有那个 App 的名字。
    public enum Reason: String, CaseIterable, Sendable {
        case windowFailed = "window_failed"             // 选好的窗口没拍成，`error` 是系统给的代码
        case browserMissing = "browser_missing"         // 屏幕上没有开着的浏览器
        case browserUnsupported = "browser_unsupported" // `app` 不让别的 App 问，比如 Firefox
        case browserDenied = "browser_denied"           // 用户没让 Shion 问 `app`
        case browserSilent = "browser_silent"           // `app` 没回话，`error` 同上
        case pageMissing = "page_missing"               // `app` 开着，但没有打开网页
        case clipboardEmpty = "clipboard_empty"         // 剪贴板里没有能带的
    }
    public let problem: Problem
    init(_ reason: Reason, _ params: [String: String] = [:]) { problem = Problem(code: reason.rawValue, params: params) }
}
