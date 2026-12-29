import Foundation

/// Search → artist → year → city. Keep the original region and type options for existing Core callers.
public struct CatalogBrowseFilters: Equatable, Sendable {
    public var search = "", artist = "", year = "", city = "", place = "", type = ""
    public init() {}
    public var isActive: Bool { !search.isEmpty || !artist.isEmpty || !city.isEmpty || !year.isEmpty || !place.isEmpty || !type.isEmpty }

    public func options(in entries: [CatalogBrowseEntry]) -> (artists: [String], years: [String], cities: [String], places: [String], types: [String]) {
        let query = JournalSearch(search)
        let searched = entries.filter { $0.matches(query: query, year: "", place: "", type: "") }
        let selected = searched.filter { artist.isEmpty || $0.artists.contains(artist) }
        let dated = selected.filter { year.isEmpty || $0.displayFields.year == year }
        let located = dated.filter { place.isEmpty || $0.place == place }
        return (Self.sorted(searched.flatMap(\.artists)),
                Set(selected.map(\.displayFields.year)).subtracting([""]).sorted(by: >),
                Self.sorted(dated.map(\.displayFields.city)),
                Self.sorted(dated.map(\.place)), Self.sorted(located.map(\.type)))
    }

    public mutating func reconcile(in entries: [CatalogBrowseEntry]) {
        if !artist.isEmpty && !options(in: entries).artists.contains(artist) { artist = "" }
        if !year.isEmpty && !options(in: entries).years.contains(year) { year = "" }
        if !city.isEmpty && !options(in: entries).cities.contains(city) { city = "" }
        if !place.isEmpty && !options(in: entries).places.contains(place) { place = "" }
        if !type.isEmpty && !options(in: entries).types.contains(type) { type = "" }
    }

    private static func sorted(_ values: [String]) -> [String] {
        Set(values).subtracting([""]).sorted {
            $0.compare($1, locale: Locale(identifier: "zh-Hans")) == .orderedAscending
        }
    }
}

public struct JournalSearch: Sendable {
    private let query: String
    private let folded: String

    public init(_ query: String) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        folded = Self.normalized(self.query)
    }

    public var isEmpty: Bool { query.isEmpty }

    public func matches(_ text: String) -> Bool {
        if isEmpty { return true }
        if folded.isEmpty { return text.localizedStandardContains(query) }
        return Self.normalized(text).contains(folded)
    }

    fileprivate static func normalized(_ text: String) -> String {
        let ignored = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        return String(String.UnicodeScalarView(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .unicodeScalars.filter { !ignored.contains($0) }))
    }

    fileprivate func matches(indexed text: String, original: String) -> Bool {
        folded.isEmpty ? matches(original) : text.contains(folded)
    }
}

public struct CatalogBrowseEntry: Sendable {
    public let artists: [String]
    public let displayFields: Fields
    public let place: String
    public let type: String
    public let coordinate: VenueCoordinate?
    private let searchableText: [(original: String, indexed: String)]

    public init(data: JSONObject, artistNames: [String: String] = [:]) {
        artists = (data["artistIds"] as? [String] ?? []).compactMap { artistNames[$0] }
        var fields = Fields(publicData: data)
        let location = data["location"] as? JSONObject ?? [:]
        let region = location["region"] as? String ?? ""
        let countryCode = location["countryCode"] as? String ?? ""
        let country = Locale(identifier: "zh-Hans").localizedString(forRegionCode: countryCode) ?? countryCode
        let isOnline = location["mode"] as? String == "online"
        coordinate = !isOnline ? (location["coordinates"] as? JSONObject).flatMap(VenueCoordinate.init) : nil
        let isInternational = !countryCode.isEmpty && !["CN", "HK", "MO", "TW"].contains(countryCode)
        if isOnline { fields.city = "线上" }
        place = [isOnline ? "线上" : "", isInternational ? country : "", region, fields.city, country]
            .first { !$0.isEmpty } ?? "地点待补充"
        displayFields = fields

        switch data["performanceType"] as? String {
        case "concert": type = "巡演专场"
        case "festival": type = "音乐节"
        case "commercial_gala": type = "晚会商演"
        default: type = "类型待补充"
        }
        let songs = (data["setlist"] as? [JSONObject] ?? []).flatMap { entry in
            (entry["parts"] as? [JSONObject] ?? []).compactMap { $0["title"] as? String }
        }
        let metadata = [fields.title, fields.date, fields.city, fields.venue, fields.address, place, region, country, type, data["originalType"] as? String ?? ""]
        searchableText = (metadata + songs + artists).filter { !$0.isEmpty }.map { ($0, JournalSearch.normalized($0)) }
    }

    public func matches(query: JournalSearch, year: String, place: String = "", type: String = "", artist: String = "", city: String = "") -> Bool {
        (artist.isEmpty || artists.contains(artist)) && (city.isEmpty || displayFields.city == city) &&
        (year.isEmpty || displayFields.year == year) && (place.isEmpty || self.place == place) && (type.isEmpty || self.type == type) &&
            (query.isEmpty || searchableText.contains { query.matches(indexed: $0.indexed, original: $0.original) })
    }
}
