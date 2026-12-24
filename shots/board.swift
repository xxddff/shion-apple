// 往剪贴板里放东西，放法照着真的 App。用法：
//   board files <路径>…    和访达复制文件一样：文件地址，外加文件名
//   board table <png>      和 Numbers、Excel 复制几格一样：文字、表格，还带一张图
//   board image <png>      只有图，和系统截图一样
//   board text <字> | board empty | board types
import AppKit
let args = CommandLine.arguments, board = NSPasteboard.general
switch args[1] {
case "files":
    board.clearContents(); board.writeObjects(args.dropFirst(2).map { NSURL(fileURLWithPath: $0) })
    board.setString(args.dropFirst(2).map { ($0 as NSString).lastPathComponent }.joined(separator: "\r"), forType: .string)
case "table":
    let png = try! Data(contentsOf: URL(fileURLWithPath: args[2])), tiff = NSBitmapImageRep(data: png)!.tiffRepresentation!, words = "组\tn\t平均\n对照\t24\t12.4\n实验\t24\t13.9"
    board.declareTypes([.string, .tabularText, .html, .png, .tiff], owner: nil)
    board.setString(words, forType: .string); board.setString(words, forType: .tabularText); board.setString("<table><tr><td>组</td><td>n</td></tr></table>", forType: .html)
    board.setData(png, forType: .png); board.setData(tiff, forType: .tiff)
case "image":
    let png = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
    board.declareTypes([.png, .tiff], owner: nil); board.setData(png, forType: .png); board.setData(NSBitmapImageRep(data: png)!.tiffRepresentation!, forType: .tiff)
case "text": board.clearContents(); board.setString(args[2], forType: .string)
case "empty": board.clearContents()
default: print("剪贴板里有：\((board.types ?? []).map(\.rawValue).joined(separator: " "))")
}
