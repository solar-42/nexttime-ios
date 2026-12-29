import NextTimeReleaseCore
import SwiftUI

struct CatalogView: View {
    let store: Store, importFile: () -> Void
    @State private var filters = CatalogBrowseFilters()
    @State private var showingMap = false
    @State private var favoritesOnly = false
    @State private var selectedVenue: CatalogVenue?

    private var sections: [Catalog] { store.journal.catalogs.sorted { $0.dataset < $1.dataset } }

    var body: some View {
        let catalogs = sections
        let entries = catalogs.flatMap { (store.catalogRecords[$0.dataset] ?? []).compactMap(\.browseEntry) }
        let favorites = store.journal.library.favorites
        let keys = Set(favorites.map(\.key))
        let missing = favorites.filter { ref in
            !(store.catalogRecords[ref.dataset] ?? []).contains { $0.id == ref.recordID && $0.kind == "event" }
        }
        let query = JournalSearch(filters.search)
        let options = filters.options(in: entries)
        let results = catalogs.compactMap { catalog -> (catalog: Catalog, events: [Record])? in
            let events = (store.catalogRecords[catalog.dataset] ?? []).filter {
                (!favoritesOnly || keys.contains($0.catalogMapID)) &&
                $0.browseEntry?.matches(query: query, year: filters.year, artist: filters.artist, city: filters.city) == true
            }
            return events.isEmpty ? nil : (catalog, events)
        }
        let matches = results.flatMap(\.events)
        let venues = showingMap ? catalogVenues(matches) : []
        let groups = timeline(matches)
        return GeometryReader { geometry in
            List {
                JournalListHeader(page: .catalog, image: store.banners[.catalog], actions: headerActions)

                JournalBrowseHeading(
                    searchPrompt: "搜索歌手、演出、地点或歌曲",
                    search: $filters.search
                ) {
                    if !entries.isEmpty {
                        JournalAdaptiveRow {
                            JournalFilterPicker(title: "歌手", options: options.artists, selection: $filters.artist)
                            JournalFilterPicker(title: "年份", options: options.years, selection: $filters.year)
                            JournalFilterPicker(title: "城市", options: options.cities, selection: $filters.city)
                        }
                        Toggle(isOn: $favoritesOnly) {
                            Label("我的收藏（\(favorites.count)）", systemImage: favoritesOnly ? "heart.fill" : "heart")
                        }
                        BrowseSummary(count: matches.count, version: store.journal.officialCatalog?.version,
                                      hasFilters: filters.isActive || favoritesOnly, clear: clear)
                    }
                }

                if !showingMap, !missing.isEmpty, !filters.isActive {
                    Section("我的收藏 · 目录已移除") {
                        ForEach(missing, id: \.key) { ref in
                            HStack {
                                JournalEventRow(fields: ref.fields, decoration: .date, detail: "本机快照")
                                Button { store.change { $0.toggleFavorite(ref) } } label: {
                                    Image(systemName: "heart.fill").frame(width: 44, height: 44)
                                }.buttonStyle(.borderless).accessibilityLabel("取消收藏")
                            }
                        }
                    }
                }
                if showingMap {
                    Section {
                        JournalMap(pins: venues.map(\.pin),
                                   missingCount: results.reduce(0) { $0 + $1.events.count } - venues.reduce(0) { $0 + $1.records.count },
                                   didSelect: { id in selectedVenue = venues.first { $0.id == id } },
                                   returnToList: { showingMap = false })
                            .frame(height: max(360, geometry.size.height - 230))
                            .clipShape(.rect(cornerRadius: 14))
                    }.journalCardRow()
                } else if catalogs.isEmpty {
                    Section {
                        JournalEmptyCard(title: "还没有演出资料", message: "选择你已取得的 .nexttime 资料文件。", icon: "archivebox") {
                            Button("导入资料文件", action: importFile).buttonStyle(JournalActionStyle(prominent: true))
                        }
                    }.journalCardRow()
                } else if entries.isEmpty {
                    Section {
                        JournalEmptyCard(title: "档案中没有演出", message: "已导入的资料没有可显示的演出记录。", icon: "archivebox") {}
                    }.journalCardRow()
                } else {
                    if results.isEmpty && !(favoritesOnly && !missing.isEmpty && !filters.isActive) {
                        Section {
                            JournalEmptyCard(title: "没有符合条件的演出", message: "试试其他关键词或筛选条件。", icon: "magnifyingglass") {
                                Button("清除筛选", action: clear).buttonStyle(JournalActionStyle())
                            }
                        }.journalCardRow()
                    }
                    ForEach(groups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.events, id: \.catalogMapID) { event in
                                CatalogResultRow(store: store, record: event, favorite: keys.contains(event.catalogMapID))
                                    .journalRow()
                            }
                        }
                    }
                }
            }
            .journalBrowseList()
        }
        .journalTabTitle("演出", subtitle: BannerPage.catalog.subtitle, banner: store.banners[.catalog]) { headerActions }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: filters) { _, _ in filters.reconcile(in: entries) }
        .onChange(of: store.journal.catalogs) { _, _ in
            filters.reconcile(in: sections.flatMap { (store.catalogRecords[$0.dataset] ?? []).compactMap(\.browseEntry) })
        }
        .sheet(item: $selectedVenue) { venue in
            NavigationStack {
                List {
                    ForEach(venue.records, id: \.catalogMapID) { record in
                        NavigationLink { CatalogDetail(store: store, record: record) } label: {
                            JournalEventRow(fields: record.browseEntry?.displayFields ?? record.fields, decoration: .date, detail: record.browseEntry?.type ?? "")
                        }.journalRow()
                    }
                }.journalList()
                    .navigationTitle(venue.pin.name).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { selectedVenue = nil } } }
            }.presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private var headerActions: some View {
            Button { showingMap.toggle() } label: {
                Label(showingMap ? "列表" : "地图", systemImage: showingMap ? "list.bullet" : "map")
            }
            Button(action: importFile) { Label("导入资料文件", systemImage: "square.and.arrow.down") }
    }

    private func catalogVenues(_ records: [Record]) -> [CatalogVenue] {
        let located = records.compactMap { record -> (record: Record, coordinate: VenueCoordinate)? in
            guard let coordinate = record.browseEntry?.coordinate else { return nil }
            return (record, coordinate)
        }
        let grouped = Dictionary(grouping: located) { item in
            "\(item.record.fields.venue)/\(String(format: "%.4f", item.coordinate.latitude))/\(String(format: "%.4f", item.coordinate.longitude))"
        }.mapValues { $0.map(\.record) }
        return grouped.keys.sorted().compactMap { key in
            guard let records = grouped[key], let first = records.first, let coordinate = first.browseEntry?.coordinate else { return nil }
            return CatalogVenue(pin: JournalMapPin(id: key, name: first.fields.venue.nonEmpty ?? "场馆", latitude: coordinate.latitude,
                                                  longitude: coordinate.longitude, count: records.count), records: records)
        }
    }

    private func timeline(_ records: [Record]) -> [(title: String, events: [Record])] {
        let today = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let grouped = Dictionary(grouping: records) { record -> String in
            let date = record.browseEntry?.displayFields.date ?? ""
            if date.count == 10 && date >= today { return "即将到来" }
            return date.isEmpty ? "日期待补充" : String(date.prefix(4)) + " 年"
        }
        let years = grouped.keys.filter { $0.hasSuffix(" 年") }.sorted(by: >)
        return (["即将到来"] + years + ["日期待补充"]).compactMap { title in
            guard let records = grouped[title] else { return nil }
            return (title, records.sorted { lhs, rhs in
                let a = lhs.browseEntry?.displayFields.date ?? "", b = rhs.browseEntry?.displayFields.date ?? ""
                if a == b { return lhs.catalogMapID < rhs.catalogMapID }
                return title == "即将到来" ? a < b : a > b
            })
        }
    }

    private func clear() {
        favoritesOnly = false
        filters = CatalogBrowseFilters()
    }
}

