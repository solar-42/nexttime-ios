import SwiftUI
import NextTimeReleaseCore

struct ResetApplicationView: View {
    let store: Store
    let incoming: IncomingArchives
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var finalConfirmation = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("本应用数据将被永久清除", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(.red)
                    Text("仅清除 NextTime 保存在此设备上的应用数据。此操作不可撤销，不会保留 30 天，也无法从“最近删除”恢复。请先取消并分享导出需要保留的回忆。")
                        .foregroundStyle(.red)
                }
                Section("将清除的 NextTime 应用数据") {
                    Text("全部回忆、片段、足迹、想去记录与最近删除")
                    Text("导入的公共演出资料、收到的回忆及 App 内的照片、视频副本")
                    Text("昵称、头像、三个页面的横幅，以及主题、外观和地图样式")
                    Text("待处理素材、导入队列、App 内文件副本、缓存和临时分享文件")
                }
                Section("不会删除") {
                    Text("系统相册里的原始照片和视频、其他应用的数据，以及保存在 NextTime 之外的 .nexttime 文件或已分享给别人的副本。")
                    Text("横幅和头像不会随 .nexttime 文件导出；重置后需要重新设置。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("请输入“重置”确认") {
                    TextField("重置", text: $confirmation)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .accessibilityIdentifier("reset-confirmation-input")
                    if !store.canReset && !store.resetting {
                        Text("正在处理照片或文件，请等待完成后再重置。").foregroundStyle(.secondary)
                    }
                    if store.resetting { ProgressView("正在清除本应用数据，请勿退出…") }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    Button("清除本应用数据并重置", role: .destructive) { finalConfirmation = true }
                        .disabled(confirmation != "重置" || !store.canReset)
                        .accessibilityIdentifier("reset-confirmation-button")
                }
            }
            .disabled(store.resetting)
            .navigationTitle("重置应用").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(store.resetting)
                }
            }
            .alert("最后确认：清除本应用数据？", isPresented: $finalConfirmation) {
                Button("取消", role: .cancel) {}
                Button("清除本应用数据", role: .destructive) {
                    Task {
                        do { try await store.resetApplication(confirmation: confirmation, incoming: incoming) }
                        catch { problem = error.localizedDescription }
                    }
                }.disabled(!store.canReset)
            } message: { Text("将永久清除 NextTime 应用内的回忆、演出资料、素材副本、最近删除和设置。不会影响系统相册、其他应用或 App 外的文件。此操作无法撤销。") }
        }
        .interactiveDismissDisabled(store.resetting)
    }
}
