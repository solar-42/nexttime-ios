import SwiftUI
import PhotosUI
import NextTimeReleaseCore

struct EventView: View {
    let store: Store
    let eventID: String
    @State private var editing = false
    @State private var editingNote = false
    @State private var addingFragment = false
    @State private var deleting = false
    @State private var shareScope: ShareScope?
    @State private var editingFragment: Fragment?
    @State private var choices: [PhotosPickerItem] = []
    @State private var viewer: ViewingAsset?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let event = store.journal.loadEvent(eventID) { detail(event) }
            else { ContentUnavailableView("这场回忆已移除", systemImage: "ticket") }
        }
    }

    private func detail(_ event: Event) -> some View {
        List {
            Section {
                JournalTicket.memory(event)
            }
            .journalCardRow()
            Section {
                if !event.fields.address.isEmpty { Text(event.fields.address).textSelection(.enabled) }
                if let url = webURL(event.fields.url) { Link("打开演出链接", destination: url) }
                let imported = event.receivedEvent.flatMap { try? NextTimeArchive.object($0) }
                let importedFields = imported?["fields"] as? JSONObject
                ForEach(Array((importedFields?["links"] as? [JSONObject] ?? []).enumerated()), id: \.offset) { _, link in
                    if let raw = link["url"] as? String, raw != event.fields.url, let url = webURL(raw) {
                        Link(link["title"] as? String ?? "打开来源", destination: url)
                    }
                }
                if let map = mapURL(event) { Link("在高德查看场馆", destination: map) }
                if let reference = event.catalogReference {
                    if let current = store.catalogRecords[reference.dataset]?.first(where: { $0.id == reference.recordID && $0.kind == "event" }) {
                        NavigationLink { CatalogDetail(store: store, record: current) } label: {
                            Label("查看关联演出档案", systemImage: "archivebox")
                        }
                    } else {
                        Label(store.catalogRecords[reference.dataset] == nil ? "档案的历史快照" : "目录已移除 · 已保留本机快照", systemImage: "archivebox").font(.footnote)
                    }
                }
            }
            let importedMedia = event.importedEventMedia
            if !importedMedia.isEmpty {
                Section("资料图片") {
                    ForEach(Array(importedMedia.enumerated()), id: \.offset) { _, asset in
                        if let url = store.eventMediaURL(event, asset: asset) {
                            let name = asset["name"] as? String ?? "资料图片"
                            Button { viewer = ViewingAsset(name: name, url: url, video: (asset["mimeType"] as? String)?.hasPrefix("video/") == true) } label: {
                                Label(name, systemImage: "photo")
                            }
                            ForEach(Array((asset["attribution"] as? [JSONObject] ?? []).enumerated()), id: \.offset) { _, credit in
                                if let description = credit["description"] as? String, !description.isEmpty {
                                    Text(description).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section("观演标记") {
                Toggle("想去", isOn: attendance(\.wish, for: event))
                Toggle("线下看过", isOn: attendance(\.offline, for: event))
                Toggle("线上看过", isOn: attendance(\.online, for: event))
                Toggle("已整理", isOn: attendance(\.organized, for: event))
            }
            Section("个人备忘") {
                Button { editingNote = true } label: {
                    HStack(alignment: .top) {
                        Text(event.note.isEmpty ? "添加备忘" : event.note)
                            .foregroundStyle(event.note.isEmpty ? JournalPalette.muted : JournalPalette.ink)
                            .lineLimit(6).lineSpacing(6).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "pencil").accessibilityHidden(true)
                    }
                    .padding(12).background(NotePaper()).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("轻点查看和编辑完整备忘")
            }
            .journalCardRow()
            Section("片段时间线") {
                ForEach(event.fragments) { fragment in
                    NavigationLink {
                        FragmentView(store: store, eventID: eventID, fragmentID: fragment.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fragment.title.isEmpty ? fragment.stage.title : fragment.title)
                            let metadata = [fragment.title.isEmpty ? "" : fragment.stage.title, fragment.occurrence, fragment.place]
                                .filter { !$0.isEmpty }.joined(separator: " · ")
                            if !metadata.isEmpty { Text(metadata).font(.caption).foregroundStyle(.secondary) }
                            if !fragment.text.isEmpty {
                                Text(fragment.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                            }
                            if !fragment.media.isEmpty {
                                Label("\(fragment.media.count) 项素材", systemImage: "photo.on.rectangle")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) { remove(fragment) }
                    }
                }
                .onMove { from, to in store.update(eventID) { $0.fragments.move(fromOffsets: from, toOffset: to) } }
                Button { addingFragment = true } label: { Label("新建片段", systemImage: "plus") }
            }
            Section("待整理素材") {
                MediaRows(store: store, eventID: eventID, fragmentID: nil, viewer: $viewer)
                PhotosPicker(selection: $choices, maxSelectionCount: 30, matching: .any(of: [.images, .videos])) {
                    Label("从相册添加照片或视频", systemImage: "photo.on.rectangle")
                }
                ForEach(store.journal.jobs.filter { $0.eventID == eventID }) { job in
                    if let error = job.error {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(job.name)
                            Text(error).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("重试") { store.retry(job) }.buttonStyle(.bordered)
                                Button("移除任务", role: .destructive) { store.discard(job) }.buttonStyle(.bordered)
                            }
                        }
                    } else { Label(job.name, systemImage: "hourglass") }
                }
            }
            Section {
                NavigationLink("收到的回忆") { ReceivedList(store: store, localEventID: eventID) }
            }
        }
        .journalList()
        .navigationTitle(event.fields.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    ForEach(ShareScope.allCases) { scope in
                        Button("分享\(scope.title)") { shareScope = scope }
                            .disabled(scope == .fragments && event.fragments.isEmpty)
                    }
                } label: { Label("分享", systemImage: "square.and.arrow.up") }
                Menu {
                    Button("编辑演出") { editing = true }
                    NavigationLink("关联演出档案") { LinkCatalogView(store: store, event: event) }
                    EditButton()
                    Button("删除这场回忆", role: .destructive) { deleting = true }
                } label: { Label("更多", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $editing) {
            FieldEditor(history: store.journal.events, title: event.catalogReference == nil ? "编辑演出" : "编辑私人字段", initial: event.fields) { fields in
                store.update(eventID) { $0.fields = fields; $0.revision = newID() }
                return store.error == nil
            }
        }
        .sheet(isPresented: $editingNote) {
            NoteEditor(note: event.note) { note in store.update(eventID) { $0.note = note }; return store.error == nil }
        }
        .sheet(isPresented: $addingFragment) {
            FragmentEditor(initial: Fragment()) { fragment in
                store.update(eventID) { $0.fragments.append(fragment); $0.flags.organized = false }
                return store.error == nil
            }
        }
        .sheet(item: $shareScope) { SharePreview(store: store, event: event, scope: $0) }
        .fullScreenCover(item: $viewer) { AssetViewer(asset: $0) }
        .onChange(of: choices) { _, picks in
            guard !picks.isEmpty else { return }
            choices = []
            Task { await store.addChosen(picks, to: eventID) }
        }
        .confirmationDialog("移到最近删除？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除回忆", role: .destructive) { if store.change({ $0.remove(event) }) { dismiss() } }
        } message: { Text("30 天内可以恢复。") }
    }

    private func attendance(_ path: WritableKeyPath<Attendance, Bool>, for event: Event) -> Binding<Bool> {
        Binding(get: { store.journal.loadEvent(eventID)?.flags[keyPath: path] ?? event.flags[keyPath: path] },
                set: { value in store.update(eventID) { $0.flags[keyPath: path] = value } })
    }

    private func remove(_ fragment: Fragment) {
        store.change { state in
            guard var event = state.loadEvent(eventID) else { return }
            event.fragments.removeAll { $0.id == fragment.id }
            event.memoryRevision = newID()
            state.deleted.append(Deleted(parentID: eventID, fragment: fragment))
            state.put(event)
        }
    }
}

struct FragmentView: View {
    let store: Store, eventID: String, fragmentID: String
    @State private var editing: Fragment?
    @State private var viewer: ViewingAsset?
    var body: some View {
        List {
            if let fragment = store.journal.loadEvent(eventID)?.fragments.first(where: { $0.id == fragmentID }) {
                Section {
                    Text(fragment.stage.title).font(.caption).foregroundStyle(.secondary)
                    if !fragment.occurrence.isEmpty { Text(fragment.occurrence) }
                    if !fragment.place.isEmpty { Text(fragment.place) }
                    if let link = VideoLink.parse(fragment.text), link.url == fragment.text, let url = webURL(link.url) {
                        if !fragment.title.isEmpty { Text(fragment.title).textSelection(.enabled) }
                        Link("在 B 站打开视频", destination: url)
                    } else if !fragment.text.isEmpty { Text(fragment.text).textSelection(.enabled) }
                    Button("编辑片段") { editing = fragment }
                }
                Section("素材") {
                    MediaRows(store: store, eventID: eventID, fragmentID: fragmentID, viewer: $viewer)
                }
            }
        }
        .navigationTitle(store.journal.loadEvent(eventID)?.fragments.first(where: { $0.id == fragmentID }).map { $0.title.isEmpty ? $0.stage.title : $0.title } ?? "片段")
        .toolbar { EditButton() }
        .sheet(item: $editing) { fragment in
            FragmentEditor(initial: fragment) { edited in
                store.update(eventID) { event in
                    if let index = event.fragments.firstIndex(where: { $0.id == edited.id }) { event.fragments[index] = edited }
                    event.flags.organized = false
                }
                return store.error == nil
            }
        }
        .fullScreenCover(item: $viewer) { AssetViewer(asset: $0) }
    }
}

private struct NotePaper: View {
    @Environment(\.journalPalette) private var palette
    @ScaledMetric private var spacing: CGFloat = 27
    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for y in stride(from: spacing + 7, to: size.height, by: spacing) {
                lines.move(to: CGPoint(x: 12, y: y))
                lines.addLine(to: CGPoint(x: size.width - 12, y: y))
            }
            context.stroke(lines, with: .color(palette.accent.opacity(0.15)), lineWidth: 0.7)
        }
        .background(palette.surface, in: .rect(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}

private struct NoteEditor: View {
    @State var note: String
    let save: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            TextEditor(text: $note).lineSpacing(6).scrollContentBackground(.hidden)
                .padding(8).background(NotePaper()).padding().accessibilityLabel("个人备忘")
                .overlay(alignment: .bottom) {
                    if note.unicodeScalars.count > 100_000 {
                        Text("备忘最多 10 万个字符，请精简后保存。").font(.footnote).foregroundStyle(.red).padding().background(.bar)
                    }
                }
                .navigationTitle("个人备忘").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { if save(note) { dismiss() } }.disabled(note.unicodeScalars.count > 100_000)
                    }
                }
        }
    }
}

private struct FragmentEditor: View {
    @State var initial: Fragment
    let save: (Fragment) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var when = Date()
    var body: some View {
        NavigationStack {
            Form {
                Picker("类型", selection: $initial.stage) { ForEach(Stage.allCases) { Text($0.title).tag($0) } }
                TextField("标题（选填）", text: $initial.title)
                TextField("地点（选填）", text: $initial.place)
                Picker("时间精度", selection: $initial.precision) {
                    Text("留空").tag("unknown"); Text("仅日期").tag("date"); Text("日期和时间").tag("instant")
                }
                if initial.precision != "unknown" {
                    DatePicker("经历时间", selection: $when, displayedComponents: initial.precision == "date" ? .date : [.date, .hourAndMinute])
                }
                TextField("写下这段经历", text: $initial.text, axis: .vertical).lineLimit(4...12)
            }
            .navigationTitle("编辑片段").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        initial.occurrence = initial.precision == "unknown" ? "" : initial.precision == "instant" ? timestamp(when) : Self.day.string(from: when)
                        initial.updated = timestamp(); initial.revision = newID()
                        if save(initial) { dismiss() }
                    }
                    .disabled(initial.title.unicodeScalars.count > 300 || initial.place.unicodeScalars.count > 1_000 || initial.text.unicodeScalars.count > 100_000)
                }
            }
        }
        .onAppear { when = (initial.precision == "date" ? Self.day.date(from: initial.occurrence) : ISO8601DateFormatter().date(from: initial.occurrence)) ?? .now }
    }
    private static var day: DateFormatter {
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"; return df
    }
}

func mapURL(_ event: Event) -> URL? {
    let source = event.catalogReference?.record["data"] as? JSONObject ??
        event.receivedEvent.flatMap { try? NextTimeArchive.object($0)["fields"] as? JSONObject }
    guard let source, let location = source["location"] as? JSONObject, let value = location["mapUrl"] as? String,
          let url = webURL(value), let host = url.host?.lowercased(), host == "amap.com" || host.hasSuffix(".amap.com") else { return nil }
    let original = Fields(publicData: source)
    guard original.venue == event.fields.venue, original.city == event.fields.city, original.address == event.fields.address else { return nil }
    return url
}
