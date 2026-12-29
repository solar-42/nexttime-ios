import SwiftUI
import NextTimeReleaseCore

struct MemoriesView: View {
    let store: Store
    let importFile: () -> Void
    @State private var search = ""
    @State private var year = ""
    @State private var city = ""
    @State private var filter = "全部"
    @State private var adding = false
    @State private var today = Date.now
    @State private var planID: String?
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var export: ExportRequest?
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
            if !selecting {
                JournalListHeader(page: .memories, image: store.banners[.memories], actions: headerActions)
                if search.isEmpty, year.isEmpty, city.isEmpty, filter == "全部",
                   let next = store.journal.nextPlan(now: today) {
                    Section {
                        Button { planID = next.event.id } label: {
                            JournalTicket.memory(next.event, days: next.days)
                        }.buttonStyle(.plain).accessibilityHint("打开这场回忆")
                    }.journalCardRow()
                }
                Section {
                    NavigationLink { IntakeView(store: store, adding: false) } label: {
                        LabeledContent { Text(store.journal.library.inbox.count.formatted()) } label: { Label("待整理素材", systemImage: "tray") }
                    }.journalRow()
                    NavigationLink { MediaLibraryView(store: store) } label: { Label("媒体库", systemImage: "photo.stack") }.journalRow()
                }
                LastAttachment(store: store)
            }
            if !store.journal.events.isEmpty {
                JournalBrowseHeading(searchPrompt: "搜索演出名称", search: $search) {
                    if textSize.isAccessibilitySize {
                        categoryPicker
                    } else {
                        categoryPicker.pickerStyle(.segmented)
                    }
                    JournalAdaptiveRow {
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
                                Button("添加回忆") { adding = true }.buttonStyle(JournalActionStyle(prominent: true))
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
                        if selecting {
                            Button {
                                if !selected.insert(event.id).inserted { selected.remove(event.id) }
                            } label: {
                                HStack {
                                    Image(systemName: selected.contains(event.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).foregroundStyle(.tint)
                                    memoryRow(event)
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).journalRow()
                            .accessibilityAddTraits(selected.contains(event.id) ? .isSelected : [])
                        } else {
                            NavigationLink {
                                EventView(store: store, eventID: event.id)
                            } label: { memoryRow(event) }
                            .journalRow()
                            .contextMenu {
                                Button("导出这条", systemImage: "square.and.arrow.up") { export = ExportRequest(selection: .selected([event.id])) }
                                Button("选择多条", systemImage: "checkmark.circle") { selected = [event.id]; selecting = true }
                            }
                        }
                    }
                }
            }
            if !selecting, !store.journal.received.isEmpty {
                Section {
                    NavigationLink { ReceivedList(store: store) } label: {
                        Label("收到的回忆", systemImage: "tray")
                    }.journalRow()
                }
            }
        }
        .journalBrowseList()
        .journalTabTitle(selecting ? "已选 \(selected.count) 条" : "回忆",
                         subtitle: selecting ? nil : BannerPage.memories.subtitle,
                         banner: selecting ? nil : store.banners[.memories]) { headerActions }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar(results) } }
        .sheet(item: $export) { LibraryExportView(store: store, request: $0) }
        .onChange(of: store.journal.events.map(\.id)) { _, ids in
            selected.formIntersection(ids)
            if ids.isEmpty { selecting = false }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: years) { _, values in
            if !year.isEmpty && !values.contains(year) { year = "" }
        }
        .onChange(of: cities) { _, values in
            if !city.isEmpty && !values.contains(city) { city = "" }
        }
        .onAppear { today = .now }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in today = .now }
        .navigationDestination(item: $planID) { EventView(store: store, eventID: $0) }
        .navigationDestination(isPresented: $adding) { IntakeView(store: store, adding: true) }
    }

    @ViewBuilder private var headerActions: some View {
        if selecting {
            Button("取消") { selected.removeAll(); selecting = false }
        } else {
            Button { adding = true } label: { Label("添加回忆", systemImage: "plus") }
            Menu {
                Button("选择导出…", systemImage: "checkmark.circle") { selected.removeAll(); selecting = true }
                    .disabled(store.journal.events.isEmpty)
                Button("导出全部回忆", systemImage: "square.and.arrow.up") { export = ExportRequest(selection: .all) }
            } label: { Label("更多操作", systemImage: "ellipsis.circle") }
            .disabled(store.journal.events.isEmpty && store.journal.received.isEmpty)
        }
    }

    private func selectionBar(_ results: [Event]) -> some View {
        let events = store.journal.events.filter { selected.contains($0.id) }
        let ids = Set(events.flatMap { $0.pending + $0.fragments.flatMap(\.media) }.map(\.assetID))
        let local = store.journal.assets.filter { ids.contains($0.id) }.map(\.digest)
        let imported = events.flatMap(\.importedEventMedia).compactMap { $0["blobSha256"] as? String }
        return VStack(spacing: 6) {
            Text("已选 \(selected.count) 条 · \(Set(local + imported).count) 项素材").font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("全选当前结果（\(results.count)）") { selected.formUnion(results.map(\.id)) }.disabled(results.isEmpty)
                Spacer()
                Button("导出") { export = ExportRequest(selection: .selected(selected)) }
                    .buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }.padding(.horizontal).padding(.vertical, 8).background(.bar)
    }

    private func memoryRow(_ event: Event) -> some View {
        HStack(spacing: 8) {
            JournalEventRow(fields: event.fields, decoration: .memory(event.flags))
            if !selecting, !textSize.isAccessibilitySize,
               let id = event.coverAssetID, let asset = store.asset(id) {
                MediaThumbnail(url: store.localURL(asset), video: asset.isVideo, side: 46)
                    .accessibilityHidden(true)
            }
        }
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
                    AttendanceStamp(flags: flags)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if case .venue = decoration { return eventSubtitle(fields) }
        if !textSize.isAccessibilitySize {
            return [fields.city, fields.venue, detail ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty ?? "地点未填写"
        }
        return [eventSubtitle(fields), detail ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty ?? "日期和地点未填写"
    }

    @ViewBuilder private var marker: some View {
        switch decoration {
        case .venue:
            JournalGlyph(symbol: "mappin")
        case .memory, .date:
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
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(fields.date.isEmpty ? "日期待补充" : fields.date)
        }
    }
}

struct FieldEditor: View {
    private let history: [Fields]
    @State private var date: EventDateDraft
    let title: String
    @State private var fields: Fields
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss
    let onSave: (Fields) -> Bool
    init(history: [Event], title: String, initial: Fields, onSave: @escaping (Fields) -> Bool) {
        self.history = history.sorted { $0.updated > $1.updated }.map(\.fields)
        _date = State(initialValue: EventDateDraft(initial.date))
        self.title = title; _fields = State(initialValue: initial); self.onSave = onSave
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("演出名称（必填）", text: $fields.title).accessibilityIdentifier("event-title")
                    dateFields
                }
                Section("地点") {
                    placeField("城市", text: $fields.city, options: history.map(\.city))
                    placeField("场馆", text: $fields.venue, options: history.filter {
                        fields.city.isEmpty || $0.city == fields.city
                    }.map(\.venue))
                    TextField("地址", text: $fields.address)
                }
                Section("链接") {
                    TextField("https://…", text: $fields.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let warning { Text(warning).foregroundStyle(.red) }
            }
            .journalList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || date.value == nil)
                        .accessibilityIdentifier("save-event")
                }
            }
        }
    }

    @ViewBuilder private var dateFields: some View {
        Picker("演出日期", selection: $date.precision) {
            Text("暂不填写").tag(EventDateDraft.Precision.unknown)
            Text("完整日期").tag(EventDateDraft.Precision.day)
            Text("仅年月").tag(EventDateDraft.Precision.month)
            Text("仅年份").tag(EventDateDraft.Precision.year)
        }
        if date.precision == .day {
            DatePicker("选择日期", selection: $date.pickerDate, displayedComponents: .date)
                .environment(\.calendar, Calendar(identifier: .gregorian))
                .environment(\.timeZone, .gmt)
        } else if date.precision != .unknown {
            LabeledContent("年份") {
                TextField("四位年份", text: $date.year).keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            if date.precision == .month {
                Picker("月份", selection: $date.month) {
                    ForEach(1...12, id: \.self) { Text("\($0) 月").tag($0) }
                }
            }
        }
        if date.value == nil {
            Text(date.precision == .day ? "请重新选择有效日期，或选择暂不填写。" : "请输入四位年份。")
                .foregroundStyle(.red).font(.footnote)
        }
    }

    private func placeField(_ title: String, text: Binding<String>, options: [String]) -> some View {
        var seen = Set<String>()
        let suggestions = options.filter { option in
            !option.isEmpty && option != text.wrappedValue && seen.insert(option).inserted &&
                (text.wrappedValue.isEmpty || option.localizedStandardContains(text.wrappedValue))
        }.prefix(10)
        return HStack {
            TextField(title, text: text)
            if !suggestions.isEmpty {
                Menu {
                    ForEach(suggestions, id: \.self) { option in Button(option) { text.wrappedValue = option } }
                } label: {
                    Label("从历史记录选择\(title)", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
            }
        }
    }

    private func save() {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let value = date.value else { return }
        fields.title = trim(fields.title); fields.date = value; fields.url = trim(fields.url)
        fields.city = trim(fields.city); fields.venue = trim(fields.venue); fields.address = trim(fields.address)
        guard !fields.title.isEmpty, fields.title.unicodeScalars.count <= 300 else { warning = "请输入不超过 300 个字符的演出名称。"; return }
        guard [fields.city, fields.venue, fields.address].allSatisfy({ $0.unicodeScalars.count <= 2000 }) else { warning = "地点字段最长为 2000 个字符。"; return }
        guard fields.url.isEmpty || (fields.url.utf8.count <= 2048 && webURL(fields.url) != nil) else { warning = "请输入有效的 HTTPS 链接。"; return }
        if onSave(fields) { dismiss() }
    }
}
