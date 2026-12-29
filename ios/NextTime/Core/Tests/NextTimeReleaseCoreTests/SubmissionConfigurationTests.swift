import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class SubmissionConfigurationTests: XCTestCase {
    func testOriginalReviewSamplesImportWithoutClaimingReviewersAttendance() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let samples = project.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/test-fixtures")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        var journal = Journal()
        let catalog = try NextTimeArchive.read(samples.appendingPathComponent("NextTime-Review-Catalog.nexttime"),
            staging: temporary.appendingPathComponent("catalog"))
        let catalogContent = try XCTUnwrap(catalog.manifest["content"] as? JSONObject)
        let publicPart = try XCTUnwrap(catalogContent["public"] as? JSONObject)
        XCTAssertTrue(try journal.importCatalog(publicPart, replace: true))
        XCTAssertEqual(journal.catalogs.first?.records.filter { $0["kind"] as? String == "event" }.count, 3)
        let memory = try NextTimeArchive.read(samples.appendingPathComponent("NextTime-Review-Memory.nexttime"),
            staging: temporary.appendingPathComponent("memory"))
        let memoryContent = try XCTUnwrap(memory.manifest["content"] as? JSONObject)
        let privatePart = try XCTUnwrap(memoryContent["private"] as? JSONObject)
        XCTAssertTrue(try journal.importPrivate(privatePart, replace: true))
        XCTAssertEqual(journal.received.count, 1)
        XCTAssertEqual((journal.received.first?.memory["fragments"] as? [JSONObject])?.count, 3)
        XCTAssertTrue(journal.events.isEmpty)
        XCTAssertEqual(journal.offlineCount, 0)
        XCTAssertTrue(journal.assets.isEmpty)
    }

    func testScreenshotFixtureUsesOnlyOriginalSamplesAndLocalAttendance() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let samples = project.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/test-fixtures")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let archive = try NextTimeArchive.read(samples.appendingPathComponent("NextTime-Review-Catalog.nexttime"), staging: temporary)
        let content = try XCTUnwrap(archive.manifest["content"] as? JSONObject)
        let catalog = try XCTUnwrap(content["public"] as? JSONObject)
        var journal = Journal()
        XCTAssertTrue(try journal.importCatalog(catalog, replace: true))
        let dataset = try XCTUnwrap(catalog["datasetId"] as? String)
        for record in journal.catalogs[0].records where record["kind"] as? String == "event" {
            var event = Event()
            event.fields = Fields(publicData: try XCTUnwrap(record["data"] as? JSONObject))
            event.catalogReference = CatalogReference(dataset: dataset, recordID: try XCTUnwrap(record["id"] as? String), revision: 1, snapshot: try JSONSerialization.data(withJSONObject: record))
            event.flags.wish = event.fields.date > "2026-12-02"
            event.flags.offline = !event.flags.wish
            event.note = "这是自创的虚构演示记录，不代表真实演出或到场经历。把今天整理好，期待下一次相见。"
            var fragment = Fragment()
            fragment.title = "灯光亮起的一刻"
            fragment.text = "把出发时的期待和散场后的心情留在这里。此文字专为审核展示创作。"
            fragment.stage = .show
            fragment.precision = "date"
            fragment.occurrence = event.fields.date
            event.fragments = [fragment]
            journal.put(event)
        }
        XCTAssertEqual(journal.events.count, 3)
        XCTAssertEqual(journal.offlineCount, 2)
        XCTAssertEqual(journal.events.filter(\.isWish).count, 1)
        let encoded = try JSONEncoder().encode(journal)
        XCTAssertEqual(try JSONDecoder().decode(Journal.self, from: encoded).events.count, 3)
        if let destination = ProcessInfo.processInfo.environment["NEXTTIME_SCREENSHOT_JOURNAL"] {
            let url = URL(fileURLWithPath: destination)
            // Explicit test artifact only; never write directly into an app container.
            guard url.deletingLastPathComponent().path.hasPrefix("/private/tmp/nexttime-submission-materials-") else {
                XCTFail("Screenshot fixture output must remain in the dedicated temporary verification directory"); return
            }
            try encoded.write(to: url, options: .atomic)
        }
    }

    func testPublishedSupportAndPrivacyDestinationsAreAvailableInAppConfiguration() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = ProcessInfo.processInfo.environment["NEXTTIME_APP_INFO_PLIST"]
            .map { URL(fileURLWithPath: $0) } ?? project.appendingPathComponent("Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: file), format: nil) as? [String: Any])
        for (key, path) in [("NextTimeSupportURL", "/support/"), ("NextTimePrivacyPolicyURL", "/privacy/")] {
            let value = try XCTUnwrap(info[key] as? String, "Missing URL hides the public support or policy entry")
            let url = try XCTUnwrap(URLComponents(string: value))
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "fddm.pyln.fun")
            XCTAssertEqual(url.path, path)
            XCTAssertNil(url.user)
            XCTAssertNil(url.password)
            XCTAssertNil(url.query)
        }
    }
}

extension SubmissionConfigurationTests {
    func testShareExtensionAndGroupConfiguration() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func plist(_ url: URL) throws -> JSONObject {
            try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? JSONObject)
        }
        let groups = try plist(project.appendingPathComponent("NextTime.entitlements"))
        XCTAssertEqual(groups["com.apple.security.application-groups"] as? [String], ["group.cc.solar42.nexttime"])
        let built = ProcessInfo.processInfo.environment["NEXTTIME_APP_BUNDLE"].map { URL(fileURLWithPath: $0) }
        let ext = try plist(built?.appendingPathComponent("PlugIns/NextTimeShare.appex/Info.plist") ?? project.appendingPathComponent("Share/Info.plist"))
        if let built {
            let app = try plist(built.appendingPathComponent("Info.plist"))
            XCTAssertEqual(ext["CFBundleIdentifier"] as? String, "cc.solar42.nexttime.share")
            XCTAssertEqual(ext["NSExtension"].flatMap { ($0 as? JSONObject)?["NSExtensionPrincipalClass"] as? String }, "NextTimeShare.ShareViewController")
            for key in ["CFBundleVersion", "CFBundleShortVersionString"] { XCTAssertEqual(ext[key] as? String, app[key] as? String) }
        }
        let details = try XCTUnwrap(ext["NSExtension"] as? JSONObject)
        XCTAssertEqual(details["NSExtensionPointIdentifier"] as? String, "com.apple.share-services")
        let attributes = try XCTUnwrap(details["NSExtensionAttributes"] as? JSONObject)
        let rules = try XCTUnwrap(attributes["NSExtensionActivationRule"] as? JSONObject)
        XCTAssertEqual(rules["NSExtensionActivationSupportsText"] as? Bool, true)
        XCTAssertEqual(rules["NSExtensionActivationSupportsWebURLWithMaxCount"] as? Int, 1)
    }
}
