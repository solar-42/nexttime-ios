import XCTest
@testable import NextTimeReleaseCore

final class SharingIdentityTests: XCTestCase {
    func testDefaultAndNormalizedNickname() {
        var journal = Journal()
        XCTAssertEqual(journal.authorName, "听歌的人")
        journal.updateSharingIdentity(name: "  小猫  ", avatar: AuthorAvatar(emoji: "🐱"))
        XCTAssertEqual(journal.authorName, "小猫")
        journal.updateSharingIdentity(name: " \n ", avatar: AuthorAvatar())
        XCTAssertEqual(journal.authorName, "听歌的人")
        journal.updateSharingIdentity(name: String(repeating: "猫", count: 30), avatar: AuthorAvatar())
        XCTAssertEqual(journal.authorName.count, 20)
    }

    func testExistingJournalWithoutAvatarPreservesIdentityAndEvents() throws {
        var journal = Journal()
        journal.authorName = "自定义署名"
        journal.events = [Event()]
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(journal)) as? JSONObject)
        raw.removeValue(forKey: "authorAvatar")
        let decoded = try JSONDecoder().decode(Journal.self, from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(decoded.authorID, journal.authorID)
        XCTAssertEqual(decoded.authorName, journal.authorName)
        XCTAssertEqual(decoded.events, journal.events)
        XCTAssertNil(decoded.authorAvatar)
    }

    func testPhotoAndEmojiPersistWithoutChangingIdentity() throws {
        var journal = Journal()
        let id = journal.authorID
        let avatar = AuthorAvatar(emoji: "🌿", image: Data([1, 2, 3]))
        journal.updateSharingIdentity(name: "听歌的人", avatar: avatar)
        let restored = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
        XCTAssertEqual(restored.authorAvatar, avatar)
        XCTAssertEqual(restored.authorID, id)
        journal.updateSharingIdentity(name: "小猫", avatar: AuthorAvatar(emoji: "🐱"))
        XCTAssertNil(journal.authorAvatar?.image)
        XCTAssertEqual(journal.authorAvatar?.emoji, "🐱")
    }

    func testLocalAvatarDoesNotExtendExportAuthorSchema() throws {
        var journal = Journal()
        journal.updateSharingIdentity(name: "我的昵称", avatar: AuthorAvatar(emoji: "🐱", image: Data([1, 2, 3])))
        var event = Event(); event.fields.title = "自创测试演出"; event.note = "我的回忆"
        let projection = try journal.projection(event: event, scope: .full)
        let part = try XCTUnwrap(projection["private"] as? JSONObject)
        let content = try XCTUnwrap(part["content"] as? JSONObject)
        let author = try XCTUnwrap((content["authors"] as? [JSONObject])?.first)
        XCTAssertEqual(Set(author.keys), ["id", "displayName"])
        XCTAssertEqual(author["displayName"] as? String, "我的昵称")
    }
}
