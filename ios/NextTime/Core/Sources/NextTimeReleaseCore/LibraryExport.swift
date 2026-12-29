import Foundation

public enum LibrarySelection: Sendable {
    case all, selected(Set<String>)

    public func includes(_ id: String?) -> Bool {
        switch self {
        case .all: true
        case .selected(let ids): id.map(ids.contains) ?? false
        }
    }
}

public struct LibraryOptions: Sendable, Equatable {
    public var media = true, notes = true, received = false
    public init() {}
}

/// Freeze the validated manifest shown in the preview. Writing must not recompute scope or options.
public struct LibraryPackage: Sendable {
    public let manifest: Data
    public let count: Int, mediaCount: Int, bytes: Int64
    public let memoryIDs: [String]
    public let standaloneCount: Int

    public func write(to url: URL, progress: (Int) -> Void = { _ in }, asset: (String) throws -> URL) throws {
        try NextTimeArchive.writeVerified(manifest: manifest, to: url, progress: progress, asset: asset)
    }
}

extension Catalog {
    var exportTitles: [String: String] {
        Dictionary(records.compactMap { record -> (String, String)? in
            guard let id = record["id"] as? String, let name = (record["data"] as? JSONObject)?["title"] as? String else { return nil }
            return (id, name)
        }, uniquingKeysWith: { first, _ in first })
    }
}

extension Dictionary where Key == String, Value == Any {
    func rows(_ key: String) -> [JSONObject] { self[key] as? [JSONObject] ?? [] }
    func string(_ key: String) throws -> String {
        guard let value = self[key] as? String else { throw ArchiveError.damaged }
        return value
    }
    func serialized() throws -> Data { try JSONSerialization.data(withJSONObject: self, options: [.sortedKeys]) }
}

/// Keep only references reachable from one event and (optionally) one memory.
/// In particular a received package is not itself a safe unit to re-share.
struct LibraryIndex {
    let events: [String: JSONObject], assets: [String: JSONObject], authors: [String: JSONObject]
    let snapshots: [Data: JSONObject]
    init(_ body: JSONObject) throws {
        func index(_ key: String) throws -> [String: JSONObject] {
            var result: [String: JSONObject] = [:]
            for row in body.rows(key) {
                let id = try row.string("id")
                if let old = result[id], try old.serialized() != row.serialized() { throw ArchiveError.invalid("同一标识对应不同内容，请分开导出。") }
                result[id] = row
            }
            return result
        }
        events = try index("events"); assets = try index("assets"); authors = try index("authors")
        var byRef: [Data: JSONObject] = [:]
        for snapshot in body.rows("publicSnapshots") {
            guard let ref = snapshot["reference"] as? JSONObject else { throw ArchiveError.damaged }
            byRef[try ref.serialized()] = snapshot
        }
        snapshots = byRef
        guard body.rows("overrides").isEmpty else { throw ArchiveError.invalid("暂不支持含资料修订的回忆包，请保留原文件。") }
    }

    func slice(event: JSONObject, memory: JSONObject?) throws -> JSONObject {
        let fragments = memory?.rows("fragments") ?? []
        let uses = event.rows("publicMedia") + (memory?.rows("pendingMedia") ?? []) + fragments.flatMap { $0.rows("media") }
        let media = try Set(uses.map { try $0.string("assetId") }).sorted().map { id -> JSONObject in
            guard let asset = assets[id] else { throw ArchiveError.invalid("部分素材缺少资料，请检查后重试。") }
            return asset
        }
        let memories = [memory].compactMap { $0 }
        let owners = [event] + memories + media + fragments
        let credits = owners + owners.flatMap { $0.rows("attribution") }
        let names = try Set(credits.compactMap { $0["authorId"] as? String }).sorted().map { id -> JSONObject in
            guard let author = authors[id] else { throw ArchiveError.damaged }; return author
        }
        var refs = media.compactMap { ($0["publicSource"] as? JSONObject)?["reference"] as? JSONObject }
        if let ref = event["publicRef"] as? JSONObject { refs.append(ref) }
        var seen = Set<Data>(), baselines = [JSONObject]()
        for ref in refs {
            let key = try ref.serialized()
            guard let snapshot = snapshots[key] else { throw ArchiveError.damaged }
            if seen.insert(key).inserted { baselines.append(snapshot) }
        }
        return ["format":"nexttime.content", "schemaVersion":2, "events":[event], "memories":memories, "authors":names,
                "assets":media, "publicSnapshots":baselines, "overrides":[], "eventBindings":[]]
    }
}

private struct PackageBuilder {
    let exporter: String, options: LibraryOptions
    var rows: [String: [JSONObject]] = [:], known: [String: [Data: Data]] = [:]
    var bindings = [JSONObject]()

