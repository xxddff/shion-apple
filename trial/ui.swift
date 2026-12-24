// 代替手和眼睛：念出窗口里的字和按钮，把光标移过去点，打字。走系统的辅助功能和键鼠事件。
// <谁> 是进程号。<找什么>：#编号（末尾 * 表示开头是它）、@角色（如 @AXTextArea）、别的当正则去对标题、说明和内容。
//   ui see <谁> [all]                念出每个窗口，all 连菜单栏
//   ui find|click|double|right|press <谁> <找什么>
//   ui wait|gone <谁> <找什么> <最多几秒>
//   ui watch <谁> <几秒>              字一变就念出来，带上第几秒
//   ui focus <谁>                    光标在哪一格
//   ui extras <谁>                   菜单栏右边它的图标在哪
//   ui at|move <x> <y>   ui drag <x1> <y1> <x2> <y2>   ui scroll <x> <y> <每次几行，正数往上> <几次>
//   ui hold <x> <y> <按住几秒>   ui under <x> <y> 那一点底下是什么   ui action <谁> <找什么> <AX 动作>
//   ui type <字>   ui key <键码> [cmd shift alt ctrl]   ui windows
import ApplicationServices
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
let began = Date()
func fail(_ why: String) -> Never { print(why); exit(1) }
_ = AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 2)        // 它卡住的时候别跟着等

