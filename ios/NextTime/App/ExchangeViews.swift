import AVFoundation
import NextTimeReleaseCore
import SwiftUI
import UIKit

struct ImportPreview: View {
    let store: Store, archive: VerifiedArchive
    @State private var usePublic = true
    @State private var usePrivate = true
    @State private var replacePublic = false
    @State private var replacePrivate = false
    @State private var mode = LibraryImportMode.receive
    @State private var replacements = Set<String>()
    @State private var confirming = false
    @State private var importing = false
    @State private var result: LibraryImportResult?
    @State private var importError: String?
    private var isLibrary: Bool { privatePart?["scope"] as? String == "library_export" }
    @Environment(\.dismiss) private var dismiss
    private let contents: JSONObject

    init(store: Store, archive: VerifiedArchive) {
        self.store = store; self.archive = archive
        contents = archive.manifest["content"] as? JSONObject ?? [:]
    }

    private var publicPart: JSONObject? { contents["public"] as? JSONObject }
    private var privatePart: JSONObject? { contents["private"] as? JSONObject }
    var body: some View {
        NavigationStack {
            Form {
                if let part = publicPart, let dataset = part["datasetId"] as? String {
                    Section("公共资料") {
                        Toggle("采用公共资料", isOn: $usePublic)
                        let records = part["records"] as? [JSONObject] ?? []
                        LabeledContent("数据集", value: dataset)
                        LabeledContent("记录数量", value: "\(records.count)")
                        if dataset == "fddm", let official = store.journal.officialCatalog {
                            Text(official.digest == part["recordSetSha256"] as? String ? "此快照与官方资料相同。" : "将作为手动档案保存，不覆盖官方演出资料。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let prior = store.journal.catalogs.first(where: { $0.dataset == store.journal.importKey(for: dataset) }),
                           store.journal.officialCatalog?.digest != part["recordSetSha256"] as? String || dataset != "fddm" {
                            if prior.digest == part["recordSetSha256"] as? String { Text("此快照已存在").foregroundStyle(.secondary) }
                            else {
                                CatalogDelta(before: prior.records, after: records)
                                Toggle("以此快照更新档案", isOn: $replacePublic).disabled(!usePublic)
                            }
                        }
                    }
                }
                if let part = privatePart, let data = part["content"] as? JSONObject {
                    Section("私人分区") {
                        let scope = ShareScope(rawValue: part["scope"] as? String ?? "")
                        if isLibrary {
                            libraryPreview(part, data: data)
                        } else if let scope {
                            Toggle("采用\(scope.title)", isOn: $usePrivate)
                            let event = (data["events"] as? [JSONObject])?.first
                            let fields = Fields(publicData: event?["fields"] as? JSONObject ?? [:])
                            EventRow(fields: fields)
                            if let event, store.journal.match(event) == nil {
                                let candidates = store.journal.eventCandidates(for: fields)
                                if !candidates.isEmpty {
                                    Text("本机有 \(candidates.count) 个同名、同日、同城的场次。导入后可手动关联。").font(.footnote)
                                }
                            }
                            let memories = data["memories"] as? [JSONObject] ?? []
                            let differences = memories.filter { memory in
                                store.journal.received.contains {
                                    $0.authorID == memory["authorId"] as? String && $0.memoryID == memory["id"] as? String &&
                                    $0.extent == memory["extent"] as? String && $0.revision != memory["revisionId"] as? String
                                }
                            }.count
                            if differences > 0 {
                                Text("本机已有 \(differences) 条不同修订的回忆。")
                                Toggle("采用文件中的修订", isOn: $replacePrivate).disabled(!usePrivate)
                            }
                            LabeledContent("回忆数量", value: "\(memories.count)")
                            LabeledContent("素材数量", value: "\((data["assets"] as? [JSONObject])?.count ?? 0)")
                            if let authors = data["authors"] as? [JSONObject] {
                                ForEach(Array(authors.enumerated()), id: \.offset) { _, author in
                                    Text(author["displayName"] as? String ?? "")
                                }
                            }
                        } else { Label("此私人分区超出首版接收范围", systemImage: "exclamationmark.circle") }
                    }
                }
                if let error = importError ?? store.error { Section { Text(error).foregroundStyle(.red) } }
                if importing { ProgressView("正在导入回忆…") }
            }
            .disabled(importing)
            .navigationTitle("导入预览").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(importing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认导入") {
                        if isLibrary && usePrivate {
                            if mode == .restore { confirming = true } else { importLibrary() }
                        } else if store.confirmImport(archive, usePublic: usePublic, usePrivate: privateSupported && usePrivate, replacePublic: replacePublic, replacePrivate: replacePrivate) { dismiss() }
                    }
                    .disabled(importing || !(publicPart != nil && usePublic || privateSupported && usePrivate))
                }
            }
        }
        .interactiveDismissDisabled(importing)
        .alert("确认这是你的备份？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("这是我的备份，恢复") { importLibrary() }
        } message: {
            Text("文件中的身份标识不能证明作者。仅在你确认这是自己导出的文件时恢复。已有和最近删除的回忆会保留，不会被替换。")
        }
        .alert("导入完成", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好") { dismiss() }
        } message: {
            if let result { Text("恢复本人回忆 \(result.restored) 条，新增收到的回忆 \(result.received) 条，更新 \(result.replaced) 条。跳过已有、最近删除或冲突的回忆 \(result.skipped) 条。") }
        }
    }

