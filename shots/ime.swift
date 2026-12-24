// 打开并选中一种输入法。用法：ime <编号…>，最后一个是要用的，前面的先打开
import Carbon
for id in CommandLine.arguments.dropFirst() {
    let found = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true).takeRetainedValue() as! [TISInputSource]
    guard let source = found.first else { print("没有 \(id)"); continue }
    let on = TISEnableInputSource(source), used = id == CommandLine.arguments.last ? TISSelectInputSource(source) : 0
    print("\(id) 打开 \(on) 选中 \(used)")
}
let now = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
print("现在是", Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(now, kTISPropertyInputSourceID)).takeUnretainedValue())
