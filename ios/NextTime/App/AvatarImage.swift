import ImageIO
import UIKit

enum AvatarImageError: LocalizedError {
    case tooLarge, unreadable
    var errorDescription: String? {
        switch self {
        case .tooLarge: "请选择 12 MB 以内的图片。"
        case .unreadable: "无法读取这张图片，请换一张图片。"
        }
    }
}

enum AvatarImage {
    nonisolated static func prepare(_ data: Data) throws -> Data {
        guard data.count <= 12 * 1024 * 1024 else { throw AvatarImageError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw AvatarImageError.unreadable }
        let image = UIImage(cgImage: thumbnail)
        let scale = max(256 / image.size.width, 256 / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let result = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            UIColor(red: 1, green: 0.99, blue: 0.98, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            image.draw(in: CGRect(x: (256 - size.width) / 2, y: (256 - size.height) / 2, width: size.width, height: size.height))
        }
        guard let jpeg = result.jpegData(compressionQuality: 0.82) else { throw AvatarImageError.unreadable }
        return jpeg
    }
}
