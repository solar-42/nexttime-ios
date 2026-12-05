import PhotosUI
import SwiftUI
import NextTimeReleaseCore

struct BannerSettingsSection: View {
    let store: Store
    var body: some View {
        Section {
            ForEach(BannerPage.allCases) { page in
                NavigationLink { BannerSettingsView(store: store, page: page) } label: {
                    LabeledContent("\(page.title)横幅") {
                        Text(store.bannerProblems[page] != nil ? "读取失败" : store.banners[page] == nil ? "未设置" : "已设置")
                    }
                }
            }
        } header: { Text("页面横幅") } footer: {
            Text("回忆、足迹和演出可分别设置图片。裁剪为 16:9 后仅保存在本机；未设置的页面不显示横幅，不随 .nexttime 文件分享。")
        }
    }
}

private struct BannerDraft: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct BannerSettingsView: View {
    let store: Store
    let page: BannerPage
    @State private var photo: PhotosPickerItem?
    @State private var draft: BannerDraft?
    @State private var loading = false
    @State private var problem: String?
    @State private var message = ""

    var body: some View {
        Form {
            Section {
                if let image = store.banners[page] {
                    Color.clear.aspectRatio(BannerImage.aspectRatio, contentMode: .fit)
                        .overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isImage)
                        .accessibilityLabel("\(page.title)横幅预览")
                        .listRowInsets(EdgeInsets())
                } else {
                    Text("未设置图片时，\(page.title)页不显示横幅。").foregroundStyle(.secondary)
                }
                PhotosPicker(selection: $photo, matching: .images) { Text("选取照片并裁剪") }
                    .disabled(loading)
                if loading { ProgressView("正在读取照片…") }
                if store.banners[page] != nil || store.bannerProblems[page] != nil {
                    Button("移除横幅", role: .destructive) {
                        do { try store.removeBanner(page); message = "已移除，此页不再显示横幅" }
                        catch { problem = error.localizedDescription }
                    }.disabled(loading)
                }
                if let loadError = store.bannerProblems[page] { Text(loadError).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("\(page.title) · 16:9 横幅") } footer: {
                Text("拖动、缩放照片确定裁剪范围，点按保存后生效。相册原件不变；横幅副本去除原始定位等元数据。取消选图或裁剪会保留当前横幅。")
            }
        }
        .journalList()
        .navigationTitle("\(page.title)横幅").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: photo) {
            guard let selected = photo else { return }
            guard store.beginFileOperation() else { return }
            loading = true; message = ""
            defer { loading = false; store.endFileOperation() }
            do {
                guard let data = try await selected.loadTransferable(type: Data.self) else { throw BannerImageError.unreadable }
                let image = try await Task.detached(priority: .userInitiated) { try BannerImage.prepare(data) }.value
                try Task.checkCancellation()
                draft = BannerDraft(image: image)
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
            photo = nil
        }
        .sheet(item: $draft) { draft in
            let generation = store.resetGeneration
            BannerCropView(image: draft.image, page: page) { data in
                guard generation == store.resetGeneration else { throw CancellationError() }
                try store.saveBanner(data, for: page)
                message = "已保存到本机"
            }
        }
        .alert("无法设置横幅", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }
}

struct BannerCropView: View {
    let image: UIImage
    let page: BannerPage
    let save: (Data) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var transform = BannerCropTransform()
    @GestureState private var gesture = CropGesture()
    private struct CropGesture { var translation: CGSize = .zero; var magnification: CGFloat = 1 }
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            GeometryReader { available in
                let width = max(1, min(available.size.width - 32, 640))
                let viewport = CGSize(width: width, height: width / BannerImage.aspectRatio)
                let geometry = BannerCropGeometry(image: image.size, viewport: viewport, zoom: transform.zoom * gesture.magnification,
                    offset: CGSize(width: transform.offset.width + gesture.translation.width, height: transform.offset.height + gesture.translation.height))
                ScrollView {
                    VStack(spacing: 20) {
                        Text("拖动照片调整位置，双指缩放；框内即保存效果。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ZStack {
                            Color.black
                            Image(uiImage: image).resizable()
                                .frame(width: image.size.width * geometry.scale, height: image.size.height * geometry.scale)
                                .offset(geometry.offset)
                        }
                        .frame(width: width, height: width / BannerImage.aspectRatio).clipped()
                        .overlay(Rectangle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
                        .contentShape(Rectangle())
                        .gesture(DragGesture().simultaneously(with: MagnifyGesture())
                            .updating($gesture) { value, state, _ in
                                state.translation = value.first?.translation ?? .zero
                                state.magnification = value.second?.magnification ?? 1
                            }
                            .onEnded { value in
                                transform = transform.applying(translation: value.first?.translation ?? .zero,
                                    magnification: value.second?.magnification ?? 1, image: image.size, viewport: viewport)
                            })
                        .accessibilityLabel("\(page.title)横幅裁剪预览，比例十六比九")
                        VStack(spacing: 12) {
                            HStack { Text("缩放"); Slider(value: $transform.zoom, in: 1...4).accessibilityLabel("照片缩放") }
                            HStack {
                                nudge("向左移动", icon: "arrow.left", dx: -20, dy: 0, viewport: viewport)
                                nudge("向右移动", icon: "arrow.right", dx: 20, dy: 0, viewport: viewport)
                                nudge("向上移动", icon: "arrow.up", dx: 0, dy: -20, viewport: viewport)
                                nudge("向下移动", icon: "arrow.down", dx: 0, dy: 20, viewport: viewport)
                                Spacer(minLength: 0)
                                Button("重置") { transform = BannerCropTransform() }.frame(minHeight: 44)
                            }
                        }
                        if saving { ProgressView("正在保存…") }
                        if let problem { Text(problem).foregroundStyle(.red).font(.footnote) }
                    }.padding(16).frame(maxWidth: .infinity)
                }
                .disabled(saving)
                .onChange(of: transform.zoom) { _, _ in clamp(viewport) }
                .onChange(of: viewport) { old, value in
                    transform = transform.resized(from: old, to: value); clamp(value)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { commit(viewport) }.disabled(saving)
                    }
                }
            }
            .navigationTitle("裁剪\(page.title)横幅").navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(saving)
    }

    private func clamp(_ viewport: CGSize) {
        transform.offset = BannerCropGeometry(image: image.size, viewport: viewport, zoom: transform.zoom, offset: transform.offset).offset
    }
    private func nudge(_ name: String, icon: String, dx: CGFloat, dy: CGFloat, viewport: CGSize) -> some View {
        Button { transform.offset.width += dx; transform.offset.height += dy; clamp(viewport) } label: {
            Image(systemName: icon).frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel(name)
    }
    private func commit(_ viewport: CGSize) {
        let rect = BannerCropGeometry(image: image.size, viewport: viewport, zoom: transform.zoom, offset: transform.offset).sourceRect
        saving = true; problem = nil
        Task {
            defer { saving = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) { try BannerImage.crop(image, rect: rect) }.value
                try save(data)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
