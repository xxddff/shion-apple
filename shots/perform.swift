// 从别的进程叫一次服务。用法：perform <菜单里的名字> <文字>
import AppKit
let board = NSPasteboard.withUniqueName()
board.clearContents(); board.setString(CommandLine.arguments[2], forType: .string)
let began = Date()
print("NSPerformService 返回 \(NSPerformService(CommandLine.arguments[1], board))，用了 \(String(format: "%.2f", Date().timeIntervalSince(began))) 秒")
