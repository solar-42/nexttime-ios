import Foundation
import NextTimeReleaseCore
import Observation
import PhotosUI
import UniformTypeIdentifiers
import SwiftUI

@MainActor @Observable final class Store {
    private(set) var journal = Journal()
    private(set) var catalogRecords: [String: [Record]] = [:]
    private(set) var matches: MatchIndex?
    private var matchGeneration = UUID()
    private var seedAttempted = false
    var intakeStatus: String?
    var error: String?
    private(set) var startupError: String?
    private(set) var checkingCatalog = false
    private(set) var catalogStatus: String?
    private var lastAttempt: Date?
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
                try ShareInbox.shared?.reset()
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
        if journal.lastLinkedID != nil, draft.lastLinkedID == nil { intakeStatus = nil }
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
        let assetIDs = Set(uses.map(\.assetID) + journal.library.inbox.compactMap(\.assetID) + journal.deleted.compactMap { $0.intake?.assetID })
        let live = Set(journal.assets.filter { assetIDs.contains($0.id) }.map(\.digest))
        if journal.assets.contains(where: { !assetIDs.contains($0.id) }) {
            guard change({ $0.assets.removeAll { !assetIDs.contains($0.id) } }) else { return }
        }
        for folder in (try? files.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? [] where !live.contains(folder.lastPathComponent) {
            try? files.removeItem(at: folder)
        }
        let activeReceived = Set((journal.received.map(\.raw) + active.compactMap(\.receivedEventBody)).map(NextTimeArchive.hash))
        let activeCatalogs = Set(journal.catalogs.map(\.digest) + [journal.library.previous?.digest].compactMap { $0 })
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

    func refreshCatalog(manual: Bool = false) async {
        guard loaded, !resetting else { return }
        if checkingCatalog {
            if journal.officialCatalog != nil { collectShares() }
            return
        }
        let generation = resetGeneration
        checkingCatalog = true
        defer { if generation == resetGeneration { checkingCatalog = false } }
        if journal.officialCatalog == nil {
            do {
                let seed = try await Task.detached(priority: .utility) { try CatalogMirror.seed(in: .main) }.value
                guard generation == resetGeneration, !resetting, !Task.isCancelled else { return }
                if let seed, journal.officialCatalog == nil {
                    guard change({ try $0.install(seed) }) else { return }
                    indexCatalogs()
                }
            } catch { catalogStatus = "内置资料校验失败。" }
        }
        guard generation == resetGeneration, !resetting, !Task.isCancelled else { return }
        seedAttempted = true
        collectShares()
        if !manual {
            guard journal.library.autoSync else { return }
            let now = Date()
            if let checked = journal.library.checked, (0..<86400).contains(now.timeIntervalSince(checked)) { return }
            if let lastAttempt, (0..<900).contains(now.timeIntervalSince(lastAttempt)) { return }
        }
        lastAttempt = Date()
        let current = journal.officialCatalog
        do {
            let update = try await CatalogMirror.update(from: current)
            guard generation == resetGeneration, !resetting, !Task.isCancelled,
                  manual || journal.library.autoSync, current == journal.officialCatalog else { return }
            guard change({ state in
                if let update { try state.install(update) }
                state.library.checked = Date()
            }) else { return }
            if let update {
                indexCatalogs()
                catalogStatus = "已更新至 r\(update.version ?? 0)"
            } else { catalogStatus = "已是最新版本" }
        } catch {
            guard generation == resetGeneration, !resetting, !Task.isCancelled else { return }
            catalogStatus = current == nil ? "暂时无法下载演出资料，请稍后重试。" : "检查更新失败，仍可使用本机资料。"
        }
    }

    func rollbackCatalog() {
        guard !checkingCatalog, journal.library.previous != nil, change({ $0.rollbackCatalog() }) else { return }
        indexCatalogs()
        catalogStatus = "已恢复上一版，自动更新已关闭。"
    }

    private func indexCatalogs() {
        matches = nil
        matchGeneration = UUID()
        let generation = matchGeneration, catalogs = journal.catalogs
        Task {
            let index = await Task.detached(priority: .utility) { MatchIndex(catalogs) }.value
            guard generation == matchGeneration, loaded, !resetting else { return }
            matches = index
            if journal.officialCatalog != nil || seedAttempted { collectShares() }
        }
        catalogRecords = Dictionary(uniqueKeysWithValues: journal.catalogs.map { catalog in
            let records = catalog.records
            var names: [String: String] = [:]
            for artist in records where artist["kind"] as? String == "artist" {
                if let id = artist["id"] as? String, let data = artist["data"] as? JSONObject {
                    names[id] = data["name"] as? String
                }
            }
            return (catalog.dataset, records.compactMap { Record(catalog: catalog, raw: $0, artistNames: names) })
        })
    }

    func confirmLibrary(_ archive: VerifiedArchive, mode: LibraryImportMode, replacing: Set<String>, usePublic: Bool, replacePublic: Bool) async throws -> LibraryImportResult {
        guard beginFileOperation() else { throw ArchiveError.damaged }
        defer { endFileOperation() }
        let snapshot = journal
        let (draft, result, catalogChanged) = try await Task.detached(priority: .userInitiated) {
            guard let content = archive.manifest["content"] as? JSONObject,
                  let part = content["private"] as? JSONObject else { throw ArchiveError.damaged }
            var draft = snapshot, catalogChanged = false
            if usePublic, let catalog = content["public"] as? JSONObject {
                catalogChanged = try draft.importCatalog(catalog, replace: replacePublic)
            }
            let result = try draft.importLibrary(part, mode: mode, replacing: replacing)
            return (draft, result, catalogChanged)
        }.value
        guard journal == snapshot else { throw ArchiveError.invalid("本机资料刚刚发生变化，请重新确认导入。") }
        var links = LibraryFiles()
        func addArchive(_ raw: Data) throws {
            let folder = archiveFolder("private", NextTimeArchive.hash(raw))
            for asset in try NextTimeArchive.object(raw)["assets"] as? [JSONObject] ?? [] {
                guard let digest = asset["blobSha256"] as? String, let mime = asset["mimeType"] as? String else { throw ArchiveError.damaged }
                try links.add(archive.blob(partition: "private", digest: digest), at: folder.appendingPathComponent(digest + "." + fileExtension(mime)))
            }
        }
        let previous = Dictionary(snapshot.received.map { ($0.id, $0.raw) }, uniquingKeysWith: { first, _ in first })
        for item in draft.received where previous[item.id] != item.raw {
            try addArchive(item.raw)
        }
        let added = draft.events.dropFirst(snapshot.events.count)
        for raw in added.compactMap(\.receivedEventBody) { try addArchive(raw) }
        let ids = Set(added.flatMap { $0.pending + $0.fragments.flatMap(\.media) }.map(\.assetID))
        for asset in draft.assets where ids.contains(asset.id) {
            try links.add(archive.blob(partition: "private", digest: asset.digest), at: localURL(asset))
        }
        if catalogChanged {
            let manifest = archive.manifest
            guard let content = manifest["content"] as? JSONObject, let part = content["public"] as? JSONObject,
                  let key = part["recordSetSha256"] as? String else { throw ArchiveError.damaged }
            let folder = archiveFolder("public", key)
            for entry in manifest["entries"] as? [JSONObject] ?? [] where entry["partition"] as? String == "public" {
                guard let digest = entry["sha256"] as? String, let mime = entry["mimeType"] as? String else { throw ArchiveError.damaged }
                try links.add(archive.blob(partition: "public", digest: digest), at: folder.appendingPathComponent(digest + "." + fileExtension(mime)))
            }
        }
        try Task.checkCancellation()
        try links.commit { try persist(draft) }
        if catalogChanged { indexCatalogs() }
        return result
    }

    func exportURLs(selection: LibrarySelection, options: LibraryOptions) -> [String: URL] {
        guard options.media else { return [:] }
        var urls = [String: URL]()
        for asset in journal.assets { urls[asset.digest] = localURL(asset) }
        func collect(_ raw: Data) {
            let folder = archiveFolder("private", NextTimeArchive.hash(raw))
            for row in (try? NextTimeArchive.object(raw)["assets"] as? [JSONObject]) ?? [] {
                guard let digest = row["blobSha256"] as? String, let mime = row["mimeType"] as? String else { continue }
                if let url = urls[digest], files.fileExists(atPath: url.path) { continue }
                urls[digest] = folder.appendingPathComponent(digest + "." + fileExtension(mime))
            }
        }
        for event in journal.events where selection.includes(event.id) {
            if let raw = event.receivedEventBody { collect(raw) }
        }
        if options.received { for item in journal.received where selection.includes(item.localEventID) { collect(item.raw) } }
        return urls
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

    func toggleFavorite(_ record: Record) {
        change { draft in
            let snapshot = try JSONSerialization.data(withJSONObject: record.raw, options: [.sortedKeys])
            draft.toggleFavorite(CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision,
                                                  snapshot: snapshot, releaseVersion: record.version))
        }
    }

    @discardableResult func link(eventID: String, to record: Record) -> Bool {
        change { draft in
            let snapshot = try JSONSerialization.data(withJSONObject: record.raw, options: [.sortedKeys])
            try draft.link(eventID, to: CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision, snapshot: snapshot, releaseVersion: record.version))
        }
    }

