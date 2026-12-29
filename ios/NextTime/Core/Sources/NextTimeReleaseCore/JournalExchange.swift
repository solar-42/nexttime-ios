import Foundation

public enum ShareScope: String, CaseIterable, Identifiable, Sendable {
    case event = "public_event", full = "full_event", fragments
    public var id: String { rawValue }
    public var title: String {
        switch self { case .event: "演出资料"; case .full: "这场回忆"; case .fragments: "选定片段" }
    }
}

public extension Event {
    var importedEventBody: JSONObject {
        receivedEventBody.flatMap { try? NextTimeArchive.object($0) } ?? [:]
    }

    var importedEventMedia: [JSONObject] {
        let original = receivedEvent.flatMap { try? NextTimeArchive.object($0) } ?? [:]
        let assets = importedEventBody["assets"] as? [JSONObject] ?? []
        let byID = Dictionary(assets.compactMap { asset in
            (asset["id"] as? String).map { ($0, asset) }
        }, uniquingKeysWith: { first, _ in first })
        return (original["publicMedia"] as? [JSONObject] ?? []).compactMap { use in
            guard let id = use["assetId"] as? String, let asset = byID[id] else { return nil }
            return asset
        }
    }
}

public extension Journal {
    func projection(event: Event, scope: ShareScope, fragmentIDs: Set<String> = []) throws -> JSONObject {
        try project(event: event, scope: scope, fragmentIDs: fragmentIDs, titles: nil, baselineDigest: nil)
    }

