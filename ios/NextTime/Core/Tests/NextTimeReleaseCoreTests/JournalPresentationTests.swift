import XCTest
@testable import NextTimeReleaseCore

final class JournalPresentationTests: XCTestCase {
    func testCoverAndVideoDuration() {
        var event = Event()
        XCTAssertNil(event.coverAssetID)
        event.pending = [MediaUse(assetID: "draft")]
        XCTAssertEqual(event.coverAssetID, "draft")
        var clip = Fragment(); clip.media = [MediaUse(assetID: "clip")]
        event.fragments = [Fragment(), clip]
        XCTAssertEqual(event.coverAssetID, "clip")
        var asset = Asset(name: "clip", mime: "video/mp4", digest: "", bytes: 1, width: nil, height: nil, durationMS: 420)
        XCTAssertEqual(asset.playbackTime, "0:01")
        asset.durationMS = 3_664_000
        XCTAssertEqual(asset.playbackTime, "1:01:04")
        asset.durationMS = nil
        XCTAssertNil(asset.playbackTime)
    }

    func testPageSubtitles() {
        XCTAssertEqual(BannerPage.memories.subtitle, "由于时间与地域的关系，我们再见不会超过三十次")
        XCTAssertEqual(BannerPage.footprints.subtitle, "倒数 计时，怎样相见才能更有意思")
        XCTAssertEqual(BannerPage.catalog.subtitle, "祝大家都能见到相见的人")
    }

    private func plan(_ date: String) -> Event {
        var event = Event(); event.fields.date = date; event.flags.wish = true
        return event
    }

    func testOnlyFutureOrTodayExplicitUnseenPlansAreTickets() throws {
        var journal = Journal()
        var seen = plan("2026-12-29"); seen.flags.offline = true
        var online = plan("2026-12-29"); online.flags.online = true
        var other = plan("2026-12-29"); other.flags.wish = false
        journal.events = [seen, online, other, plan("2026-12-28"), plan("2027"), plan("2027-02"), plan("2027-02-29"), plan("")]
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T16:45:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        XCTAssertNil(journal.nextPlan(now: now, timeZone: zone))
        let next = plan("2026-12-31")
        journal.events += [plan("2027-01-01"), next]
        let ticket = try XCTUnwrap(journal.nextPlan(now: now, timeZone: zone))
        XCTAssertEqual(ticket.event.id, next.id)
        XCTAssertEqual(ticket.days, 2)
        journal.events.append(plan("2026-12-29"))
        XCTAssertEqual(journal.nextPlan(now: now, timeZone: zone)?.days, 0)
    }

    func testCountdownUsesCalendarDaysAcrossDaylightSaving() throws {
        var journal = Journal(); journal.events = [plan("2026-03-09")]
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T07:59:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        XCTAssertEqual(journal.nextPlan(now: now, timeZone: zone)?.days, 2)
    }
}

extension JournalPresentationTests {
    func testDateEditorRoundTripsPartialDatesAndLeapDay() {
        for raw in ["", "2016", "2016-02", "2016-02-29"] {
            XCTAssertEqual(EventDateDraft(raw).value, raw)
        }
        var draft = EventDateDraft("2016-02-29")
        draft.precision = .month
        XCTAssertEqual(draft.value, "2016-02")
        draft.year = "2017"
        draft.precision = .day
        XCTAssertEqual(draft.value, "2017-02-28")
        draft.precision = .year
        draft.year = "20"
        XCTAssertNil(draft.value)
        draft.precision = .unknown
        XCTAssertEqual(draft.value, "")
    }

    func testNewEventDateIsOptionalAndDefaultsToLocalDayOnlyWhenRequested() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T16:45:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var draft = EventDateDraft("", now: now, timeZone: zone)
        XCTAssertEqual(draft.value, "")
        draft.precision = .day
        XCTAssertEqual(draft.value, "2027-01-01")
        draft.pickerDate = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-02-29T00:00:00Z"))
        XCTAssertEqual(draft.value, "2024-02-29")
        XCTAssertNil(EventDateDraft("2026-02-29").value)
    }
}