private struct CatalogResultRow: View {
    let store: Store, record: Record, favorite: Bool
    var body: some View {
        if let entry = record.browseEntry {
            HStack(spacing: 4) {
                NavigationLink { CatalogDetail(store: store, record: record) } label: {
                    JournalEventRow(fields: entry.displayFields, decoration: .date,
                                    detail: entry.artists.joined(separator: "、").nonEmpty ?? entry.type)
                }
                Button { store.toggleFavorite(record) } label: {
                    Image(systemName: favorite ? "heart.fill" : "heart").frame(width: 44, height: 44)
                }.buttonStyle(.borderless).accessibilityLabel(favorite ? "取消收藏" : "收藏")
            }
        }
    }
}

private struct CatalogVenue: Identifiable {
    let pin: JournalMapPin
    let records: [Record]
    var id: String { pin.id }
}

private extension Record {
    var catalogMapID: String { "\(dataset)/\(id)" }
}

struct CatalogDetail: View {
    let store: Store, record: Record
    @State private var adoptedID: String?
    @State private var selectedEvent: Event?
    private var data: JSONObject { record.data }
    private var records: [Record] { store.catalogRecords[record.dataset] ?? [] }
    var body: some View {
        List {
            Section {
                JournalTicket(label: record.browseEntry?.artists.joined(separator: "、").nonEmpty ?? "演出",
                              fields: record.browseEntry?.displayFields ?? record.fields,
                              flags: store.journal.linkedEvent(dataset: record.dataset, recordID: record.id)?.flags,
                              version: record.version, time: data["time"] as? JSONObject, category: record.browseEntry?.type)
            }
            .journalCardRow()
            Section {
                if let address = record.fields.address.nonEmpty { Text(address).textSelection(.enabled) }
                if let location = data["location"] as? JSONObject, let value = location["mapUrl"] as? String,
                   let url = webURL(value), let host = url.host, host == "amap.com" || host.hasSuffix(".amap.com") {
                    Link("在高德查看场馆", destination: url)
                }
                if let cover = data["coverMediaId"] as? String, let coverRecord = records.first(where: { $0.id == cover }),
                   let catalog = store.journal.catalogs.first(where: { $0.dataset == record.dataset }),
                   let files = coverRecord.data["files"] as? [JSONObject],
                   let file = files.first(where: { $0["role"] as? String == "display" }) ?? files.first,
                   let hash = file["sha256"] as? String, let mime = file["mimeType"] as? String,
                   let image = UIImage(contentsOfFile: store.publicImage(catalog: catalog, digest: hash, mime: mime).path) {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("资料图片")
                    if let rights = coverRecord.data["rights"] as? JSONObject, let credit = rights["attribution"] as? String { Text(credit).font(.footnote) }
                }
            }
            Section {
                let favorite = store.journal.library.favorites.contains { $0.key == record.catalogMapID }
                Button { store.toggleFavorite(record) } label: {
                    Label(favorite ? "取消收藏" : "收藏这场演出", systemImage: favorite ? "heart.fill" : "heart")
                }
                if let linked = store.journal.linkedEvent(dataset: record.dataset, recordID: record.id) {
                    NavigationLink("查看我的回忆") { EventView(store: store, eventID: linked.id) }
                } else { Button("从这场演出建立回忆") { adoptedID = store.adopt(record) } }
                ForEach(store.journal.eventCandidates(for: record.fields).filter { $0.catalogReference == nil }) { event in
                    Button { selectedEvent = event } label: {
                        VStack(alignment: .leading) {
                            Text("可能对应的场次").font(.caption).foregroundStyle(.secondary)
                            EventRow(fields: event.fields)
                        }
                    }
                }
                Menu("关联已有场次") {
                    ForEach(store.journal.events) { event in Button(event.fields.title) { selectedEvent = event } }
                }.disabled(store.journal.events.isEmpty)
            }
            if let entries = data["setlist"] as? [JSONObject], !entries.isEmpty {
                Section("歌单") {
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                        let parts = entry["parts"] as? [JSONObject] ?? []
                        let titles = parts.compactMap { part -> String? in
                            if let title = (part["title"] as? String) ?? (part["titleText"] as? String) { return title }
                            if let id = part["songId"] as? String { return records.first(where: { $0.id == id })?.data["title"] as? String }
                            return nil
                        }.joined(separator: " / ").nonEmpty ?? "曲名待考"
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(String(format: "%02d", index + 1))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(JournalPalette.muted)
                            Text(titles)
                        }.accessibilityElement(children: .combine).journalRow()
                    }
                }
            }
            if let links = data["links"] as? [JSONObject], !links.isEmpty {
                Section("来源链接") {
                    ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                        if let raw = link["url"] as? String, let url = webURL(raw) { Link(link["label"] as? String ?? "打开来源", destination: url) }
                    }
                }
            }
        }
        .journalList()
        .navigationTitle(record.fields.title).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $adoptedID) { EventView(store: store, eventID: $0) }
        .sheet(item: $selectedEvent) { event in LinkPreview(store: store, event: event, record: record) }
    }
}

