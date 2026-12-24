import AppKit
import Prose

/// 用法：Paste <文件> [断开]。把 HTML 放上剪贴板；写了“断开”就在代码前后把列表断开。
let markdown = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
var html = Prose.html(Prose.parse(markdown, finished: true))
if CommandLine.arguments.count > 2 {
    var next = 1
    html = html.replacing(/<pre>.*?<\/pre><\/li>/.dotMatchesNewlines()) { match in
        next += 1
        return "</li></ol>" + match.output.dropLast(5) + "<ol start=\"\(next)\">"
    }
}
print(html)
let board = NSPasteboard.general
board.clearContents()
if CommandLine.arguments.count > 3 {
    // 苹果的 App 拿 RTF，别的拿原来那份 HTML
    let time = ContinuousClock().measure {
        let text = NSAttributedString(html: Data(html.utf8), documentAttributes: nil)!
        board.setData(text.rtf(from: NSRange(location: 0, length: text.length)), forType: .rtf)
    }
    html = Prose.html(Prose.parse(markdown, finished: true))
    print("转 RTF 用了 \(time)")
}
print("放上剪贴板：", board.setString(html, forType: .html), board.setString(markdown, forType: .string), board.types!.map(\.rawValue))
