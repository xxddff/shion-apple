import AppKit
import Prose

let html = Prose.html(Prose.parse(try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8), finished: true))

/// 富文本框贴进来以后，每一行是什么。
@MainActor func lines(_ html: String) -> String {
    let board = NSPasteboard(name: .init("try-paste"))
    board.clearContents()
    board.setString("<meta charset=\"utf-8\">" + html, forType: .html)
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 800))
    view.readSelection(from: board)
    return view.string.debugDescription
}

_ = NSApplication.shared
for (name, html) in [
    ("现在这样", "<ol><li>写脚本：<pre><code>a = 1\nb = 2</code></pre></li><li>运行</li></ol>"),
    ("都套 p", "<ol><li><p>写脚本：</p><pre><code>a = 1\nb = 2</code></pre></li><li><p>运行</p></li></ol>"),
    ("前面加 br", "<ol><li>写脚本：<br><pre><code>a = 1\nb = 2</code></pre></li><li>运行</li></ol>"),
    ("字套 div", "<ol><li><div>写脚本：</div><pre><code>a = 1\nb = 2</code></pre></li><li>运行</li></ol>"),
    ("第二段", "<ol><li>写脚本：<p>第二段</p></li><li>运行</li></ol>"),
    ("第二段，都套 p", "<ol><li><p>写脚本：</p><p>第二段</p></li><li>运行</li></ol>"),
    ("列表里的引用", "<ul><li>写脚本：<blockquote><p>引用</p></blockquote></li><li>运行</li></ul>"),
    ("列表里的表格", "<ul><li>写脚本：<table border=\"1\"><tr><td>一</td><td>二</td></tr></table></li><li>运行</li></ul>"),
    ("段落后的代码", "<p>写脚本：</p><pre><code>a = 1\nb = 2</code></pre><p>运行</p>"),
] { print("\(name)：\(lines(html))") }

let board = NSPasteboard.general
board.clearContents()
print("放上剪贴板：", board.setString(html, forType: .html), board.setString("纯文字", forType: .string))