    private var privateSupported: Bool { isLibrary || ShareScope(rawValue: privatePart?["scope"] as? String ?? "") != nil }

    @ViewBuilder private func libraryPreview(_ part: JSONObject, data: JSONObject) -> some View {
        let exporter = part["exporterId"] as? String
        let authors = data["authors"] as? [JSONObject] ?? []
        let name = authors.first { $0["id"] as? String == exporter }?["displayName"] as? String
        let memories = data["memories"] as? [JSONObject] ?? []
        let own = memories.filter { $0["authorId"] as? String == exporter && $0["extent"] as? String == "full" }.count
        Toggle("导入回忆包", isOn: $usePrivate)
        LabeledContent("回忆数量", value: "\(memories.count) 条")
        LabeledContent("素材数量", value: "\((data["assets"] as? [JSONObject])?.count ?? 0) 项")
        if let exporter {
            LabeledContent("文件标注的导出者", value: "\(name ?? "未署名") · \(exporter.prefix(8))")
            if exporter == store.journal.authorID { Text("标识与本机一致，仍需你确认文件来源。").font(.footnote) }
        }
        if own > 0 && exporter != nil {
            Picker("导入方式", selection: $mode) {
                Text("作为收到的回忆").tag(LibraryImportMode.receive)
                Text("恢复我的备份").tag(LibraryImportMode.restore)
            }.disabled(!usePrivate)
        }
        if mode == .restore {
            Text(store.journal.canRestoreAuthor ? "本机尚无回忆，将沿用文件中的作者标识。昵称和头像仍使用本机设置。" : "将使用本机的作者标识，不更改你的身份设置。")
            Text("可恢复导出者的 \(own) 条完整回忆。其他作者的内容仍放在「收到的回忆」。如果之前已收到完全相同且未关联的副本，它将转为本人回忆。已有本人回忆和最近删除的回忆将跳过。")
        } else {
            Text("内容会放在「收到的回忆」，不会改动你的回忆。重复项将跳过，版本不同时默认保留本机版本。")
            let conflicts = store.journal.libraryConflicts(part)
            if !conflicts.isEmpty {
                DisclosureGroup("选择要更新的回忆（\(conflicts.count) 条）") {
                    Text("仅勾选要用文件版本替换的回忆。文件版本不一定较新，替换后仍保留本机关联。")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(conflicts) { conflict in
                        Toggle(isOn: Binding(get: { replacements.contains(conflict.id) }, set: { selected in
                            if selected { replacements.insert(conflict.id) } else { replacements.remove(conflict.id) }
                        })) {
                            Text(conflict.title)
                            Text("作者 \(conflict.author.prefix(8)) · 文件版本 \(conflict.incomingRevision.prefix(8))")
                        }
                    }
                }.disabled(!usePrivate)
            }
        }
    }

