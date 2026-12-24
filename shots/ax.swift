// 走系统辅助功能看界面、替人按。用法：
//   ax tree <pid>            每个窗口里的每一样：角色、标识、名字、值、能不能按、焦点、在哪
//   ax frame <pid> <标识>    左 上 宽 高；同一个标识有几个，拿第一个
//   ax press <pid> <标识>    按下去
//   ax value <pid> <标识>
//   ax focused <pid>         键盘焦点在谁身上
//   ax menus <pid>           打开着的菜单里每一项
//   ax item <pid> <第几项>   打开着的菜单里那一项在哪
//   ax key <pid> <字母>      菜单栏里 ⌘字母 那一项能不能点
//   ax chips <pid>           草稿里的附件，一行一个
//   ax itemnamed <pid> <字|字>  打开着的菜单里，名字带这几个字的那一项在哪
//   ax bar <pid>             菜单栏左边和右上角各有什么
//   ax find <pid> <字>       名字、值里带这几个字的，各在哪
import ApplicationServices
import Foundation
let args = CommandLine.arguments, app = AXUIElementCreateApplication(pid_t(args[2]) ?? 0)
func value(_ e: AXUIElement, _ name: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
func string(_ e: AXUIElement, _ name: String) -> String {
    let v = value(e, name)
    return (v as? String) ?? (v as? NSAttributedString)?.string ?? (v as? NSNumber)?.stringValue ?? ""
}
func kids(_ e: AXUIElement) -> [AXUIElement] {
    let inside = (value(e, "AXChildren") as? [AXUIElement]) ?? []
    guard let menu = value(e, "AXShownMenu") else { return inside }          // 自己弹出来的菜单不算孩子，另外挂着
    return inside.contains { CFEqual($0, menu) } ? inside : inside + [menu as! AXUIElement]
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func walk(_ e: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Void) { visit(e, depth); guard depth < 70 else { return }; for c in kids(e) { walk(c, depth + 1, visit) } }
// 环境变量 WIN=quick 只看速问那块小面板，WIN=main 只看主窗，WIN=extra 看右上角那几个和它们弹出来的
let windows = ((value(app, "AXWindows") as? [AXUIElement]) ?? []).filter { w in
    let small = frame(w).height < 500 && frame(w).width < 700
    return switch ProcessInfo.processInfo.environment["WIN"] { case "quick": small; case "main": !small; case "extra": false; default: true }
} + (ProcessInfo.processInfo.environment["WIN"] == "extra" ? [value(app, "AXExtrasMenuBar")].compactMap { $0 as! AXUIElement? } : [])
func say(_ e: AXUIElement, _ depth: Int) -> String {
    let f = frame(e), text = ["AXTitle", "AXDescription", "AXValue", "AXHelp", "AXRoleDescription"].map { name in let s = string(e, name).replacingOccurrences(of: "\n", with: "⏎"); return s.isEmpty ? "" : "\(name.dropFirst(2))=\(s.prefix(110))" }.filter { !$0.isEmpty }.joined(separator: " ")
    let id = string(e, "AXIdentifier"), on = (value(e, "AXEnabled") as? Bool) == false ? " 不能按" : "", focus = (value(e, "AXFocused") as? Bool) == true ? " ★焦点" : ""
    return String(repeating: " ", count: depth) + "\(string(e, "AXRole").dropFirst(2))\(id.isEmpty ? "" : " #\(id)") \(text)\(on)\(focus) @\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
}
/// 标识写成 role:AXTextArea 就按角色找
func first(_ id: String) -> AXUIElement? {
    var hit: AXUIElement?
    let name = id.hasPrefix("role:") ? "AXRole" : "AXIdentifier", want = id.hasPrefix("role:") ? String(id.dropFirst(5)) : id
    for w in windows where hit == nil { walk(w) { e, _ in if hit == nil, string(e, name) == want { hit = e } } }
    return hit
}
switch args[1] {
case "tree": for w in windows { walk(w) { e, d in print(say(e, d)) } }
case "frame": if let e = first(args[3]) { let f = frame(e); print(Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)) }
case "press":
    guard let e = first(args[3]) else { print("没找到 \(args[3])"); exit(1) }
    print("按下 \(args[3])：\(AXUIElementPerformAction(e, "AXPress" as CFString) == .success ? "成" : "不成")")
case "value": if let e = first(args[3]) { print(string(e, "AXValue")) } else { print("没找到 \(args[3])") }
case "focused": if let v = value(app, "AXFocusedUIElement") { print(say(v as! AXUIElement, 0)) } else { print("没有焦点") }
case "menus":
    var seen = 0
    func menu(_ e: AXUIElement) { seen += 1; walk(e) { i, d in if string(i, "AXRole") == "AXMenuItem" { let t = string(i, "AXTitle"); print("  \((value(i, "AXEnabled") as? Bool) == false ? "灰" : "能点")｜\(t.isEmpty ? "────" : t)") } } }
    for c in kids(app) where string(c, "AXRole") == "AXMenu" { menu(c) }
    for w in windows { walk(w) { e, _ in if string(e, "AXRole") == "AXMenu" { menu(e) } } }
    if seen == 0 { print("  没有打开着的菜单") }
case "item":            // 打开着的菜单里第几项（不算分隔线）的正中间
    var rows: [AXUIElement] = []
    func gather(_ e: AXUIElement) { walk(e) { i, _ in if string(i, "AXRole") == "AXMenuItem", !string(i, "AXTitle").isEmpty { rows.append(i) } } }
    for c in kids(app) where string(c, "AXRole") == "AXMenu" { gather(c) }
    if rows.isEmpty { for w in windows { walk(w) { e, _ in if string(e, "AXRole") == "AXMenu" { gather(e) } } } }
    if let n = Int(args[3]), rows.indices.contains(n) { let f = frame(rows[n]); print(Int(f.midX), Int(f.midY), string(rows[n], "AXTitle")) } else { print("没有第 \(args[3]) 项") }
case "itemnamed":       // 打开着的菜单里，名字带这几个字（用 | 分开的任何一个）的那一项
    func hunt(_ e: AXUIElement) -> Bool {
        var hit = false
        walk(e) { i, _ in if !hit, string(i, "AXRole") == "AXMenuItem", args[3].split(separator: "|").contains(where: { string(i, "AXTitle").contains($0) }) { let f = frame(i); if f.width > 0 { hit = true; print(Int(f.midX), Int(f.midY), string(i, "AXTitle")) } } }
        return hit
    }
    let roots = kids(app).filter { string($0, "AXRole") == "AXMenu" } + windows + [value(app, "AXExtrasMenuBar"), value(app, "AXMenuBar")].compactMap { $0 as! AXUIElement? }
    if !roots.contains(where: hunt) { print("没有带“\(args[3])”的") }
case "bar":             // 菜单栏左边和右上角各有什么
    for (place, name) in [("左边", "AXMenuBar"), ("右上角", "AXExtrasMenuBar")] {
        guard let bar = value(app, name) else { print("  \(place)：没有"); continue }
        for i in kids(bar as! AXUIElement) { let f = frame(i); print("  \(place)｜\(string(i, "AXTitle"))｜\(string(i, "AXDescription"))｜\(string(i, "AXIdentifier"))｜\(Int(f.minX)) \(Int(f.minY)) \(Int(f.width)) \(Int(f.height))") }
    }
case "key":
    guard let bar = value(app, "AXMenuBar") else { print("没有菜单栏"); exit(1) }
    for top in kids(bar as! AXUIElement) { for m in kids(top) { for i in kids(m) where string(i, "AXMenuItemCmdChar") == args[3] && string(i, "AXMenuItemCmdModifiers") == "0" {
        print("\(string(top, "AXTitle")) > \(string(i, "AXTitle"))：\((value(i, "AXEnabled") as? Bool) == true ? "能点" : "灰的")") } } }
case "chips":
    var n = 0
    for w in windows { walk(w) { e, _ in let id = string(e, "AXIdentifier"); if string(e, "AXRole") == "AXButton", id.contains(".attachment.") || id.contains(".removeAttachment.") { if id.contains(".attachment.") { n += 1 }; let f = frame(e); print("  \(id.components(separatedBy: ".").suffix(2).joined(separator: "."))｜\(string(e, "AXDescription"))｜\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))") } } }
    print("  一共 \(n) 个附件")
case "find": for w in windows { walk(w) { e, d in if ["AXTitle", "AXDescription", "AXValue"].contains(where: { string(e, $0).contains(args[3]) }) { print(say(e, 0)) } } }
default: print("不认识 \(args[1])")
}
