import UIKit
import ImageIO

@main struct BannerSmoke {
    static func main() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 87.5, width: 400, height: 225))
        }
        let tagged = NSMutableData()
        let destination = CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, source.cgImage!, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 39.9],
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2020:01:02 03:04:05"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        let rotated = try BannerImage.prepare(tagged as Data)
        precondition(rotated.imageOrientation == .up)
        let image = try BannerImage.prepare(source.jpegData(compressionQuality: 1)!)
        let geometry = BannerCropGeometry(image: image.size, viewport: CGSize(width: 320, height: 180), zoom: 1, offset: .zero)
        precondition(geometry.sourceRect == CGRect(x: 0, y: 87.5, width: 400, height: 225))
        let dragged = BannerCropGeometry(image: image.size, viewport: CGSize(width: 320, height: 180), zoom: 1, offset: CGSize(width: 500, height: 500))
        precondition(dragged.sourceRect == CGRect(x: 0, y: 0, width: 400, height: 225))
        let zoomed = BannerCropGeometry(image: image.size, viewport: CGSize(width: 320, height: 180), zoom: 2, offset: .zero)
        precondition(zoomed.sourceRect == CGRect(x: 100, y: 143.75, width: 200, height: 112.5))
        let committed = BannerCropTransform().applying(translation: CGSize(width: 80, height: 0), magnification: 2,
            image: image.size, viewport: CGSize(width: 320, height: 180))
        let committedRect = BannerCropGeometry(image: image.size, viewport: CGSize(width: 320, height: 180), zoom: committed.zoom, offset: committed.offset).sourceRect
        precondition(committedRect == CGRect(x: 50, y: 143.75, width: 200, height: 112.5), "Pan and zoom must commit together")
        let resized = committed.resized(from: CGSize(width: 320, height: 180), to: CGSize(width: 640, height: 360))
        let rotatedRect = BannerCropGeometry(image: image.size, viewport: CGSize(width: 640, height: 360), zoom: resized.zoom, offset: resized.offset).sourceRect
        precondition(rotatedRect == committedRect, "Resizing must preserve source-space crop")
        let processed = try BannerImage.crop(image, rect: geometry.sourceRect)
        let parsed = CGImageSourceCreateWithData(processed as CFData, nil)!
        let result = CGImageSourceCreateImageAtIndex(parsed, 0, nil)!
        precondition(result.width == 1600 && result.height == 900)
        let props = CGImageSourceCopyPropertiesAtIndex(parsed, 0, nil)! as NSDictionary
        precondition(props[kCGImagePropertyGPSDictionary] == nil)
        let exif = props[kCGImagePropertyExifDictionary] as? NSDictionary
        precondition(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: 4); defer { pixels.deallocate() }
        let context = CGContext(data: pixels, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(result, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        precondition(pixels[2] > 200 && pixels[0] < 50, "Saved crop must match the blue preview center")
        do { _ = try BannerImage.prepare(Data([1,2,3])); fatalError("Invalid data accepted") } catch BannerImageError.unreadable {}
        do { _ = try BannerImage.prepare(Data(count: 20 * 1024 * 1024 + 1)); fatalError("Oversized image accepted") } catch BannerImageError.tooLarge {}
        let mixed = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180), format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            UIColor.black.setFill(); ctx.fill(CGRect(x: 160, y: 0, width: 160, height: 90))
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 90, width: 320, height: 90))
        }
        let samples = BannerContrast(image: mixed)
        let title = samples.treatment(in: CGRect(x: 10, y: 10, width: 100, height: 60), viewport: CGSize(width: 320, height: 180))
        let actions = samples.treatment(in: CGRect(x: 200, y: 10, width: 80, height: 60), viewport: CGSize(width: 320, height: 180))
        let subtitle = samples.treatment(in: CGRect(x: 10, y: 120, width: 300, height: 40), viewport: CGSize(width: 320, height: 180))
        precondition(title.darkText && !actions.darkText && !subtitle.darkText, "Each overlay must sample its own region, with top-left coordinates")
        let busy = samples.treatment(in: CGRect(x: 100, y: 10, width: 120, height: 60), viewport: CGSize(width: 320, height: 180))
        precondition(busy.scrimOpacity >= 0.45, "Mixed backgrounds need a protective scrim")
        func renderedContrast(_ value: Double, _ treatment: BannerInk) -> Double {
            let c = value * (1 - treatment.scrimOpacity) + (treatment.darkText ? treatment.scrimOpacity : 0)
            let linear = c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            return treatment.darkText ? (linear + 0.05) / 0.05 : 1.05 / (linear + 0.05)
        }
        precondition(renderedContrast(0, busy) >= 4.5 && renderedContrast(1, busy) >= 4.5)
        for level in [0.0, 0.25, 0.45, 0.50, 0.75, 1.0] {
            let flat = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180), format: format).image { ctx in
                UIColor(white: level, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            }
            let ink = BannerContrast(image: flat).treatment(in: CGRect(x: 0, y: 0, width: 320, height: 180), viewport: CGSize(width: 320, height: 180))
            precondition(renderedContrast(level, ink) >= 4.45, "Grayscale regions retain readable contrast")
        }
        let stripes = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 900), format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
            UIColor.black.setFill()
            for x in stride(from: 0, to: 1600, by: 2) { ctx.fill(CGRect(x: x, y: 0, width: 1, height: 900)) }
        }
        let detail = BannerContrast(image: stripes).treatment(in: CGRect(x: 0, y: 0, width: 320, height: 180), viewport: CGSize(width: 320, height: 180))
        precondition(renderedContrast(0, detail) >= 4.5 && renderedContrast(1, detail) >= 4.5, "Fine detail must not disappear during contrast sampling")
        let doubled = samples.treatment(in: CGRect(x: 20, y: 20, width: 200, height: 120), viewport: CGSize(width: 640, height: 360))
        precondition(title == doubled, "Sampling must be invariant under view resizing")
        let legacy = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 200))
            ctx.fill(CGRect(x: 380, y: 0, width: 20, height: 200))
        }
        let legacySamples = BannerContrast(image: legacy)
        precondition(legacySamples.treatment(in: CGRect(x: 0, y: 0, width: 320, height: 180), viewport: CGSize(width: 320, height: 180)).darkText, "Legacy 2:1 image uses centered aspect-fill, without distortion")
        do { _ = try BannerImage.crop(image, rect: CGRect(x: 0, y: 0, width: 400, height: 200)); fatalError("Old 2:1 crop accepted") } catch BannerImageError.unreadable {}
        print("PASS: local regional contrast, bright/dark/mixed backgrounds, resize invariance, legacy aspect-fill")
        print("PASS: banner 16:9 crop, pan limits, zoom, orientation, 1600x900 JPEG, metadata removal, invalid/oversize rejection")
    }
}