// MARK: 看

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func string(_ element: AXUIElement, _ name: String) -> String {
    guard let value = attribute(element, name) else { return "" }
    if let text = value as? String { return text }
    if let text = value as? NSAttributedString { return text.string }
    if let number = value as? NSNumber { return number.stringValue }
    return ""
}
func flag(_ element: AXUIElement, _ name: String) -> Bool? { (attribute(element, name) as? NSNumber)?.boolValue }
func children(_ element: AXUIElement) -> [AXUIElement] { (attribute(element, "AXChildren") as? [AXUIElement]) ?? [] }
func frame(_ element: AXUIElement) -> CGRect {
    var point = CGPoint.zero, size = CGSize.zero
    if let value = attribute(element, "AXPosition") { _ = AXValueGetValue(value as! AXValue, .cgPoint, &point) }
    if let value = attribute(element, "AXSize") { _ = AXValueGetValue(value as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}
func brief(_ rect: CGRect) -> String { "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))" }

/// 从上到下、从里到外走一遍。visit 返回 false 就停。
var visited = 0
@discardableResult func walk(_ element: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
    visited += 1
    guard visited < 8000, visit(element, depth) else { return false }
    guard depth < 60 else { return true }
    for child in children(element) where !walk(child, depth + 1, visit) { return false }
    return true
}

let wordy = ["AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue", "AXFilename"]
func words(_ element: AXUIElement) -> [String] {
    var seen: [String] = []
    for name in wordy { let text = string(element, name); if !text.isEmpty, !seen.contains(text) { seen.append(text) } }
    return seen
}

func roots(_ pid: pid_t, menus: Bool) -> [AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    var all = (attribute(app, "AXWindows") as? [AXUIElement]) ?? []
    if all.isEmpty { all = children(app).filter { string($0, "AXRole") != "AXMenuBar" } }
    else { all = children(app).filter { string($0, "AXRole") == "AXMenu" } + all }          // 弹出来的菜单有时挂在 App 底下
    if menus {
        for name in ["AXMenuBar", "AXExtrasMenuBar"] { if let bar = attribute(app, name) { all.append(bar as! AXUIElement) } }
    }
    return all
}

func matches(_ element: AXUIElement, _ want: String) -> Bool {
    if want.hasPrefix("#") {
        let id = string(element, "AXIdentifier"), name = String(want.dropFirst())
        return name.hasSuffix("*") ? id.hasPrefix(String(name.dropLast())) : id == name
    }
    if want.hasPrefix("@") {
        let parts = want.dropFirst().split(separator: "/", maxSplits: 1).map(String.init)
        guard string(element, "AXRole") == parts[0] else { return false }
        return parts.count == 1 || words(element).contains { $0.range(of: parts[1], options: .regularExpression) != nil }
    }
    return words(element).contains { $0.range(of: want, options: .regularExpression) != nil }
}
let actable: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXLink", "AXTextField", "AXTextArea", "AXDockItem", "AXMenuBarItem", "AXDisclosureTriangle"]
/// 先挑能点的，没有再挑写着字的。
func find(_ pid: pid_t, _ want: String, menus: Bool = false) -> AXUIElement? {
    visited = 0
    var plain: AXUIElement?, hit: AXUIElement?
    for root in roots(pid, menus: menus) {
        walk(root) { element, _ in
            guard matches(element, want) else { return true }
            let box = frame(element)
            guard box.width > 0, box.height > 0 else { return true }
            if want.hasPrefix("@") || want.hasPrefix("#") || actable.contains(string(element, "AXRole")) { hit = element; return false }
            if plain == nil { plain = element }
            return true
        }
        if hit != nil { break }
    }
    return hit ?? plain
}
func describe(_ element: AXUIElement) -> String {
    let id = string(element, "AXIdentifier")
    var line = string(element, "AXRole").replacingOccurrences(of: "AX", with: "")
    if !id.isEmpty { line += " #" + id }
    let said = words(element).map { "「" + $0.replacingOccurrences(of: "\n", with: "⏎") + "」" }.joined(separator: " ")
    if !said.isEmpty { line += " " + said }
    let help = string(element, "AXHelp")
    if !help.isEmpty { line += " 提示「" + help + "」" }
    if flag(element, "AXEnabled") == false { line += " 灰的" }
    if flag(element, "AXFocused") == true { line += " 光标在这" }
    if flag(element, "AXSelected") == true { line += " 选中" }
    return line + " (" + brief(frame(element)) + ")"
}

// MARK: 动手

func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left, clicks: Int64 = 0) {
    guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
    if clicks > 0 { event.setIntegerValueField(.mouseEventClickState, value: clicks) }
    event.flags = []                                          // 不然会带上刚才按过的 ⌘
    event.post(tap: .cghidEventTap)
    pause(0.012)
}
func glide(to point: CGPoint, _ type: CGEventType = .mouseMoved) {
    let from = CGEvent(source: nil)?.location ?? .zero
    for step in 1...14 {
        let part = CGFloat(step) / 14
        mouse(type, CGPoint(x: from.x + (point.x - from.x) * part, y: from.y + (point.y - from.y) * part))
    }
}
func click(_ point: CGPoint, times: Int64 = 1, right: Bool = false) {
    glide(to: point); pause(0.15)
    for n in 1...times {
        mouse(right ? .rightMouseDown : .leftMouseDown, point, right ? .right : .left, clicks: n); pause(0.05)
        mouse(right ? .rightMouseUp : .leftMouseUp, point, right ? .right : .left, clicks: n); pause(0.05)
    }
}
func scroll(_ point: CGPoint, lines: Int32) {
    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
    event.location = point
    event.post(tap: .cghidEventTap)
    pause(0.03)
}
/// 离它最近的滚动区。
func scroller(_ element: AXUIElement) -> CGRect? {
    var now = element
    for _ in 0..<40 {
        guard let up = attribute(now, "AXParent") else { return nil }
        now = up as! AXUIElement
        if string(now, "AXRole") == "AXScrollArea" { return frame(now) }
    }
    return nil
}
/// 露出来的那块的正中。藏在滚动区外面的，像人一样滚过去。
func reach(_ element: AXUIElement) -> CGPoint {
    var turned = 0
    for _ in 0..<12 {
        let box = frame(element)
        guard let area = scroller(element), area.height > 0 else { break }
        if box.midY > area.minY + 4, box.midY < area.maxY - 4 { break }
        let center = CGPoint(x: area.midX, y: area.midY)
        if turned == 0 { glide(to: center) }
        for _ in 0..<4 { scroll(center, lines: box.midY >= area.maxY - 4 ? -2 : 2) }
        turned += 1; pause(0.25)
    }
    if turned > 0 { print("（不滚动看不见，滚了 \(turned) 下）") }
    let box = frame(element)
    return CGPoint(x: box.midX, y: box.midY)
}
/// 像人一样：先按住 ⌘，再敲字母，再松开。只给字母加个标记的话，系统会以为 ⌘ 一直按着。
let held: [(name: String, flag: CGEventFlags, code: CGKeyCode)] = [("cmd", .maskCommand, 55), ("shift", .maskShift, 56), ("alt", .maskAlternate, 58), ("ctrl", .maskControl, 59)]
func post(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
    event.flags = flags
    event.post(tap: .cghidEventTap)
    pause(0.03)
}
func key(_ code: CGKeyCode, _ names: [String]) {
    let with = held.filter { names.contains($0.name) }
    var flags: CGEventFlags = []
    for one in with { flags.insert(one.flag); post(one.code, true, flags) }
    post(code, true, flags); post(code, false, flags)
    for one in with.reversed() { flags.remove(one.flag); post(one.code, false, flags) }
}
func write(_ text: String) {
    for letter in text {
        let units = Array(String(letter).utf16)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event.post(tap: .cghidEventTap)
            pause(0.012)
        }
    }
}

