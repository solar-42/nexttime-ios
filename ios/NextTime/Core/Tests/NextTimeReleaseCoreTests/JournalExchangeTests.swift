import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class JournalExchangeTests: XCTestCase {
    func testCatalogLinkRejectsDuplicateAndFuzzyMatchOnlySuggests() throws {
        var journal = Journal()
        var original = makeEvent()
        original.fields.date = "2026-11-30"
        original.fields.city = "北京"
        var independent = original
        independent.id = newID()
        independent.note = "独立回忆"
        journal.put(original)
        journal.put(independent)
        let reference = CatalogReference(dataset: "fddm", recordID: newID(), revision: 1, snapshot: Data())
        XCTAssertEqual(Set(journal.eventCandidates(for: original.fields).map(\.id)), [original.id, independent.id])
        XCTAssertNil(journal.match(["id": reference.recordID, "fields": eventFields(original)]))
        try journal.link(original.id, to: reference)
        XCTAssertThrowsError(try journal.link(independent.id, to: reference))
        XCTAssertEqual(journal.loadEvent(independent.id), independent)
        XCTAssertEqual(journal.loadEvent(original.id)?.fields, original.fields)
        journal.remove(try XCTUnwrap(journal.loadEvent(original.id)))
        try journal.link(independent.id, to: reference)
        let deleted = try XCTUnwrap(journal.deleted.first)
        XCTAssertFalse(journal.restore(deleted))
        XCTAssertTrue(journal.restore(deleted, asCopy: true))
        var restored = try XCTUnwrap(journal.events.first { $0.id != independent.id })
        XCTAssertEqual(restored.catalogReference, reference)
        restored.flags.offline = true
        journal.put(restored)
        XCTAssertEqual(journal.offlineCount, 1)
    }

    func testShareScopesAndByteRoundTrip() throws {
        let artifacts = ProcessInfo.processInfo.environment["NEXTTIME_INTEROP_DIR"].map { URL(fileURLWithPath: $0) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(newID())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let blob = folder.appendingPathComponent("original.jpg")
        let jpeg = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2Q==")!
        try jpeg.write(to: blob)
        let asset = Asset(name: "本地素材", mime: "image/jpeg", digest: NextTimeArchive.hash(jpeg), bytes: Int64(jpeg.count), width: 1, height: 1, durationMS: nil)
        var source = Journal(); source.assets = [asset]
        var event = makeEvent()
        event.fragments[0].media = [MediaUse(assetID: asset.id)]
        let publicRecord: JSONObject = ["schemaVersion": 2, "id": newID(), "kind": "event", "revision": 1,
            "updatedAt": "2026-12-02T00:00:00Z",
            "sources": [["sourceId": newID(), "locator": "自创测试", "fields": ["/data"]]],
            "data": eventFields(event)]
        event.catalogReference = CatalogReference(dataset: "fddm", recordID: publicRecord["id"] as! String, revision: 1, snapshot: try JSONSerialization.data(withJSONObject: publicRecord), releaseVersion: 1)
        for scope in ShareScope.allCases {
            let content = try source.projection(event: event, scope: scope, fragmentIDs: [event.fragments[0].id])
            let file = (artifacts ?? folder).appendingPathComponent("swift-\(scope.rawValue).nexttime")
            try NextTimeArchive.write(content: content, to: file) { digest in
                XCTAssertEqual(digest, asset.digest); return blob
            }
            let verified = try NextTimeArchive.read(file, staging: folder.appendingPathComponent(scope.rawValue))
            let part = extractPrivate(verified.manifest["content"] as! JSONObject)
            let body = part["content"] as! JSONObject
            let memories = body["memories"] as! [JSONObject]
            XCTAssertEqual((body["publicSnapshots"] as! [JSONObject]).count, scope == .fragments ? 0 : 1)
            let fields = ((body["events"] as! [JSONObject])[0]["fields"] as! JSONObject)
            XCTAssertEqual((fields["setlist"] as! [JSONObject]).count, 1)
            if scope == .event {
                XCTAssertTrue(memories.isEmpty); XCTAssertTrue((body["assets"] as! [JSONObject]).isEmpty)
            } else {
                XCTAssertEqual(memories[0]["note"] as? String, scope == .full ? event.note : nil)
                XCTAssertEqual((memories[0]["fragments"] as! [JSONObject]).count, scope == .full ? 2 : 1)
                XCTAssertEqual(try Data(contentsOf: verified.blob(partition: "private", digest: asset.digest)), jpeg)
            }
            var receiver = Journal()
            XCTAssertTrue(try receiver.importPrivate(part, replace: true))
            XCTAssertFalse(try receiver.importPrivate(part, replace: true))
            XCTAssertEqual(receiver.offlineCount, 0); XCTAssertEqual(receiver.onlineCount, 0)
        }
        let missing = folder.appendingPathComponent("missing.nexttime")
        XCTAssertThrowsError(try NextTimeArchive.write(content: source.projection(event: event, scope: .full), to: missing) { _ in
            folder.appendingPathComponent("absent.jpg")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertThrowsError(try NextTimeArchive.ensureSpace(folder, for: .max)) { XCTAssertEqual($0 as? ArchiveError, .space) }
    }

    func testImportedSingleEventResharesImageWithOriginalProvenance() throws {
        guard let raw = ProcessInfo.processInfo.environment["NEXTTIME_INTEROP_DIR"] else { throw XCTSkip("通过互操作脚本生成夹具") }
        let artifacts = URL(fileURLWithPath: raw)
        let original = try NextTimeArchive.read(artifacts.appendingPathComponent("js-single-event.nexttime"),
                                               staging: artifacts.appendingPathComponent("single-event-staging"))
        let part = extractPrivate(original.manifest["content"] as! JSONObject)
        let body = part["content"] as! JSONObject
        let originalEvent = (body["events"] as! [JSONObject])[0]
        let asset = (body["assets"] as! [JSONObject])[0]
        let digest = asset["blobSha256"] as! String
        var journal = Journal()
        XCTAssertTrue(try journal.importPrivate(part, replace: true))
        var event = try XCTUnwrap(journal.events.first)
        event.note = "私人文字"
        event.flags.offline = true
        let output = artifacts.appendingPathComponent("swift-reshared-event.nexttime")
        let content = try journal.projection(event: event, scope: .event)
        try NextTimeArchive.write(content: content, to: output) { hash in original.blob(partition: "private", digest: hash) }
        let copy = try NextTimeArchive.read(output, staging: artifacts.appendingPathComponent("reshared-event-staging"))
        let copiedBody = extractPrivate(copy.manifest["content"] as! JSONObject)["content"] as! JSONObject
        let copiedEvent = (copiedBody["events"] as! [JSONObject])[0]
        XCTAssertEqual(copiedEvent["coverAssetId"] as? String, originalEvent["coverAssetId"] as? String)
        XCTAssertEqual(try NextTimeArchive.digestJSON(["value": copiedEvent["publicMedia"]!]),
                       try NextTimeArchive.digestJSON(["value": originalEvent["publicMedia"]!]))
        for key in ["assets", "publicSnapshots"] {
            XCTAssertEqual(try NextTimeArchive.digestJSON(["value": copiedBody[key]!]), try NextTimeArchive.digestJSON(["value": body[key]!]))
        }
        XCTAssertTrue((copiedBody["memories"] as! [JSONObject]).isEmpty)
        XCTAssertEqual(try Data(contentsOf: copy.blob(partition: "private", digest: digest)),
                       try Data(contentsOf: original.blob(partition: "private", digest: digest)))

        journal.put(event)
        let backup = try journal.libraryPackage(selection: .all)
        let file = artifacts.appendingPathComponent("swift-library-with-public-photo.nexttime")
        try backup.write(to: file) { original.blob(partition: "private", digest: $0) }
        let verified = try NextTimeArchive.read(file, staging: artifacts.appendingPathComponent("public-photo-staging"))
        var restored = Journal()
        let result = try restored.importLibrary(extractPrivate(verified.manifest["content"] as! JSONObject), mode: .restore)
        XCTAssertEqual(result.restored, 1); XCTAssertTrue(restored.assets.isEmpty)
        let saved = try XCTUnwrap(restored.events.first)
        XCTAssertEqual(saved.importedEventMedia.first?["blobSha256"] as? String, digest)
        XCTAssertTrue(saved.importedEventBody.rows("memories").isEmpty)
        // The v3 source also included an unrelated baseline. Only keep the event and image references.
        let imageRef = try XCTUnwrap((asset["publicSource"] as? JSONObject)?["reference"] as? JSONObject)
        let eventRef = try XCTUnwrap(originalEvent["publicRef"] as? JSONObject)
        let snapshots = saved.importedEventBody.rows("publicSnapshots")
        XCTAssertEqual(snapshots.count, 2)
        for ref in [imageRef, eventRef] {
            let matches: (JSONObject) -> Bool = { ($0["reference"] as? NSDictionary)?.isEqual(to: ref) == true }
            let actual = try XCTUnwrap(snapshots.first(where: matches))
            let expected = try XCTUnwrap(body.rows("publicSnapshots").first(where: matches))
            XCTAssertEqual(try actual.serialized(), try expected.serialized())
        }
        XCTAssertEqual(try saved.importedEventMedia.first?.serialized(), try asset.serialized())
        var options = LibraryOptions(); options.media = false
        let redacted = try restored.libraryPackage(selection: .all, options: options)
        XCTAssertEqual(redacted.mediaCount, 0)
        let stripped = extractPrivate(try NextTimeArchive.object(redacted.manifest)["content"] as! JSONObject)["content"] as! JSONObject
        XCTAssertEqual(stripped.rows("publicSnapshots").count, 1)
        XCTAssertEqual(try (stripped.rows("publicSnapshots").first?["reference"] as? JSONObject)?.serialized(), try eventRef.serialized())
        XCTAssertFalse(String(decoding: redacted.manifest, as: UTF8.self).contains(digest))
    }

    func testDifferentFragmentSelectionsConflictOnlyWhenSharedContentsChange() throws {
        var event = makeEvent(), inbox = Journal()
        let source = Journal()
        let a = event.fragments[0].id, b = event.fragments[1].id
        XCTAssertTrue(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .full)), replace: true))
        XCTAssertTrue(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .fragments, fragmentIDs: [a])), replace: true))
        XCTAssertTrue(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .fragments, fragmentIDs: [b])), replace: true))
        event.fragments[0].text = "在同修订中修改已收到的片段"
        XCTAssertThrowsError(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .fragments, fragmentIDs: [a,b])), replace: true))
        XCTAssertEqual(inbox.received.count, 3)
        event.memoryRevision = newID()
        XCTAssertFalse(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .full)), replace: false))
        XCTAssertTrue(try inbox.importPrivate(extractPrivate(source.projection(event: event, scope: .full)), replace: true))
        XCTAssertEqual(inbox.received.filter { $0.extent == "full" }.count, 1)
    }

    func testCatalogReplacementAndTrashKeepStatisticsIndependent() throws {
        var journal = Journal()
        let first: JSONObject = ["datasetId": "fddm", "recordSetSha256": "old", "records": []]
        let second: JSONObject = ["datasetId": "fddm", "recordSetSha256": "new", "records": [["kind": "tombstone"]]]
        XCTAssertTrue(try journal.importCatalog(first, replace: true))
        XCTAssertFalse(try journal.importCatalog(first, replace: true))
        var event = makeEvent(); event.flags.online = true
        journal.put(event)
        XCTAssertFalse(try journal.importCatalog(second, replace: false))
        XCTAssertTrue(try journal.importCatalog(second, replace: true))
        XCTAssertEqual(journal.catalogs.first?.records.first?["kind"] as? String, "tombstone")
        XCTAssertEqual(journal.loadEvent(event.id), event)
        journal.remove(event)
        let deleted = try XCTUnwrap(journal.deleted.first)
        XCTAssertEqual(deleted.expires.timeIntervalSince(deleted.date), 30 * 86_400)
        XCTAssertEqual(journal.offlineCount, 0)
        XCTAssertTrue(journal.restore(deleted))
        XCTAssertEqual(journal.offlineCount, 1); XCTAssertEqual(journal.onlineCount, 1)
        journal.remove(event); journal.put(event)
        let conflict = try XCTUnwrap(journal.deleted.first)
        XCTAssertFalse(journal.restore(conflict))
        XCTAssertTrue(journal.restore(conflict, asCopy: true))
        XCTAssertEqual(journal.offlineCount, 1); XCTAssertEqual(journal.events.count, 2)
    }

    func testReadFDDMGeneratedPackages() throws {
        guard let path = ProcessInfo.processInfo.environment["NEXTTIME_INTEROP_DIR"] else { throw XCTSkip("Run Tools/test-interoperability.zsh") }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        for (name, kind) in [("public", "public_catalog"), ("combined", "combined")] {
            let verified = try NextTimeArchive.read(folder.appendingPathComponent("js-\(name).nexttime"), staging: folder.appendingPathComponent("verify-\(name)"))
            XCTAssertEqual(verified.manifest["scope"] as? String, kind)
            let content = verified.manifest["content"] as! JSONObject
            var receiver = Journal()
            XCTAssertTrue(try receiver.importCatalog(content["public"] as! JSONObject, replace: true))
            if name == "combined" {
                XCTAssertTrue(try receiver.importPrivate(extractPrivate(content), replace: true))
                XCTAssertEqual(receiver.received.count, 1)
                XCTAssertFalse(try receiver.importPrivate(extractPrivate(content), replace: true))
            }
            XCTAssertTrue(receiver.events.isEmpty)
            XCTAssertEqual(receiver.offlineCount, 0)
        }
    }

    private func makeEvent() -> Event {
        var event = Event(); event.fields.title = "纸飞机测试演出"; event.note = "私人备忘"; event.flags.offline = true
        var first = Fragment(); first.text = "第一个片段"
        var second = Fragment(); second.text = "第二个片段"
        event.fragments = [first, second]
        return event
    }

    private func extractPrivate(_ content: JSONObject) -> JSONObject { content["private"] as! JSONObject }

    private func eventFields(_ event: Event) -> JSONObject {
        let null = NSNull()
        let artist = newID()
        return ["title": event.fields.title, "artistIds": [artist], "performanceType": "concert", "originalType": null, "status": "completed",
            "time": ["date": null, "startsAt": null, "timeZone": null],
            "location": ["mode": "physical", "countryCode": null, "region": null, "city": null, "venue": null, "address": null, "coordinates": null, "mapUrl": null],
            "setlistStatus": "complete", "setlist": [["id": newID(), "position": 1, "section": "main", "performerIds": [artist],
                "parts": [["songId": null, "title": "自制测试曲", "recordingId": null]], "note": null]], "links": [], "media": [], "coverMediaId": null]
    }
}
