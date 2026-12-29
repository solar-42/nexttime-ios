import Foundation
import UniformTypeIdentifiers

public struct Library: Codable, Equatable, Sendable {
    public var favorites: [CatalogReference] = []
    public var inbox: [Intake] = []
    public var undo: [Attachment] = []
    public var previous: Catalog?
    public var autoSync = true
    public var checked: Date?
    public init() {}
}

public struct Attachment: Codable, Equatable, Sendable {
    let items: [Intake]
    let eventID: String, title: String, fingerprint: String
    let fragmentIDs: Set<String>, useIDs: Set<String>
    let previousRevision: String?, previousUpdated: String?, previousOrganized: Bool?

    static func fingerprint(_ event: Event) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return NextTimeArchive.hash(try encoder.encode(event))
    }
}

public struct Intake: Codable, Equatable, Identifiable, Sendable {
    public var id = newID(), batch: String, date: String, title: String
    public var url: String?, assetID: String?
    public var source: String?, receivedAt: Date? = Date()
    public init(batch: String = newID(), date: String = "", title: String, url: String? = nil, assetID: String? = nil) {
        self.batch = batch; self.date = date; self.title = title; self.url = url; self.assetID = assetID
    }
    // Untyped loadItem may return a temporary file URL for plain text. Ask for the
    // actual string instead; never open a file supplied by the pasteboard.
    @MainActor public static func pasteText(from provider: NSItemProvider) async -> String? {
        guard !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let text: String? = await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: NSString.self) { @Sendable value, _ in
                    continuation.resume(returning: value as? String)
                }
            }
            if let text, !text.isEmpty { return text }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: NSURL.self) { @Sendable value, _ in
                guard let url = value as? URL, !url.isFileURL else { continuation.resume(returning: nil); return }
                continuation.resume(returning: url.absoluteString)
            }
        }
    }

    public static func shared(_ text: String) -> Intake? {
        guard let link = VideoLink.parse(text) else { return nil }
        var item = Intake(title: link.title, url: link.url)
        item.source = "粘贴"
        return item
    }
}

public struct MatchIndex: Sendable {
    public var shows: [CatalogReference] = []
    private var links: [String: [Int]] = [:], dates: [String: [Int]] = [:]
    // One r7 record contains two byte-for-byte copies of the same URL joined together.
    // Only repair catalog data; sharing or pasting multiple links remains invalid.
    static func catalogLink(_ raw: String) -> VideoLink? {
        if let link = VideoLink.parse(raw) { return link }
        guard raw.utf8.count <= 16384, raw.utf8.count.isMultiple(of: 2) else { return nil }
        let half = raw.utf8.count / 2
        guard raw.utf8.prefix(half).elementsEqual(raw.utf8.suffix(half)) else { return nil }
        return VideoLink.parse(String(decoding: raw.utf8.prefix(half), as: UTF8.self))
    }

    public init(_ catalogs: [Catalog]) {
        for catalog in catalogs {
            for r in catalog.records where r["kind"] as? String == "event" {
                guard let data = r["data"] as? JSONObject, let id = r["id"] as? String, let rev = r["revision"] as? Int,
                      let raw = try? JSONSerialization.data(withJSONObject: r, options: .sortedKeys) else { continue }
                let index = shows.count
                shows.append(CatalogReference(dataset: catalog.dataset, recordID: id, revision: rev, snapshot: raw, releaseVersion: catalog.version))
                let fields = Fields(publicData: data)
                if !fields.date.isEmpty { dates[fields.date, default: []].append(index) }
                for link in data["links"] as? [JSONObject] ?? [] {
                    guard let url = link["url"] as? String, let canonical = Self.catalogLink(url)?.url else { continue }
                    if links[canonical]?.last != index { links[canonical, default: []].append(index) }
                }
            }
        }
    }
    public func candidates(_ item: Intake) -> [CatalogReference] {
        let indexes = item.url.map { links[$0] ?? [] } ?? dates[item.date] ?? []
        return indexes.map { shows[$0] }
    }
}

public extension CatalogReference {
    var key: String { dataset + "/" + recordID }
    var fields: Fields { Fields(publicData: record["data"] as? JSONObject ?? [:]) }
}

