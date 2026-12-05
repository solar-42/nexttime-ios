import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class ArchiveTests: XCTestCase {
    func testPrivateRoundTripRejectsTamperingAndOldVersion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = ArchiveFixture.content()
        let file = folder.appendingPathComponent("示例.nexttime")
        try NextTimeArchive.write(content: fixture, to: file) { _ in throw ArchiveError.damaged }
        let verified = try NextTimeArchive.read(file, staging: folder.appendingPathComponent("parts"))
        XCTAssertEqual(verified.manifest["scope"] as? String, "private_content")
        XCTAssertEqual(verified.manifest["contentSchemaVersion"] as? Int, 3)
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        XCTAssertThrowsError(try NextTimeArchive.read(file, staging: folder.appendingPathComponent("bad")))
        bytes[7] = 49
        try bytes.write(to: file)
        XCTAssertThrowsError(try NextTimeArchive.read(file, staging: folder.appendingPathComponent("old"))) { error in
            XCTAssertEqual(error as? ArchiveError, .unsupported)
        }
    }

    func testPublicURLValidationAcceptsOrdinaryLinksAndRejectsSensitiveLinks() throws {
        func content(link: String) throws -> JSONObject {
            let id = "55555555-5555-4555-8555-555555555555"
            let record: JSONObject = [
                "id": id, "kind": "source", "schemaVersion": 1, "revision": 1,
                "updatedAt": "2026-11-29T00:00:00Z", "sources": [],
                "data": ["title": "测试资料", "sourceType": "community", "url": link,
                         "retrievedAt": "2026-11-29T00:00:00Z", "contentAsOf": "2026-11",
                         "licenseNotice": "测试资料", "artifactSha256": NSNull()]
            ]
            let digest = try NextTimeArchive.digestJSON(record)
            return ["format": "nexttime.content", "schemaVersion": 3, "private": NSNull(), "public": [
                "format": "nexttime.public-partition", "schemaVersion": 1, "datasetId": "fddm",
                "coverage": "full", "recordSetSha256": NextTimeArchive.hash(Data("\(id)\t\(digest)\n".utf8)),
                "records": [record]
            ]]
        }
        let allowed = try content(link: "https://example.com/event?from=journal&city=%E5%8C%97%E4%BA%AC")
        XCTAssertNoThrow(try NextTimeArchive.manifest(for: allowed))

        let insecure = try content(link: "http://example.com/event")
        XCTAssertThrowsError(try NextTimeArchive.manifest(for: insecure))
        for link in ["https://user:password@example.com/event",
                     "https://example.com/event?from=journal&%54oken=placeholder"] {
            let invalid = try content(link: link)
            XCTAssertThrowsError(try NextTimeArchive.manifest(for: invalid)) { error in
                XCTAssertEqual(error as? ArchiveError, .invalid("Unsafe public URL"))
            }
        }
    }

    func testManifestRejectsInvalidPublicRecordAndMissingEvent() throws {
        var content = ArchiveFixture.content()
        content["public"] = ["records": [[:]]]
        XCTAssertThrowsError(try NextTimeArchive.manifest(for: content))
        content = ArchiveFixture.content()
        var part = content["private"] as! JSONObject
        part["rootEventIds"] = [UUID().uuidString.lowercased()]
        content["private"] = part
        XCTAssertThrowsError(try NextTimeArchive.manifest(for: content))
    }
}

private enum ArchiveFixture {
    static func content() -> JSONObject {
        let id = "33333333-3333-4333-8333-333333333333"
        let null = NSNull()
        let fields: JSONObject = ["title":"纸飞机测试演出", "artistNames":[], "performanceType":null,
            "originalType":null, "status":"unknown", "time":["date":null,"startsAt":null,"timeZone":null],
            "location":["mode":"physical","countryCode":null,"region":null,"city":null,"venue":null,"address":null,"coordinates":null,"mapUrl":null],
            "setlistStatus":"unknown", "setlist":[], "links":[]]
        let event: JSONObject = ["id":id,"authorId":null,"revisionId":id,"createdAt":null,"updatedAt":null,
                                 "publicRef":null,"fields":fields,"coverAssetId":null,"publicMedia":[]]
        let body: JSONObject = ["format":"nexttime.content", "schemaVersion":2,"events":[event],"authors":[],"memories":[],
                                "assets":[],"overrides":[],"eventBindings":[],"publicSnapshots":[]]
        return ["format":"nexttime.content", "schemaVersion":3, "public":null,
                "private":["format":"nexttime.private-partition", "schemaVersion":1,"scope":"public_event","rootEventIds":[id],"content":body]]
    }
}