    mutating func add(_ body: JSONObject, memoryID: String, target: String? = nil) throws {
        let index = try LibraryIndex(body)
        guard var memory = body.rows("memories").first(where: { $0["id"] as? String == memoryID }),
              var event = index.events[try memory.string("eventId")] else { throw ArchiveError.damaged }
        var changed = false
        if !options.notes, memory["note"] is String { memory["note"] = NSNull(); changed = true }
        if !options.media {
            if !event.rows("publicMedia").isEmpty {
                event["publicMedia"] = []; event["coverAssetId"] = NSNull()
            }
            if !memory.rows("pendingMedia").isEmpty { changed = true }
            memory["pendingMedia"] = []; memory["coverAssetId"] = NSNull()
            memory["fragments"] = memory.rows("fragments").map { fragment -> JSONObject in
                guard !fragment.rows("media").isEmpty else { return fragment }
                var copy = fragment; copy["media"] = []; copy["coverAssetId"] = NSNull()
                copy["revisionId"] = newID(); changed = true; return copy
            }
        }
        if changed { memory["revisionId"] = newID() }
        let slice = try index.slice(event: event, memory: memory)
        for group in ["events", "memories", "assets", "authors", "publicSnapshots"] {
            for var row in slice.rows(group) {
                let key: Data
                if let ref = row["reference"] as? JSONObject { key = try ref.serialized() }
                else { key = Data(try row.string("id").utf8) }
                if group == "authors", row["id"] as? String == exporter { row["displayName"] = "NextTime 用户" }
                let data = try row.serialized()
                if let old = known[group]?[key] {
                    guard old == data, group != "memories" else {
                        throw ArchiveError.invalid("选中的资料含有同一标识的不同副本。请分开导出，或关闭「收到的回忆」。")
                    }
                    continue
                }
                known[group, default: [:]][key] = data
                rows[group, default: []].append(row)
            }
        }
        if let target { bindings.append(["authorId":exporter, "memoryId":memoryID, "eventId":target]) }
    }

    func finish(memoryIDs: [String], standaloneCount: Int) throws -> LibraryPackage {
        let roots = try (rows["events"] ?? []).map { try $0.string("id") }
        guard !roots.isEmpty else { throw ArchiveError.invalid("请至少选择一条回忆。") }
        guard roots.count <= 2000, (rows["memories"]?.count ?? 0) <= 5000, (rows["assets"]?.count ?? 0) <= 20000 else {
            throw ArchiveError.invalid("超出单个文件的容量限制，请按年份分批导出。")
        }
        var body: JSONObject = ["format":"nexttime.content", "schemaVersion":2, "overrides":[], "eventBindings":bindings]
        for key in ["events", "memories", "assets", "authors", "publicSnapshots"] { body[key] = rows[key] ?? [] }
        let part: JSONObject = ["format":"nexttime.private-partition", "schemaVersion":1, "scope":"library_export",
                                "exporterId":exporter, "rootEventIds":roots, "content":body]
        let manifest = try NextTimeArchive.manifest(for: ["format":"nexttime.content", "schemaVersion":4, "public":NSNull(), "private":part])
        let entries = try NextTimeArchive.object(manifest).rows("entries")
        let bytes = try entries.reduce(Int64(48 + manifest.count)) { total, entry in
            guard let size = entry["bytes"] as? Int64 else { throw ArchiveError.damaged }; return total + size
        }
        guard bytes <= NextTimeArchive.packageLimit else { throw ArchiveError.invalid("文件超过 4 GiB，请分批导出。") }
        return LibraryPackage(manifest: manifest, count: body.rows("memories").count, mediaCount: entries.count, bytes: bytes, memoryIDs: memoryIDs, standaloneCount: standaloneCount)
    }
}

public extension Journal {
    func libraryPackage(selection: LibrarySelection, options: LibraryOptions = .init()) throws -> LibraryPackage {
        let chosen = events.filter { selection.includes($0.id) }
        if case .selected(let ids) = selection, ids.isEmpty || ids.count != chosen.count {
            throw ArchiveError.invalid("所选回忆已变化，请重新选择。")
        }
        guard chosen.count <= 2000 else { throw ArchiveError.invalid("一个文件最多包含 2,000 场演出，请按年份分批导出。") }
        let datasets = Set(chosen.compactMap { $0.catalogReference?.dataset })
        var titles = [String: [String: String]]()
        for catalog in catalogs where datasets.contains(catalog.dataset) { titles[catalog.dataset] = catalog.exportTitles }
        let linked = chosen.filter { $0.catalogReference?.releaseVersion != nil }
        let digests = try NextTimeArchive.digests(linked.compactMap { $0.catalogReference?.record })
        let hashes = Dictionary(zip(linked.map(\.id), digests), uniquingKeysWith: { first, _ in first })
        let included = options.received ? received.filter { selection.includes($0.localEventID) } : []
        let originalIDs = Set(included.compactMap { $0.memory["eventId"] as? String })
        var builder = PackageBuilder(exporter: authorID, options: options), exported = [String: String]()
        for event in chosen {
            try Task.checkCancellation()
            let content = try project(event: event, scope: .full, titles: titles[event.catalogReference?.dataset ?? ""] ?? [:], baselineDigest: hashes[event.id])
            guard let part = content["private"] as? JSONObject, var body = part["content"] as? JSONObject else { throw ArchiveError.damaged }
            // A local copy created from a friend's event can share its original ID.
            // Keep the original record intact and bind it to the editable local copy.
            if var record = body.rows("events").first, var memory = body.rows("memories").first,
               originalIDs.contains(try record.string("id")), event.receivedEvent != nil {
                record["id"] = event.id; memory["eventId"] = event.id
                body["events"] = [record]; body["memories"] = [memory]
            }
            exported[event.id] = try body.rows("events").first?.string("id")
            try builder.add(body, memoryID: event.memoryID)
        }
        if options.received {
            for item in included {
                try Task.checkCancellation()
                guard item.authorID != authorID else { throw ArchiveError.invalid("收到的副本与本人身份重合，请关闭「收到的回忆」后导出。") }
                try builder.add(item.body, memoryID: item.memoryID, target: item.localEventID.flatMap { exported[$0] })
            }
        }
        return try builder.finish(memoryIDs: chosen.map(\.memoryID), standaloneCount: chosen.compactMap(\.catalogReference).count - linked.count)
    }
}