    private func importLibrary() {
        guard !importing else { return }
        importing = true; importError = nil
        Task {
            defer { importing = false }
            do { result = try await store.confirmLibrary(archive, mode: mode, replacing: replacements, usePublic: usePublic, replacePublic: replacePublic) }
            catch { importError = error.localizedDescription }
        }
    }
}

private struct CatalogDelta: View {
    let before: [JSONObject], after: [JSONObject]
    var body: some View {
        let original = records(before), incoming = records(after)
        let originalIDs = Set(original.keys), incomingIDs = Set(incoming.keys)
        let changed = originalIDs.intersection(incomingIDs).filter { original[$0] != incoming[$0] }.count
        Text("快照差异 · 新增 \(incomingIDs.subtracting(originalIDs).count) · 变更 \(changed) · 移除 \(originalIDs.subtracting(incomingIDs).count)")
            .font(.subheadline)
    }
    private func records(_ input: [JSONObject]) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: input.compactMap { record -> (String, Data)? in
            guard let id = record["id"] as? String, let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return nil }
            return (id, data)
        })
    }
}

struct SharePreview: View {
    let store: Store, event: Event, scope: ShareScope
    @State private var selected: Set<String> = []
    @State private var preparing = false
    @State private var error: String?
    @State private var shared: SharedFiles?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("演出资料") {
                    EventRow(fields: event.fields)
                    if scope != .fragments, !event.importedEventMedia.isEmpty {
                        LabeledContent("资料图片", value: "\(event.importedEventMedia.count) 张")
                    }
                }
                if scope == .full {
                    Section("将分享") {
                        EventRow(fields: event.fields, flags: event.flags)
                        if !event.note.isEmpty { Text(event.note) }
                        LabeledContent("片段", value: "\(event.fragments.count)")
                        LabeledContent("素材", value: "\(event.pending.count + event.fragments.flatMap(\.media).count)")
                    }
                }
                if scope != .event {
                    Section(scope == .fragments ? "选择片段" : "片段") {
                        ForEach(event.fragments) { fragment in
                            let label = fragment.title.isEmpty ? fragment.stage.title : fragment.title
                            VStack(alignment: .leading, spacing: 5) {
                                if scope == .fragments {
                                    Toggle(label, isOn: Binding(get: { selected.contains(fragment.id) }, set: {
                                        if $0 { selected.insert(fragment.id) } else { selected.remove(fragment.id) }
                                    }))
                                } else { Text(label).font(.headline) }
                                if !fragment.text.isEmpty { Text(fragment.text).lineLimit(4) }
                                if !fragment.media.isEmpty { Text("\(fragment.media.count) 项素材").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Section {
                    Button("分享 .nexttime 文件") { prepare() }
                    if scope == .fragments { Button("分享长图") { prepare(images: true) } }
                }.disabled(preparing || (scope == .fragments && selected.isEmpty))
                if preparing { ProgressView("正在生成…") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("分享\(scope.title)").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(preparing) } }
        }
        .interactiveDismissDisabled(preparing)
        .sheet(item: $shared) { package in
            SystemShare(urls: package.items)
                .onDisappear { try? FileManager.default.removeItem(at: package.directory) }
        }
    }

    private func prepare(images: Bool = false) {
        guard store.beginFileOperation() else { return }
        preparing = true; error = nil
        let directory = store.work.appendingPathComponent(newID())
        let snapshot = store.journal
        let chosen = selected
        let selectedFragments = event.fragments.filter { chosen.contains($0.id) }
        let local = snapshot.assets.map { ($0.digest, store.localURL($0)) }
        let imported = scope == .fragments ? [] : event.importedEventMedia.compactMap { asset -> (String, URL)? in
            guard let digest = asset["blobSha256"] as? String, let url = store.eventMediaURL(event, asset: asset) else { return nil }
            return (digest, url)
        }
        let urls = Dictionary(local + imported, uniquingKeysWith: { first, _ in first })
        Task {
            defer { preparing = false; store.endFileOperation() }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let items: [URL]
                if images {
                    items = try await LongImages.write(event: event, fragments: selectedFragments, assets: snapshot.assets, urls: urls, into: directory)
                } else {
                    let file = directory.appendingPathComponent(safeName(event.fields.title) + ".nexttime")
                    let source = event
                    let selectedScope = scope
                    try await Task.detached(priority: .userInitiated) {
                        let content = try snapshot.projection(event: source, scope: selectedScope, fragmentIDs: chosen)
                        try NextTimeArchive.write(content: content, to: file) { digest in
                            guard let local = urls[digest] else { throw ArchiveError.invalid("部分素材副本缺失。") }; return local
                        }
                    }.value
                    if scope != .event, !store.change({ if !$0.knownExports.contains(event.memoryID) { $0.knownExports.append(event.memoryID) } }) {
                        throw ArchiveError.invalid("无法保存分享记录，请检查设备存储。")
                    }
                    items = [file]
                }
                shared = SharedFiles(directory: directory, items: items)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                self.error = error.localizedDescription
            }
        }
    }
}

struct SharedFiles: Identifiable {
    var id: URL { directory }
    let directory: URL, items: [URL]
}

struct SystemShare: UIViewControllerRepresentable {
    let urls: [URL]
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in dismiss() }
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor private enum LongImages {
    static func write(event: Event, fragments: [Fragment], assets: [Asset], urls: [String:URL], into directory: URL) async throws -> [URL] {
        var result: [URL] = []
        for fragment in fragments {
            let text = Array(fragment.text)
            let slices = stride(from: 0, to: text.count, by: 420).map { String(text[$0..<min($0 + 420, text.count)]) }
            let heading = fragment.title.isEmpty ? fragment.stage.title : fragment.title
            let description = [fragment.occurrence, fragment.place].filter { !$0.isEmpty }.joined(separator: " · ")
            func render(text: String, image: UIImage? = nil, caption: String? = nil) throws {
                let view = VStack(alignment: .leading, spacing: 16) {
                    Text(event.fields.title).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Text(heading).font(.system(size: 26, weight: .semibold))
                    if !description.isEmpty { Text(description).font(.system(size: 15)).foregroundStyle(.secondary) }
                    if !text.isEmpty { Text(text).font(.system(size: 17)).fixedSize(horizontal: false, vertical: true) }
                    if let image { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 430) }
                    if let caption { Text(caption).font(.system(size: 15)) }
                }.padding(24).frame(width: 400, alignment: .leading)
                    .foregroundStyle(Color.black).background(Color(red: 0.98, green: 0.96, blue: 0.92))
                    .environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: view); renderer.scale = 2
                guard let data = renderer.uiImage?.jpegData(compressionQuality: 0.89) else { throw ArchiveError.invalid("无法生成长图。") }
                let file = directory.appendingPathComponent("\(safeName(event.fields.title))-\(result.count + 1).jpg")
                try data.write(to: file); result.append(file)
            }
            for slice in slices.isEmpty ? [""] : slices { try render(text: slice) }
            for use in fragment.media {
                guard let asset = assets.first(where: { $0.id == use.assetID }), let url = urls[asset.digest],
                      FileManager.default.fileExists(atPath: url.path) else { throw ArchiveError.invalid("部分素材副本缺失。") }
                if asset.isVideo {
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 800, height: 860)
                    let image = try await generator.image(at: .zero).image
                    try render(text: "", image: UIImage(cgImage: image), caption: "视频封面 · \(asset.name)")
                } else {
                    guard let image = UIImage(contentsOfFile: url.path) else { throw ArchiveError.invalid("无法读取照片副本。") }
                    try render(text: "", image: image, caption: use.caption.isEmpty ? nil : use.caption)
                }
            }
        }
        return result
    }
}

func safeName(_ value: String) -> String {
    let name = String(value.prefix(40)).replacingOccurrences(of: #"[^\p{L}\p{N} _-]"#, with: "-", options: .regularExpression)
    return name.isEmpty ? "NextTime" : name
}