struct LinkCatalogView: View {
    let store: Store, event: Event
    @State private var search = ""
    @State private var selected: Record?
    var body: some View {
        List {
            ForEach(store.journal.catalogs) { catalog in
                Section(catalog.dataset) {
                    ForEach((store.catalogRecords[catalog.dataset] ?? []).filter { $0.kind == "event" && JournalSearch(search).matches($0.fields.title) }) { record in
                        Button { selected = record } label: {
                            VStack(alignment: .leading) {
                                if event.fields.suggestsSameEvent(as: record.fields) {
                                    Text("同名、同日、同城").font(.caption).foregroundStyle(.secondary)
                                }
                                EventRow(fields: record.fields)
                            }
                        }
                    }
                }
            }
            if store.journal.catalogs.isEmpty { ContentUnavailableView("请先导入演出档案", systemImage: "archivebox") }
        }
        .navigationTitle("关联演出档案")
        .searchable(text: $search, prompt: "搜索档案")
        .sheet(item: $selected) { LinkPreview(store: store, event: event, record: $0) }
    }
}

private struct LinkPreview: View {
    let store: Store, event: Event, record: Record
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let fields = record.fields
        let occupied = store.journal.linkedEvent(dataset: record.dataset, recordID: record.id, excluding: event.id)
        let comparisons = [("名称",event.fields.title,fields.title),("日期",event.fields.date,fields.date),
             ("城市",event.fields.city,fields.city),("场馆",event.fields.venue,fields.venue),
             ("地址",event.fields.address,fields.address),("链接",event.fields.url,fields.url)]
        NavigationStack {
            List {
                ForEach(comparisons, id: \.0) { label, current, archived in
                    Section(label) {
                        LabeledContent("我的记录", value: current.nonEmpty ?? "空")
                        LabeledContent("演出档案", value: archived.nonEmpty ?? "空")
                    }
                }
                if let occupied { Text("这场档案已关联「\(occupied.fields.title)」。").foregroundStyle(.secondary) }
                else { Text("关联后保留你的字段和个人回忆。") }
                if let error = store.error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("确认关联").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关联") { if store.link(eventID: event.id, to: record) { dismiss() } }
                        .disabled(occupied != nil)
                }
            }
        }
    }
}

extension String { var nonEmpty: Self? { isEmpty ? nil : self } }
