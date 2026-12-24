import Foundation
import ShionProtocol
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

/// 服务端只拿 PNG、JPEG、WebP 给模型看。iPhone 拍的 HEIC、扫描的 TIFF、GIF 这些，另转一份给它看。
enum Picture {
    static func convert(_ file: URL, _ mediaType: String, to place: URL) -> ReadableImageMediaType? {
        #if canImport(ImageIO)
        guard mediaType.hasPrefix("image/"), !["image/png", "image/jpeg", "image/webp"].contains(mediaType), let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        // 看里面真是什么，不看扩展名
        let isGIF = CGImageSourceGetType(source) as String? == UTType.gif.identifier
        // 好几页的不转：只给第一页，她会以为那就是全部。会动的 GIF 给第一帧
        guard CGImageSourceGetCount(source) == 1 || isGIF,
              // 方向转正。只画出图来，拍摄地点这些都不带。模型最多也就看这么大
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary) else { return nil }
        // 有透明的存成 JPEG，底会变黑。要问原图，缩出来的总带着透明那一层。GIF 多半是截图和图示，存成 JPEG 字会糊
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], isPhoto = facts?[kCGImagePropertyHasAlpha] as? Bool != true && !isGIF
        guard let copy = CGImageDestinationCreateWithURL(place as CFURL, (isPhoto ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(copy, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(copy) ? isPhoto ? .imageJpeg : .imagePng : nil
        #else
        return nil
        #endif
    }
}
