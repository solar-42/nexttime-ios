import NextTimeReleaseCore
import SwiftUI

struct ReceivedList: View {
    let store: Store
    var localEventID: String?
    private var items: [Received] { store.journal.received.filter { localEventID == nil || $0.localEventID == localEventID } }
    var body: some View {
        List {
            if items.isEmpty { ContentUnavailableView("还没有收到的回忆", systemImage: "tray") }
            ForEach(items) { item in
                NavigationLink { ReceivedDetail(store: store, id: item.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(eventFields(item).title.nonEmpty ?? "未命名演出").font(.headline)
                        Text("\(authorName(item)) · \(item.extent == "full" ? "整场回忆" : "片段")").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("收到的回忆")
    }
}

private struct ReceivedDetail: View {
    let store: Store, id: String
    @State private var viewer: ViewingAsset?
    @State private var chooseEvent = false
    @State private var fragmentToCopy: JSONObject?
    @State private var assetToCopy: JSONObject?
    var body: some View {
        List {
            if let item = store.journal.received.first(where: { $0.id == id }) {
                Section {
                    EventRow(fields: eventFields(item))
                    LabeledContent("文件署名", value: authorName(item))
                    if let note = item.memory["note"] as? String, !note.isEmpty { Text(note).textSelection(.enabled) }
                    if let flags = item.memory["flags"] as? [String: Bool] {
                        let attendance = [("offline","线下看过"),("online","线上看过"),("wish","想去")].compactMap { flags[$0.0] == true ? $0.1 : nil }
                        if !attendance.isEmpty { Text(attendance.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    }
                    Button(item.localEventID == nil ? "关联到我的场次" : "更改关联场次") {
                        fragmentToCopy = nil; assetToCopy = nil; chooseEvent = true
                    }
                }
                ForEach((item.memory["fragments"] as? [JSONObject] ?? []).indices, id: \.self) { index in
                    let fragment = (item.memory["fragments"] as? [JSONObject] ?? [])[index]
                    Section(fragmentTitle(fragment)) {
                        if let text = (fragment["text"] as? String)?.nonEmpty { Text(text).textSelection(.enabled) }
                        if let occurred = (fragment["occurredAt"] as? JSONObject)?["value"] as? String { Text(occurred).font(.footnote) }
                        if let place = (fragment["place"] as? String)?.nonEmpty { Text(place).font(.footnote) }
                        AssetList(item: item, usages: fragment["media"] as? [JSONObject] ?? [])
                        Button("将这个片段加入我的回忆") { fragmentToCopy = fragment; assetToCopy = nil; chooseEvent = true }
                    }
                }
                if let pending = item.memory["pendingMedia"] as? [JSONObject], !pending.isEmpty {
                    Section("未归组素材") { AssetList(item: item, usages: pending) }
                }
            }
        }
        .navigationTitle("收到的回忆").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $viewer) { AssetViewer(asset: $0) }
        .sheet(isPresented: $chooseEvent) {
            if let item = store.journal.received.first(where: { $0.id == id }) {
                NavigationStack {
                    List {
                        ForEach(store.journal.events) { event in
                            Button { select(item, event: event) } label: { EventRow(fields: event.fields) }
                        }
                        Button("为这场演出创建个人记录") {
                            var event = Event(); event.fields = eventFields(item)
                            if let record = (item.body["events"] as? [JSONObject])?.first {
                                event.receivedEvent = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                            }
                            if store.change({ $0.put(event) }) { select(item, event: event) }
                        }
                    }.navigationTitle("选择我的场次").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { chooseEvent = false } } }
                }
            }
        }
    }

    @ViewBuilder private func AssetList(item: Received, usages: [JSONObject]) -> some View {
        let assets = item.body["assets"] as? [JSONObject] ?? []
        ForEach(usages.indices, id: \.self) { index in
            let usage = usages[index]
            if let asset = assets.first(where: { $0["id"] as? String == usage["assetId"] as? String }), let url = store.receivedURL(item, asset) {
                let name = asset["name"] as? String ?? "素材"
                let video = asset["kind"] as? String == "video"
                Button { viewer = ViewingAsset(name: name, url: url, video: video) } label: { Label(name, systemImage: video ? "play.rectangle" : "photo") }
                    .contextMenu {
                        Button("复制到我的待整理素材") { assetToCopy = asset; fragmentToCopy = nil; chooseEvent = true }
                    }
            }
        }
    }

    private func select(_ item: Received, event: Event) {
        let selectedFragment = fragmentToCopy, selectedAsset = assetToCopy
        store.adoptReceived(item, eventID: event.id, fragment: selectedFragment, asset: selectedAsset)
        if store.error == nil { chooseEvent = false }
    }
}

private func eventFields(_ item: Received) -> Fields {
    let record = (item.body["events"] as? [JSONObject])?.first
    return Fields(publicData: record?["fields"] as? JSONObject ?? [:])
}

private func authorName(_ item: Received) -> String {
    (item.body["authors"] as? [JSONObject])?.first(where: { $0["id"] as? String == item.authorID })?["displayName"] as? String ?? "未署名"
}

private func fragmentTitle(_ fragment: JSONObject) -> String {
    (fragment["title"] as? String)?.nonEmpty ?? Stage(rawValue: fragment["stage"] as? String ?? "")?.title ?? "片段"
}

extension Store {
    func adoptReceived(_ item: Received, eventID: String, fragment rawFragment: JSONObject?, asset rawAsset: JSONObject?) {
        let fm = FileManager.default
        let assets = item.body["assets"] as? [JSONObject] ?? []
        let absent = NSNull()
        func source(_ raw: JSONObject) throws -> Data {
            let value: JSONObject = ["authorId":item.authorID,"objectId":raw["id"] ?? item.memoryID,
                "revisionId":raw["revisionId"] ?? item.revision,"description":"来自 \(authorName(item)) 的回忆", "url":absent]
            return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        }
        func copy(_ raw: JSONObject) throws -> Asset {
            guard let url = receivedURL(item, raw), let mime = raw["mimeType"] as? String, let hash = raw["blobSha256"] as? String,
                  let bytes = (raw["bytes"] as? NSNumber)?.int64Value else { throw ArchiveError.damaged }
            let name = raw["name"] as? String ?? "素材"
            var asset = Asset(name: name, mime: mime, digest: hash, bytes: bytes, width: raw["width"] as? Int,
                              height: raw["height"] as? Int, durationMS: raw["durationMs"] as? Int)
            asset.attribution = try (raw["attribution"] as? [JSONObject] ?? []).map {
                try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])
            } + [source(raw)]
            let destination = localURL(asset)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: destination.path) { try fm.linkItem(at: url, to: destination) }
            return asset
        }
        change { draft in
            guard var event = draft.loadEvent(eventID), let index = draft.received.firstIndex(where: { $0.id == item.id }) else { return }
            if let raw = rawFragment {
                var fragment = Fragment()
                fragment.title = raw["title"] as? String ?? ""; fragment.text = raw["text"] as? String ?? ""
                fragment.place = raw["place"] as? String ?? ""; fragment.stage = Stage(rawValue: raw["stage"] as? String ?? "") ?? .other
                let occurrence = raw["occurredAt"] as? JSONObject
                fragment.precision = occurrence?["precision"] as? String ?? "unknown"
                fragment.occurrence = occurrence?["value"] as? String ?? ""
                fragment.attribution = try (raw["attribution"] as? [JSONObject] ?? []).map {
                    try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])
                } + [source(raw)]
                for usage in raw["media"] as? [JSONObject] ?? [] {
                    guard let asset = assets.first(where: { $0["id"] as? String == usage["assetId"] as? String }) else { throw ArchiveError.damaged }
                    let copied = try copy(asset)
                    draft.assets.append(copied)
                    var use = MediaUse(assetID: copied.id); use.caption = usage["caption"] as? String ?? ""
                    fragment.media.append(use)
                }
                event.fragments.append(fragment)
            } else if let raw = rawAsset {
                let copied = try copy(raw); draft.assets.append(copied); event.pending.append(MediaUse(assetID: copied.id))
            }
            if rawFragment != nil || rawAsset != nil { event.flags.organized = false; event.memoryRevision = newID() }
            draft.received[index].localEventID = event.id
            draft.put(event)
        }
    }
}
