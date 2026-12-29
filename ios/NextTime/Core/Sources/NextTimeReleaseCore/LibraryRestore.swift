import Foundation

public enum LibraryImportMode: Sendable { case receive, restore }

public struct LibraryImportResult: Sendable, Equatable {
    public fileprivate(set) var restored = 0, received = 0, replaced = 0, skipped = 0
}

public struct LibraryConflict: Identifiable, Sendable {
    // Include the currently displayed local revision, so consent cannot replace a later revision.
    public let id: String, title: String, author: String, incomingRevision: String
}

private let unsupportedBackup = ArchiveError.invalid("文件包含此版本无法完整恢复的字段。请保留原件，或作为收到的回忆导入。")

private func restoredUses(_ rows: [JSONObject]) throws -> [MediaUse] {
    try rows.map { row in
        var use = MediaUse(assetID: try row.string("assetId"))
        use.id = try row.string("id"); use.caption = try row.string("caption")
        return use
    }
}

private extension Fragment {
    init(backup row: JSONObject) throws {
        self.init()
        guard row.rows("links").isEmpty, row["coverAssetId"] is NSNull,
              let occurrence = row["occurredAt"] as? JSONObject, occurrence["timeZone"] is NSNull,
              let stage = Stage(rawValue: try row.string("stage")) else { throw unsupportedBackup }
        id = try row.string("id"); revision = try row.string("revisionId")
        created = try row.string("createdAt"); updated = try row.string("updatedAt")
        title = try row.string("title"); text = try row.string("text"); place = try row.string("place")
        self.stage = stage; precision = try occurrence.string("precision"); self.occurrence = occurrence["value"] as? String ?? ""
        media = try restoredUses(row.rows("media")); attribution = try row.rows("attribution").map { try $0.serialized() }
    }
}

private extension Asset {
    init(backup row: JSONObject, exporter: String) throws {
        guard row["authorId"] as? String == exporter, row["sourceTag"] == nil, row["chapters"] == nil,
              row["kind"] as? String != "audio", row["publicSource"] is NSNull,
              let date = row["createdAt"] as? String, date == row["updatedAt"] as? String,
              let occurrence = row["occurredAt"] as? JSONObject, occurrence["precision"] as? String == "unknown",
              occurrence["value"] is NSNull, occurrence["timeZone"] is NSNull,
              let bytes = row["bytes"] as? Int64 else { throw unsupportedBackup }
        self.init(name: try row.string("name"), mime: try row.string("mimeType"), digest: try row.string("blobSha256"),
                  bytes: bytes, width: row["width"] as? Int, height: row["height"] as? Int, durationMS: row["durationMs"] as? Int)
        id = try row.string("id"); revision = try row.string("revisionId"); created = date
        attribution = try row.rows("attribution").map { try $0.serialized() }
    }
}

private extension Event {
    init(backup record: JSONObject, memory: JSONObject, index: LibraryIndex) throws {
        self.init()
        guard let data = record["fields"] as? JSONObject, record["authorId"] as? String == memory["authorId"] as? String,
              memory["personalTitle"] is NSNull, memory["coverAssetId"] is NSNull, memory["derivedFromRevisionId"] is NSNull,
              memory.rows("attribution").isEmpty, let flags = memory["flags"] as? JSONObject,
              let offline = flags["offline"] as? Bool, let online = flags["online"] as? Bool,
              let wish = flags["wish"] as? Bool, let organized = flags["organized"] as? Bool else { throw unsupportedBackup }
        id = try record.string("id"); revision = try record.string("revisionId")
        created = try record.string("createdAt"); updated = try record.string("updatedAt")
        guard created == memory["createdAt"] as? String, updated == memory["updatedAt"] as? String else { throw unsupportedBackup }
        memoryID = try memory.string("id"); memoryRevision = try memory.string("revisionId")
        self.flags.offline = offline; self.flags.online = online; self.flags.wish = wish; self.flags.organized = organized
        note = memory["note"] as? String ?? ""; fields = Fields(publicData: data)
        fragments = try memory.rows("fragments").map(Fragment.init(backup:)); pending = try restoredUses(memory.rows("pendingMedia"))
        // Never retain other memories, private media or unrelated snapshot records in an event.
        receivedEvent = try record.serialized()
        if !record.rows("publicMedia").isEmpty { receivedEventBody = try index.slice(event: record, memory: nil).serialized() }
        if let ref = record["publicRef"] as? JSONObject {
            guard let snapshot = try index.snapshots[ref.serialized()]?["record"] as? JSONObject,
                  let revision = ref["revision"] as? Int else { throw ArchiveError.damaged }
            catalogReference = CatalogReference(dataset: try ref.string("datasetId"), recordID: try ref.string("recordId"),
                revision: revision, snapshot: try snapshot.serialized(), releaseVersion: ref["releaseVersion"] as? Int)
        }
    }
}

