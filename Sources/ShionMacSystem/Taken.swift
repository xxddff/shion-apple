import Foundation
import ShionKit

/// 从别的 App 那里取来的一样东西：是什么、从哪来。界面看着它起名字，再用 `Talk.attach` 放进提问。
public struct Taken: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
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

    /// 放进提问的内容。文字的开头写明标题和网址，她看得出从哪来。`.files` 是空的，把那几份原件带上就行。
    public var data: Data? {
        let text: String
        switch content {
        case .image(let png): return png
        case .files: return nil
        case .selection(let words), .page(let words), .text(let words): text = words
        case .address: text = ""
        }
        let from = [title, address?.absoluteString].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n")
        return Data([from, text].filter { !$0.isEmpty }.joined(separator: "\n\n").utf8)
    }
    public var mediaType: String { if case .image = content { "image/png" } else { "text/plain" } }
}

/// 没带成。用户自己取消的不算。
public struct TakeError: Error, Equatable, Sendable {
    /// `rawValue` 就是 `Problem.code`。带 `app` 的，`params` 里有那个 App 的名字。
    public enum Reason: String, CaseIterable, Sendable {
        case windowFailed = "window_failed"             // 选好的窗口没拍成，`error` 是系统给的代码
        case browserMissing = "browser_missing"         // 屏幕上没有开着的浏览器
        case browserUnsupported = "browser_unsupported" // `app` 不让别的 App 问，比如 Firefox
        case browserDenied = "browser_denied"           // 用户没让 Shion 问 `app`
        case browserSilent = "browser_silent"           // `app` 没回话，`error` 同上
        case pageMissing = "page_missing"               // `app` 开着，但没有打开网页
        case pageChanged = "page_changed"               // 正在读的时候，`app` 换了一页
        case clipboardEmpty = "clipboard_empty"         // 剪贴板里没有能带的
    }
    public let problem: Problem
    init(_ reason: Reason, _ params: [String: String] = [:]) { problem = Problem(code: reason.rawValue, params: params) }
}
