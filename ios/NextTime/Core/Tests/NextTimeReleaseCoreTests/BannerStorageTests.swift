import XCTest
@testable import NextTimeReleaseCore

final class BannerStorageTests: XCTestCase {
    func testPagesPersistIndependentlyAndRemovingOnePreservesOthers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = BannerStorage(directory: root)
        XCTAssertNil(try storage.load(.memories))
        try storage.save(Data([1, 2]), for: .memories)
        try storage.save(Data([3, 4]), for: .footprints)
        try storage.save(Data([5, 6]), for: .catalog)
        let reopened = BannerStorage(directory: root)
        XCTAssertEqual(try reopened.load(.memories), Data([1, 2]))
        XCTAssertEqual(try reopened.load(.footprints), Data([3, 4]))
        XCTAssertEqual(try reopened.load(.catalog), Data([5, 6]))
        try reopened.save(Data([9]), for: .memories)
        try reopened.remove(.footprints)
        try reopened.remove(.footprints)
        XCTAssertEqual(try reopened.load(.memories), Data([9]))
        XCTAssertNil(try reopened.load(.footprints))
        XCTAssertEqual(try reopened.load(.catalog), Data([5, 6]))
    }

    func testFailedSaveDoesNotTouchExistingBanner() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = BannerStorage(directory: root)
        try storage.save(Data([7]), for: .memories)
        let blocked = BannerStorage(directory: root.appendingPathComponent("memories.jpg"))
        XCTAssertThrowsError(try blocked.save(Data([8]), for: .catalog))
        XCTAssertEqual(try storage.load(.memories), Data([7]))
    }
}
