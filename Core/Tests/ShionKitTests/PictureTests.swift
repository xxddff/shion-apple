#if canImport(ImageIO)
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ShionKit

/// 模型读不了的图，另转一份。
@Suite struct PictureTests {
    let folder = Scratch.folder()
    var copy: URL { folder.appending(path: "copy") }

    /// 左上角四分之一是红的，别处是蓝的；clear：别处是透明的；plain：没有红的那一块。
    private func picture(_ width: Int, _ height: Int, clear: Bool = false, plain: Bool = false) throws -> CGImage {
        let canvas = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        if !clear { canvas.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); canvas.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        if !plain { canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); canvas.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height / 2)) }
        return try #require(canvas.makeImage())
    }
    private func save(_ pages: [CGImage], _ type: UTType, _ facts: [CFString: Any] = [:]) throws -> URL {
        let file = folder.appending(path: "原件." + type.preferredFilenameExtension!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, pages.count, nil))
        for page in pages { CGImageDestinationAddImage(out, page, facts as CFDictionary) }
        try #require(CGImageDestinationFinalize(out))
        return file
    }
    private func look() throws -> (image: CGImage, facts: [CFString: Any]) {
        let source = try #require(CGImageSourceCreateWithURL(copy as CFURL, nil))
        return (try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:])
    }
    private func isRed(_ image: CGImage, _ x: Double, _ y: Double) throws -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let spot = try #require(image.cropping(to: CGRect(x: Int(x * Double(image.width)), y: Int(y * Double(image.height)), width: 1, height: 1)))
        let canvas = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0] > 200 && pixel[2] < 60
    }

    /// 竖着拍的照片，存的时候是躺着的，方向另外写着。转出来是正的，拍摄地点不带。
    @Test func aPhotoComesOutUpright() throws {
        let photo = try save([picture(400, 300)], .heic, [kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"]])
        #expect(Picture.convert(photo, "image/heic", to: copy) == .imageJpeg)
        let (image, facts) = try look()
        #expect(image.width == 300 && image.height == 400)
        #expect(try isRed(image, 0.75, 0.25) && !isRed(image, 0.25, 0.25))
        #expect(facts[kCGImagePropertyGPSDictionary] == nil && facts[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
    }

    /// 透明的地方不能变黑，字会看不见。
    @Test func transparentOnesStayTransparent() throws {
        #expect(Picture.convert(try save([picture(40, 30, clear: true)], .tiff), "image/tiff", to: copy) == .imagePng)
        #expect(try ![.none, .noneSkipFirst, .noneSkipLast].contains(look().image.alphaInfo))
        #expect(Picture.convert(try save([picture(40, 30)], .tiff), "image/tiff", to: folder.appending(path: "又一份")) == .imageJpeg)
    }

    /// 太大的缩到模型看得到的那么大，小的不放大。
    @Test func hugeOnesShrink() throws {
        #expect(Picture.convert(try save([picture(6000, 1500)], .bmp), "image/bmp", to: copy) == .imageJpeg)
        #expect(try look().image.width == 4096 && look().image.height == 1024)
    }

    /// 会动的给第一帧，不会动的也转，字不能糊。
    @Test(arguments: [1, 3]) func gifs(frames: Int) throws {
        #expect(Picture.convert(try save((0..<frames).map { try picture(40, 30, plain: $0 > 0) }, .gif), "image/gif", to: copy) == .imagePng)
        #expect(try look().image.width == 40 && isRed(look().image, 0.25, 0.25) && !isRed(look().image, 0.75, 0.75))
    }

    /// 模型读得了的不用转。好几页的、不是图的不转，也不留下半份。
    @Test func leftAlone() throws {
        for (type, kind) in [(UTType.png, "image/png"), (.jpeg, "image/jpeg")] { #expect(Picture.convert(try save([picture(40, 30)], type), kind, to: copy) == nil) }
        for kind in ["image/tiff", "image/gif"] { #expect(Picture.convert(try save([picture(40, 30), picture(40, 30)], .tiff), kind, to: copy) == nil, "扩展名写错的也一样") }
        try Data("不是图".utf8).write(to: folder.appending(path: "假的.heic"))
        #expect(Picture.convert(folder.appending(path: "假的.heic"), "image/heic", to: copy) == nil)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}
#endif