    internal func project(event: Event, scope: ShareScope, fragmentIDs: Set<String> = [],
                          titles: [String: String]?, baselineDigest: String?) throws -> JSONObject {
        let absent = NSNull()
        let baseline = event.catalogReference
        let baselineRecord = baseline?.record ?? [:]
        let publicData = baselineRecord["data"] as? JSONObject ?? [:]
        let receivedEvent = event.receivedEvent.flatMap { try? NextTimeArchive.object($0) } ?? [:]
        let receivedFields = receivedEvent["fields"] as? JSONObject ?? [:]
        let fieldsSource = receivedFields.isEmpty ? publicData : receivedFields
        var location = fieldsSource["location"] as? JSONObject ?? [:]
        for (key, value) in [("city",event.fields.city),("venue",event.fields.venue),("address",event.fields.address)] {
            location[key] = nullIfEmpty(value)
        }
        if let prior = fieldsSource["location"] as? JSONObject,
           ["city", "venue", "address"].contains(where: { (prior[$0] as? String ?? "") != (location[$0] as? String ?? "") }) {
            location["coordinates"] = absent; location["mapUrl"] = absent
        }
        for key in ["countryCode","region","coordinates","mapUrl"] where location[key] == nil { location[key] = absent }
        if location["mode"] == nil { location["mode"] = "physical" }
        var links: [JSONObject] = (fieldsSource["links"] as? [JSONObject] ?? []).compactMap { link in
            guard let url = link["url"] as? String else { return nil }
            return ["url":url, "title":link["title"] as? String ?? link["label"] as? String ?? "来源"]
        }
        if !event.fields.url.isEmpty, !links.contains(where: { $0["url"] as? String == event.fields.url }) {
            links.insert(["title":"演出链接", "url":event.fields.url], at: 0)
        }
        var time = fieldsSource["time"] as? JSONObject ?? [:]
        if (time["date"] as? String ?? "") != event.fields.date { time["startsAt"] = absent }
        time["date"] = nullIfEmpty(event.fields.date)
        for key in ["startsAt", "timeZone"] where time[key] == nil { time[key] = absent }
        let catalogTitles = titles ?? catalogs.first(where: { $0.dataset == baseline?.dataset })?.exportTitles ?? [:]
        let setlist = (fieldsSource["setlist"] as? [JSONObject] ?? []).map { entry -> JSONObject in
            let performerIDs = entry["performerIds"] as? [String] ?? []
            var projected: JSONObject = ["id": entry["id"] ?? absent, "position": entry["position"] ?? absent,
                "section": entry["section"] ?? "other", "note": entry["note"] ?? absent,
                "performerNames": entry["performerNames"] ?? performerIDs.compactMap { catalogTitles[$0] }]
            projected["parts"] = (entry["parts"] as? [JSONObject] ?? []).map { part -> JSONObject in
                let id = part["songId"] as? String
                let title = (part["title"] as? String) ?? (part["titleText"] as? String) ?? id.flatMap { catalogTitles[$0] }
                return ["songId": part["songId"] ?? absent, "title": String((title ?? "曲名待考").prefix(300)), "recordingId": part["recordingId"] ?? absent]
            }
            return projected
        }
        let fields: JSONObject = ["title":event.fields.title, "artistNames":fieldsSource["artistNames"] ?? (fieldsSource["artistIds"] as? [String] ?? []).compactMap { catalogTitles[$0] },
            "performanceType":fieldsSource["performanceType"] ?? absent,"originalType":fieldsSource["originalType"] ?? absent,
            "status":fieldsSource["status"] ?? "unknown","time":time,
            "location":location,"setlistStatus":fieldsSource["setlistStatus"] ?? "unknown","setlist":setlist,"links":links]
        let importedBody = scope == .fragments ? [:] : event.importedEventBody
        let importedAssets = importedBody["assets"] as? [JSONObject] ?? []
        let publicMedia = scope == .fragments ? [] : receivedEvent["publicMedia"] as? [JSONObject] ?? []
        let cover = scope == .fragments ? absent : receivedEvent["coverAssetId"] ?? absent
        var snapshots = importedBody["publicSnapshots"] as? [JSONObject] ?? []
        var publicRef: Any = absent
        // A standalone catalog supplies a record revision but no release version.
        if let baseline, let releaseVersion = baseline.releaseVersion, scope != .fragments {
            let ref: JSONObject = ["datasetId":baseline.dataset,"recordId":baseline.recordID,"revision":baseline.revision,
                "releaseVersion":releaseVersion,"recordSha256":try baselineDigest ?? NextTimeArchive.digestJSON(baselineRecord)]
            publicRef = ref
            if !snapshots.contains(where: { item in
                guard let existing = item["reference"] as? JSONObject else { return false }
                return NSDictionary(dictionary: existing).isEqual(to: ref)
            }) {
                snapshots.append(["reference":ref,"record":baselineRecord])
            }
        }
        let exportedEventID = receivedEvent["id"] as? String ?? event.id
        let eventRecord: JSONObject = ["id":exportedEventID,"authorId":scope == .event ? absent as Any : authorID,
            "revisionId":event.revision,"createdAt":event.created,"updatedAt":event.updated,"publicRef":publicRef,
            "fields":fields,"coverAssetId":cover,"publicMedia":publicMedia]
        let selected = scope == .fragments ? event.fragments.filter { fragmentIDs.contains($0.id) } : event.fragments
        let pending = scope == .full ? event.pending : []
        guard scope != .fragments || !selected.isEmpty else { throw ArchiveError.invalid("请至少选择一个片段。") }
        let mediaIDs = Set(scope == .event ? [] : (selected.flatMap(\.media) + pending).map(\.assetID))
        let media = assets.filter { mediaIDs.contains($0.id) }.map { asset -> JSONObject in
            ["id":asset.id,"revisionId":asset.revision,"authorId":authorID,"createdAt":asset.created,"updatedAt":asset.created,
             "name":asset.name,"kind":asset.isVideo ? "video" : "photo","mimeType":asset.mime,"blobSha256":asset.digest,
             "bytes":asset.bytes,"width":asset.width as Any? ?? absent,"height":asset.height as Any? ?? absent,
             "durationMs":asset.durationMS as Any? ?? absent,"occurredAt":occurrence(),
             "attribution":asset.attribution.compactMap { try? NextTimeArchive.object($0) },"publicSource":absent]
        }
        let fragments = selected.map { fragment -> JSONObject in
            ["id":fragment.id,"revisionId":fragment.revision,"createdAt":fragment.created,"updatedAt":fragment.updated,
             "title":fragment.title,"text":fragment.text,"stage":fragment.stage.rawValue,"place":fragment.place,
             "occurredAt":occurrence(fragment.precision,fragment.occurrence),"links":[],"media":fragment.media.map(usage),
             "coverAssetId":absent,"attribution":fragment.attribution.compactMap { try? NextTimeArchive.object($0) }]
        }
        let memory: JSONObject = ["id":event.memoryID,"authorId":authorID,"eventId":exportedEventID,
            "revisionId":event.memoryRevision,"createdAt":event.created,"updatedAt":event.updated,
            "extent":scope == .fragments ? "fragments" : "full","derivedFromRevisionId":scope == .fragments ? event.memoryRevision as Any : absent,
            "personalTitle":absent,"flags":scope == .full ? ["offline":event.flags.offline,"online":event.flags.online,
                "wish":event.flags.wish,"organized":event.flags.organized] as Any : absent,
            "note":scope == .full ? nullIfEmpty(event.note) : absent,"coverAssetId":absent,"fragments":fragments,
            "pendingMedia":pending.map(usage),"attribution":[]]
        let attribution = (media + importedAssets + fragments).flatMap { $0["attribution"] as? [JSONObject] ?? [] }
        let authorIDs = Set((attribution + importedAssets).compactMap { $0["authorId"] as? String })
        var authors: [JSONObject] = scope == .event ? [] : [["id":authorID,"displayName":authorName]]
        let importedAuthors = importedBody["authors"] as? [JSONObject] ?? []
        for id in authorIDs.sorted() where scope == .event || id != authorID {
            let original = importedAuthors.first { $0["id"] as? String == id }
                ?? received.lazy.compactMap { ($0.body["authors"] as? [JSONObject])?.first { $0["id"] as? String == id } }.first
            authors.append(original ?? ["id":id,"displayName":"原作者"])
        }
        let content: JSONObject = ["format":"nexttime.content","schemaVersion":2,"events":[eventRecord],"authors":authors,
            "memories":scope == .event ? [] : [memory],"assets":importedAssets + media,"overrides":[],"eventBindings":[],"publicSnapshots":snapshots]
        let part: JSONObject = ["format":"nexttime.private-partition","schemaVersion":1,"scope":scope.rawValue,
            "rootEventIds":[exportedEventID],"content":content]
        return ["format":"nexttime.content", "schemaVersion":3,"public":absent,"private":part]
    }

