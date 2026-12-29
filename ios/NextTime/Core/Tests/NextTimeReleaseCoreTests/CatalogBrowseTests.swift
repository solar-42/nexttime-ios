import XCTest
@testable import NextTimeReleaseCore

final class CatalogBrowseTests: XCTestCase {
    func testMapCoordinateRequiresOfflineVenuePrecision() {
        let valid: JSONObject = ["latitude": 39.9, "longitude": 116.4, "system": "WGS84", "precision": "venue"]
        func entry(_ coordinates: JSONObject, mode: String = "physical") -> CatalogBrowseEntry {
            CatalogBrowseEntry(data: ["location": ["mode": mode, "coordinates": coordinates]])
        }
        XCTAssertEqual(entry(valid).coordinate?.latitude, 39.9)
        XCTAssertNil(entry(valid, mode: "online").coordinate)
        var invalid = valid; invalid["precision"] = "city"
        XCTAssertNil(entry(invalid).coordinate)
        invalid = valid; invalid["latitude"] = 100.0
        XCTAssertNil(entry(invalid).coordinate)
        XCTAssertNil(CatalogBrowseEntry(data: [:]).coordinate)
    }

    private var filterEntries: [CatalogBrowseEntry] {
        [("2026", "北京", "concert"), ("2026", "广东", "festival"),
         ("2025", "广东", "commercial_gala"), ("2025", "四川", "concert")].map { year, region, type in
            CatalogBrowseEntry(data: [
                "title": "\(region)演出", "time": ["date": "\(year)-05-01"],
                "location": ["mode": "physical", "region": region], "performanceType": type
            ])
        }
    }

    func testYearRegionAndTypeCascadeAndClearOnlyInvalidSelections() {
        var filters = CatalogBrowseFilters()
        XCTAssertEqual(filters.options(in: filterEntries).years, ["2026", "2025"])
        filters.year = "2026"
        XCTAssertEqual(Set(filters.options(in: filterEntries).places), ["北京", "广东"])
        filters.place = "广东"
        XCTAssertEqual(filters.options(in: filterEntries).types, ["音乐节"])
        filters.type = "音乐节"
        filters.reconcile(in: filterEntries)
        XCTAssertEqual(filters.type, "音乐节")

        filters.year = "2025"
        filters.reconcile(in: filterEntries)
        XCTAssertEqual(filters.place, "广东")
        XCTAssertEqual(filters.type, "")
        XCTAssertEqual(filters.options(in: filterEntries).types, ["晚会商演"])

        filters.place = "四川"
        filters.type = "巡演专场"
        filters.year = "2026"
        filters.reconcile(in: filterEntries)
        XCTAssertEqual(filters.place, "")
        XCTAssertEqual(filters.type, "巡演专场")
        XCTAssertEqual(filters.year, "2026")
    }

    func testSearchAndCatalogReplacementReconcileFiltersWithoutLosingQuery() {
        var filters = CatalogBrowseFilters()
        filters.year = "2025"
        filters.place = "广东"
        filters.type = "晚会商演"
        filters.search = "北京"
        filters.reconcile(in: filterEntries)
        XCTAssertEqual(filters.search, "北京")
        XCTAssertEqual(filters.year, "")
        XCTAssertEqual(filters.place, "")
        XCTAssertEqual(filters.type, "")
        XCTAssertEqual(filters.options(in: filterEntries).years, ["2026"])
        XCTAssertEqual(filters.options(in: filterEntries).places, ["北京"])
        XCTAssertEqual(filters.options(in: filterEntries).types, ["巡演专场"])
        filters.year = "2026"
        filters.reconcile(in: [])
        XCTAssertEqual(filters.year, "")
        XCTAssertEqual(filters.search, "北京")
        XCTAssertTrue(filters.options(in: []).places.isEmpty)

        filters.search = "没有匹配的演出"
        filters.reconcile(in: filterEntries)
        XCTAssertTrue(filters.options(in: filterEntries).years.isEmpty)
        XCTAssertTrue(filters.options(in: filterEntries).types.isEmpty)
        XCTAssertTrue(filters.isActive)
        filters = CatalogBrowseFilters()
        XCTAssertFalse(filters.isActive)
        XCTAssertEqual(filters.options(in: filterEntries).years.count, 2)
    }

    func testSearchesLocalMetadataAndSongTitlesWithCombinedFilters() {
        let entry = CatalogBrowseEntry(data: [
            "title": "房东的猫「十三」周年生日会",
            "time": ["date": "2026-11-20"],
            "location": ["mode": "physical", "region": "广东", "city": "广州", "venue": "广州大剧院"],
            "performanceType": "concert",
            "setlist": [["parts": [["title": "云烟成雨"], ["title": "美好事物"]]]]
        ])
        for query in [" 十三周年 ", "广州大剧院", "广东", "美好事物", "巡演专场"] {
            XCTAssertTrue(entry.matches(query: JournalSearch(query), year: "2026", place: "广东", type: "巡演专场"), query)
        }
        XCTAssertFalse(entry.matches(query: JournalSearch("美好事物"), year: "2025", place: "广东", type: "巡演专场"))
        XCTAssertFalse(entry.matches(query: JournalSearch("美好事物"), year: "2026", place: "北京", type: "巡演专场"))
        XCTAssertFalse(entry.matches(query: JournalSearch("美好事物"), year: "2026", place: "广东", type: "音乐节"))
        XCTAssertFalse(entry.matches(query: JournalSearch("不存在的歌"), year: "2026", place: "广东", type: "巡演专场"))
    }

    func testOnlineAndMissingLocationUseDistinctLocalFilterValues() {
        let online = CatalogBrowseEntry(data: ["location": ["mode": "online"]])
        let missing = CatalogBrowseEntry(data: [:])
        XCTAssertEqual(online.place, "线上")
        XCTAssertEqual(online.displayFields.city, "线上")
        XCTAssertEqual(missing.place, "地点待补充")
        XCTAssertEqual(missing.displayFields.city, "")
        XCTAssertTrue(online.matches(query: JournalSearch("  "), year: "", place: "线上", type: ""))
        XCTAssertFalse(missing.matches(query: JournalSearch("线上"), year: "", place: "", type: ""))
    }
}

extension CatalogBrowseTests {
    func testArtistYearCityAndCollaborations() {
        let names = ["first": "纸飞机", "guest": "青柠"]
        let entries = [CatalogBrowseEntry(data: ["artistIds": ["first", "guest"], "time": ["date": "2026-01-01"],
                                                 "location": ["region": "广东", "city": "深圳"]], artistNames: names),
                       CatalogBrowseEntry(data: ["artistIds": ["first"], "time": ["date": "2025-02-03"],
                                                 "location": ["region": "广东", "city": "广州"]], artistNames: names)]
        var filters = CatalogBrowseFilters()
        XCTAssertEqual(Set(filters.options(in: entries).artists), Set(names.values))
        filters.artist = "青柠"; filters.year = "2025"; filters.city = "广州"
        filters.reconcile(in: entries)
        XCTAssertEqual(filters.artist, "青柠"); XCTAssertEqual(filters.year, ""); XCTAssertEqual(filters.city, "")
        XCTAssertEqual(filters.options(in: entries).cities, ["深圳"])
        XCTAssertTrue(entries[0].matches(query: JournalSearch("纸飞机"), year: "2026", artist: "青柠", city: "深圳"))
        XCTAssertFalse(entries[1].matches(query: JournalSearch(""), year: "", artist: "青柠"))
    }
}
