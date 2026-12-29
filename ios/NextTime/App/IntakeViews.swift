import NextTimeReleaseCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IntakeView: View {
    let store: Store
    let adding: Bool
    @State private var creating = false
    @State private var created: String?
    @State private var ignored: Intake?
    @State private var pickingFiles = false
    @State private var choices: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var possibleLink = false
    @Environment(\.scenePhase) private var phase

    private struct Batch: Hashable { let id: String, day: String }
    private var groups: [[Intake]] {
        Dictionary(grouping: store.journal.library.inbox) { Batch(id: $0.batch, day: $0.date) }
            .values.sorted { ($0.first?.receivedAt ?? .distantPast) > ($1.first?.receivedAt ?? .distantPast) }
    }

    var body: some View {
        List {
            if adding || possibleLink { pasteSection }
            if adding { sources }
            if let message = store.intakeStatus {
                Section { Text(message).font(.subheadline).accessibilityIdentifier("intake-result") }
            }
            LastAttachment(store: store)
            if importing || store.busyMedia { ProgressView("正在处理素材…") }
            ForEach(store.journal.jobs.filter { $0.intake != nil && $0.error != nil }) { job in
                Section(job.name) {
                    Text(job.error ?? "").foregroundStyle(.secondary)
                    Button("重试") { store.retry(job) }
                    Button("移除任务", role: .destructive) { store.discard(job) }
                }
            }
            if groups.isEmpty && !adding {
                ContentUnavailableView("没有待整理的素材", systemImage: "tray", description: Text("从回忆页点 +，添加照片、视频或 B 站链接。"))
            }
            ForEach(groups, id: \.first?.id) { group in
                if let first = group.first { batchSection(group, first: first) }
            }
        }
        .journalList()
        .navigationTitle(adding ? "添加回忆" : "待整理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: phase) {
            guard phase == .active else { return }
            let detected: Bool = await withCheckedContinuation { continuation in
                // UIKit may complete detection on a background queue. Only resume here.
                UIPasteboard.general.detectPatterns(for: [\.probableWebURL]) { @Sendable result in
                    continuation.resume(returning: (try? result.get().isEmpty) == false)
                }
            }
            if !Task.isCancelled { possibleLink = detected }
        }
        .onChange(of: choices) { _, values in
            guard !values.isEmpty else { return }
            choices = []; importing = true
            Task { await store.addChosen(values); importing = false }
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task { await store.addFiles(urls); importing = false }
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .sheet(isPresented: $creating) {
            FieldEditor(history: store.journal.events, title: "新建演出", initial: Fields()) { fields in
                var event = Event(); event.fields = fields
                guard store.change({ $0.put(event) }) else { return false }
                created = event.id; return true
            }
        }
        .navigationDestination(item: $created) { EventView(store: store, eventID: $0) }
        .confirmationDialog("移到最近删除？", isPresented: Binding(get: { ignored != nil }, set: { if !$0 { ignored = nil } })) {
            Button("移到最近删除", role: .destructive) {
                guard let ignored else { return }
                store.change { state in state.dismissIntake(ignored.id) }
            }
        } message: { Text("保留 30 天，不影响相册或文件中的原件。") }
    }

    private func batchSection(_ group: [Intake], first: Intake) -> some View {
        Section {
            if group.count > 1, first.assetID != nil {
                NavigationLink("一起关联这 \(group.count) 项") { AssignmentView(store: store, items: group) }
            }
            ForEach(group) { item in
                NavigationLink { AssignmentView(store: store, items: [item]) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        if let id = item.assetID, let asset = store.asset(id) {
                            LocalMediaLabel(asset: asset, url: store.localURL(asset))
                        } else {
                            Label(item.title, systemImage: item.assetID == nil ? "link" : "photo")
                                .lineLimit(item.url == nil ? 2 : nil).fixedSize(horizontal: false, vertical: true)
                        }
                        if let url = item.url { Text(url).lineLimit(1).font(.caption).foregroundStyle(.secondary) }
                        if let matches = store.matches?.candidates(item), !matches.isEmpty {
                            Text(matches.count == 1 ? "建议：\(matches[0].fields.title)" : "有 \(matches.count) 场候选演出，请选择")
                                .font(.footnote).foregroundStyle(.tint)
                        }
                    }
                }
                .swipeActions {
                    Button("忽略", role: .destructive) { ignored = item }
                }
            }
        } header: { Text(groupTitle(first)) }
    }

    private func groupTitle(_ item: Intake) -> String {
        var labels = [String]()
        if let source = item.source { labels.append(source) }
        if !item.date.isEmpty { labels.append("拍摄于 \(item.date)") }
        if let received = item.receivedAt { labels.append("添加于 " + received.formatted(date: .abbreviated, time: .shortened)) }
        return labels.joined(separator: " · ")
    }

    private var pasteSection: some View {
        Section {
            HStack {
                Label(possibleLink ? "检测到链接" : "B 站视频链接", systemImage: "link")
                Spacer()
                PasteButton(supportedContentTypes: [.plainText, .url]) { providers in
                    guard providers.count == 1, let provider = providers.first else {
                        store.intakeStatus = "请一次只粘贴一条 B 站视频链接。"; return
                    }
                    let generation = store.resetGeneration
                    Task { @MainActor in
                        let text = await Intake.pasteText(from: provider)
                        guard store.resetGeneration == generation else { return }
                        store.paste(text ?? "")
                    }
                }.disabled(store.matches == nil)
            }
        } footer: {
            Text("只在你点按粘贴时读取。能唯一匹配的完整链接会加入回忆；短链留在待整理，不会下载视频。")
        }
    }

    @ViewBuilder private var sources: some View {
        Section {
            NavigationLink { ShowPicker(store: store) } label: { Label("从演出档案选择", systemImage: "ticket") }
            Button { creating = true } label: { Label("手动新建演出", systemImage: "square.and.pencil") }
        }
        Section {
            PhotosPicker(selection: $choices, maxSelectionCount: 50, selectionBehavior: .ordered,
                         matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                Label("从相册选择", systemImage: "photo.on.rectangle")
            }
            Button { pickingFiles = true } label: { Label("从文件选择照片或视频", systemImage: "folder") }
        } footer: { Text("按拍摄日期分组，确认演出后才会关联。不会自动标记到场。") }
        .disabled(importing || store.busyMedia)
    }
}

