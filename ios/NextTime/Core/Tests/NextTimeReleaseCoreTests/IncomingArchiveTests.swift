import Foundation
import XCTest
@testable import NextTimeReleaseCore

final class IncomingArchiveTests: XCTestCase {
    @MainActor func testResetClearsQueueAndStaleCompletionCannotConsumeNewRequest() throws {
        let queue = IncomingArchives()
        try queue.receive(URL(fileURLWithPath: "/tmp/before.nexttime"))
        let old = try XCTUnwrap(queue.requests.first)
        queue.removeAll()
        XCTAssertTrue(queue.requests.isEmpty)
        try queue.receive(URL(fileURLWithPath: "/tmp/after.nexttime"))
        queue.finish(old.id)
        XCTAssertEqual(queue.requests.count, 1)
    }

    @MainActor func testRejectsRemoteAndUnrelatedURLsWithoutQueueing() throws {
        let queue = IncomingArchives()
        for value in ["https://example.com/test.nexttime", "nexttime://import/test.nexttime",
                      "file://remote.example/test.nexttime", "file:///tmp/image.jpg",
                      "file:///tmp/example.nexttime?download=1"] {
            XCTAssertThrowsError(try queue.receive(XCTUnwrap(URL(string: value))))
        }
        XCTAssertTrue(queue.requests.isEmpty)
    }

    @MainActor func testColdLaunchQueueKeepsOrderAndDeduplicatesActiveFile() throws {
        let queue = IncomingArchives()
        let first = URL(fileURLWithPath: "/tmp/第一次.NEXTTIME")
        let second = URL(fileURLWithPath: "/tmp/第二次.nexttime")
        try queue.receive(first)
        let active = try XCTUnwrap(queue.requests.first)
        try queue.receive(first)
        try queue.receive(second)
        XCTAssertEqual(queue.requests.map(\.url), [first, second])
        queue.finish(UUID())
        XCTAssertEqual(queue.requests.count, 2, "A stale dismissal must not consume another request")
        queue.finish(active.id)
        XCTAssertEqual(queue.requests.map(\.url), [second])
        try queue.receive(first)
        XCTAssertEqual(queue.requests.map(\.url), [second, first], "Cancelled files can be sent again")
    }

    @MainActor func testInvalidFileLeavesOriginalUntouchedAndNoStaging() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("损坏.nexttime")
        let bytes = Data("not an archive".utf8)
        try bytes.write(to: source)
        let queue = IncomingArchives()
        try queue.receive(source)
        let request = try XCTUnwrap(queue.requests.first)
        let stage = folder.appendingPathComponent("stage")
        XCTAssertThrowsError(try request.read(staging: stage))
        queue.finish(request.id)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
    }

    @MainActor func testDirectoryIsNotAnArchive() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".nexttime")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = IncomingArchives()
        try queue.receive(folder)
        XCTAssertThrowsError(try XCTUnwrap(queue.requests.first).read(staging: folder.appendingPathComponent("stage")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testDocumentRegistrationRoutesOnlyNextTimeArchives() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: project.appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
        let handlers = plist["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        XCTAssertEqual(handlers.count, 1, "NextTime must register its own document handler")
        XCTAssertEqual(handlers.first?["LSItemContentTypes"] as? [String], ["cc.solar42.nexttime.archive"])
        XCTAssertEqual(handlers.first?["CFBundleTypeRole"] as? String, "Viewer", "Imports must not edit the source")
        XCTAssertEqual(plist["LSSupportsOpeningDocumentsInPlace"] as? Bool, false)
    }
}