public extension Journal {
    var canRestoreAuthor: Bool {
        events.isEmpty && received.isEmpty && assets.isEmpty && deleted.isEmpty && jobs.isEmpty &&
            library.inbox.isEmpty && knownExports.isEmpty
    }

    func libraryConflicts(_ part: JSONObject) -> [LibraryConflict] {
        guard !received.isEmpty, part["scope"] as? String == "library_export",
              let body = part["content"] as? JSONObject else { return [] }
        let prior = Dictionary(received.filter { $0.extent == "full" }.map { ($0.memoryID, $0) }, uniquingKeysWith: { a, _ in a })
        let events = Dictionary(body.rows("events").compactMap { row -> (String, String)? in
            guard let id = row["id"] as? String, let title = (row["fields"] as? JSONObject)?["title"] as? String else { return nil }
            return (id, title)
        }, uniquingKeysWith: { a, _ in a })
        return body.rows("memories").compactMap { memory in
            guard memory["extent"] as? String == "full", let id = memory["id"] as? String,
                  let current = prior[id], current.authorID == memory["authorId"] as? String,
                  let revision = memory["revisionId"] as? String, revision != current.revision else { return nil }
            let title = events[memory["eventId"] as? String ?? ""] ?? "未命名演出"
            return LibraryConflict(id: current.revisionKey, title: title, author: current.authorID, incomingRevision: revision)
        }
    }