struct LastAttachment: View {
    let store: Store
    var body: some View {
        if let id = store.journal.lastLinkedID, let event = store.journal.loadEvent(id) {
            Section("最近关联") {
                NavigationLink(event.fields.title) { EventView(store: store, eventID: id) }
                Text("关联不会自动标记看过。编辑本批关联的回忆后，将无法撤销本批关联。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("撤销本批关联") {
                    if store.change({ try $0.undoAttachments() }) { store.intakeStatus = "已撤销，素材已回到待整理。" }
                }
            }
        }
    }
}

private struct AssignmentView: View {
    let store: Store
    let items: [Intake]
    @State private var search = ""
    @State private var creating = false
    @State private var viewer: ViewingAsset?
    @State private var attachedNew = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let query = JournalSearch(search)
        let suggestions = items.first.flatMap { store.matches?.candidates($0) } ?? []
        let personal = store.journal.events.filter { query.matches($0.fields.title + eventSubtitle($0.fields)) }
        List {
            Section {
                ForEach(items) { item in
                    if let id = item.assetID, let asset = store.asset(id) {
                        Button {
                            viewer = ViewingAsset(name: asset.name, url: store.localURL(asset), video: asset.isVideo)
                        } label: { LocalMediaLabel(asset: asset, url: store.localURL(asset)) }
                    } else if let text = item.url, let url = webURL(text) {
                        Link(item.title, destination: url).fixedSize(horizontal: false, vertical: true)
                        Text(text).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } footer: { Text("选择一场演出，添加到已有回忆或创建新回忆。不会更改观演标记。") }
            if query.isEmpty && !suggestions.isEmpty {
                Section(suggestions.count == 1 ? "建议关联" : "可能的演出，请核对场次") {
                    ForEach(suggestions, id: \.key) { ref in
                        Button { attach(ref) } label: { JournalEventRow(fields: ref.fields, decoration: .date, detail: ref.dataset) }
                    }
                }
            }
            Section { Button("新建一场演出并关联") { creating = true } }
            if !personal.isEmpty {
                Section("我的回忆") {
                    ForEach(personal) { event in
                        Button { if save({ $0.attach(items, event: event) }) { finish() } } label: { EventRow(fields: event.fields) }
                    }
                }
            }
            Section("演出档案") {
                ShowRows(store: store, query: query) { record in
                    guard let data = try? JSONSerialization.data(withJSONObject: record.raw, options: .sortedKeys) else {
                        store.error = "无法读取演出档案，请重新选择。"; return
                    }
                    attach(CatalogReference(dataset: record.dataset, recordID: record.id, revision: record.revision, snapshot: data, releaseVersion: record.version))
                }
            }
        }
        .navigationTitle("选择演出").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索演出、城市或日期")
        .sheet(item: $viewer) { AssetViewer(asset: $0) }
        .sheet(isPresented: $creating, onDismiss: { if attachedNew { finish() } }) {
            FieldEditor(history: store.journal.events, title: "新建演出", initial: initial) { fields in
                var event = Event(); event.fields = fields
                attachedNew = save { $0.attach(items, event: event, creating: true) }
                return attachedNew
            }
        }
    }

    private var initial: Fields {
        var fields = Fields(); fields.date = items.first?.date ?? ""; return fields
    }
    private func attach(_ ref: CatalogReference) {
        if save({ $0.attach(items, to: ref) }) { finish() }
    }
    private func save(_ action: (inout Journal) -> Bool) -> Bool {
        store.change { draft in
            guard action(&draft) else { throw ArchiveError.invalid("素材或演出已变化，请返回待整理重新选择。") }
        }
    }
    private func finish() {
        store.intakeStatus = "已关联到「\(store.journal.undoTitle ?? "演出")」"
        dismiss()
    }
}

private struct ShowPicker: View {
    let store: Store
    @State private var search = ""
    @State private var selected: String?
    var body: some View {
        List {
            ShowRows(store: store, query: JournalSearch(search)) { record in
                selected = store.adopt(record)
            }
        }
        .journalList()
        .navigationTitle("从演出档案选择").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索歌手、演出、城市或日期")
        .navigationDestination(item: $selected) { EventView(store: store, eventID: $0) }
    }
}

private struct ShowRows: View {
    let store: Store, query: JournalSearch
    let select: (Record) -> Void
    var body: some View {
        let records = store.catalogRecords.values.flatMap { $0 }.filter { record in
            guard let entry = record.browseEntry else { return false }
            return entry.matches(query: query, year: "", place: "", type: "")
        }.sorted { ($0.browseEntry?.displayFields.date ?? "") > ($1.browseEntry?.displayFields.date ?? "") }
        if records.isEmpty {
            Text(query.isEmpty ? "暂无演出档案，可在设置中导入。" : "没有符合条件的演出。")
                .foregroundStyle(.secondary)
        }
        ForEach(records, id: \.key) { record in
            Button { select(record) } label: {
                JournalEventRow(fields: record.browseEntry?.displayFields ?? record.fields, decoration: .date, detail: record.dataset)
            }
        }
    }
}
