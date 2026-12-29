import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class LibraryExportTests: XCTestCase {
    let bytes = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2Q==")!

    private func journal() -> Journal {
        var journal = Journal()
        journal.authorName = "不导出的昵称"
        let asset = Asset(name: "照片.jpg", mime: "image/jpeg", digest: NextTimeArchive.hash(bytes), bytes: Int64(bytes.count), width: 1, height: 1, durationMS: nil)
        journal.assets = [asset]
        for title in ["甲场", "乙场"] {
            var event = Event(), fragment = Fragment()
            event.fields.title = title; event.fields.date = "2026-12-28"; event.flags.offline = true
            event.note = "私人备忘"; fragment.title = "现场"; fragment.text = "保留文字"; fragment.stage = .show
            fragment.media = [MediaUse(assetID: asset.id)]; event.fragments = [fragment]
            event.pending = [MediaUse(assetID: asset.id)]; journal.put(event)
        }
        return journal
    }

    private func part(_ plan: LibraryPackage) throws -> JSONObject {
        let content = try XCTUnwrap(NextTimeArchive.object(plan.manifest)["content"] as? JSONObject)
        XCTAssertEqual(content["schemaVersion"] as? Int, 4)
        return try XCTUnwrap(content["private"] as? JSONObject)
    }

    func testReceiveLibraryFromFddm() throws {
        guard let raw = ProcessInfo.processInfo.environment["NEXTTIME_INTEROP_DIR"] else { throw XCTSkip("通过互操作脚本生成夹具") }
        let folder = URL(fileURLWithPath: raw)
        let archive = try NextTimeArchive.read(folder.appendingPathComponent("js-library.nexttime"), staging: folder.appendingPathComponent("js-library-unpacked"))
        let content = try XCTUnwrap(archive.manifest["content"] as? JSONObject)
        XCTAssertEqual(content["schemaVersion"] as? Int, 4)
        let partition = try XCTUnwrap(content["private"] as? JSONObject)
        var target = Journal()
        XCTAssertEqual(try target.importLibrary(partition, mode: .receive).received, 1)
        XCTAssertTrue(target.events.isEmpty)
        let item = try XCTUnwrap(target.received.first)
        XCTAssertEqual(item.authorID, partition["exporterId"] as? String)
        let digest = try XCTUnwrap(item.body.rows("assets").first?["blobSha256"] as? String)
        XCTAssertEqual(try MediaProcessor.digest(archive.blob(partition: "private", digest: digest)), digest)
        XCTAssertEqual(try target.importLibrary(partition, mode: .receive).skipped, 1)
        var options = LibraryOptions(); options.received = true
        let forwarded = try part(target.libraryPackage(selection: .all, options: options))
        var other = Journal()
        XCTAssertThrowsError(try other.importLibrary(forwarded, mode: .restore))
        XCTAssertEqual(try other.importLibrary(forwarded, mode: .receive).received, 1)
        XCTAssertEqual(other.received.first?.authorID, item.authorID)
    }

    func testFileSizeDeduplicationAndRestore() throws {
        let source = journal(), plan = try source.libraryPackage(selection: .all)
        XCTAssertEqual(plan.count, 2); XCTAssertEqual(plan.mediaCount, 1)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(newID())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let blob = folder.appendingPathComponent("photo.jpg"); try bytes.write(to: blob)
        let output = ProcessInfo.processInfo.environment["NEXTTIME_INTEROP_DIR"].map { URL(fileURLWithPath: $0) } ?? folder
        let file = output.appendingPathComponent("swift-library.nexttime")
        var progress = [Int]()
        try plan.write(to: file, progress: { progress.append($0) }) { _ in blob }
        XCTAssertEqual(progress.last, 100); XCTAssertTrue(progress.count > 1)
        XCTAssertEqual(progress, Set(progress).sorted())
        XCTAssertEqual(try Data(contentsOf: file).count, Int(plan.bytes))
        let read = try NextTimeArchive.read(file, staging: folder.appendingPathComponent("stage"))
        XCTAssertEqual(read.manifestData, plan.manifest)
        let partition = try part(plan)
        var target = Journal()
        let received = try target.importLibrary(partition, mode: .receive)
        XCTAssertEqual(received.received, 2); XCTAssertTrue(target.events.isEmpty)
        target = Journal()
        XCTAssertEqual(try target.importLibrary(partition, mode: .restore).restored, 2)
        XCTAssertEqual(target.events.map(\.fields), source.events.map(\.fields))
        XCTAssertEqual(target.events.map(\.fragments), source.events.map(\.fragments))
        XCTAssertEqual(target.events.map(\.pending), source.events.map(\.pending))
        XCTAssertEqual(target.authorID, source.authorID)
        XCTAssertEqual(try target.importLibrary(partition, mode: .receive).skipped, 2)
        let roundtrip = try target.libraryPackage(selection: .all)
        XCTAssertEqual(try part(roundtrip).serialized(), try partition.serialized())
        XCTAssertEqual(target.assets, source.assets); XCTAssertEqual(target.offlineCount, 2)
        target.events[0].note = "新内容"; target.remove(target.events[1])
        let before = target
        XCTAssertEqual(try target.importLibrary(partition, mode: .restore).skipped, 2)
        XCTAssertEqual(target, before)
    }

    func testReceivedRevisionChoicesOnlyReplaceSelectedCopies() throws {
        var source = journal(), target = journal()
        let original = try part(source.libraryPackage(selection: .all))
        _ = try target.importLibrary(original, mode: .receive)
        target.received[0].localEventID = target.events[0].id
        let before = target
        for i in source.events.indices {
            source.events[i].memoryRevision = newID()
            source.events[i].note = "另一版"
        }
        let updated = try part(source.libraryPackage(selection: .all))
        XCTAssertEqual(try target.importLibrary(updated, mode: .receive).skipped, 2)
        XCTAssertEqual(target, before)
        let choices = target.libraryConflicts(updated)
        XCTAssertEqual(choices.count, 2)
        let chosen = Set([before.received[0].revisionKey])
        XCTAssertTrue(choices.contains { chosen.contains($0.id) })
        let result = try target.importLibrary(updated, mode: .receive, replacing: chosen)
        XCTAssertEqual(result.replaced, 1); XCTAssertEqual(result.skipped, 1); XCTAssertEqual(result.received, 0)
        XCTAssertEqual(target.received.count, 2); XCTAssertEqual(target.received[1], before.received[1])
        XCTAssertEqual(target.received[0].localEventID, before.events[0].id)
        XCTAssertEqual(target.received[0].memory["note"] as? String, "另一版")
        XCTAssertEqual(target.events, before.events)
        XCTAssertEqual(try target.importLibrary(original, mode: .receive, replacing: chosen).replaced, 0)
        XCTAssertEqual(target.libraryConflicts(updated).count, 1)
        XCTAssertEqual(try target.importLibrary(updated, mode: .restore, replacing: Set(choices.map(\.id))).replaced, 0)
        XCTAssertEqual(target.received[1], before.received[1])
    }

    func testRestoreAfterAccidentalReceiveOnlyPromotesIdenticalUnlinkedCopies() throws {
        let source = journal()
        let file = try part(source.libraryPackage(selection: .all))
        var target = Journal()
        _ = try target.importLibrary(file, mode: .receive)
        var linked = target, changed = target
        linked.received[0].localEventID = newID()
        let existing = linked.received[0]
        XCTAssertEqual(try linked.importLibrary(file, mode: .restore).skipped, 1)
        XCTAssertEqual(linked.received, [existing])
        var other = source
        other.events[0].note = "不同内容，即使修订号没变也不覆盖"
        let before = changed.received[0]
        XCTAssertEqual(try changed.importLibrary(part(other.libraryPackage(selection: .all)), mode: .restore).skipped, 1)
        XCTAssertEqual(changed.received, [before])
        XCTAssertEqual(try target.importLibrary(file, mode: .restore).restored, 2)
        XCTAssertTrue(target.received.isEmpty)
        var options = LibraryOptions(); options.received = true
        XCTAssertEqual(try target.libraryPackage(selection: .all, options: options).count, 2)
        XCTAssertEqual(try target.importLibrary(file, mode: .receive).skipped, 2)
    }

    func testSelectionAndRedaction() throws {
        let source = journal()
        var options = LibraryOptions(); options.media = false; options.notes = false
        let plan = try source.libraryPackage(selection: .selected([source.events[0].id]), options: options)
        let json = String(decoding: plan.manifest, as: UTF8.self)
        for secret in ["乙场", "不导出的昵称", "私人备忘", source.assets[0].digest, source.assets[0].id] { XCTAssertFalse(json.contains(secret)) }
        XCTAssertTrue(json.contains("保留文字")); XCTAssertEqual(plan.mediaCount, 0)
        XCTAssertThrowsError(try source.libraryPackage(selection: .selected([])))
        XCTAssertThrowsError(try source.libraryPackage(selection: .selected([newID()])))
        var target = Journal()
        _ = try target.importLibrary(part(plan), mode: .restore)
        XCTAssertTrue(target.events[0].pending.isEmpty); XCTAssertTrue(target.events[0].fragments[0].media.isEmpty)
        XCTAssertNotEqual(target.events[0].memoryRevision, source.events[0].memoryRevision)
    }

    func testReceivedOptInAndBindings() throws {
        var source = journal(), friend = journal(); friend.authorName = "朋友"
        for i in 0...1 {
            let content = try friend.projection(event: friend.events[i], scope: .full)
            _ = try source.importPrivate(content["private"] as! JSONObject, replace: false, target: i == 0 ? source.events[0].id : nil)
        }
        XCTAssertEqual(try source.libraryPackage(selection: .all).count, 2)
        var options = LibraryOptions(); options.received = true; options.media = false; options.notes = false
        let plan = try source.libraryPackage(selection: .selected([source.events[0].id]), options: options)
        XCTAssertEqual(plan.count, 2); XCTAssertEqual(plan.mediaCount, 0)
        let json = String(decoding: plan.manifest, as: UTF8.self)
        XCTAssertFalse(json.contains("私人备忘")); XCTAssertFalse(json.contains("乙场"))
        var target = Journal()
        let result = try target.importLibrary(part(plan), mode: .restore)
        XCTAssertEqual(result.restored, 1); XCTAssertEqual(result.received, 1)
        XCTAssertEqual(target.received.first?.authorID, friend.authorID)
        XCTAssertEqual(target.received.first?.localEventID, target.events.first?.id)
        XCTAssertEqual(try target.libraryPackage(selection: .all).count, 1)
        options.media = true; options.notes = true
        let all = try source.libraryPackage(selection: .all, options: options)
        XCTAssertEqual(all.count, 4); XCTAssertEqual(all.mediaCount, 1)
        var other = Journal(); _ = try other.importLibrary(part(all), mode: .restore)
        XCTAssertEqual(other.received.count, 2); XCTAssertEqual(other.assets.count, 1)
        XCTAssertEqual((other.received.first?.body["memories"] as? [JSONObject])?.count, 1)
    }

    func testUnsupportedRestoreIsAtomic() throws {
        var partition = try part(journal().libraryPackage(selection: .all))
        var body = partition["content"] as! JSONObject, memories = body["memories"] as! [JSONObject]
        memories[1]["personalTitle"] = "新字段"; body["memories"] = memories; partition["content"] = body
        var target = Journal(); let before = target
        XCTAssertThrowsError(try target.importLibrary(partition, mode: .restore)); XCTAssertEqual(target, before)
        partition["exporterId"] = nil
        XCTAssertThrowsError(try target.importLibrary(partition, mode: .restore)); XCTAssertEqual(target, before)
    }

    func testLinkTransactionAndFailedWrite() throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent(newID())
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let source = folder.appendingPathComponent("input"), existing = folder.appendingPathComponent("existing")
        let dest = folder.appendingPathComponent("local/photo"), file = folder.appendingPathComponent("export.nexttime")
        try bytes.write(to: source); try bytes.write(to: existing)
        var links = LibraryFiles(); try links.add(source, at: dest); try links.add(source, at: existing)
        XCTAssertThrowsError(try links.commit { throw ArchiveError.space })
        XCTAssertFalse(fm.fileExists(atPath: dest.path)); XCTAssertEqual(try Data(contentsOf: existing), bytes)
        try links.commit {}; try fm.removeItem(at: source)
        XCTAssertEqual(try Data(contentsOf: dest), bytes)
        let plan = try journal().libraryPackage(selection: .all)
        XCTAssertThrowsError(try plan.write(to: file) { _ in throw CancellationError() })
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertThrowsError(try plan.write(to: file) { _ in source })
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        try plan.write(to: file) { _ in dest }
        let original = try Data(contentsOf: file)
        XCTAssertThrowsError(try plan.write(to: file) { _ in source })
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testLimitsAndForeignAuthorDoNotReplaceLocalIdentity() throws {
        var source = journal(), target = journal()
        let original = target.authorID
        _ = try target.importLibrary(part(source.libraryPackage(selection: .all)), mode: .restore)
        XCTAssertEqual(target.authorID, original); XCTAssertEqual(target.events.count, 4)
        XCTAssertEqual(try target.importLibrary(part(source.libraryPackage(selection: .all)), mode: .receive).skipped, 2)
        source.events = Array(repeating: source.events[0], count: 2001)
        XCTAssertThrowsError(try source.libraryPackage(selection: .all))
        source = journal()
        source.assets[0].bytes = 2 * 1024 * 1024 * 1024
        var second = source.assets[0]; second.id = newID(); second.digest = NextTimeArchive.hash(Data())
        source.assets.append(second); source.events[1].pending.append(MediaUse(assetID: second.id))
        XCTAssertThrowsError(try source.libraryPackage(selection: .all)) { error in
            XCTAssertTrue(error.localizedDescription.contains("4 GiB"))
        }
    }

    func testOriginalEventAndLocalCopyCanBeBackedUpTogether() throws {
        let friend = journal()
        let content = try friend.projection(event: friend.events[0], scope: .full)
        let partition = content["private"] as! JSONObject
        var source = Journal(), local = Event()
        local.fields.title = "我的记录"
        local.receivedEvent = try (partition["content"] as! JSONObject).rows("events")[0].serialized()
        source.put(local); _ = try source.importPrivate(partition, replace: false, target: local.id)
        var options = LibraryOptions(); options.received = true
        let backup = try source.libraryPackage(selection: .all, options: options)
        var target = Journal(); _ = try target.importLibrary(part(backup), mode: .restore)
        XCTAssertEqual(target.events.first?.fields.title, "我的记录")
        XCTAssertEqual(target.received.first?.localEventID, local.id)
        XCTAssertEqual(target.received.first?.memory["eventId"] as? String, friend.events[0].id)
        XCTAssertEqual(try target.libraryPackage(selection: .all, options: options).count, 2)
    }

    func testChapterPackageRejectedBeforeStaging() throws {
        let source = journal()
        var partition = try part(source.libraryPackage(selection: .all))
        var body = partition["content"] as! JSONObject, media = body.rows("assets")
        media[0]["kind"] = "video"; media[0]["mimeType"] = "video/mp4"; media[0]["durationMs"] = 1000
        media[0]["chapters"] = [["startMs":0, "title":"开场"]]; body["assets"] = media; partition["content"] = body
        let content: JSONObject = ["format":"nexttime.content", "schemaVersion":4, "public":NSNull(), "private":partition]
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent(newID())
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let blob = folder.appendingPathComponent("input"), stage = folder.appendingPathComponent("stage"), file = folder.appendingPathComponent("v4.nexttime")
        try bytes.write(to: blob); try NextTimeArchive.write(content: content, to: file) { _ in blob }
        XCTAssertThrowsError(try NextTimeArchive.read(file, staging: stage)) { error in
            XCTAssertTrue(error.localizedDescription.contains("章节"))
        }
        XCTAssertFalse(fm.fileExists(atPath: stage.path))
    }
}
