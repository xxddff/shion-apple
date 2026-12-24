import Foundation
import ShionProtocol
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

/// 各家模型只收 PNG、JPEG、WebP、GIF。iPhone 拍的 HEIC、扫描的 TIFF 这些，另转一份给它们看。
enum Picture {
    static func convert(_ file: URL, _ mediaType: String, to place: URL) -> ReadableImageMediaType? {
        #if canImport(ImageIO)
        guard mediaType.hasPrefix("image/"), !["image/png", "image/jpeg", "image/webp", "image/gif"].contains(mediaType),
              // 好几页的不转：只给第一页，她会以为那就是全部
              let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) == 1,
              // 方向转正。只画出图来，拍摄地点这些都不带。模型最多也就看这么大
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary) else { return nil }
        // 有透明的存成 JPEG，底会变黑。要问原图，缩出来的总带着透明那一层
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], isOpaque = facts?[kCGImagePropertyHasAlpha] as? Bool != true
        guard let copy = CGImageDestinationCreateWithURL(place as CFURL, (isOpaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(copy, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(copy) ? isOpaque ? .imageJpeg : .imagePng : nil
        #else
        return nil
        #endif
    }
}
