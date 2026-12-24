// 占住 ⌥空格 不放，像旧版 Shion 还开着那样。用法：holdkey [占几秒]
import Carbon
var ref: EventHotKeyRef?
let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: 0x4F4C4420, id: 9), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
print("占住 ⌥空格：\(status == noErr ? "成" : "不成 \(status)")"); fflush(stdout)
RunLoop.main.run(until: Date(timeIntervalSinceNow: Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 60))
