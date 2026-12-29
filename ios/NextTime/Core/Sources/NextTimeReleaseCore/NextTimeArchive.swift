import CryptoKit
import Foundation
import ImageIO
import JavaScriptCore
import UniformTypeIdentifiers

public typealias JSONObject = [String: Any]

public enum ArchiveError: LocalizedError, Equatable {
    case damaged, unsupported, space, invalid(String)

    public var errorDescription: String? {
        switch self {
        case .damaged: "文件不完整，或内容与校验摘要不符。"
        case .unsupported: "该版本的 .nexttime 文件不受支持。请选择 NTIME002 内容版本 3 或 4 的文件。"
        case .space: "设备存储空间不足，请清理空间后重试。"
        case .invalid(let message): "文件内容不符合 NextTime 规范。\n\(message)"
        }
    }
}

public struct VerifiedArchive: Sendable {
    public let manifestData: Data
    public let staging: URL
    public var manifest: JSONObject { (try? NextTimeArchive.object(manifestData)) ?? [:] }
    public func blob(partition: String, digest: String) -> URL {
        staging.appendingPathComponent(partition).appendingPathComponent(digest)
    }
}

public enum NextTimeArchive {
    private static let magic = Data("NTIME002".utf8)
    private static let manifestLimit = 16 * 1024 * 1024
    static let packageLimit: UInt64 = 4 * 1024 * 1024 * 1024
    private static let chunkSize = 1024 * 1024

    public static func object(_ data: Data) throws -> JSONObject {
        guard let value = try JSONSerialization.jsonObject(with: data) as? JSONObject else { throw ArchiveError.damaged }
        return value
    }

    public static func hash<D: DataProtocol>(_ data: D) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func digestJSON(_ value: JSONObject) throws -> String {
        let raw = try JSONSerialization.data(withJSONObject: value)
        guard let digest = try run("digestJSON", raw) as? String else { throw ArchiveError.damaged }
        return digest
    }

    static func digests(_ values: [JSONObject]) throws -> [String] {
        if values.isEmpty { return [] }
        let raw = try JSONSerialization.data(withJSONObject: values)
        guard let result = try run("digestJSONs", raw) as? [String], result.count == values.count else { throw ArchiveError.damaged }
        return result
    }

    public static func manifest(for content: JSONObject) throws -> Data {
        let date = ISO8601DateFormatter().string(from: Date())
        let envelope: JSONObject = ["content":content,"packageId":UUID().uuidString.lowercased(),"createdAt":date]
        let raw = try JSONSerialization.data(withJSONObject: envelope)
        guard raw.count <= manifestLimit else { throw ArchiveError.invalid("回忆清单超过 16 MiB，请按年份分批导出。") }
        guard let canonical = try run("createManifest", raw) as? String else { throw ArchiveError.damaged }
        let data = Data(canonical.utf8)
        guard data.count <= manifestLimit else { throw ArchiveError.invalid("回忆清单超过 16 MiB，请按年份分批导出。") }
        return data
    }

