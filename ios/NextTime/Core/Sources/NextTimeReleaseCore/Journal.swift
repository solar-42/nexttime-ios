import Foundation

public func newID() -> String { UUID().uuidString.lowercased() }
public func timestamp(_ date: Date = .now) -> String { ISO8601DateFormatter().string(from: date) }

public struct Fields: Codable, Equatable, Sendable {
    public var title = "", date = "", city = "", venue = "", address = "", url = ""
    public init() {}
    public init(publicData data: JSONObject) {
        title = data["title"] as? String ?? ""
        date = (data["time"] as? JSONObject)?["date"] as? String ?? ""
        let location = data["location"] as? JSONObject ?? [:]
        city = location["city"] as? String ?? ""; venue = location["venue"] as? String ?? ""
        address = location["address"] as? String ?? ""
        url = (data["links"] as? [JSONObject])?.first?["url"] as? String ?? ""
    }
    public var year: String { String(date.prefix(4)) }

    public func suggestsSameEvent(as other: Self) -> Bool {
        !title.isEmpty && !date.isEmpty && !city.isEmpty && date == other.date &&
            title.localizedCaseInsensitiveCompare(other.title) == .orderedSame &&
            city.localizedCaseInsensitiveCompare(other.city) == .orderedSame
    }
}

public struct Attendance: Codable, Equatable, Sendable {
    public var offline = false, online = false, wish = false, organized = true
    public init() {}
}

public enum Stage: String, Codable, CaseIterable, Identifiable, Sendable {
    case plan, travel, show, after, other
    public var id: String { rawValue }
    public var title: String {
        switch self { case .plan: "计划"; case .travel: "途中"; case .show: "现场"; case .after: "回望"; case .other: "其他" }
    }
}

public struct Fragment: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), revision = newID(), created = timestamp(), updated = timestamp()
    public var title = "", text = "", place = ""
    public var stage: Stage = .other
    public var precision = "unknown", occurrence = ""
    public var media: [MediaUse] = []
    public var attribution: [Data] = []
    public init() {}
}

public struct MediaUse: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), assetID: String
    public var caption = ""
    public init(assetID: String) { self.assetID = assetID }
}

public struct Event: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), revision = newID(), created = timestamp(), updated = timestamp()
    public var memoryID = newID(), memoryRevision = newID()
    public var fields = Fields(), flags = Attendance(), note = ""
    public var fragments: [Fragment] = [], pending: [MediaUse] = []
    public var catalogReference: CatalogReference?
    public var receivedEvent: Data?
    public var receivedEventBody: Data?
    public init() {}
    public var isWish: Bool { flags.wish && !flags.offline && !flags.online }
    public func uses(in fragmentID: String?) -> [MediaUse] {
        guard let fragmentID else { return pending }
        return fragments.first(where: { $0.id == fragmentID })?.media ?? []
    }
    public mutating func assign(_ uses: [MediaUse], to fragmentID: String?) -> Bool {
        if let fragmentID {
            guard let index = fragments.firstIndex(where: { $0.id == fragmentID }) else { return false }
            fragments[index].media = uses
            fragments[index].revision = newID(); fragments[index].updated = timestamp()
        } else { pending = uses }
        return true
    }
}

public struct Asset: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), revision = newID(), created = timestamp()
    public var name: String, mime: String, digest: String
    public var bytes: Int64, width: Int?, height: Int?, durationMS: Int?
    public var attribution: [Data] = []
    public init(name: String, mime: String, digest: String, bytes: Int64, width: Int?, height: Int?, durationMS: Int?) {
        self.name = name; self.mime = mime; self.digest = digest; self.bytes = bytes
        self.width = width; self.height = height; self.durationMS = durationMS
    }
    public var isVideo: Bool { mime.hasPrefix("video/") }
}

public struct CatalogReference: Codable, Equatable, Sendable {
    public var dataset: String, recordID: String, revision: Int, snapshot: Data
    public var releaseVersion: Int?
    public init(dataset: String, recordID: String, revision: Int, snapshot: Data, releaseVersion: Int? = nil) {
        self.dataset = dataset; self.recordID = recordID; self.revision = revision; self.snapshot = snapshot
        self.releaseVersion = releaseVersion
    }
    public var record: JSONObject { (try? NextTimeArchive.object(snapshot)) ?? [:] }
}

public struct Catalog: Codable, Identifiable, Equatable, Sendable {
    public var id: String { dataset }
    public var dataset: String, digest: String, raw: Data
    public init(dataset: String, digest: String, raw: Data) { self.dataset = dataset; self.digest = digest; self.raw = raw }
    public var records: [JSONObject] { (try? NextTimeArchive.object(raw)["records"] as? [JSONObject]) ?? [] }
}

public struct Received: Codable, Identifiable, Equatable, Sendable {
    public var id: String { "\(authorID)/\(memoryID)/\(extent)/\(extent == "full" ? "" : digest)" }
    public var revisionKey: String { "\(authorID)/\(memoryID)/\(extent)/\(revision)" }
    public var authorID: String, memoryID: String, extent: String, revision: String, digest: String
    public var raw: Data, localEventID: String?
    public init(authorID: String, memoryID: String, extent: String, revision: String, digest: String, raw: Data, localEventID: String?) {
        self.authorID = authorID; self.memoryID = memoryID; self.extent = extent; self.revision = revision
        self.digest = digest; self.raw = raw; self.localEventID = localEventID
    }
    public var body: JSONObject { (try? NextTimeArchive.object(raw)) ?? [:] }
    public var memory: JSONObject { (body["memories"] as? [JSONObject])?.first(where: { $0["id"] as? String == memoryID && $0["authorId"] as? String == authorID }) ?? [:] }
}