// MARK: 从命令行来

func number(_ index: Int) -> Double { arguments.count > index ? Double(arguments[index]) ?? 0 : 0 }
func who() -> pid_t {
    guard arguments.count > 1, let pid = pid_t(arguments[1]), pid > 0 else { fail("没有这个进程") }
    return pid
}
func passed() -> String { String(format: "%.1f 秒", Date().timeIntervalSince(began)) }

switch arguments.first ?? "" {
case "see":
    for root in roots(who(), menus: arguments.contains("all")) {
        walk(root) { element, depth in
            let role = string(element, "AXRole")
            let quiet = words(element).isEmpty && string(element, "AXIdentifier").isEmpty && !actable.contains(role) && !["AXWindow", "AXSheet"].contains(role)
            if !quiet { print(String(repeating: " ", count: min(depth, 12)) + describe(element)) }
            return true
        }
    }
case "find":
    guard let hit = find(who(), arguments[2], menus: true) else { fail("没找到 \(arguments[2])") }
    print(describe(hit))
case "click", "double", "right":
    guard let hit = find(who(), arguments[2], menus: true) else { fail("没找到 \(arguments[2])") }
    let what = describe(hit), point = reach(hit)
    click(point, times: arguments[0] == "double" ? 2 : 1, right: arguments[0] == "right")
    print("点了 \(what) 在 \(Int(point.x)),\(Int(point.y))")
case "press":
    guard let hit = find(who(), arguments[2], menus: true) else { fail("没找到 \(arguments[2])") }
    print("按下 \(describe(hit))：\(AXUIElementPerformAction(hit, "AXPress" as CFString) == .success ? "成" : "不成")")
case "wait", "gone":
    let pid = who(), want = arguments[2], limit = number(3), appear = arguments[0] == "wait"
    while true {
        let hit = find(pid, want, menus: false)
        if appear, let hit { print("等到了，\(passed())：\(describe(hit))"); exit(0) }
        if !appear, hit == nil { print("没有了，\(passed())"); exit(0) }
        if Date().timeIntervalSince(began) > limit { fail("等了 \(passed())，\(appear ? "一直没有" : "一直还在") \(want)") }
        pause(0.12)
    }
case "watch":
    let pid = who(), limit = number(2), roles: Set<String> = ["AXStaticText", "AXButton", "AXMenuButton", "AXPopUpButton", "AXTextArea", "AXTextField", "AXSheet"]
    var last: [String] = []
    while Date().timeIntervalSince(began) < limit {
        visited = 0
        var now: [String] = []
        for root in roots(pid, menus: false) {
            walk(root) { element, _ in
                if roles.contains(string(element, "AXRole")) { now += words(element) }
                return true
            }
        }
        if now != last {
            let fresh = now.filter { !last.contains($0) }, gone = last.filter { !now.contains($0) }
            func brief(_ list: [String]) -> String { list.map { $0.count > 90 ? "\($0.prefix(60))…\($0.suffix(20))（\($0.count) 字）" : $0 }.joined(separator: " ¦ ").replacingOccurrences(of: "\n", with: "⏎") }
            if !fresh.isEmpty || !gone.isEmpty { print("[\(passed())] 多了 \(brief(fresh))" + (gone.isEmpty ? "" : "　　少了 \(brief(gone))")) }
            last = now
        }
        pause(0.08)
    }
case "focus":
    let app = AXUIElementCreateApplication(who())
    guard let hit = attribute(app, "AXFocusedUIElement") else { fail("没有光标") }
    print(describe(hit as! AXUIElement))
case "extras":
    let app = AXUIElementCreateApplication(who())
    guard let bar = attribute(app, "AXExtrasMenuBar") else { fail("菜单栏上没有它") }
    for item in children(bar as! AXUIElement) { print(describe(item)) }
case "at": click(CGPoint(x: number(1), y: number(2)), times: arguments.count > 3 ? Int64(number(3)) : 1)
case "move": glide(to: CGPoint(x: number(1), y: number(2)))
case "drag":
    let from = CGPoint(x: number(1), y: number(2)), to = CGPoint(x: number(3), y: number(4))
    glide(to: from); pause(0.3)
    mouse(.leftMouseDown, from, clicks: 1); pause(0.4)
    glide(to: CGPoint(x: from.x + 12, y: from.y + 6), .leftMouseDragged); pause(0.2)
    glide(to: to, .leftMouseDragged); pause(0.8)
    glide(to: CGPoint(x: to.x + 2, y: to.y + 1), .leftMouseDragged); pause(0.4)
    mouse(.leftMouseUp, to, clicks: 1)
case "scroll":
    let point = CGPoint(x: number(1), y: number(2))
    glide(to: point)
    for _ in 0..<max(1, Int(number(4))) { scroll(point, lines: Int32(number(3))) }
case "type": write(arguments.dropFirst().joined(separator: " "))
case "key": key(CGKeyCode(number(1)), Array(arguments.dropFirst(2)))
case "hold":
    let point = CGPoint(x: number(1), y: number(2))
    glide(to: point); pause(0.2)
    mouse(.leftMouseDown, point, clicks: 1); pause(max(0.1, number(3)))
    mouse(.leftMouseUp, point, clicks: 1)
case "under":
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(number(1)), Float(number(2)), &hit) == .success, let hit else { fail("那里什么都没有") }
    print(describe(hit))
case "action":
    guard let hit = find(who(), arguments[2], menus: true) else { fail("没找到 \(arguments[2])") }
    var names: CFArray?
    _ = AXUIElementCopyActionNames(hit, &names)
    print("它能做的：\((names as? [String])?.joined(separator: "、") ?? "没有")。\(arguments[3])：\(AXUIElementPerformAction(hit, arguments[3] as CFString) == .success ? "成" : "不成")")
case "windows":
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for window in list {
        let bounds = window["kCGWindowBounds"] as? [String: Any] ?? [:]
        func side(_ name: String) -> Int { (bounds[name] as? NSNumber)?.intValue ?? 0 }
        let layer = (window["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0, pid = (window["kCGWindowOwnerPID"] as? NSNumber)?.intValue ?? 0
        let id = (window["kCGWindowNumber"] as? NSNumber)?.intValue ?? 0
        print("\(layer) | \(window["kCGWindowOwnerName"] as? String ?? "") | \(pid) | \(id) | \(side("X")) \(side("Y")) \(side("Width")) \(side("Height")) | \(window["kCGWindowName"] as? String ?? "")")
    }
default: fail("不认识：\(arguments.joined(separator: " "))")
}