    mutating func importCatalog(_ partition: JSONObject, replace: Bool) throws -> Bool {
        guard let dataset = partition["datasetId"] as? String, let digest = partition["recordSetSha256"] as? String else { throw ArchiveError.damaged }
        if dataset == "fddm", officialCatalog?.digest == digest { return false }
        let key = importKey(for: dataset)
        let incoming = Catalog(dataset: key, digest: digest, raw: try JSONSerialization.data(withJSONObject: partition))
        if let index = catalogs.firstIndex(where: { $0.dataset == key }) {
            guard catalogs[index].digest != digest, replace else { return false }
            catalogs[index] = incoming
        } else { catalogs.append(incoming) }
        return true
    }

    func match(_ incoming: JSONObject) -> String? {
        if let id = incoming["id"] as? String, let match = events.first(where: { $0.id == id || $0.receivedEvent.flatMap { try? NextTimeArchive.object($0)["id"] as? String } == id }) {
            return match.id
        }
        if let ref = incoming["publicRef"] as? JSONObject,
           let ds = ref["datasetId"] as? String, let key = ref["recordId"] as? String,
           let match = events.first(where: { $0.catalogReference?.dataset == ds && $0.catalogReference?.recordID == key }) { return match.id }
        return nil
    }

    mutating func importPrivate(_ part: JSONObject, replace: Bool, target: String? = nil) throws -> Bool {
        guard let kind = part["scope"] as? String, let body = part["content"] as? JSONObject,
              let records = body["events"] as? [JSONObject], records.count == 1, let record = records.first,
              let fields = record["fields"] as? JSONObject else { throw ArchiveError.unsupported }
        guard let scope = ShareScope(rawValue: kind) else { throw ArchiveError.unsupported }
        let existing = target ?? (body["eventBindings"] as? [JSONObject])?.compactMap { $0["eventId"] as? String }.first(where: { loadEvent($0) != nil }) ?? match(record)
        if scope == .event {
            guard existing == nil else { return false }
            var event = Event(); event.fields = Fields(publicData: fields)
            event.receivedEvent = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            event.receivedEventBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            if let reference = record["publicRef"] as? JSONObject,
               let dataset = reference["datasetId"] as? String, let recordID = reference["recordId"] as? String,
               let revision = reference["revision"] as? Int,
               let referenceDigest = reference["recordSha256"] as? String,
               let snapshot = (body["publicSnapshots"] as? [JSONObject])?.first(where: {
                   let ref = $0["reference"] as? JSONObject
                   return ref?["datasetId"] as? String == dataset && ref?["recordId"] as? String == recordID &&
                       ref?["revision"] as? Int == revision && ref?["recordSha256"] as? String == referenceDigest
               })?["record"] as? JSONObject {
                event.catalogReference = CatalogReference(dataset: dataset, recordID: recordID, revision: revision,
                    snapshot: try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]),
                    releaseVersion: reference["releaseVersion"] as? Int)
            }
            put(event)
            return true
        }
        guard let memories = body["memories"] as? [JSONObject], !memories.isEmpty else { throw ArchiveError.damaged }
        let raw = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        var candidates: [Received] = []
        for memory in memories {
            guard let author = memory["authorId"] as? String, let id = memory["id"] as? String,
                  let extent = memory["extent"] as? String, let revision = memory["revisionId"] as? String else { throw ArchiveError.damaged }
            if author == authorID, events.contains(where: { $0.memoryID == id }) || deleted.contains(where: { $0.event?.memoryID == id }) || knownExports.contains(id) { continue }
            let digest = try memoryDigest(memory, body: body)
            let item = Received(authorID: author, memoryID: id, extent: extent, revision: revision, digest: digest, raw: raw, localEventID: existing)
            let latest = received.filter { $0.authorID == author && $0.memoryID == id && $0.extent == extent }
            let sameRevision = latest.filter { $0.revision == revision }
            if sameRevision.contains(where: { $0.digest == digest }) { continue }
            for previous in sameRevision {
                guard extent == "fragments", try compatibleSelections(previous: previous, memory: memory, body: body) else {
                    throw ArchiveError.invalid("同一回忆修订含有两份不同内容。")
                }
            }
            if latest.contains(where: { $0.revision != revision }) && !replace { continue }
            candidates.append(item)
        }
        for item in candidates {
            if item.extent == "full" { received.removeAll { $0.id == item.id } }
            received.append(item)
        }
        return !candidates.isEmpty
    }
}

