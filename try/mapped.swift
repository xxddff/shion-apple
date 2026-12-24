// 映射着读的文件，被别的软件原地截短会怎样。用法：mapped <一个可以随便写的文件>
import Foundation

let file = URL(filePath: CommandLine.arguments[1])
try Data(repeating: 7, count: 4 << 20).write(to: file)
let data = try Data(contentsOf: file, options: .alwaysMapped)
print("映射好了，最后一个字节是 \(data[data.count - 1])")
let handle = try FileHandle(forWritingTo: file)
try handle.truncate(atOffset: 0); try handle.write(contentsOf: Data("短了".utf8)); try handle.close()
print("别的软件截短、重写以后，再读最后一个字节"); fflush(stdout)
print("读到 \(data[data.count - 1])")
