import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class CatalogSyncTests: XCTestCase, @unchecked Sendable {
    private func files(_ version: Int) throws -> URL {
        guard let root = ProcessInfo.processInfo.environment["NEXTTIME_RELEASES"] else {
            throw XCTSkip("Set NEXTTIME_RELEASES to a directory containing r6/, r7/ and r8/ release files")
        }
        return URL(fileURLWithPath: root).appendingPathComponent("r\(version)")
    }

    private func local(_ version: Int) throws -> Catalog {
        let dir = try files(version)
        let channel = try JSONDecoder().decode(CatalogChannel.self, from: Data(contentsOf: dir.appendingPathComponent("latest.json")))
        let release = try channel.release(Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        return try release.catalog(Data(contentsOf: dir.appendingPathComponent("snapshot.ndjson.gz")))
    }

    func testLibraryBackupWithAllR8Shows() throws {
        let full = try local(8)
        var journal = Journal(); try journal.install(full)
        journal.events = MatchIndex([full]).shows.map { ref in
            var event = Event(); event.catalogReference = ref
            event.fields = Fields(publicData: ref.record["data"] as? JSONObject ?? [:])
            return event
        }
        let plan = try journal.libraryPackage(selection: .all)
        XCTAssertEqual(plan.count, 597)
        let content = try NextTimeArchive.object(plan.manifest)["content"] as! JSONObject
        var restored = Journal()
        XCTAssertEqual(try restored.importLibrary(content["private"] as! JSONObject, mode: .restore).restored, 597)
        XCTAssertEqual(restored.events.map(\.catalogReference), journal.events.map(\.catalogReference))
        XCTAssertEqual(restored.events.map(\.fields), journal.events.map(\.fields))
    }

    func testSnapshotAndDeltaAgreeAndRollbackPreservesMemories() throws {
        try checkUpgrade(from: 6, to: 7)
        try checkUpgrade(from: 7, to: 8)
    }

    private func checkUpgrade(from previous: Int, to version: Int) throws {
        let base = try local(previous), full = try local(version), dir = try files(version)
        let channel = try JSONDecoder().decode(CatalogChannel.self, from: Data(contentsOf: dir.appendingPathComponent("latest.json")))
        let release = try channel.release(Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        var patch = try Data(contentsOf: dir.appendingPathComponent("delta-from-\(previous).ndjson.gz"))
        let updated = try release.catalog(patch, base: base)
        XCTAssertEqual(updated.digest, full.digest)
        XCTAssertEqual(updated.records.count, 612)
        XCTAssertEqual(updated.version, version)
        patch[0] ^= 1
        XCTAssertThrowsError(try release.catalog(patch, base: base))
        var journal = Journal()
        try journal.install(base); try journal.install(updated)
        XCTAssertThrowsError(try journal.install(base))
        var event = Event(); event.note = "更新后新增"
        journal.put(event)
        journal.rollbackCatalog()
        XCTAssertEqual(journal.catalogs, [base]); XCTAssertFalse(journal.library.autoSync)
        XCTAssertEqual(journal.events.first?.note, event.note)
        let index = MatchIndex([full])
        XCTAssertEqual(index.shows.count, 597)
        let photo = Intake(date: "2026-11-08", title: "同日两场")
        XCTAssertEqual(index.candidates(photo).count, 2)
        journal.receive(photo, index: index)
        XCTAssertEqual(journal.library.inbox, [photo]); XCTAssertEqual(journal.offlineCount, 0)
    }
}

extension CatalogSyncTests {
    func testRejectUnexpectedPathBeforeReadingManifest() async throws {
        let pointer = #"{"datasetId":"fddm","documentType":"channel","protocolVersion":3,"releaseVersion":7,"manifest":{"bytes":1,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","path":"https://example.org/manifest.json"}}"#
        do {
            _ = try await CatalogMirror.update(from: nil) { name, _ in
                XCTAssertEqual(name, "latest.json")
                return Data(pointer.utf8)
            }
            XCTFail("Expected invalid path")
        } catch ArchiveError.damaged {}
    }

    func testR7UpdatesToR8WithoutDownloadingSnapshot() async throws {
        let dir = try files(8)
        let result = try await CatalogMirror.update(from: local(7)) { path, _ in
            switch path {
            case "latest.json", "releases/8/manifest.json", "releases/8/delta-from-7.ndjson.gz":
                return try Data(contentsOf: dir.appendingPathComponent((path as NSString).lastPathComponent))
            default:
                XCTFail("Unexpected request: \(path)")
                throw ArchiveError.damaged
            }
        }
        XCTAssertEqual(result?.digest, try local(8).digest)
    }

    func testBadDeltaFallsBackToSnapshot() async throws {
        let dir = try files(8), base = try local(7)
        let result = try await CatalogMirror.update(from: base) { name, _ in
            if name.contains("delta-from-") { return Data([1]) }
            return try Data(contentsOf: dir.appendingPathComponent((name as NSString).lastPathComponent))
        }
        XCTAssertEqual(result?.version, 8)
        XCTAssertEqual(result?.digest, try local(8).digest)
    }

    func testOfflineSeedFromBuiltAppMatchesRelease() throws {
        guard let path = ProcessInfo.processInfo.environment["NEXTTIME_APP_BUNDLE"] else {
            throw XCTSkip("Set NEXTTIME_APP_BUNDLE to a built app containing the offline seed")
        }
        let bundle = try XCTUnwrap(Bundle(path: path))
        let seed = try XCTUnwrap(CatalogMirror.seed(in: bundle))
        XCTAssertEqual(seed.version, 8)
        XCTAssertEqual(seed.digest, try local(8).digest)
        var journal = Journal()
        try journal.install(seed)
        let installed = try XCTUnwrap(journal.officialCatalog)
        XCTAssertEqual(MatchIndex([installed]).shows.count, 597)
        XCTAssertNil(journal.library.previous)
    }

    func testLiveMirrorAgainstRelease() async throws {
        guard ProcessInfo.processInfo.environment["NEXTTIME_TEST_LIVE"] == "1" else { throw XCTSkip("Network disabled by default") }
        let full = try await CatalogMirror.update(from: nil)
        let updated = try await CatalogMirror.update(from: local(7))
        XCTAssertEqual(full?.digest, try local(8).digest)
        XCTAssertEqual(updated?.digest, full?.digest)
        let unchanged = try await CatalogMirror.update(from: full)
        XCTAssertNil(unchanged)
    }
}

extension CatalogSyncTests {
    func testLegacyManualMigrationKeepsActiveAndDeletedLinksAndPreventsReplacement() throws {
        var journal = Journal()
        let part: JSONObject = ["datasetId": "fddm", "recordSetSha256": "legacy", "records": []]
        XCTAssertTrue(try journal.importCatalog(part, replace: true))
        var event = Event()
        let ref = CatalogReference(dataset: "fddm", recordID: newID(), revision: 1, snapshot: Data())
        event.catalogReference = ref; event.note = "我的演出"
        journal.put(event)
        var trash = event; trash.id = newID(); journal.remove(trash)
        let legacy = try JSONEncoder().encode(journal)
        journal = try JSONDecoder().decode(Journal.self, from: legacy)
        journal.toggleFavorite(ref)
        var official = Catalog(dataset: "fddm", digest: "official", raw: Data())
        official.version = 7
        try journal.install(official)
        let local = try XCTUnwrap(journal.catalogs.first { $0.version == nil })
        XCTAssertEqual(journal.events[0].catalogReference?.dataset, local.dataset)
        XCTAssertEqual(journal.events[0].note, event.note)
        XCTAssertEqual(journal.deleted[0].event?.catalogReference?.dataset, local.dataset)
        XCTAssertEqual(journal.library.favorites[0].dataset, local.dataset)
        XCTAssertFalse(try journal.importCatalog(part, replace: true))
        var next = part; next["recordSetSha256"] = "new"
        XCTAssertTrue(try journal.importCatalog(next, replace: true))
        XCTAssertEqual(journal.officialCatalog, official)
        XCTAssertEqual(journal.catalogs.count, 2)
        XCTAssertNil(journal.library.previous)
    }
}

extension CatalogSyncTests {
    func testRealR8LinkCoverageAndUndo() throws {
        let catalog = try local(8), index = MatchIndex([catalog])
        var byURL = [String: Intake](), eventIDs = Set<String>()
        for record in catalog.records where record["kind"] as? String == "event" {
            let data = try XCTUnwrap(record["data"] as? JSONObject)
            for link in data["links"] as? [JSONObject] ?? [] {
                guard let raw = link["url"] as? String, raw.contains("/video/BV") else { continue }
                let linkURL = try XCTUnwrap(MatchIndex.catalogLink(raw)?.url)
                let item = try XCTUnwrap(Intake.shared(linkURL))
                let eventID = try XCTUnwrap(record["id"] as? String)
                XCTAssertEqual(index.candidates(item).map(\.recordID), [eventID])
                byURL[try XCTUnwrap(item.url)] = item
                eventIDs.insert(eventID)
            }
        }
        XCTAssertEqual(byURL.count, 850); XCTAssertEqual(eventIDs.count, 443)
        let example = try XCTUnwrap(byURL.values.first { $0.url?.contains("?p=") == true })
        var journal = Journal()
        XCTAssertTrue(journal.receive(example, index: index))
        XCTAssertEqual(journal.events.first?.fragments.first?.text, example.url)
        XCTAssertFalse(journal.receive(try XCTUnwrap(Intake.shared(try XCTUnwrap(example.url))), index: index))
        XCTAssertEqual(journal.offlineCount, 0)
        try journal.undoAttachments()
        XCTAssertTrue(journal.events.isEmpty); XCTAssertEqual(journal.library.inbox, [example])
    }
}
