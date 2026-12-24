// 映射着读的文件，被别的软件原地截短会怎样。用法：mapped <一个可以随便写的文件> <碰过|没碰过>
import Foundation

let file = URL(filePath: CommandLine.arguments[1]), size = 64 << 20
try Data(repeating: 7, count: size).write(to: file)
let data = try Data(contentsOf: file, options: .alwaysMapped)
if CommandLine.arguments[2] == "碰过" { print("截短以前读最后一个字节：\(data[size - 1])") }
let handle = try FileHandle(forWritingTo: file)
try handle.truncate(atOffset: 0); try handle.write(contentsOf: Data("短了".utf8)); try handle.close()
print("截短、重写以后，开头是 \(data[0])（老的是 7，新的是 231）"); fflush(stdout)
print("最后一个字节是 \(data[size - 1])")
