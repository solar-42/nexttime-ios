import SwiftUI
import NextTimeReleaseCore

struct MemoriesView: View {
    let store: Store
    let importFile: () -> Void
    @State private var search = ""
    @State private var year = ""
    @State private var city = ""
    @State private var filter = "全部"
    @State private var creating = false
    @State private var createdID: String?
    @Environment(\.dynamicTypeSize) private var textSize

    private var visible: [Event] {
        let query = JournalSearch(search)
        return store.journal.events.filter {
            (filter == "全部" || (filter == "想去" ? $0.isWish : !$0.flags.organized && !$0.isWish)) &&
            query.matches($0.fields.title) &&
            (year.isEmpty || $0.fields.year == year) && (city.isEmpty || $0.fields.city == city)
        }.sorted { ($0.fields.date, $0.created) > ($1.fields.date, $1.created) }
    }

    private var categoryEvents: [Event] {
        store.journal.events.filter {
            (filter == "全部" || (filter == "想去" ? $0.isWish : !$0.flags.organized && !$0.isWish)) &&
                JournalSearch(search).matches($0.fields.title)
        }
    }
    private var years: [String] { Set(categoryEvents.map(\.fields.year)).subtracting([""]).sorted(by: >) }
    private var cities: [String] {
        Set(categoryEvents.filter { year.isEmpty || $0.fields.year == year }.map(\.fields.city))
            .subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        let results = visible
        List {
            if let image = store.banners[.memories] {
                JournalBannerHeader(title: "回忆", subtitle: "由于时间与地域的关系，我们再见不会超过三十次", image: image, actions: headerActions)
                    .journalCardRow()
            }

            JournalBrowseHeading(
                searchPrompt: "搜索演出名称",
                search: $search
            ) {
                if !store.journal.events.isEmpty {
                    if textSize.isAccessibilitySize {
                        categoryPicker
                    } else {
                        categoryPicker.pickerStyle(.segmented)
                    }
                    JournalFilterRow {
                        JournalFilterPicker(title: "年份", options: years, selection: $year)
                        JournalFilterPicker(title: "城市", options: cities, selection: $city)
                    }
                    BrowseSummary(count: results.count, hasFilters: !search.isEmpty || !year.isEmpty || !city.isEmpty || filter != "全部", clear: clear)
                }
            }
            if results.isEmpty {
                Section {
                    if store.journal.events.isEmpty {
                        JournalEmptyCard(title: "记录你的第一场演出", message: "把计划、现场和散场后的心情留在这里。", icon: "book") {
                            VStack(spacing: 8) {
                                Button("新建演出") { creating = true }.buttonStyle(JournalActionStyle(prominent: true))
                                Button("导入 .nexttime 文件", action: importFile).buttonStyle(JournalActionStyle())
                            }
                        }
                    } else {
                        JournalEmptyCard(title: "没有符合条件的演出", message: "试试其他分类或筛选条件。", icon: "magnifyingglass") {
                            Button("清除筛选", action: clear).buttonStyle(JournalActionStyle())
                        }
                    }
                }
                .journalCardRow()
            } else {
                Section {
                    ForEach(results) { event in
                        NavigationLink {
                            EventView(store: store, eventID: event.id)
                        } label: { JournalEventRow(fields: event.fields, decoration: .memory(event.flags)) }
                        .journalRow()
                    }
                }
            }
            if !store.journal.received.isEmpty {
                Section {
                    NavigationLink { ReceivedList(store: store) } label: {
                        Label("收到的回忆", systemImage: "tray")
                    }.journalRow()
                }
            }
        }
        .journalBrowseList()
        .journalTabTitle("回忆", subtitle: "由于时间与地域的关系，我们再见不会超过三十次", banner: store.banners[.memories]) { headerActions }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: years) { _, values in
            if !year.isEmpty && !values.contains(year) { year = "" }
        }
        .onChange(of: cities) { _, values in
            if !city.isEmpty && !values.contains(city) { city = "" }
        }
        .sheet(isPresented: $creating) {
            FieldEditor(title: "新建演出", initial: Fields()) { fields in
                var event = Event(); event.fields = fields
                guard store.change({ $0.put(event) }) else { return false }
                createdID = event.id
                return true
            }
        }
        .navigationDestination(item: $createdID) { EventView(store: store, eventID: $0) }
    }

    @ViewBuilder private var headerActions: some View {
            Button { creating = true } label: { Label("新建演出", systemImage: "plus") }
    }

    private func clear() {
        search = ""; year = ""; city = ""; filter = "全部"
    }

    private var categoryPicker: some View {
        Picker("回忆分类", selection: $filter) {
            ForEach(["全部", "待整理", "想去"], id: \.self) { Text($0) }
        }
    }

}