    func adopt(_ record: Record, from fields: Fields? = nil) -> String? {
        if let existing = journal.linkedEvent(dataset: record.dataset, recordID: record.id) { return existing.id }
        guard let snapshot = try? JSONSerialization.data(withJSONObject: record.raw, options: [.sortedKeys]) else { return nil }
        var event = Event()
        event.fields = fields ?? record.fields
        event.catalogReference = CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision, snapshot: snapshot, releaseVersion: record.version)
        return change { $0.put(event) } ? event.id : nil
    }

    func collectShares() {
        guard loaded, !resetting, let matches, let queue = ShareInbox.shared else { return }
        do {
            let incoming = try queue.pending()
            guard !incoming.isEmpty else { return }
            let batch = newID()
            let links = incoming.map { receipt in
                var item = Intake(batch: batch, title: receipt.link.title, url: receipt.link.url)
                item.id = receipt.id.uuidString; item.receivedAt = receipt.created; item.source = "B 站分享"
                return item
            }
            guard accept(links, index: matches) else { return }
            for receipt in incoming { try queue.acknowledge(receipt) }
        } catch { intakeStatus = "共享收件箱暂时无法读取，下次打开时会重试。" }
    }

    func paste(_ text: String) {
        guard let item = Intake.shared(text) else { intakeStatus = "请粘贴一条完整的 B 站视频链接或分享文字。"; return }
        _ = accept([item], index: matches ?? MatchIndex([]))
    }

    private func accept(_ items: [Intake], index: MatchIndex) -> Bool {
        var count = 0
        let before = journal.library.inbox.count
        guard change({ state in
            for item in items where state.receive(item, index: index) { count += 1 }
        }) else { return false }
        let waiting = journal.library.inbox.count - before
        if count == 0 { intakeStatus = "这条链接已经保存过了。" }
        else if count == 1, waiting == 0 { intakeStatus = "已关联「\(journal.undoTitle ?? "演出")」" }
        else { intakeStatus = "已关联 \(count - waiting) 条，待整理 \(waiting) 条。" }
        return true
    }

    func addChosen(_ items: [PhotosPickerItem], to eventID: String? = nil) async {
        guard eventID.map({ journal.loadEvent($0) != nil }) ?? true, beginFileOperation() else { return }
        defer { endFileOperation() }
        let batch = newID()
        for item in items {
            do {
                let video = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                guard let picked = try await item.loadTransferable(type: PickedMediaFile.self) else { throw ArchiveError.invalid("无法读取相册原件，请重试。") }
                try enqueue(picked, video: video, batch: batch, eventID: eventID, origin: "相册")
            } catch { self.error = error.localizedDescription }
        }
        await processJobs()
    }

    func addFiles(_ urls: [URL]) async {
        guard beginFileOperation() else { return }
        defer { endFileOperation() }
        let batch = newID()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                guard let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                      type.conforms(to: .movie) || type.conforms(to: .image) else { throw ArchiveError.unsupported }
                let copy = try await Task.detached { try PickedMediaFile.owned(url) }.value
                try enqueue(copy, video: type.conforms(to: .movie), batch: batch, eventID: nil, origin: "文件")
            } catch { self.error = error.localizedDescription }
        }
        await processJobs()
    }

    private func enqueue(_ picked: PickedMediaFile, video: Bool, batch: String, eventID: String?, origin: String) throws {
        defer { try? files.removeItem(at: picked.url.deletingLastPathComponent()) }
        var job = MediaJob(name: picked.url.lastPathComponent, isVideo: video, eventID: eventID ?? "")
        if eventID == nil {
            job.intake = Intake(batch: batch, title: job.name)
            job.intake?.source = origin
        }
        try files.moveItem(at: picked.url, to: jobSource(job))
        if !change({ $0.jobs.append(job) }) { try? files.removeItem(at: jobSource(job)) }
    }

    func retry(_ job: MediaJob) {
        change { state in
            if let index = state.jobs.firstIndex(where: { $0.id == job.id }) { state.jobs[index].error = nil }
        }
        Task { await processJobs() }
    }

    func discard(_ job: MediaJob) {
        guard change({ $0.jobs.removeAll { $0.id == job.id } }) else { return }
        try? files.removeItem(at: jobSource(job))
        if job.isVideo { try? files.removeItem(at: jobs.appendingPathComponent(job.id)) }
    }

    private func jobSource(_ job: MediaJob) -> URL { job.stagedSource(in: jobs) }

    private func processJobs() async {
        guard loaded, !resetting, !busyMedia else { return }
        busyMedia = true
        var added = 0, duplicates = 0
        defer { busyMedia = false }
        while let job = journal.jobs.first(where: { $0.error == nil && ($0.intake != nil || journal.loadEvent($0.eventID) != nil) }) {
            let output = work.appendingPathComponent(newID() + (job.isVideo ? ".mp4" : ".jpg"))
            defer { try? files.removeItem(at: output) }
            do {
                let source = try job.prepareSource(in: jobs)
                let asset = try await Task.detached(priority: .utility) { try await MediaProcessor.process(job, source: source, output: output) }.value
                guard job.intake != nil || journal.loadEvent(job.eventID) != nil else { continue }
                var intake = job.intake
                if intake != nil { intake?.date = await MediaProcessor.captureDay(source, video: job.isVideo) }
                guard journal.jobs.contains(where: { $0.id == job.id }) else { continue }
                let target = localURL(asset)
                try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let created = !files.fileExists(atPath: target.path)
                if created { try files.moveItem(at: output, to: target) }
                var inserted = false
                let saved = change { state in
                    let available: (Asset) -> Bool = { self.files.fileExists(atPath: self.localURL($0).path) }
                    if let intake {
                        inserted = state.receiveMedia(intake, asset: asset, available: available)
                    } else {
                        inserted = state.addMedia(asset, to: job.eventID, available: available)
                    }
                    state.jobs.removeAll { $0.id == job.id }
                }
                if created, !journal.assets.contains(where: { localURL($0) == target }) {
                    try? files.removeItem(at: target)
                }
                if !saved { break }
                if intake != nil {
                    if inserted { added += 1 } else { duplicates += 1 }
                    intakeStatus = "已加入待整理 \(added) 项。" + (duplicates > 0 ? "已跳过 \(duplicates) 项重复素材。" : "")
                }
                try? files.removeItem(at: source)
            } catch {
                let reason = error.localizedDescription
                if !change({ state in
                    if let index = state.jobs.firstIndex(where: { $0.id == job.id }) { state.jobs[index].error = reason }
                }) { break }
            }
        }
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
        matchGeneration = UUID(); matches = nil; intakeStatus = nil
        defer { resetting = false }
        do {
            URLCache.shared.removeAllCachedResponses()
            let fresh = try await Task.detached(priority: .userInitiated) {
                try reset.eraseAndCreateEmptyJournal()
            }.value
            try resetPreferences()
            checkingCatalog = false; catalogStatus = nil; lastAttempt = nil; seedAttempted = false
            journal = fresh; catalogRecords = [:]; banners = [:]; bannerProblems = [:]
            indexCatalogs()
            error = nil; startupError = nil
            try ShareInbox.shared?.reset()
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
    var key: String { dataset + "/" + id }
    let id: String, dataset: String, revision: Int, kind: String
    let raw: JSONObject
    let version: Int?
    let browseEntry: CatalogBrowseEntry?
    var data: JSONObject { raw["data"] as? JSONObject ?? [:] }
    var fields: Fields { Fields(publicData: data) }
    init?(catalog: Catalog, raw: JSONObject, artistNames: [String: String]) {
        guard let id = raw["id"] as? String, let revision = raw["revision"] as? Int, let kind = raw["kind"] as? String else { return nil }
        self.id = id; dataset = catalog.dataset; version = catalog.version; self.revision = revision; self.kind = kind; self.raw = raw
        browseEntry = kind == "event" ? CatalogBrowseEntry(data: raw["data"] as? JSONObject ?? [:], artistNames: artistNames) : nil
    }
}