public extension Journal {
    var library: Library {
        get { libraryStorage ?? Library() }
        set { libraryStorage = newValue }
    }
    mutating func toggleFavorite(_ ref: CatalogReference) {
        if library.favorites.contains(where: { $0.key == ref.key }) { library.favorites.removeAll { $0.key == ref.key } }
        else { library.favorites.append(ref) }
    }
    func containsLink(_ url: String) -> Bool {
        library.inbox.contains { $0.url == url } || hasLinkedVideo(url)
    }
    private func hasLinkedVideo(_ url: String) -> Bool {
        events.contains { $0.fragments.contains { $0.text == url } }
    }

    func hasActiveUse(_ ids: Set<String>) -> Bool {
        guard !ids.isEmpty else { return false }
        return library.inbox.contains { $0.assetID.map(ids.contains) == true } || events.contains { event in
            event.pending.contains { ids.contains($0.assetID) } || event.fragments.contains { fragment in
                fragment.media.contains { ids.contains($0.assetID) }
            }
        }
    }

    func sameContent(as asset: Asset) -> [Asset] {
        assets.filter { $0.digest == asset.digest || (asset.sourceDigest != nil && $0.sourceDigest == asset.sourceDigest) }
    }

    @discardableResult mutating func receive(_ item: Intake, index: MatchIndex) -> Bool {
        guard !library.inbox.contains(where: { $0.id == item.id }) else { return false }
        if let url = item.url {
            guard VideoLink.parse(url)?.url == url else { return false }
            if let i = library.inbox.firstIndex(where: { $0.url == url }) {
                // Earlier versions stopped at the first 】, including inside a nested title.
                let old = library.inbox[i].title
                if old == VideoLink.fallbackTitle || item.title.hasPrefix(old + "】") || item.title.hasPrefix("【" + old + "】") {
                    library.inbox[i].title = item.title
                }
                return false
            }
            guard !hasLinkedVideo(url) else { return false }
        }
        library.inbox.append(item)
        if let url = item.url, url.hasPrefix("https://www.bilibili.com/video/BV") {
            let candidates = index.candidates(item)
            if candidates.count == 1, item.date.isEmpty || candidates[0].fields.date == item.date {
                attach([item], to: candidates[0])
            }
        }
        return true
    }

    /// An explicit choice may reuse a file in another event, but never twice in the same event.
    @discardableResult mutating func addMedia(_ asset: Asset, to eventID: String, available: (Asset) -> Bool = { _ in true }) -> Bool {
        guard var event = loadEvent(eventID) else { return false }
        let matches = sameContent(as: asset).filter(available)
        let ids = Set(matches.map(\.id))
        guard !event.pending.contains(where: { ids.contains($0.assetID) }),
              !event.fragments.contains(where: { $0.media.contains { ids.contains($0.assetID) } }) else { return false }
        if let waiting = library.inbox.first(where: { $0.assetID.map(ids.contains) == true }) {
            return attach([waiting], event: event)
        }
        let stored = matches.first ?? asset
        if matches.isEmpty { assets.append(stored) }
        event.pending.append(MediaUse(assetID: stored.id))
        event.flags.organized = false; event.memoryRevision = newID(); event.updated = timestamp()
        put(event)
        return true
    }

    @discardableResult mutating func receiveMedia(_ item: Intake, asset: Asset, available: (Asset) -> Bool = { _ in true }) -> Bool {
        let matches = sameContent(as: asset).filter(available)
        guard !library.inbox.contains(where: { $0.id == item.id }), !hasActiveUse(Set(matches.map(\.id))) else { return false }
        let stored = matches.first ?? asset
        if matches.isEmpty { assets.append(stored) }
        var entry = item; entry.assetID = stored.id
        library.inbox.append(entry)
        return true
    }

    @discardableResult mutating func attach(_ items: [Intake], to ref: CatalogReference) -> Bool {
        if let event = linkedEvent(dataset: ref.dataset, recordID: ref.recordID) {
            return attach(items, event: event)
        }
        var event = Event(); event.catalogReference = ref; event.fields = ref.fields
        return attach(items, event: event, creating: true)
    }

