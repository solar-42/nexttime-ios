import NextTimeReleaseCore
import SwiftUI

struct CatalogView: View {
    let store: Store, importFile: () -> Void
    @State private var filters = CatalogBrowseFilters()
    @State private var showingMap = false
    @State private var selectedVenue: CatalogVenue?

    private var sections: [Catalog] { store.journal.catalogs.sorted { $0.dataset < $1.dataset } }

    var body: some View {
        let catalogs = sections
        let entries = catalogs.flatMap { (store.catalogRecords[$0.dataset] ?? []).compactMap(\.browseEntry) }
        let query = JournalSearch(filters.search)
        let options = filters.options(in: entries)
        let results = catalogs.compactMap { catalog -> (catalog: Catalog, events: [Record])? in
            let events = (store.catalogRecords[catalog.dataset] ?? []).filter {
                $0.browseEntry?.matches(query: query, year: filters.year, place: filters.place, type: filters.type) ?? false
            }.sorted { ($0.fields.date, $0.fields.title, $0.id) > ($1.fields.date, $1.fields.title, $1.id) }
            return events.isEmpty ? nil : (catalog, events)
        }
        let venues = catalogVenues(results.flatMap(\.events))
        return GeometryReader { geometry in
            List {
                if let image = store.banners[.catalog] {
                    JournalBannerHeader(title: "演出", subtitle: "祝大家都能见到想见的人", image: image, actions: headerActions)
                        .journalCardRow()
                }

                JournalBrowseHeading(
                    searchPrompt: "搜索演出、地点或歌曲",
                    search: $filters.search
                ) {
                    if !entries.isEmpty {
                        JournalFilterRow {
                            JournalFilterPicker(title: "年份", options: options.years, selection: $filters.year)
                            JournalFilterPicker(title: "地区", options: options.places, selection: $filters.place)
                            JournalFilterPicker(title: "类型", options: options.types, selection: $filters.type)
                        }
                        BrowseSummary(count: results.reduce(0) { $0 + $1.events.count }, hasFilters: filters.isActive, clear: clear)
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
                    if results.isEmpty {
                        Section {
                            JournalEmptyCard(title: "没有符合条件的演出", message: "试试其他关键词或筛选条件。", icon: "magnifyingglass") {
                                Button("清除筛选", action: clear).buttonStyle(JournalActionStyle())
                            }
                        }.journalCardRow()
                    }
                    ForEach(results, id: \.catalog.id) { catalog, events in
                        Section("用户导入 · \(catalog.dataset)") {
                            ForEach(events) { event in
                                if let entry = event.browseEntry {
                                    NavigationLink { CatalogDetail(store: store, record: event) } label: {
                                        JournalEventRow(fields: entry.displayFields, decoration: .date, detail: entry.type)
                                    }.journalRow()
                                }
                            }
                        }
                    }
                }
            }
            .journalBrowseList()
        }
        .journalTabTitle("演出", subtitle: "祝大家都能见到想见的人", banner: store.banners[.catalog]) { headerActions }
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

    private func clear() {
        filters = CatalogBrowseFilters()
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
                JournalDetailHeading(label: "演出", title: record.fields.title, metadata: [eventSubtitle(record.browseEntry?.displayFields ?? record.fields), record.browseEntry?.type ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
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
                Button("从这场演出建立回忆") { adoptedID = store.adopt(record) }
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
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        let parts = entry["parts"] as? [JSONObject] ?? []
                        Text(parts.compactMap { part in
                            if let title = (part["title"] as? String) ?? (part["titleText"] as? String) { return title }
                            if let id = part["songId"] as? String { return records.first(where: { $0.id == id })?.data["title"] as? String }
                            return nil
                        }.joined(separator: " / ").nonEmpty ?? "曲名待考")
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
