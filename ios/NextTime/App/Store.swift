import Foundation
import NextTimeReleaseCore
import Observation
import PhotosUI
import SwiftUI

@MainActor @Observable final class Store {
    private(set) var journal = Journal()
    private(set) var catalogRecords: [String: [Record]] = [:]
    var error: String?
    private(set) var startupError: String?
    private(set) var busyMedia = false
    private(set) var loaded = false
    private var opening = false
    private(set) var resetting = false
    private(set) var resetGeneration = UUID()
    private(set) var activeFileOperations = 0
    var canReset: Bool { loaded && !resetting && !busyMedia && activeFileOperations == 0 }
    private var localReset: LocalDataReset { LocalDataReset(container: URL(fileURLWithPath: NSHomeDirectory())) }
    private(set) var banners: [BannerPage: UIImage] = [:]
    private(set) var bannerProblems: [BannerPage: String] = [:]
    private var bannerStorage: BannerStorage { BannerStorage(directory: root.appendingPathComponent("Banners")) }
    let root: URL
    var work: URL { root.appendingPathComponent("Work") }
    private var index: URL { root.appendingPathComponent("Journal.json") }
    private var jobs: URL { root.appendingPathComponent("PhotoJobs") }
    private var blobs: URL { root.appendingPathComponent("Blobs") }
    private var archives: URL { root.appendingPathComponent("Archives") }
    private let files = FileManager.default

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("NextTime")
    }

    func open() async {
        guard !loaded, !opening else { return }
        opening = true; startupError = nil
        defer { opening = false; resetting = false }
        do {
            if localReset.isPending {
                resetting = true
                let reset = localReset
                journal = try await Task.detached(priority: .userInitiated) { try reset.eraseAndCreateEmptyJournal() }.value
                try resetPreferences()
                catalogRecords = [:]; banners = [:]; bannerProblems = [:]
                try localReset.finish()
                resetGeneration = UUID()
                error = "上次中断的重置已完成。NextTime 应用内的数据已清除。"
            }
            for folder in [root, jobs, blobs, archives, work] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
            for url in try files.contentsOfDirectory(at: work, includingPropertiesForKeys: nil) { try files.removeItem(at: url) }
            if files.fileExists(atPath: index.path) { journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: index)) }
            else { try persist(journal) }
            indexCatalogs()
            for page in BannerPage.allCases {
                do {
                    if let data = try bannerStorage.load(page) {
                        guard let image = UIImage(data: data) else { throw BannerImageError.unreadable }
                        banners[page] = image
                    }
                } catch { bannerProblems[page] = error.localizedDescription }
            }
            loaded = true
            resetting = false
            startupError = nil
            maintenance()
            Task { await processJobs() }
        } catch {
            startupError = localReset.isPending
                ? "重置尚未完成，不能恢复已清除的 NextTime 应用数据。请重试以继续清理。\n" + error.localizedDescription
                : error.localizedDescription
        }
    }

    @discardableResult func change(_ edit: (inout Journal) throws -> Void) -> Bool {
        guard loaded, !resetting else { return false }
        do {
            var draft = journal
            try edit(&draft)
            try persist(draft)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func saveBanner(_ data: Data, for page: BannerPage) throws {
        try requireAvailable()
        guard let image = UIImage(data: data), abs(image.size.width / image.size.height - BannerImage.aspectRatio) < 0.001 else { throw BannerImageError.unreadable }
        try bannerStorage.save(data, for: page)
        banners[page] = image
        bannerProblems[page] = nil
    }

    func removeBanner(_ page: BannerPage) throws {
        try requireAvailable()
        try bannerStorage.remove(page)
        banners[page] = nil
        bannerProblems[page] = nil
    }

    private func persist(_ draft: Journal) throws {
        try JSONEncoder().encode(draft).write(to: index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        journal = draft
    }

    func update(_ eventID: String, _ edit: (inout Event) -> Void) {
        change { state in
            guard var event = state.loadEvent(eventID) else { return }
            edit(&event)
            event.updated = timestamp(); event.memoryRevision = newID()
            state.put(event)
        }
    }

    func maintenance() {
        guard loaded, !resetting else { return }
        let date = Date()
        if journal.deleted.contains(where: { $0.expires <= date }) {
            change { $0.deleted.removeAll { $0.expires <= date } }
        }
        removeUnusedBlobs()
    }

    private func removeUnusedBlobs() {
        let active = journal.events + journal.deleted.compactMap(\.event)
        let uses = active.flatMap { $0.pending + $0.fragments.flatMap(\.media) } + journal.deleted.flatMap { ($0.fragment?.media ?? []) + [$0.use].compactMap { $0 } }
        let assetIDs = Set(uses.map(\.assetID))
        let live = Set(journal.assets.filter { assetIDs.contains($0.id) }.map(\.digest))
        if journal.assets.contains(where: { !assetIDs.contains($0.id) }) {
            guard change({ $0.assets.removeAll { !assetIDs.contains($0.id) } }) else { return }
        }
        for folder in (try? files.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? [] where !live.contains(folder.lastPathComponent) {
            try? files.removeItem(at: folder)
        }
        let activeReceived = Set((journal.received.map(\.raw) + active.compactMap(\.receivedEventBody)).map(NextTimeArchive.hash))
        let activeCatalogs = Set(journal.catalogs.map(\.digest))
        for (directory, retained) in [("private", activeReceived), ("public", activeCatalogs)] {
            let base = archives.appendingPathComponent(directory)
            for folder in (try? files.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where !retained.contains(folder.lastPathComponent) {
                try? files.removeItem(at: folder)
            }
        }
    }

    func asset(_ id: String) -> Asset? { journal.assets.first { $0.id == id } }
    func localURL(_ asset: Asset) -> URL {
        blobs.appendingPathComponent(asset.digest).appendingPathComponent("媒体." + fileExtension(asset.mime))
    }
    func receivedURL(_ item: Received, _ asset: JSONObject) -> URL? {
        guard let digest = asset["blobSha256"] as? String, let mime = asset["mimeType"] as? String else { return nil }
        return archiveFolder("private", NextTimeArchive.hash(item.raw)).appendingPathComponent(digest + "." + fileExtension(mime))
    }

    func eventMediaURL(_ event: Event, asset: JSONObject) -> URL? {
        guard let body = event.receivedEventBody, let digest = asset["blobSha256"] as? String,
              let mime = asset["mimeType"] as? String else { return nil }
        return archiveFolder("private", NextTimeArchive.hash(body)).appendingPathComponent(digest + "." + fileExtension(mime))
    }

    private func archiveFolder(_ partition: String, _ key: String) -> URL {
        archives.appendingPathComponent(partition).appendingPathComponent(key)
    }

    func publicImage(catalog: Catalog, digest: String, mime: String) -> URL {
        archiveFolder("public", catalog.digest).appendingPathComponent(digest + "." + fileExtension(mime))
    }

    private func indexCatalogs() {
        catalogRecords = Dictionary(uniqueKeysWithValues: journal.catalogs.map { catalog in
            (catalog.dataset, catalog.records.compactMap { Record(catalog: catalog.dataset, raw: $0) })
        })
    }

    func confirmImport(_ archive: VerifiedArchive, usePublic: Bool, usePrivate: Bool, replacePublic: Bool, replacePrivate: Bool) -> Bool {
        let manifest = archive.manifest
        guard let content = manifest["content"] as? JSONObject else { error = ArchiveError.damaged.localizedDescription; return false }
        var changed = false
        let committed = change { draft in
            if usePublic, let part = content["public"] as? JSONObject, try draft.importCatalog(part, replace: replacePublic),
               let digest = part["recordSetSha256"] as? String {
                try retainBlobs(archive, partition: "public", key: digest)
                changed = true
            }
            if usePrivate, let part = content["private"] as? JSONObject,
               try draft.importPrivate(part, replace: replacePrivate), let raw = part["content"] as? JSONObject {
                let key = NextTimeArchive.hash(try JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]))
                // Received entries retain the exact serialized content used by their archive path.
                for item in draft.received where !journal.received.contains(item) {
                    try retainBlobs(archive, partition: "private", key: NextTimeArchive.hash(item.raw))
                }
                if part["scope"] as? String == "public_event" { try retainBlobs(archive, partition: "private", key: key) }
                changed = true
            }
        }
        if committed { indexCatalogs() }
        if committed && !changed { error = "所选资料已存在，或已保留现有版本。" }
        return committed
    }

    private func retainBlobs(_ archive: VerifiedArchive, partition: String, key: String) throws {
        let folder = archiveFolder(partition, key)
        guard !files.fileExists(atPath: folder.path) else { return }
        let entries = (archive.manifest["entries"] as? [JSONObject] ?? []).filter { $0["partition"] as? String == partition }
        guard !entries.isEmpty else { return }
        let temporary = work.appendingPathComponent(newID())
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        for entry in entries {
            guard let digest = entry["sha256"] as? String, let mime = entry["mimeType"] as? String else { throw ArchiveError.damaged }
            try files.linkItem(at: archive.blob(partition: partition, digest: digest), to: temporary.appendingPathComponent(digest + "." + fileExtension(mime)))
        }
        try files.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: temporary, to: folder)
    }

    @discardableResult func link(eventID: String, to record: Record) -> Bool {
        change { draft in
            let snapshot = try JSONSerialization.data(withJSONObject: record.raw, options: [.sortedKeys])
            try draft.link(eventID, to: CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision, snapshot: snapshot))
        }
    }

    func adopt(_ record: Record, from fields: Fields? = nil) -> String? {
        if let existing = journal.linkedEvent(dataset: record.dataset, recordID: record.id) { return existing.id }
        guard let snapshot = try? JSONSerialization.data(withJSONObject: record.raw, options: [.sortedKeys]) else { return nil }
        var event = Event()
        event.fields = fields ?? record.fields
        event.catalogReference = CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision, snapshot: snapshot)
        return change { $0.put(event) } ? event.id : nil
    }

    func addChosen(_ items: [PhotosPickerItem], to eventID: String) async {
        guard journal.loadEvent(eventID) != nil, beginFileOperation() else { return }
        defer { endFileOperation() }
        for item in items {
            do {
                let video = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                guard let picked = try await item.loadTransferable(type: PickedMediaFile.self) else { throw ArchiveError.invalid("无法读取相册原件，请重试。") }
                defer { try? files.removeItem(at: picked.url.deletingLastPathComponent()) }
                let job = MediaJob(name: picked.url.lastPathComponent, isVideo: video, eventID: eventID)
                try files.moveItem(at: picked.url, to: jobSource(job))
                if !change({ $0.jobs.append(job) }) { try? files.removeItem(at: jobSource(job)) }
            } catch { self.error = error.localizedDescription }
        }
        await processJobs()
    }

    func retry(_ job: MediaJob) {
        change { state in
            if let index = state.jobs.firstIndex(where: { $0.id == job.id }) { state.jobs[index].error = nil }
        }
        Task { await processJobs() }
    }

    func discard(_ job: MediaJob) {
        if change({ $0.jobs.removeAll { $0.id == job.id } }) { try? files.removeItem(at: jobSource(job)) }
    }

    private func jobSource(_ job: MediaJob) -> URL { jobs.appendingPathComponent(job.id) }

    private func processJobs() async {
        guard loaded, !resetting, !busyMedia else { return }
        busyMedia = true
        defer { busyMedia = false }
        while let job = journal.jobs.first(where: { $0.error == nil && journal.loadEvent($0.eventID) != nil }) {
            let source = jobSource(job)
            let output = work.appendingPathComponent(newID() + (job.isVideo ? ".mp4" : ".jpg"))
            defer { try? files.removeItem(at: output) }
            do {
                let asset = try await Task.detached(priority: .utility) { try await Self.process(job, source: source, output: output) }.value
                guard journal.loadEvent(job.eventID) != nil else { continue }
                let target = localURL(asset)
                try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !files.fileExists(atPath: target.path) { try files.moveItem(at: output, to: target) }
                let saved = change { state in
                    guard var event = state.loadEvent(job.eventID) else { return }
                    event.pending.append(MediaUse(assetID: asset.id))
                    event.flags.organized = false; event.memoryRevision = newID(); event.updated = timestamp()
                    state.assets.append(asset); state.put(event)
                    state.jobs.removeAll { $0.id == job.id }
                }
                if !saved { break }
                try? files.removeItem(at: source)
            } catch {
                let reason = error.localizedDescription
                if !change({ state in
                    if let index = state.jobs.firstIndex(where: { $0.id == job.id }) { state.jobs[index].error = reason }
                }) { break }
            }
        }
    }

    private nonisolated static func process(_ job: MediaJob, source: URL, output: URL) async throws -> Asset {
        let bytes = try MediaProcessor.bytes(source)
        try NextTimeArchive.ensureSpace(output.deletingLastPathComponent(), for: UInt64(max(bytes, 0)))
        let dimensions: (Int, Int)
        var duration: Int?
        if job.isVideo {
            let (_, info) = try await MediaProcessor.video(source: source, output: output)
            dimensions = (info.width, info.height); duration = max(1, Int(info.duration * 1000))
        } else { dimensions = try MediaProcessor.photo(source: source, output: output) }
        return Asset(name: String(job.name.prefix(200)), mime: job.isVideo ? "video/mp4" : "image/jpeg", digest: try MediaProcessor.digest(output),
                     bytes: try MediaProcessor.bytes(output), width: dimensions.0, height: dimensions.1, durationMS: duration)
    }

    /// A reset may start only after every asynchronous writer has finished.
    /// Holding this lease across await also covers detached work and picker copies.
    func beginFileOperation() -> Bool {
        guard loaded, !resetting else { return false }
        activeFileOperations += 1
        return true
    }

    func endFileOperation() { activeFileOperations -= 1 }

    private func requireAvailable() throws {
        guard loaded, !resetting else { throw ArchiveError.invalid("正在清除 NextTime 应用数据，请稍候。") }
    }

    func resetApplication(confirmation: String, incoming: IncomingArchives) async throws {
        guard canReset else { throw ArchiveError.invalid("请等待照片处理、文件导入或分享完成后再重置。") }
        let reset = localReset
        try reset.begin(confirmation: confirmation)
        resetting = true
        incoming.removeAll()
        defer { resetting = false }
        do {
            URLCache.shared.removeAllCachedResponses()
            let fresh = try await Task.detached(priority: .userInitiated) {
                try reset.eraseAndCreateEmptyJournal()
            }.value
            try resetPreferences()
            journal = fresh; catalogRecords = [:]; banners = [:]; bannerProblems = [:]
            error = nil; startupError = nil
            try reset.finish()
            resetGeneration = UUID()
            error = "应用已重置。NextTime 应用内的数据已清除，昵称、头像、横幅和外观已恢复默认；系统相册、其他应用的数据及 App 外的文件未受影响。"
        } catch {
            // Do not expose partially deleted data. Startup retries the durable marker.
            loaded = false
            journal = Journal(); catalogRecords = [:]; banners = [:]; bannerProblems = [:]
            resetGeneration = UUID()
            startupError = "重置尚未完成，部分 NextTime 应用数据可能已清除，不能撤销。请重试以完成清理。\n" + error.localizedDescription
            throw error
        }
    }

    private func resetPreferences() throws {
        guard let identifier = Bundle.main.bundleIdentifier else { throw ArchiveError.invalid("无法识别 NextTime 应用设置，重置尚未完成。") }
        UserDefaults.standard.removePersistentDomain(forName: identifier)
        guard UserDefaults.standard.synchronize() else { throw ArchiveError.invalid("无法保存重置后的设置，请重试。") }
    }
}

func fileExtension(_ mime: String) -> String {
    switch mime {
    case "image/jpeg": "jpg"
    case "image/png": "png"
    case "image/webp": "webp"
    case "image/heic": "heic"
    case "image/heif": "heif"
    case "image/avif": "avif"
    case "video/mp4": "mp4"
    case "video/quicktime": "mov"
    case "video/webm": "webm"
    default: "data"
    }
}

struct Record: Identifiable {
    let id: String, dataset: String, revision: Int, kind: String
    let raw: JSONObject
    let browseEntry: CatalogBrowseEntry?
    var data: JSONObject { raw["data"] as? JSONObject ?? [:] }
    var fields: Fields { Fields(publicData: data) }
    init?(catalog: String, raw: JSONObject) {
        guard let id = raw["id"] as? String, let revision = raw["revision"] as? Int, let kind = raw["kind"] as? String else { return nil }
        self.id = id; dataset = catalog; self.revision = revision; self.kind = kind; self.raw = raw
        browseEntry = kind == "event" ? CatalogBrowseEntry(data: raw["data"] as? JSONObject ?? [:]) : nil
    }
}