public struct MediaJob: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), name: String, isVideo: Bool, eventID: String, error: String?
    public init(name: String, isVideo: Bool, eventID: String) { self.name = name; self.isVideo = isVideo; self.eventID = eventID }
}

public struct Deleted: Codable, Identifiable, Equatable, Sendable {
    public var id = newID(), date = Date(), parentID: String, fragmentID: String? = nil
    public var event: Event? = nil, fragment: Fragment? = nil, use: MediaUse? = nil
    public init(parentID: String, fragmentID: String? = nil, event: Event? = nil, fragment: Fragment? = nil, use: MediaUse? = nil) {
        self.parentID = parentID; self.fragmentID = fragmentID; self.event = event; self.fragment = fragment; self.use = use
    }
    public var expires: Date { date.addingTimeInterval(30 * 24 * 60 * 60) }
    public var name: String { event?.fields.title ?? fragment.map { $0.title.isEmpty ? $0.stage.title : $0.title } ?? "素材副本" }
}

public struct AuthorAvatar: Codable, Equatable, Sendable {
    public var emoji: String
    public var image: Data?
    public init(emoji: String = "🌿", image: Data? = nil) { self.emoji = emoji; self.image = image }
}

public struct Journal: Codable, Equatable, Sendable {
    public var authorID = newID(), authorName = "听歌的人"
    public var authorAvatar: AuthorAvatar?
    public var events: [Event] = [], assets: [Asset] = [], catalogs: [Catalog] = [], received: [Received] = []
    public var deleted: [Deleted] = [], jobs: [MediaJob] = []
    public var knownExports: [String] = []
    public init() {}
    public func loadEvent(_ id: String) -> Event? { events.first { $0.id == id } }
    public mutating func updateSharingIdentity(name: String, avatar: AuthorAvatar) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        authorName = trimmed.isEmpty ? "听歌的人" : String(trimmed.prefix(20))
        authorAvatar = avatar
    }
    public var offlineCount: Int { attendanceCount(events.filter { $0.flags.offline }) }
    public var onlineCount: Int { attendanceCount(events.filter { $0.flags.online }) }

    private func attendanceCount(_ attended: [Event]) -> Int {
        Set(attended.map { event in
            if let ref = event.catalogReference { return "catalog/\(ref.dataset)/\(ref.recordID)" }
            return "local/\(event.id)"
        }).count
    }

    public func eventCandidates(for fields: Fields) -> [Event] {
        events.filter { $0.fields.suggestsSameEvent(as: fields) }
    }

    public func linkedEvent(dataset: String, recordID: String, excluding eventID: String? = nil) -> Event? {
        events.first { event in
            event.id != eventID && event.catalogReference?.dataset == dataset && event.catalogReference?.recordID == recordID
        }
    }

    public mutating func link(_ eventID: String, to reference: CatalogReference) throws {
        guard var event = loadEvent(eventID) else { throw ArchiveError.invalid("该回忆已不存在。") }
        if let linked = linkedEvent(dataset: reference.dataset, recordID: reference.recordID, excluding: eventID) {
            throw ArchiveError.invalid("这场档案已关联「\(linked.fields.title)」。你的回忆已保留。")
        }
        guard event.catalogReference != reference else { return }
        event.catalogReference = reference
        event.revision = newID()
        event.memoryRevision = newID()
        event.updated = timestamp()
        put(event)
    }
    public mutating func put(_ event: Event) {
        if let i = events.firstIndex(where: { $0.id == event.id }) { events[i] = event }
        else { events.append(event) }
    }
    public mutating func remove(_ event: Event) {
        deleted.append(Deleted(parentID: event.id, event: event))
        events.removeAll { $0.id == event.id }
    }
    public mutating func restore(_ item: Deleted, asCopy: Bool = false) -> Bool {
        if var event = item.event {
            let linked = event.catalogReference.flatMap { linkedEvent(dataset: $0.dataset, recordID: $0.recordID, excluding: event.id) }
            if loadEvent(event.id) != nil || linked != nil {
                guard asCopy else { return false }
                // A recovered draft must not add a duplicate attendance to statistics.
                event.id = newID(); event.memoryID = newID(); event.memoryRevision = newID()
                event.flags.offline = false; event.flags.online = false
                for i in event.fragments.indices { event.fragments[i].id = newID() }
            }
            put(event)
        } else {
            guard var event = loadEvent(item.parentID) else { return false }
            if var fragment = item.fragment {
                if event.fragments.contains(where: { $0.id == fragment.id }) {
                    guard asCopy else { return false }; fragment.id = newID(); fragment.revision = newID()
                }
                event.fragments.append(fragment)
            } else if var use = item.use {
                let target = event.fragments.contains(where: { $0.id == item.fragmentID }) ? item.fragmentID : nil
                let existing = event.uses(in: target)
                if existing.contains(where: { $0.id == use.id }) {
                    guard asCopy else { return false }; use.id = newID()
                }
                guard event.assign(existing + [use], to: target) else { return false }
            }
            event.flags.organized = false; event.memoryRevision = newID(); put(event)
        }
        deleted.removeAll { $0.id == item.id }
        return true
    }
}
