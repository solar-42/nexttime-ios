import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import AVFoundation

public extension MediaJob {
    // AVFoundation may reject a perfectly valid QuickTime movie without a filename extension.
    func stagedSource(in folder: URL) -> URL {
        let source = folder.appendingPathComponent(id)
        guard isVideo else { return source }
        let ext = (name as NSString).pathExtension.lowercased()
        return source.appendingPathExtension(["mov", "mp4", "m4v", "3gp", "3g2"].contains(ext) ? ext : "mov")
    }

    func prepareSource(in folder: URL) throws -> URL {
        let source = stagedSource(in: folder)
        let legacy = folder.appendingPathComponent(id)
        if isVideo, !FileManager.default.fileExists(atPath: source.path), FileManager.default.fileExists(atPath: legacy.path) {
            try FileManager.default.moveItem(at: legacy, to: source)
        }
        return source
    }
}

public enum MediaProcessor {
    /// Only decode the app's local copies. Do not persist a second copy of private media.
    public static func thumbnail(_ file: URL, video: Bool, maxPixels: Int = 180) async -> CGImage? {
        guard file.isFileURL, maxPixels > 0, !Task.isCancelled,
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        if video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
            return try? await generator.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ] as CFDictionary)
    }

    public static func process(_ job: MediaJob, source: URL, output: URL) async throws -> Asset {
        let bytes = try MediaProcessor.bytes(source)
        try NextTimeArchive.ensureSpace(output.deletingLastPathComponent(), for: UInt64(max(bytes, 0)))
        let dimensions: (Int, Int)
        var duration: Int?
        if job.isVideo {
            let (_, info) = try await MediaProcessor.video(source: source, output: output)
            dimensions = (info.width, info.height); duration = max(1, Int(info.duration * 1000))
        } else { dimensions = try MediaProcessor.photo(source: source, output: output) }
        var asset = Asset(name: String(job.name.prefix(200)), mime: job.isVideo ? "video/mp4" : "image/jpeg", digest: try MediaProcessor.digest(output),
                     bytes: try MediaProcessor.bytes(output), width: dimensions.0, height: dimensions.1, durationMS: duration)
        if job.isVideo { asset.sourceDigest = try MediaProcessor.digest(source) }
        return asset
    }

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
    /// Use the camera's calendar day, never the copy time or the device's current timezone.
    public static func captureDay(_ url: URL, video: Bool) async -> String {
        let value: String?
        if video {
            let source = AVURLAsset(url: url)
            // AVAsset.creationDate normalizes to UTC. Read the original text to keep
            // recordings made just after midnight on the correct local show day.
            guard let metadata = try? await source.load(.metadata),
                  let created = metadata.first(where: { $0.identifier == .quickTimeMetadataCreationDate })
                    ?? metadata.first(where: { $0.commonKey == .commonKeyCreationDate }) else { return "" }
            value = try? await created.load(.stringValue)
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return "" }
            value = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        }
        guard let value else { return "" }
        let day = String(value.prefix(10)).replacingOccurrences(of: ":", with: "-")
        let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0); parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: day), parser.string(from: date) == day else { return "" }
        return day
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

