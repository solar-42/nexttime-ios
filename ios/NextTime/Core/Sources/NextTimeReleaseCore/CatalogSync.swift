import Foundation
import zlib

public struct CatalogFile: Decodable, Sendable {
    public let path: String, sha256: String, bytes: Int, uncompressedBytes: Int?
    func validate(path expected: String, limit: Int) throws {
        guard path == expected, (1...limit).contains(bytes), sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw ArchiveError.damaged }
    }
    public func check(_ data: Data) throws {
        guard data.count == bytes, NextTimeArchive.hash(data) == sha256 else { throw ArchiveError.damaged }
    }
    func inflateData(_ data: Data) throws -> Data {
        try check(data)
        guard let size = uncompressedBytes, (1...16*1024*1024).contains(size) else { throw ArchiveError.damaged }
        var result = Data(count: size), stream = z_stream()
        guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ArchiveError.damaged }
        defer { inflateEnd(&stream) }
        let status = data.withUnsafeBytes { input in result.withUnsafeMutableBytes { output in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = UInt32(output.count)
            return inflate(&stream, Z_FINISH)
        }}
        guard status == Z_STREAM_END, stream.avail_in == 0, stream.avail_out == 0 else { throw ArchiveError.damaged }
        return result
    }
}

public struct CatalogChannel: Decodable, Sendable {
    public let datasetId: String, protocolVersion: Int, releaseVersion: Int, manifest: CatalogFile
    private let documentType: String
    func validate() throws {
        guard documentType == "channel", datasetId == "fddm", protocolVersion == 3,
              (1...999_999_999).contains(releaseVersion) else { throw ArchiveError.unsupported }
        try manifest.validate(path: "releases/\(releaseVersion)/manifest.json", limit: 1024 * 1024)
    }
    public func release(_ data: Data) throws -> CatalogRelease {
        try validate()
        try manifest.check(data)
        let value = try JSONDecoder().decode(CatalogRelease.self, from: data)
        guard datasetId == "fddm", value.datasetId == datasetId, releaseVersion > 0, releaseVersion == value.releaseVersion,
              protocolVersion == 3, value.protocolVersion == protocolVersion else { throw ArchiveError.unsupported }
        try value.validate()
        return value
    }
}

public struct CatalogRelease: Decodable, Sendable {
    public struct Delta: Decodable, Sendable {
        public let fromVersion: Int, fromStateSha256: String, file: CatalogFile
    }
    public let datasetId: String, protocolVersion: Int, releaseVersion: Int, stateSha256: String, recordCount: Int
    public let snapshot: CatalogFile, deltas: [Delta], summary: String?
    private let documentType: String, recordSchemaVersion: Int, media: Media
    private struct Media: Decodable, Sendable { let fileCount: Int }
    fileprivate func validate() throws {
        guard documentType == "manifest", recordSchemaVersion == 1, media.fileCount == 0,
              recordCount > 0, Set(deltas.map(\.fromVersion)).count == deltas.count else { throw ArchiveError.unsupported }
        let prefix = "releases/\(releaseVersion)/"
        try snapshot.validate(path: prefix + "snapshot.ndjson.gz", limit: 16 * 1024 * 1024)
        for delta in deltas {
            guard delta.fromVersion > 0, delta.fromVersion < releaseVersion else { throw ArchiveError.damaged }
            try delta.file.validate(path: prefix + "delta-from-\(delta.fromVersion).ndjson.gz", limit: 16 * 1024 * 1024)
        }
    }
    public func delta(_ base: Catalog) -> CatalogFile? {
        deltas.first { $0.fromVersion == base.version && $0.fromStateSha256 == base.digest }?.file
    }
    public func catalog(_ compressed: Data, base: Catalog? = nil) throws -> Catalog {
        var records = [String: JSONObject]()
        var file = snapshot
        if let base {
            guard let patch = delta(base), base.dataset == "fddm" else { throw ArchiveError.damaged }
            file = patch
            for record in base.records { if let id = record["id"] as? String { records[id] = record } }
        }
        var seen = Set<String>()
        for line in try file.inflateData(compressed).split(separator: 10) {
            let r = try NextTimeArchive.object(Data(line))
            guard let id = r["id"] as? String, seen.insert(id).inserted else { throw ArchiveError.damaged }
            records[id] = r
        }
        guard records.count == recordCount else { throw ArchiveError.damaged }
        let partition: JSONObject = ["format":"nexttime.public-partition","schemaVersion":1,"coverage":"full","datasetId":"fddm",
            "recordSetSha256":stateSha256,"records":records.keys.sorted().compactMap { records[$0] }]
        let raw = try JSONSerialization.data(withJSONObject: partition)
        try NextTimeArchive.verifyCatalog(raw)
        var result = Catalog(dataset: "fddm", digest: stateSha256, raw: raw); result.version = releaseVersion; result.releaseSummary = summary.map { String($0.prefix(500)) }
        return result
    }
}

public extension Journal {
    var officialCatalog: Catalog? { catalogs.first { $0.dataset == "fddm" && $0.version != nil } }

    /// A colon cannot occur in an external dataset ID. Never give an imported file an official cursor.
    func importKey(for dataset: String) -> String {
        dataset == "fddm" && officialCatalog != nil ? "local:fddm" : dataset
    }

    mutating func install(_ catalog: Catalog) throws {
        guard catalog.dataset == "fddm", let newVersion = catalog.version, newVersion > 0 else { throw ArchiveError.unsupported }
        guard let i = catalogs.firstIndex(where: { $0.dataset == "fddm" }) else { catalogs.append(catalog); return }
        let old = catalogs[i]
        if let version = old.version {
            guard newVersion > version else { throw ArchiveError.invalid("不能覆盖已安装的官方版本。") }
            library.previous = old
        } else if old.digest != catalog.digest {
            // 1.0.x stored manually imported catalogs under the same name. Preserve their local links.
            let key = "local:fddm"
            guard !catalogs.contains(where: { $0.dataset == key }) else { throw ArchiveError.damaged }
            catalogs[i].dataset = key
            for j in events.indices where events[j].catalogReference?.dataset == "fddm" && events[j].catalogReference?.releaseVersion == nil {
                events[j].catalogReference?.dataset = key
            }
            for j in deleted.indices where deleted[j].event?.catalogReference?.dataset == "fddm" && deleted[j].event?.catalogReference?.releaseVersion == nil {
                deleted[j].event?.catalogReference?.dataset = key
            }
            for j in library.favorites.indices where library.favorites[j].dataset == "fddm" && library.favorites[j].releaseVersion == nil {
                library.favorites[j].dataset = key
            }
            catalogs.append(catalog)
            return
        }
        catalogs[i] = catalog
    }

    mutating func rollbackCatalog() {
        guard let previous = library.previous, previous.dataset == "fddm", previous.version != nil,
              let i = catalogs.firstIndex(where: { $0.dataset == previous.dataset }) else { return }
        catalogs[i] = previous
        library.previous = nil
        library.autoSync = false
        library.checked = nil
    }
}
