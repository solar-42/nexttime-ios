import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import AVFoundation

public enum MediaProcessor {
    public static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            let count = try autoreleasepool { () throws -> Int in
                let data = try file.read(upToCount: 1_048_576) ?? Data()
                hash.update(data: data)
                return data.count
            }
            if count == 0 { break }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    public static func bytes(_ url: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
    public static func photo(source: URL, output: URL, maxPixels: Int = 2048) throws -> (Int, Int) {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let input = CGImageSourceCreateWithURL(source as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary),
                let image = CGImageSourceCreateThumbnailAtIndex(input, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary),
                let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw MediaProbeError.invalidImage }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw MediaProbeError.invalidImage }
            return (image.width, image.height)
        }
    }
    public struct VideoInfo: Sendable {
        public var width: Int
        public var height: Int
        public var duration: Double
        public var audioTracks: Int
    }
    public static func videoInfo(_ url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaProbeError.invalidVideo
        }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        return VideoInfo(width: Int(abs(rect.width).rounded()), height: Int(abs(rect.height).rounded()),
            duration: duration, audioTracks: try await asset.loadTracks(withMediaType: .audio).count)
    }
    public static func video(source: URL, output: URL) async throws -> (VideoInfo, VideoInfo) {
        try Task.checkCancellation()
        let before = try await videoInfo(source)
        let asset = AVURLAsset(url: source)
        try await BoundedVideoEncoder.encode(asset: asset, output: output)
        let after = try await videoInfo(output)
        guard abs(before.duration - after.duration) <= 0.25,
            before.audioTracks == after.audioTracks,
            max(after.width, after.height) <= 1280, min(after.width, after.height) <= 720,
            (before.width >= before.height) == (after.width >= after.height) else { throw MediaProbeError.invalidVideo }
        return (before, after)
    }
}

