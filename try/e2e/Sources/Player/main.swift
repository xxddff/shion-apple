// 放一个声音文件。用法：Player <文件> <设备名开头，- 是系统默认的> [几秒后开始]        打印第一个样本响起的时刻：开机以来的秒数
import AVFoundation
import Sound

let arguments = CommandLine.arguments
let player = try! DevicePlayer(URL(fileURLWithPath: arguments[1]), on: arguments[2], at: AVAudioTime.seconds(forHostTime: mach_absolute_time()) + (arguments.count > 3 ? Double(arguments[3])! : 1))
while player.began == 0 { usleep(20_000) }
print(String(format: "%.6f", player.began)); fflush(stdout)
player.done.wait()
