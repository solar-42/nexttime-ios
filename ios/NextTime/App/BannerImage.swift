import ImageIO
import UIKit

enum BannerImageError: LocalizedError {
    case tooLarge, unreadable
    var errorDescription: String? {
        switch self {
        case .tooLarge: "请选择 20 MB 以内的图片。"
        case .unreadable: "无法读取这张图片，请换一张图片。"
        }
    }
}

struct BannerCropTransform {
    var zoom: CGFloat = 1
    var offset: CGSize = .zero
    func applying(translation: CGSize, magnification: CGFloat, image: CGSize, viewport: CGSize) -> Self {
        let nextZoom = min(4, max(1, zoom * magnification))
        let geometry = BannerCropGeometry(image: image, viewport: viewport, zoom: nextZoom,
            offset: CGSize(width: offset.width + translation.width, height: offset.height + translation.height))
        return Self(zoom: nextZoom, offset: geometry.offset)
    }
    func resized(from old: CGSize, to new: CGSize) -> Self {
        guard old.width > 0 else { return self }
        let ratio = new.width / old.width
        return Self(zoom: zoom, offset: CGSize(width: offset.width * ratio, height: offset.height * ratio))
    }
}

/// Shared by the interactive preview and saved crop so they always agree.
struct BannerCropGeometry {
    let scale: CGFloat
    let offset: CGSize
    let sourceRect: CGRect
    init(image: CGSize, viewport: CGSize, zoom: CGFloat, offset: CGSize) {
        scale = max(viewport.width / image.width, viewport.height / image.height) * min(4, max(1, zoom))
        let limitX = max(0, (image.width * scale - viewport.width) / 2)
        let limitY = max(0, (image.height * scale - viewport.height) / 2)
        self.offset = CGSize(width: min(limitX, max(-limitX, offset.width)),
                             height: min(limitY, max(-limitY, offset.height)))
        sourceRect = CGRect(x: (image.width * scale - viewport.width) / 2 / scale - self.offset.width / scale,
                            y: (image.height * scale - viewport.height) / 2 / scale - self.offset.height / scale,
                            width: viewport.width / scale, height: viewport.height / scale)
    }
}

enum BannerImage {
    static let aspectRatio: CGFloat = 16.0 / 9.0
    static let outputSize = CGSize(width: 1600, height: 900)
    nonisolated static func prepare(_ data: Data) throws -> UIImage {
        guard data.count <= 20 * 1024 * 1024 else { throw BannerImageError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw BannerImageError.unreadable }
        return UIImage(cgImage: thumbnail)
    }

    nonisolated static func crop(_ image: UIImage, rect: CGRect) throws -> Data {
        guard rect.width > 0, rect.height > 0, rect.width.isFinite, rect.height.isFinite,
              rect.minX >= -0.01, rect.minY >= -0.01,
              rect.maxX <= image.size.width + 0.01, rect.maxY <= image.size.height + 0.01,
              abs(rect.width / rect.height - aspectRatio) < 0.001 else { throw BannerImageError.unreadable }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let scale = 1600 / rect.width
        let result = UIGraphicsImageRenderer(size: outputSize, format: format).image { context in
            UIColor.black.setFill(); context.fill(CGRect(origin: .zero, size: outputSize))
            image.draw(in: CGRect(x: -rect.minX * scale, y: -rect.minY * scale,
                                  width: image.size.width * scale, height: image.size.height * scale))
        }
        guard let data = result.jpegData(compressionQuality: 0.85) else { throw BannerImageError.unreadable }
        return data
    }
}