struct EventRow: View {
    let fields: Fields
    var flags: Attendance?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(fields.title).font(.headline)
            if !eventSubtitle(fields).isEmpty { Text(eventSubtitle(fields)).font(.subheadline).foregroundStyle(.secondary) }
            if let flags {
                let values = [flags.offline ? "线下看过" : nil, flags.online ? "线上看过" : nil,
                              flags.wish && !flags.online && !flags.offline ? "想去" : nil, !flags.organized ? "待整理" : nil].compactMap { $0 }
                if !values.isEmpty { Text(values.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 5)
    }
}

struct JournalEventRow: View {
    @Environment(\.journalPalette) private var palette
    enum Decoration {
        case memory(Attendance), date, venue
    }

    let fields: Fields
    let decoration: Decoration
    var detail: String? = nil
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            if !textSize.isAccessibilitySize { marker }
            VStack(alignment: .leading, spacing: 4) {
                Text(fields.title).font(.headline).foregroundStyle(JournalPalette.ink)
                Text(subtitle).font(.subheadline).foregroundStyle(JournalPalette.muted)
                if case .memory(let flags) = decoration {
                    let statuses = [flags.offline ? "线下看过" : nil, flags.online ? "线上看过" : nil,
                                    flags.wish && !flags.online && !flags.offline ? "想去" : nil,
                                    flags.organized ? nil : "待整理"].compactMap { $0 }
                    if !statuses.isEmpty {
                        Text(statuses.joined(separator: " · "))
                            .font(.caption.weight(.medium)).foregroundStyle(palette.accent)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(palette.soft, in: .capsule)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if case .date = decoration, !textSize.isAccessibilitySize {
            return [fields.city, fields.venue, detail ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty ?? "地点未填写"
        }
        return [eventSubtitle(fields), detail ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty ?? "日期和地点未填写"
    }

    @ViewBuilder private var marker: some View {
        switch decoration {
        case .memory:
            JournalGlyph(symbol: "book")
        case .venue:
            JournalGlyph(symbol: "mappin")
        case .date:
            let monthAndDay = fields.date.dropFirst(5).replacingOccurrences(of: "-", with: ".")
            VStack(spacing: 2) {
                Text(monthAndDay.isEmpty ? (fields.date.isEmpty ? "待补" : fields.year) : monthAndDay)
                    .font(.subheadline.bold()).monospacedDigit()
                if !monthAndDay.isEmpty {
                    Text(fields.year).font(.caption2).foregroundStyle(JournalPalette.muted)
                }
            }
            .foregroundStyle(palette.accent)
            .frame(minWidth: 42)
            .padding(6)
            .background(palette.soft, in: .rect(cornerRadius: 10))
            .accessibilityLabel(fields.date.isEmpty ? "日期待补充" : fields.date)
        }
    }
}

struct FieldEditor: View {
    let title: String
    @State private var fields: Fields
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss
    let onSave: (Fields) -> Bool
    init(title: String, initial: Fields, onSave: @escaping (Fields) -> Bool) {
        self.title = title; _fields = State(initialValue: initial); self.onSave = onSave
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("演出名称（必填）", text: $fields.title).accessibilityIdentifier("event-title")
                    TextField("日期（YYYY-MM-DD，可留空）", text: $fields.date).keyboardType(.numbersAndPunctuation)
                }
                Section("地点") {
                    TextField("城市", text: $fields.city)
                    TextField("场馆", text: $fields.venue)
                    TextField("地址", text: $fields.address)
                }
                Section("链接") {
                    TextField("https://…", text: $fields.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let warning { Text(warning).foregroundStyle(.red) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).accessibilityIdentifier("save-event") }
            }
        }
    }
    private func save() {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        fields.title = trim(fields.title); fields.date = trim(fields.date); fields.url = trim(fields.url)
        fields.city = trim(fields.city); fields.venue = trim(fields.venue); fields.address = trim(fields.address)
        guard !fields.title.isEmpty, fields.title.unicodeScalars.count <= 300 else { warning = "请输入不超过 300 个字符的演出名称。"; return }
        guard [fields.city, fields.venue, fields.address].allSatisfy({ $0.unicodeScalars.count <= 2000 }) else { warning = "地点字段最长为 2000 个字符。"; return }
        guard fields.date.isEmpty || validEventDate(fields.date) else { warning = "请输入有效的日期，例如 2026-12-02。"; return }
        guard fields.url.isEmpty || (fields.url.utf8.count <= 2048 && webURL(fields.url) != nil) else { warning = "请输入有效的 HTTPS 链接。"; return }
        if onSave(fields) { dismiss() }
    }
}

private func validEventDate(_ value: String) -> Bool {
    let normalized = value.count == 4 ? value + "-01-01" : value.count == 7 ? value + "-01" : value
    guard normalized.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: normalized).map { formatter.string(from: $0) == normalized } ?? false
}
