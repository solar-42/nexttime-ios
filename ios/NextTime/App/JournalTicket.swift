import NextTimeReleaseCore
import SwiftUI

struct TicketTape: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color(red: 0.85, green: 0.77, blue: 0.55).opacity(0.55))
            .frame(width: 74, height: 16)
            .rotationEffect(.degrees(-2))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct AttendanceStamp: View {
    let flags: Attendance
    @Environment(\.journalPalette) private var palette

    var body: some View {
        let statuses = [flags.offline ? "线下看过" : nil, flags.online ? "线上看过" : nil,
                        flags.wish && !flags.online && !flags.offline ? "想去" : nil,
                        flags.organized ? nil : "待整理"].compactMap { $0 }
        if !statuses.isEmpty {
            Text(statuses.joined(separator: " · "))
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.stamp)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(palette.stamp, lineWidth: 1.3) }
                .rotationEffect(.degrees(-3)).padding(.vertical, 3)
        }
    }
}

struct JournalTicket: View {
    let label: String
    let fields: Fields
    var flags: Attendance?
    var version: Int?
    var time: JSONObject?
    var category: String?
    @Environment(\.journalPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    static func memory(_ event: Event, days: Int? = nil) -> Self {
        let label = days.map { $0 == 0 ? "下一场 · 就在今天" : "下一场 · 还有 \($0) 天" } ?? "演出回忆"
        let reference = event.catalogReference
        let data = reference?.record["data"] as? JSONObject
        return Self(label: label, fields: event.fields, flags: event.flags,
                    version: reference?.releaseVersion, time: data?["time"] as? JSONObject)
    }

    var body: some View {
        let metadata = [fields.city, fields.venue, category ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium)).tracking(1.2).foregroundStyle(palette.accent)
            Text(fields.title).font(.system(.title2, design: .serif, weight: .bold))
                .foregroundStyle(JournalPalette.ink).accessibilityAddTraits(.isHeader)
            if !metadata.isEmpty { Text(metadata).font(.subheadline).foregroundStyle(JournalPalette.muted) }
            Rectangle().frame(height: 1).hidden().overlay {
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: .zero); path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }.stroke(palette.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }.padding(.vertical, 7).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                if !textSize.isAccessibilitySize {
                    HStack(spacing: 12) { facts }
                }
                VStack(alignment: .leading, spacing: 8) { facts }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17).journalCard().padding(.top, 10)
        .overlay(alignment: .top) { TicketTape() }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var facts: some View {
        fact("日期", fields.date.isEmpty ? "待定" : fields.date.replacingOccurrences(of: "-", with: "."))
        // Preserve the event's local clock; never infer a start time from a date alone.
        if let start = time?["startsAt"] as? String, let date = time?["date"] as? String,
           date == fields.date, start.hasPrefix(date + "T"), start.count >= 16 {
            fact("开演", String(start.dropFirst(11).prefix(5)))
        }
        if let version { fact("档案", "r\(version)") }
        if let flags { AttendanceStamp(flags: flags) }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(JournalPalette.muted)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(JournalPalette.ink)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