    public static func read(_ url: URL, staging: URL) throws -> VerifiedArchive {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        guard (48...packageLimit).contains(size) else { throw ArchiveError.damaged }
        try input.seek(toOffset: 0)
        let header = try exact(input, 16)
        guard header.prefix(8) == magic else { throw ArchiveError.unsupported }
        let length = header.suffix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard length >= 2, length <= manifestLimit, 48 + length <= size else { throw ArchiveError.damaged }
        let data = try exact(input, Int(length))
        let images = try run("inspectManifest", data) as? [JSONObject] ?? []
        let imagesByHash = Dictionary(images.compactMap { image in
            (image["sha256"] as? String).map { ($0, image) }
        }, uniquingKeysWith: { first, _ in first })
        let manifest = try object(data)
        if let content = manifest["content"] as? JSONObject {
            let body = (content["private"] as? JSONObject)?["content"] as? JSONObject
            if (content["public"] as? JSONObject)?["recordingChapters"] != nil ||
                (body?["assets"] as? [JSONObject] ?? []).contains(where: { $0["kind"] as? String == "audio" || $0["chapters"] != nil }) {
                throw ArchiveError.invalid("此版本暂不支持音频或章节。请保留原文件，升级后再导入。")
            }
        }
        let entries = try blobs(manifest)
        guard size == 48 + length + entries.reduce(0, { $0 + $1.bytes }) else { throw ArchiveError.damaged }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: staging.path) else { throw ArchiveError.damaged }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try ensureSpace(staging, for: size - length - 48)
            var all = SHA256()
            all.update(data: header)
            all.update(data: data)
            for entry in entries {
                let folder = staging.appendingPathComponent(entry.partition)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let output = folder.appendingPathComponent(entry.sha256)
                try withOutput(output) { target in
                    try transfer(input, bytes: entry.bytes, to: target, digest: entry.sha256, all: &all)
                }
                if entry.partition == "public", let image = imagesByHash[entry.sha256] {
                    try checkImage(output, metadata: image, mime: entry.mimeType)
                }
            }
            guard Data(all.finalize()) == (try exact(input, 32)), try input.read(upToCount: 1)?.isEmpty != false else {
                throw ArchiveError.damaged
            }
            return VerifiedArchive(manifestData: data, staging: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    public static func write(content: JSONObject, to url: URL, asset: (String) throws -> URL) throws {
        try writeVerified(manifest: manifest(for: content), to: url, asset: asset)
    }

    static func writeVerified(manifest data: Data, to url: URL, progress: (Int) -> Void = { _ in }, asset: (String) throws -> URL) throws {
        let entries = try blobs(object(data))
        let bytes = entries.reduce(UInt64(48 + data.count)) { $0 + $1.bytes }
        guard bytes <= packageLimit else { throw ArchiveError.damaged }
        try ensureSpace(url.deletingLastPathComponent(), for: bytes)
        var length = UInt64(data.count).bigEndian
        let header = magic + withUnsafeBytes(of: &length) { Data($0) }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw ArchiveError.damaged }
        do {
            try withOutput(url) { output in
                var hash = SHA256()
                for part in [header, data] {
                    try output.write(contentsOf: part)
                    hash.update(data: part)
                }
                var written = UInt64(header.count + data.count), lastPercent = 0
                for entry in entries {
                    try Task.checkCancellation()
                    let input = try FileHandle(forReadingFrom: asset(entry.sha256))
                    defer { try? input.close() }
                    try transfer(input, bytes: entry.bytes, to: output, digest: entry.sha256, all: &hash) { count in
                        written += UInt64(count)
                        let percent = Int(written * 100 / bytes)
                        if percent > lastPercent { lastPercent = percent; progress(percent) }
                    }
                    guard try input.read(upToCount: 1)?.isEmpty != false else { throw ArchiveError.damaged }
                }
                try Task.checkCancellation()
                try output.write(contentsOf: Data(hash.finalize()))
                try output.synchronize()
            }
            progress(100)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    public static func ensureSpace(_ directory: URL, for bytes: UInt64) throws {
        let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let available, available >= 0, UInt64(available) < bytes { throw ArchiveError.space }
    }

    private struct Entry: Decodable {
        let partition: String
        let sha256: String
        let bytes: UInt64
        let mimeType: String
    }

    private static func blobs(_ manifest: JSONObject) throws -> [Entry] {
        guard let entries = manifest["entries"] else { throw ArchiveError.damaged }
        return try JSONDecoder().decode([Entry].self, from: JSONSerialization.data(withJSONObject: entries))
    }

    static func verifyCatalog(_ raw: Data) throws { _ = try run("verifyCatalog", raw) }

    private static func run(_ name: String, _ data: Data) throws -> Any {
        try autoreleasepool {
            guard data.count <= manifestLimit, let input = String(data: data, encoding: .utf8), let ctx = JSContext(),
                  let script = Bundle.module.url(forResource: "fddm-validator", withExtension: "js") else { throw ArchiveError.damaged }
            let sha: @convention(block) (String) -> String = { hash(Data($0.utf8)) }
            let count: @convention(block) (String) -> Int = { $0.utf8.count }
            let encode: @convention(block) (String) -> [NSNumber] = { $0.utf8.map { NSNumber(value: $0) } }
            let decode: @convention(block) ([NSNumber]) -> String = {
                String(decoding: $0.map(\.uint8Value), as: UTF8.self)
            }
            ctx.setObject(encode, forKeyedSubscript: "nativeUTF8Encode" as NSString)
            ctx.setObject(decode, forKeyedSubscript: "nativeUTF8Decode" as NSString)
            ctx.setObject(sha, forKeyedSubscript: "nativeSHA256" as NSString)
            ctx.setObject(count, forKeyedSubscript: "nativeUTF8Count" as NSString)
            ctx.evaluateScript(try String(contentsOf: script, encoding: .utf8), withSourceURL: script)
            guard ctx.exception == nil, let response = ctx.objectForKeyedSubscript(name)?.call(withArguments: [input])?.toString() else {
                throw ArchiveError.invalid(ctx.exception?.toString() ?? "校验器不可用")
            }
            let result = try object(Data(response.utf8))
            if result["ok"] as? Bool == true, let value = result["value"] { return value }
            let message = result["message"] as? String ?? "校验失败"
            throw message == "unsupported-version" ? ArchiveError.unsupported : ArchiveError.invalid(message)
        }
    }

    private static func exact(_ file: FileHandle, _ size: Int) throws -> Data {
        var data = Data()
        data.reserveCapacity(size)
        while data.count < size {
            guard let next = try file.read(upToCount: size - data.count), !next.isEmpty else { throw ArchiveError.damaged }
            data.append(next)
        }
        return data
    }

    private static func withOutput(_ url: URL, _ work: (FileHandle) throws -> Void) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: url)
        do { try work(file); try file.close() }
        catch { try? file.close(); throw error }
    }

    private static func transfer(_ input: FileHandle, bytes: UInt64, to output: FileHandle, digest: String, all: inout SHA256, didWrite: (Int) -> Void = { _ in }) throws {
        var remaining = bytes
        var hash = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            let count = Int(min(UInt64(chunkSize), remaining))
            try autoreleasepool {
                let data = try exact(input, count)
                hash.update(data: data)
                all.update(data: data)
                try output.write(contentsOf: data)
            }
            remaining -= UInt64(count)
            didWrite(count)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else { throw ArchiveError.damaged }
    }

    private static func checkImage(_ url: URL, metadata: JSONObject, mime: String) throws {
        let settings = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, settings),
              let type = CGImageSourceGetType(source), UTType(type as String)?.preferredMIMEType == mime,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, settings) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == metadata["width"] as? Int,
              properties[kCGImagePropertyPixelHeight] as? Int == metadata["height"] as? Int else { throw ArchiveError.damaged }
    }
}
