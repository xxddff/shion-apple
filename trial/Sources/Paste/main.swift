import AppKit
import Prose

let markdown = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8), html = Prose.html(Prose.parse(markdown, finished: true))
print(html)
let board = NSPasteboard.general
board.clearContents()
print("放上剪贴板：", board.setString(html, forType: .html), board.setString(markdown, forType: .string))
