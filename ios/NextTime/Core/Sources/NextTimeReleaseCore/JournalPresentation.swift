import Foundation

public extension Event {
    var coverAssetID: String? {
        fragments.lazy.compactMap { $0.media.first?.assetID }.first ?? pending.first?.assetID
    }
}

public extension Asset {
    var playbackTime: String? {
        guard isVideo, let durationMS, durationMS > 0 else { return nil }
        let seconds = max(1, durationMS / 1000)
        if seconds < 3600 { return String(format: "%d:%02d", seconds / 60, seconds % 60) }
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

public extension BannerPage {
    // The same copy is used on paper and on top of a personal photo.
    var subtitle: String {
        switch self {
        case .memories: "由于时间与地域的关系，我们再见不会超过三十次"
        case .footprints: "倒数 计时，怎样相见才能更有意思"
        case .catalog: "祝大家都能见到相见的人"
        }
    }
}

public extension Journal {
    /// Plans are calendar dates, not instants. Never guess a day for a partial date.
    func nextPlan(now: Date = .now, timeZone: TimeZone = .current) -> (event: Event, days: Int)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let format = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
        let lowerBound = today.formatted(format)
        var next: Event?
        var days = 0
        for event in events where event.isWish {
            let date = event.fields.date
            guard date.count == 10, date >= lowerBound,
                  next.map({ (date, event.id) < ($0.fields.date, $0.id) }) ?? true,
                  let day = try? format.parse(date), day.formatted(format) == date,
                  let distance = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: day)).day else { continue }
            next = event
            days = distance
        }
        return next.map { ($0, days) }
    }
}

/// A show date is a calendar day, not an instant. The UI uses the same fixed
/// time zone as the conversion below, even when the device changes time zone.
public struct EventDateDraft {
    public enum Precision { case unknown, year, month, day }
    public var precision: Precision
    public var year: String
    public var month: Int
    private var day: Int
    private let fallback: Date
    private static let format = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()

    public init(_ raw: String, now: Date = .now, timeZone: TimeZone = .current) {
        let today = now.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        fallback = (try? Self.format.parse(today)) ?? now
        let text = raw.isEmpty ? today : raw
        year = String(text.prefix(4))
        month = text.count >= 7 ? Int(text.dropFirst(5).prefix(2)) ?? 0 : 1
        day = text.count == 10 ? Int(text.suffix(2)) ?? 0 : 1
        switch raw.count {
        case 0: precision = .unknown
        case 4: precision = .year
        case 7: precision = .month
        default: precision = .day
        }
        // Never silently replace a malformed imported value when saving a title edit.
        if value != raw { year = "" }
    }

    public var value: String? {
        guard precision != .unknown else { return "" }
        guard year.count == 4, year.utf8.allSatisfy({ (48...57).contains($0) }), year != "0000" else { return nil }
        if precision == .year { return year }
        guard (1...12).contains(month) else { return nil }
        let prefix = year + String(format: "-%02d", month)
        if precision == .month { return prefix }
        guard (1...31).contains(day) else { return nil }
        // A leap day can become invalid after editing only the year or month.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let first = try? Self.format.parse(prefix + "-01"),
              let length = calendar.range(of: .day, in: .month, for: first)?.count else { return nil }
        return prefix + String(format: "-%02d", min(day, length))
    }

    public var pickerDate: Date {
        get { value.flatMap { try? Self.format.parse($0) } ?? fallback }
        set { self = EventDateDraft(newValue.formatted(Self.format), now: fallback, timeZone: .gmt) }
    }
}
