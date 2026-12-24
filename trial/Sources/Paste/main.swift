import AppKit
import Prose

/// 像在文本编辑里按 ⌘V 那样贴进来，看看成了什么。
@MainActor func paste(_ name: String, _ html: String, _ plain: String) throws {
    let board = NSPasteboard(name: .init("try-paste-\(name)"))
    board.clearContents()
    board.setString(html, forType: .html)
    board.setString(plain, forType: .string)
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 1100))
    view.isRichText = true
    view.appearance = NSAppearance(named: .aqua)
    print("== \(name) 认的类型：\(view.preferredPasteboardType(from: board.types!, restrictedToTypesFrom: nil)?.rawValue ?? "没有")，贴上：\(view.readSelection(from: board))")
    let text = view.textStorage!
    print(text.string)
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { a, range, _ in
        let font = a[.font] as? NSFont, style = a[.paragraphStyle] as? NSParagraphStyle
        let blocks = (style?.textBlocks ?? []).map { $0 is NSTextTableBlock ? "格" : "块" }.joined()
        print("  「\((text.string as NSString).substring(with: range).replacing("\n", with: "⏎").prefix(24))」 \(font?.fontName ?? "-") \(font?.pointSize ?? 0)\(a[.link].map { " 链接 \($0)" } ?? "")\(a[.strikethroughStyle] == nil ? "" : " 删除线") 表单\(style?.textLists.count ?? 0) \(blocks)")
    }
    view.sizeToFit()
    let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: picture)
    try picture.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(CommandLine.arguments[2])/\(name).png"))
}

let markdown = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let html = Prose.html(Prose.parse(markdown, finished: true))
print(html)
_ = NSApplication.shared
try paste("with", html, markdown)
try paste("without", String(html.dropFirst("<meta charset=\"utf-8\">".count)), markdown)
