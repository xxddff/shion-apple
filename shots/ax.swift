// 走系统辅助功能，看按钮对外叫什么、按下去。用法：ax list <pid> | ax press <pid> <标识> | ax texts <pid>
import ApplicationServices
import Foundation
let args = CommandLine.arguments, app = AXUIElementCreateApplication(pid_t(args[2])!)
func value(_ e: AXUIElement, _ name: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
func string(_ e: AXUIElement, _ name: String) -> String { (value(e, name) as? String) ?? (value(e, name) as? NSAttributedString)?.string ?? "" }
func walk(_ e: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement) -> Void) { visit(e); guard depth < 60 else { return }; for c in (value(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(c, depth + 1, visit) } }
func inside(_ e: AXUIElement) -> String { var out: [String] = []; for c in (value(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(c) { if string($0, "AXRole") == "AXStaticText" { out.append(string($0, "AXValue")) } } }; return out.joined(separator: "·") }
let windows = (value(app, "AXWindows") as? [AXUIElement]) ?? []
switch args[1] {
case "list":
    for w in windows { print("窗口：\(string(w, "AXTitle"))"); walk(w) { e in
        guard ["AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox"].contains(string(e, "AXRole")) else { return }
        print("  \(string(e, "AXRole").dropFirst(2)) 标识[\(string(e, "AXIdentifier"))] 标题[\(string(e, "AXTitle"))] 说明[\(string(e, "AXDescription"))] 标签[\(string(e, "AXLabel"))] 帮助[\(string(e, "AXHelp"))] 里面的字[\(inside(e))]") } }
case "press":
    var hit: AXUIElement?
    for w in windows { walk(w) { if hit == nil, string($0, "AXIdentifier") == args[3] { hit = $0 } } }
    guard let hit else { print("没找到 \(args[3])"); exit(1) }
    print("按下 \(args[3])：\(AXUIElementPerformAction(hit, "AXPress" as CFString) == .success ? "成" : "不成")")
default:
    for w in windows { walk(w) { if string($0, "AXRole") == "AXStaticText" { print(string($0, "AXValue")) } } }
}