    @discardableResult mutating func attach(_ items: [Intake], event target: Event, creating: Bool = false) -> Bool {
        let selected = Set(items.map(\.id))
        let batch = library.inbox.filter { selected.contains($0.id) }
        guard let first = batch.first, batch.count == items.count,
              batch.allSatisfy({ $0.batch == first.batch && ($0.url != nil || $0.assetID != nil) }) else { return false }
        let prior = loadEvent(target.id)
        guard creating == (prior == nil) else { return false }
        var event = prior ?? target
        var fragments = Set<String>(), uses = Set<String>()
        for item in batch {
            if let id = item.assetID {
                let use = MediaUse(assetID:id); event.pending.append(use); uses.insert(use.id)
            }
            if let url = item.url {
                var fragment = Fragment(); fragment.title = item.title; fragment.text = url
                event.fragments.append(fragment); fragments.insert(fragment.id)
            }
        }
        event.memoryRevision = newID(); event.updated = timestamp(); event.flags.organized = false
        guard let digest = try? Attachment.fingerprint(event) else { return false }
        storeAttachmentEvent(event)
        if library.undo.last?.items.first?.batch != first.batch { library.undo = [] }
        library.undo.append(Attachment(items:batch, eventID:event.id, title:event.fields.title, fingerprint:digest,
            fragmentIDs:fragments, useIDs:uses, previousRevision:prior?.memoryRevision,
            previousUpdated:prior?.updated, previousOrganized:prior?.flags.organized))
        library.inbox.removeAll { selected.contains($0.id) }
        return true
    }

    var undoTitle: String? { library.undo.last?.title }
    var lastLinkedID: String? { library.undo.last?.eventID }
    mutating func undoAttachments() throws {
        var draft = self
        for last in library.undo.reversed() {
            guard var event = draft.loadEvent(last.eventID), try Attachment.fingerprint(event) == last.fingerprint,
                  !jobs.contains(where: { $0.eventID == event.id }) else {
                throw ArchiveError.invalid("回忆已修改或正在处理素材，未撤销本批关联。")
            }
            if let revision = last.previousRevision, let updated = last.previousUpdated, let organized = last.previousOrganized {
                event.fragments.removeAll { last.fragmentIDs.contains($0.id) }
                event.pending.removeAll { last.useIDs.contains($0.id) }
                event.memoryRevision = revision; event.updated = updated; event.flags.organized = organized
                draft.storeAttachmentEvent(event)
            } else { draft.events.removeAll { $0.id == last.eventID } }
            draft.library.inbox.insert(contentsOf:last.items, at:0)
        }
        draft.library.undo = []
        self = draft
    }
}

public extension Journal {
    mutating func dismissIntake(_ id: String) {
        guard let item = library.inbox.first(where: { $0.id == id }) else { return }
        var entry = Deleted(parentID: id); entry.intake = item
        library.inbox.removeAll { $0.id == id }
        deleted.append(entry)
    }
}

public enum MediaFilter: String, CaseIterable, Sendable {
    case all = "全部", photo = "照片", video = "视频", unassigned = "未关联"
}

public struct MediaGroup: Identifiable, Sendable {
    public let eventID: String?, title: String, assets: [Asset]
    public var id: String { eventID ?? "inbox" }
}

public extension Journal {
    func mediaGroups(_ filter: MediaFilter) -> [MediaGroup] {
        let lookup = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func visible(_ ids: [String]) -> [Asset] {
            var seen = Set<String>()
            return ids.compactMap { id -> Asset? in
                guard let asset = lookup[id], seen.insert(asset.digest).inserted else { return nil }
                if filter == .photo && asset.isVideo || filter == .video && !asset.isVideo { return nil }
                return asset
            }
        }
        var groups: [MediaGroup] = []
        let pending = visible(library.inbox.compactMap(\.assetID))
        if !pending.isEmpty { groups.append(MediaGroup(eventID: nil, title: "未关联", assets: pending)) }
        guard filter != .unassigned else { return groups }
        for event in events.sorted(by: { ($0.fields.date, $0.created) > ($1.fields.date, $1.created) }) {
            let items = visible((event.pending + event.fragments.flatMap(\.media)).map(\.assetID))
            guard !items.isEmpty else { continue }
            let title = [event.fields.date, event.fields.title].filter { !$0.isEmpty }.joined(separator: " · ")
            groups.append(MediaGroup(eventID: event.id, title: title, assets: items))
        }
        return groups
    }
}
