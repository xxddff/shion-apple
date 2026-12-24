// 打字跟不跟手。用法：typing <pid> <标识> <打几个> <隔几毫秒>
// 真的一个个按键，每按一个就盯着输入框里的字数，看多久才变；同时另一条线一直问主线程，看它最久有多久没空答话。
import ApplicationServices
import Foundation
import Synchronization
let args = CommandLine.arguments, pid = pid_t(args[1])!, app = AXUIElementCreateApplication(pid), count = Int(args[3])!, gap = Double(args[4])! / 1000
func value(_ e: AXUIElement, _ name: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
func find(_ e: AXUIElement, _ depth: Int = 0) -> AXUIElement? {
    if value(e, "AXIdentifier") as? String == args[2] || (value(e, "AXRole") as? String == "AXTextArea" && args[2] == "text") { return e }
    guard depth < 70 else { return nil }
    for c in (value(e, "AXChildren") as? [AXUIElement]) ?? [] { if let hit = find(c, depth + 1) { return hit } }
    return nil
}
guard var input = ((value(app, "AXWindows") as? [AXUIElement]) ?? []).lazy.compactMap({ find($0) }).first else { print("没找到 \(args[2])"); exit(1) }
// 标识在外面那层，字在里面的文本框
func area(_ e: AXUIElement) -> AXUIElement? { if value(e, "AXRole") as? String == "AXTextArea" { return e }; for c in (value(e, "AXChildren") as? [AXUIElement]) ?? [] { if let a = area(c) { return a } }; return nil }
input = area(input) ?? input
func letters() -> Int { (value(input, "AXNumberOfCharacters") as? Int) ?? ((value(input, "AXValue") as? String)?.count ?? -1) }
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
let stop = Atomic<Bool>(false), worst = Mutex<[Double]>([])
let watcher = Thread { while !stop.load(ordering: .relaxed) { let t = now(); _ = value(app, "AXFocusedWindow"); let d = now() - t; worst.withLock { $0.append(d) }; usleep(2000) } }
watcher.start()
let codes: [CGKeyCode] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37]       // a b c d e f g h i j k l
var waits: [Double] = [], began = letters(), start = now()
for i in 0..<count {
    let t = now()
    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: codes[i % codes.count], keyDown: down)!; e.flags = []; e.post(tap: .cghidEventTap) }
    if gap > 0 {
        while letters() < began + i + 1, now() - t < 5 { usleep(500) }
        waits.append(now() - t); let rest = gap - (now() - t); if rest > 0 { usleep(UInt32(rest * 1e6)) }
    }
}
while letters() < began + count, now() - start < 60 { usleep(500) }
let all = now() - start
stop.store(true, ordering: .relaxed); usleep(20000)
let ms = { (v: Double) in String(format: "%.0f", v * 1000) }, sorted = waits.sorted(), stalls = worst.withLock { $0.sorted() }
if gap > 0 { print("按一个键到看见：中间值 \(ms(sorted[sorted.count / 2])) 毫秒，九成在 \(ms(sorted[sorted.count * 9 / 10])) 以内，最久 \(ms(sorted.last!))") }
print("一口气 \(count) 个字用了 \(ms(all)) 毫秒，到最后有 \(letters() - began) 个；主线程最久 \(ms(stalls.last ?? 0)) 毫秒没空，超过 50 毫秒的有 \(stalls.filter { $0 > 0.05 }.count) 次，加起来 \(ms(stalls.filter { $0 > 0.05 }.reduce(0, +))) 毫秒")
