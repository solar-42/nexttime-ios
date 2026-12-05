import UIKit
import ImageIO
import CoreText

@main struct AvatarSmoke {
    static func main() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 320), format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 160, y: 0, width: 320, height: 320))
        }
        let tagged = NSMutableData()
        let destination = CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, source.cgImage!, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 39.9, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2020:01:02 03:04:05"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        let processed = try AvatarImage.prepare(tagged as Data)
        let parsed = CGImageSourceCreateWithData(processed as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(parsed, 0, nil)!
        precondition(image.width == 256 && image.height == 256)
        precondition(CGImageSourceGetType(parsed)! as String == "public.jpeg")
        let props = CGImageSourceCopyPropertiesAtIndex(parsed, 0, nil)! as NSDictionary
        precondition(props[kCGImagePropertyGPSDictionary] == nil)
        let exif = props[kCGImagePropertyExifDictionary] as? NSDictionary
        precondition(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: 4); defer { pixels.deallocate() }
        let context = CGContext(data: pixels, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        precondition(pixels[2] > 200 && pixels[0] < 50, "Crop should select the blue center")
        do { _ = try AvatarImage.prepare(Data([1,2,3])); fatalError("Invalid image accepted") }
        catch AvatarImageError.unreadable {}
        do { _ = try AvatarImage.prepare(Data(count: 12 * 1024 * 1024 + 1)); fatalError("Oversized image accepted") }
        catch AvatarImageError.tooLarge {}
        let fontURL = URL(fileURLWithPath: CommandLine.arguments[1])
        precondition(CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil))
        let font = UIFont(name: "NotoSerifSC-Bold", size: 38)!
        let ctFont = CTFontCreateWithName(font.fontName as CFString, 38, nil)
        let text = Array("回忆足迹演出设置".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: text.count)
        precondition(CTFontGetGlyphsForCharacters(ctFont, text, &glyphs, text.count))
        precondition(glyphs.allSatisfy { $0 != 0 })
        print("PASS: avatar center crop, 256px JPEG, metadata removal, invalid/oversized rejection; bundled serif covers all 8 title characters")
    }
}
