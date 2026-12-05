import UIKit

struct BannerInk: Equatable {
    let darkText: Bool
    let scrimOpacity: Double
    static let fallback = BannerInk(darkText: false, scrimOpacity: 0.56)
}

/// A cached extrema grid per image; each overlay samples its actual bounds.
/// Render at saved resolution before pooling min/max channel bounds, so fine
/// black/white detail is not averaged away. The raster uses the same centered
/// 16:9 aspect-fill as the displayed image,
/// including legacy 2:1 banners. Nothing is fetched or uploaded.
struct BannerContrast {
    let id = UUID()
    private static let width = 160, height = 90
    private struct Cell {
        var low = (1.0, 1.0, 1.0)
        var high = (0.0, 0.0, 0.0)
        var sum = (0.0, 0.0, 0.0)
    }
    private let cells: [Cell]

    init(image: UIImage) {
        let factor = 10
        let width = Self.width * factor, height = Self.height * factor
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            let scale = max(CGFloat(width) / image.size.width, CGFloat(height) / image.size.height)
            image.draw(in: CGRect(x: (CGFloat(width) - image.size.width * scale) / 2,
                y: (CGFloat(height) - image.size.height * scale) / 2,
                width: image.size.width * scale, height: image.size.height * scale))
            return true
        }
        guard rendered else { cells = []; return }
        var grid = [Cell](repeating: Cell(), count: Self.width * Self.height)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let cell = (y / factor) * Self.width + x / factor
                let r = Double(bytes[index]) / 255, g = Double(bytes[index + 1]) / 255, b = Double(bytes[index + 2]) / 255
                grid[cell].low = (min(grid[cell].low.0, r), min(grid[cell].low.1, g), min(grid[cell].low.2, b))
                grid[cell].high = (max(grid[cell].high.0, r), max(grid[cell].high.1, g), max(grid[cell].high.2, b))
                grid[cell].sum.0 += r / Double(factor * factor)
                grid[cell].sum.1 += g / Double(factor * factor)
                grid[cell].sum.2 += b / Double(factor * factor)
            }
        }
        cells = grid
    }

    func treatment(in rect: CGRect, viewport: CGSize) -> BannerInk {
        guard !cells.isEmpty, viewport.width > 0, viewport.height > 0,
              rect.width > 0, rect.height > 0 else { return .fallback }
        let area = rect.intersection(CGRect(origin: .zero, size: viewport))
        guard !area.isNull, !area.isEmpty else { return .fallback }
        let x0 = max(0, Int(floor(area.minX / viewport.width * Double(Self.width))))
        let x1 = min(Self.width, Int(ceil(area.maxX / viewport.width * Double(Self.width))))
        let y0 = max(0, Int(floor(area.minY / viewport.height * Double(Self.height))))
        let y1 = min(Self.height, Int(ceil(area.maxY / viewport.height * Double(Self.height))))
        var colors: [(Double, Double, Double)] = []
        var sum = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let cell = cells[y * Self.width + x]
                colors.append(cell.low); colors.append(cell.high)
                sum += Self.luminance(cell.sum) * 2
            }
        }
        guard !colors.isEmpty else { return .fallback }
        let dark = sum / Double(colors.count) > 0.179
        // Pick a local protective backing strong enough for the worst sampled
        // pixel, not just an average that can hide bright/dark patches.
        for step in 0...28 {
            let opacity = Double(step) * 0.02
            let target = dark ? opacity : 0
            let passes = colors.allSatisfy { color in
                let l = Self.luminance((color.0 * (1 - opacity) + target,
                                       color.1 * (1 - opacity) + target,
                                       color.2 * (1 - opacity) + target))
                return dark ? (l + 0.05) / 0.05 >= 4.5 : 1.05 / (l + 0.05) >= 4.5
            }
            if passes { return BannerInk(darkText: dark, scrimOpacity: opacity) }
        }
        return BannerInk(darkText: dark, scrimOpacity: 0.56)
    }

    private static func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }
}
