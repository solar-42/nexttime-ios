import AVKit
import SwiftUI
import NextTimeReleaseCore

struct ViewingAsset: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
    let video: Bool
}

struct MediaRows: View {
    let store: Store, eventID: String, fragmentID: String?
    @Binding var viewer: ViewingAsset?
    var body: some View {
        if let event = store.journal.loadEvent(eventID) {
            ForEach(event.uses(in: fragmentID)) { use in
                if let asset = store.asset(use.assetID) {
                    Button {
                        viewer = ViewingAsset(name: asset.name, url: store.localURL(asset), video: asset.isVideo)
                    } label: {
                        LocalMediaLabel(asset: asset, url: store.localURL(asset))
                    }
                    .contextMenu {
                        if fragmentID != nil { Button("移到待整理") { move(use, to: nil) } }
                        ForEach(event.fragments.filter { $0.id != fragmentID }) { fragment in
                            Button("移到\(fragment.title.isEmpty ? fragment.stage.title : fragment.title)") { move(use, to: fragment.id) }
                        }
                        Button("删除副本", role: .destructive) { remove(use) }
                    }
                }
            }
            .onMove { from, to in
                store.update(eventID) { event in
                    var list = event.uses(in: fragmentID); list.move(fromOffsets: from, toOffset: to)
                    _ = event.assign(list, to: fragmentID)
                }
            }
        }
    }
    private func move(_ use: MediaUse, to target: String?) {
        store.update(eventID) { event in
            guard event.assign(event.uses(in: target) + [use], to: target) else { return }
            _ = event.assign(event.uses(in: fragmentID).filter { $0.id != use.id }, to: fragmentID)
            event.flags.organized = false
        }
    }
    private func remove(_ use: MediaUse) {
        store.change { state in
            guard var event = state.loadEvent(eventID), event.assign(event.uses(in: fragmentID).filter { $0.id != use.id }, to: fragmentID) else { return }
            state.deleted.append(Deleted(parentID: eventID, fragmentID: fragmentID, use: use))
            event.memoryRevision = newID(); state.put(event)
        }
    }
}

struct AssetViewer: View {
    let asset: ViewingAsset
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var scale = 1.0
    @GestureState private var pinch = 1.0
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if asset.video {
                    if let player { VideoPlayer(player: player) }
                } else if let image = UIImage(contentsOfFile: asset.url.path) {
                    ScrollView([.vertical, .horizontal]) {
                        GeometryReader { geometry in
                            Image(uiImage: image).resizable().scaledToFit().frame(width: geometry.size.width, height: geometry.size.height)
                        }
                        .containerRelativeFrame([.horizontal, .vertical]) { size, _ in size * min(5, max(1, scale * pinch)) }
                    }
                    .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { scale = min(5, max(1, scale * $0.magnification)) })
                    .onTapGesture(count: 2) { scale = scale == 1 ? 2.5 : 1 }
                } else { ContentUnavailableView("无法读取素材", systemImage: "photo.badge.exclamationmark").foregroundStyle(.white) }
            }
            .navigationTitle(asset.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: asset.url) }
            }
        }
        .task { if asset.video { player = AVPlayer(url: asset.url) } }
        .onDisappear { player?.pause() }
    }
}

struct LocalMediaLabel: View {
    let asset: Asset
    let url: URL

    var body: some View {
        HStack(spacing: 12) {
            MediaThumbnail(url: url, video: asset.isVideo)
            VStack(alignment: .leading, spacing: 4) {
                Text(asset.name).foregroundStyle(JournalPalette.ink).lineLimit(2)
                let size = ByteCountFormatter.string(fromByteCount: asset.bytes, countStyle: .file)
                Text([asset.playbackTime, size].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).monospacedDigit().foregroundStyle(JournalPalette.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct MediaThumbnail: View {
    let url: URL, video: Bool
    var side: CGFloat = 58
    @Environment(\.journalPalette) private var palette
    @State private var thumbnail: CGImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: video ? "play.rectangle" : "photo").foregroundStyle(palette.accent)
            }
        }
        .frame(width: side, height: side).background(palette.soft).clipped()
        .overlay {
            if video, thumbnail != nil {
                Image(systemName: "play.fill").font(.caption).foregroundStyle(.white)
                    .padding(7).background(.black.opacity(0.55), in: Circle())
            }
        }
        .padding(3).padding(.bottom, 4).background(palette.surface)
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(JournalPalette.line))
        .accessibilityElement(children: .ignore).accessibilityLabel(video ? "视频" : "照片")
        .task(id: url, priority: .utility) {
            thumbnail = nil
            let image = await MediaProcessor.thumbnail(url, video: video)
            if !Task.isCancelled { thumbnail = image }
        }
    }
}
