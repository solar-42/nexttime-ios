import XCTest
@testable import NextTimeReleaseCore

final class LocalDataResetTests: XCTestCase {
    private func fixture() throws -> (URL, LocalDataReset) {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("reset-tests-" + UUID().uuidString)
        let container = parent.appendingPathComponent("Container")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        return (parent, LocalDataReset(container: container))
    }

    private func put(_ path: String, in reset: LocalDataReset, data: Data = Data("private fixture".utf8)) throws {
        let file = reset.container.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    func testWrongConfirmationCannotMarkOrDeleteData() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        try put("Library/Application Support/NextTime/Journal.json", in: reset)
        for value in ["", "删除", "RESET", "重置 "] {
            XCTAssertThrowsError(try reset.begin(confirmation: value))
            XCTAssertFalse(reset.isPending)
            XCTAssertTrue(FileManager.default.fileExists(atPath: reset.root.appendingPathComponent("Journal.json").path))
        }
    }

    func testResetDeletesEveryOwnedDataAreaAndCreatesFreshIdentity() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        var old = Journal(); old.authorName = "旧昵称"
        old.events = [Event()]; old.authorAvatar = AuthorAvatar(emoji: "🐱", image: Data([1, 2]))
        try put("Library/Application Support/NextTime/Journal.json", in: reset, data: JSONEncoder().encode(old))
        let paths = ["Library/Application Support/NextTime/Blobs/a/photo.jpg", "Library/Application Support/NextTime/Archives/public/catalog/data", "Library/Application Support/NextTime/Archives/private/received/data", "Library/Application Support/NextTime/Banners/memories.jpg", "Library/Application Support/NextTime/Work/export.nexttime", "Library/Application Support/NextTime/PhotoJobs/job", "Documents/Inbox/incoming.nexttime", "Library/Caches/media", "tmp/picker-1/photo.jpg"]
        for path in paths { try put(path, in: reset) }
        let external = parent.appendingPathComponent("outside.nexttime")
        try Data("external original".utf8).write(to: external)
        try reset.begin(confirmation: "重置")
        let fresh = try reset.eraseAndCreateEmptyJournal()
        XCTAssertTrue(reset.isPending, "Keep recovery marker until preferences and memory are reset")
        XCTAssertNotEqual(fresh.authorID, old.authorID)
        XCTAssertEqual(fresh.authorName, "听歌的人")
        XCTAssertNil(fresh.authorAvatar)
        XCTAssertTrue(fresh.events.isEmpty && fresh.assets.isEmpty && fresh.catalogs.isEmpty && fresh.received.isEmpty && fresh.deleted.isEmpty && fresh.jobs.isEmpty && fresh.knownExports.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(Journal.self, from: Data(contentsOf: reset.root.appendingPathComponent("Journal.json"))), fresh)
        for path in paths { XCTAssertFalse(FileManager.default.fileExists(atPath: reset.container.appendingPathComponent(path).path), path) }
        XCTAssertEqual(try Data(contentsOf: external), Data("external original".utf8))
        try reset.finish()
        XCTAssertFalse(reset.isPending)
    }

    func testInterruptedResetCanResumeAndDoesNotRestoreOldJournal() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        try put("Library/Application Support/NextTime/Journal.json", in: reset, data: Data("corrupt old journal".utf8))
        try reset.begin(confirmation: "重置")
        let reopened = LocalDataReset(container: reset.container)
        XCTAssertTrue(reopened.isPending)
        _ = try reopened.eraseAndCreateEmptyJournal()
        try put("tmp/late-copy", in: reopened)
        let resumed = try reopened.eraseAndCreateEmptyJournal()
        XCTAssertTrue(resumed.events.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.container.appendingPathComponent("tmp/late-copy").path))
        try reopened.finish()
        XCTAssertFalse(reopened.isPending)
    }

    func testEraseWithoutConfirmedMarkerIsRejected() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        try put("Documents/keep.nexttime", in: reset)
        XCTAssertThrowsError(try reset.eraseAndCreateEmptyJournal())
        XCTAssertTrue(FileManager.default.fileExists(atPath: reset.container.appendingPathComponent("Documents/keep.nexttime").path))
    }

    func testSymlinkedStorageRootIsRejectedBeforeAnyDeletion() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        let outside = parent.appendingPathComponent("ExternalDocuments")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data([9]).write(to: outside.appendingPathComponent("keep"))
        try FileManager.default.createSymbolicLink(at: reset.container.appendingPathComponent("Documents"), withDestinationURL: outside)
        XCTAssertThrowsError(try reset.begin(confirmation: "重置"))
        XCTAssertFalse(reset.isPending)
        XCTAssertEqual(try Data(contentsOf: outside.appendingPathComponent("keep")), Data([9]))
    }

    func testChildSymlinkIsUnlinkedWithoutDeletingExternalTarget() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        let external = parent.appendingPathComponent("original.jpg")
        try Data([7]).write(to: external)
        try put("tmp/placeholder", in: reset)
        try FileManager.default.createSymbolicLink(at: reset.container.appendingPathComponent("tmp/photo-link"), withDestinationURL: external)
        try reset.begin(confirmation: "重置")
        _ = try reset.eraseAndCreateEmptyJournal()
        XCTAssertEqual(try Data(contentsOf: external), Data([7]))
    }

    func testStorageFailureKeepsRecoveryMarkerForRetry() throws {
        let (parent, reset) = try fixture()
        defer { try? FileManager.default.removeItem(at: parent) }
        try reset.begin(confirmation: "重置")
        try put("Documents", in: reset)
        XCTAssertThrowsError(try reset.eraseAndCreateEmptyJournal())
        XCTAssertTrue(reset.isPending)
        try FileManager.default.removeItem(at: reset.container.appendingPathComponent("Documents"))
        _ = try reset.eraseAndCreateEmptyJournal()
        try reset.finish()
        XCTAssertFalse(reset.isPending)
    }
}
