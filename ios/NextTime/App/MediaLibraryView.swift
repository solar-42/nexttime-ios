import NextTimeReleaseCore
import SwiftUI

struct MediaLibraryView: View {
    let store: Store
    @State private var filter = MediaFilter.all
    @State private var viewer: ViewingAsset?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let groups = store.journal.mediaGroups(filter)
        List {
            if textSize.isAccessibilitySize { picker } else { picker.pickerStyle(.segmented) }
            if groups.isEmpty {
                ContentUnavailableView("没有符合条件的素材", systemImage: "photo.stack", description: Text("这里显示已保存到本机的照片和视频。"))
            }
            ForEach(groups) { group in
                Section {
                    if let id = group.eventID {
                        NavigationLink(group.title) { EventView(store: store, eventID: id) }
                    } else {
                        NavigationLink("未关联 · 去整理") { IntakeView(store: store, adding: false) }
                    }
                    ForEach(group.assets) { asset in
                        let url = store.localURL(asset)
                        Button {
                            viewer = ViewingAsset(name: asset.name, url: url, video: asset.isVideo)
                        } label: {
                            LocalMediaLabel(asset: asset, url: url)
                        }
                    }
                }
            }
        }
        .journalList()
        .navigationTitle("媒体库").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            NavigationLink { IntakeView(store: store, adding: true) } label: { Label("添加素材", systemImage: "plus") }
        }
        .sheet(item: $viewer) { AssetViewer(asset: $0) }
    }

    private var picker: some View {
        Picker("筛选素材", selection: $filter) {
            ForEach(MediaFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}