    /// Input must be the private partition of a verified archive. An exporter ID is a label,
    /// never authorization: only the explicit restore path can create editable local memories.
    mutating func importLibrary(_ part: JSONObject, mode: LibraryImportMode, replacing: Set<String> = []) throws -> LibraryImportResult {
        guard part["scope"] as? String == "library_export", let body = part["content"] as? JSONObject,
              !body.rows("memories").isEmpty else { throw ArchiveError.damaged }
        let exporter = part["exporterId"] as? String
        let index = try LibraryIndex(body)
        let memories = body.rows("memories")
        let mine = memories.filter { mode == .restore && $0["authorId"] as? String == exporter && $0["extent"] as? String == "full" }
        guard mode != .restore || (exporter != nil && !mine.isEmpty) else { throw ArchiveError.invalid("没有可确认来源的本人完整回忆。") }
        let ownIDs = Set(try mine.map { try $0.string("id") })
        var result = LibraryImportResult(), draft = self
        if mode == .restore, canRestoreAuthor, let exporter { draft.authorID = exporter }
        var byAsset = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let protected = events + deleted.compactMap(\.event)
        var usedEvents = Set(protected.map(\.id) + protected.compactMap { $0.receivedEvent.flatMap { try? NextTimeArchive.object($0)["id"] as? String } })
        var usedMemories = Set(protected.map(\.memoryID))
        var usedRefs = Set(protected.compactMap { $0.catalogReference?.key })
        var usedFragments = Set(protected.flatMap { $0.fragments.map(\.id) } + deleted.compactMap { $0.fragment?.id })
        var promoted = Set<String>()
        let receivedByMemory = Dictionary(grouping: received, by: \.memoryID)
        for memory in mine {
            try Task.checkCancellation()
            guard let exporter, let record = index.events[try memory.string("eventId")] else { throw ArchiveError.damaged }
            let event = try Event(backup: record, memory: memory, index: index)
            guard !usedEvents.contains(event.id), !usedMemories.contains(event.memoryID),
                  !event.fragments.contains(where: { usedFragments.contains($0.id) }),
                  event.catalogReference.map({ !usedRefs.contains($0.key) }) ?? true else {
                result.skipped += 1; continue
            }
            // A user may have first opened the backup with the default Receive action.
            // Convert only an exact unlinked copy; never discard another revision or a manual binding.
            if let copies = receivedByMemory[event.memoryID] {
                guard copies.count == 1, let copy = copies.first, copy.authorID == exporter,
                      copy.extent == "full", copy.localEventID == nil,
                      copy.raw == (try index.slice(event: record, memory: memory).serialized()) else {
                    result.skipped += 1; continue
                }
                promoted.insert(copy.id)
            }
            let media = Set((event.pending + event.fragments.flatMap(\.media)).map(\.assetID))
            for id in media.sorted() {
                guard let row = index.assets[id] else { throw ArchiveError.damaged }
                let asset = try Asset(backup: row, exporter: exporter)
                if let existing = byAsset[id] {
                    var comparable = existing; comparable.sourceDigest = nil
                    guard comparable == asset else { throw ArchiveError.invalid("本机同一素材已有其他版本，未更改任何回忆。") }
                } else { draft.assets.append(asset); byAsset[id] = asset }
            }
            usedEvents.insert(event.id); usedMemories.insert(event.memoryID); usedFragments.formUnion(event.fragments.map(\.id))
            if let key = event.catalogReference?.key { usedRefs.insert(key) }
            draft.events.append(event); result.restored += 1
        }
        var bindings = [String: String]()
        for binding in body.rows("eventBindings") where binding["authorId"] as? String == exporter {
            bindings[try binding.string("memoryId")] = try binding.string("eventId")
        }
        var incoming = [(Received, JSONObject, Int?)](), expandedBytes = 0
        for memory in memories {
            try Task.checkCancellation()
            let id = try memory.string("id"), author = try memory.string("authorId"), extent = try memory.string("extent")
            if ownIDs.contains(id) { continue }
            let restoredHere = protected.contains { event in
                guard event.memoryID == id, let raw = event.receivedEvent else { return false }
                return (try? NextTimeArchive.object(raw)["authorId"] as? String) == author
            }
            if restoredHere || (author == authorID && (usedMemories.contains(id) || knownExports.contains(id))) {
                result.skipped += 1; continue
            }
            let prior = received.firstIndex { $0.memoryID == id && $0.authorID == author && $0.extent == extent }
            if let prior {
                guard mode == .receive, extent == "full", received[prior].revision != memory["revisionId"] as? String,
                      replacing.contains(received[prior].revisionKey) else { result.skipped += 1; continue }
            }
            guard let event = index.events[try memory.string("eventId")] else { throw ArchiveError.damaged }
            let slice = try index.slice(event: event, memory: memory)
            let raw = try slice.serialized()
            expandedBytes += raw.count
            guard expandedBytes <= 64 * 1024 * 1024 else { throw ArchiveError.invalid("回忆展开后过大，请分批导入。") }
            let target = bindings[id].flatMap { index.events[$0] } ?? event
            let item = Received(authorID: author, memoryID: id, extent: extent, revision: try memory.string("revisionId"),
                                digest: "", raw: raw, localEventID: prior.map { received[$0].localEventID } ?? draft.match(target))
            incoming.append((item, memoryPayload(memory, body: slice), prior))
        }
        let digests = try NextTimeArchive.digests(incoming.map(\.1))
        for ((var item, _, prior), digest) in zip(incoming, digests) {
            item.digest = digest
            if let prior { draft.received[prior] = item; result.replaced += 1 }
            else { draft.received.append(item); result.received += 1 }
        }
        if !promoted.isEmpty { draft.received.removeAll { promoted.contains($0.id) } }
        self = draft
        return result
    }
}
