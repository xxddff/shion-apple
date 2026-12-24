import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreImage
func picture(_ w: Int, _ h: Int) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for y in stride(from: 0, to: h, by: 32) { for x in stride(from: 0, to: w, by: 32) { c.setFillColor(red: Double((x * 7 + y * 13) % 255) / 255, green: Double((x * 3 + y * 5) % 255) / 255, blue: Double((x + y * 11) % 255) / 255, alpha: 1); c.fill(CGRect(x: x, y: y, width: 32, height: 32)) } }
    c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); c.fill(CGRect(x: 0, y: h / 2, width: w / 2, height: h / 2))
    return c.makeImage()!
}
let out = URL(filePath: CommandLine.arguments[1])
for (w, h) in [(400, 300), (4032, 3024), (8064, 6048)] {
    let file = out.appending(path: "\(w).heic")
    guard let d = CGImageDestinationCreateWithURL(file as CFURL, UTType.heic.identifier as CFString, 1, nil) else { print(w, "造不出 HEIC"); continue }
    CGImageDestinationAddImage(d, picture(w, h), [kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.8, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
    print(w, "写", CGImageDestinationFinalize(d), (try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) ?? "没有")
    let s = CGImageSourceCreateWithURL(file as CFURL, nil)!
    print("  张数", CGImageSourceGetCount(s), "主要的", CGImageSourceGetPrimaryImageIndex(s), "状态", CGImageSourceGetStatus(s).rawValue, "类型", CGImageSourceGetType(s) ?? "?" as CFString)
    print("  直接取", CGImageSourceCreateImageAtIndex(s, 0, nil).map { "\($0.width)×\($0.height) 透明 \($0.alphaInfo.rawValue)" } ?? "空的")
    for size in [200, 4096, 10000] {
        let clock = ContinuousClock().measure {
            let t = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary)
            print("  缩略图", size, t.map { "\($0.width)×\($0.height) 透明 \($0.alphaInfo.rawValue)" } ?? "空的", terminator: " ")
        }
        print(clock)
    }
    let ci = CIImage(contentsOf: file, options: [.applyOrientationProperty: true])
    print("  CIImage", ci.map { "\($0.extent)" } ?? "空的", ci.flatMap { CIContext(options: [.useSoftwareRenderer: true]).createCGImage($0, from: $0.extent) }.map { "\($0.width)×\($0.height)" } ?? "画不出")
}