private func occurrence(_ precision: String = "unknown", _ value: String = "") -> JSONObject {
    ["precision":precision,"value":nullIfEmpty(value),"timeZone":NSNull()]
}
private func usage(_ use: MediaUse) -> JSONObject {
    ["id":use.id,"assetId":use.assetID,"caption":use.caption]
}
private func nullIfEmpty(_ value: String) -> Any { value.isEmpty ? NSNull() : value as Any }

private func assetIDs(_ object: JSONObject, mediaKey: String) -> Set<String> {
    Set((object[mediaKey] as? [JSONObject] ?? []).compactMap { $0["assetId"] as? String })
}

private func attachedAssets(_ ids: Set<String>, body: JSONObject) -> [JSONObject] {
    (body["assets"] as? [JSONObject] ?? []).filter { ids.contains($0["id"] as? String ?? "") }
        .sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
}

private func memoryDigest(_ memory: JSONObject, body: JSONObject) throws -> String {
    try NextTimeArchive.digestJSON(memoryPayload(memory, body: body))
}

func memoryPayload(_ memory: JSONObject, body: JSONObject) -> JSONObject {
    let fragments = memory["fragments"] as? [JSONObject] ?? []
    let ids = fragments.reduce(assetIDs(memory, mediaKey: "pendingMedia")) { $0.union(assetIDs($1, mediaKey: "media")) }
    return ["memory": memory, "assets": attachedAssets(ids, body: body)]
}

private func compatibleSelections(previous: Received, memory: JSONObject, body: JSONObject) throws -> Bool {
    let oldFragments = previous.memory["fragments"] as? [JSONObject] ?? []
    let newFragments = memory["fragments"] as? [JSONObject] ?? []
    let oldIDs = Set(oldFragments.compactMap { $0["id"] as? String })
    let newIDs = Set(newFragments.compactMap { $0["id"] as? String })
    guard oldIDs != newIDs else { return false }
    let overlap = oldIDs.intersection(newIDs)
    func shared(_ value: JSONObject) -> JSONObject {
        var shared = value
        shared["fragments"] = (value["fragments"] as? [JSONObject] ?? []).filter { overlap.contains($0["id"] as? String ?? "") }
        return shared
    }
    return try memoryDigest(shared(previous.memory), body: previous.body) == memoryDigest(shared(memory), body: body)
}
