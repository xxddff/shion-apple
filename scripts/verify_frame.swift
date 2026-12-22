import CoreGraphics
import Foundation
import ImageIO

// Cold simulator launches can show only the status bar several seconds after
// simctl returns. Sample the center of the unmodified screenshot and wait for
// real text and controls before accepting the frame.
guard CommandLine.arguments.count == 2,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { exit(2) }

let side = 160
let rgb = CGColorSpaceCreateDeviceRGB()
guard let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                             bytesPerRow: 4 * side, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { exit(2) }
bitmap.interpolationQuality = .high
bitmap.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
guard let pixel = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { exit(2) }
var light = 0
var dark = 0
for y in 24..<136 {
    for x in 16..<144 {
        let start = 4 * (y * side + x)
        let brightness = (Int(pixel[start]) + Int(pixel[start + 1]) + Int(pixel[start + 2])) / 3
        if brightness >= 70 { light += 1 }
        if brightness < 50 { dark += 1 }
    }
}
guard light > 100 && dark > 100 else { exit(1) }
print("Nonempty simulator frame verified", light, dark)
