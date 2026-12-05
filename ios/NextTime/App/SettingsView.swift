import SwiftUI
import NextTimeReleaseCore

struct SettingsView: View {
    let store: Store
    let incoming: IncomingArchives
    let importFile: () -> Void
    @State private var showingReset = false
    @AppStorage(JournalAppearance.key) private var appearance: JournalAppearance = .system
    @AppStorage(JournalPalette.key) private var palette: JournalPalette = .moss
    var body: some View {
        Form {
            Section("资料") {
                Button("导入 .nexttime 文件", action: importFile)
                NavigationLink { TrashView(store: store) } label: {
                    LabeledContent("最近删除") {
                        if !store.journal.deleted.isEmpty { Text(store.journal.deleted.count.formatted()) }
                    }
                }
                NavigationLink("收到的回忆") { ReceivedList(store: store) }
            }
            SharingIdentitySection(store: store)
            BannerSettingsSection(store: store)
            Section("主题与外观") {
                Picker("外观", selection: $appearance) {
                    ForEach(JournalAppearance.allCases) { Text($0.title).tag($0) }
                }
                Picker("主题", selection: $palette) {
                    ForEach(JournalPalette.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("关于 NextTime") {
                HStack(spacing: 12) {
                    Image("NextTimeBrand").resizable().scaledToFit()
                        .frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NextTime").font(.headline)
                        Text("个人观演日记").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                NavigationLink("隐私政策") { PrivacyView() }
                NavigationLink("使用帮助") { SupportView() }
                if let raw = Bundle.main.object(forInfoDictionaryKey: "NextTimeSupportURL") as? String, let url = webURL(raw) {
                    Link("联系支持", destination: url)
                }
                LabeledContent("版本", value: AppRelease.displayVersion)
                    .accessibilityIdentifier("app-version")
                NavigationLink("本次更新") { ReleaseNotesView() }
                Button(role: .destructive) { showingReset = true } label: {
                    Label("重置应用 清除本应用数据", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }.accessibilityIdentifier("reset-app-entry")
                Text("仅清除 NextTime 应用内的数据。此操作不可撤销，也不会放入“最近删除”。建议先分享导出需要保留的回忆。")
                    .font(.footnote).foregroundStyle(.red)
            }
            Section("开发者") {
                Link(destination: URL(string: "https://space.bilibili.com/3493139880872318")!) {
                    HStack(spacing: 12) {
                        Image("Solar42Avatar").resizable().scaledToFill()
                            .frame(width: 48, height: 48).clipShape(Circle()).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("来自 B 站的 Solar42").font(.headline).foregroundStyle(JournalPalette.ink)
                            Text("访问哔哩哔哩个人空间").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    }.padding(.vertical, 4)
                }
            }

        }
        .journalList()
        .journalTabTitle("设置")
        .sheet(isPresented: $showingReset) { ResetApplicationView(store: store, incoming: incoming) }
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Section("完整政策与联系") {
                Text("以下说明可离线阅读。完整隐私政策更新于 2026 年 12 月 2 日，可主动打开网站查看。")
                if let raw = Bundle.main.object(forInfoDictionaryKey: "NextTimePrivacyPolicyURL") as? String, let url = webURL(raw) {
                    Link("查看完整隐私政策（网站）", destination: url)
                        .accessibilityIdentifier("privacy-policy-website")
                }
                Text("隐私问题：nexttime@solar42.cc").textSelection(.enabled)
            }
            Section("本机保存") { Text("NextTime 将你的回忆和你导入的档案保存于设备。不需要注册账号。照片和视频仅在你选中后读取，并在 App 内生成回看副本，相册原件不受影响。") }
            Section("设置与数据处理") { Text("昵称、头像、页面横幅和外观偏好保存在本 App 中。图片裁剪与文件校验在本机完成，不会因导入而自动抓取文件中的网址。当前版本没有应用自建云同步、广告或行为分析；开发者无法远程读取你的本机回忆。系统照片或文件服务可能联网取回尚未保存在本机的原件。") }
            Section("导入与分享") { Text("NextTime 读取你在「文件」选中的资料。文件服务可能需要联网取回你选中的文件。只有你主动分享时，内容才会交给系统分享面板和你选择的目的地。") }
            Section("地图和外部链接") { Text("你打开足迹或演出地图时，Apple 地图可能联网加载底图。场馆图钉取自设备已有记录。NextTime 不读取你的设备定位。你点开的外部链接由系统交给浏览器或相应 App。") }
            Section("删除") { Text("删除本人回忆、片段和素材副本后，内容通常在最近删除保留 30 天。你也可以提前永久删除。设置中的“重置应用”仅清除 NextTime 应用内的数据（包括最近删除）并恢复默认设置，无法撤销；不会删除系统相册原件、其他应用的数据或 App 外的文件。") }
            Section("备份与联系支持") { Text("请自行导出并验证重要回忆。头像、横幅与外观设置不包含在回忆文件中；系统设备备份由你的系统设置决定。你主动发送支持邮件后，我们会收到发件地址、正文和附件，仅用于回复和处理请求；不再需要时删除或去标识化，依法需保留的除外，你可通过支持邮箱提出删除请求。支持网站由 Cloudflare 托管，访问时可能产生必要的技术日志。仅打开本页不会访问网站或发送邮件。") }
        }.navigationTitle("隐私政策")
    }
}

private struct SupportView: View {
    var body: some View {
        List {
            Section("开始记录") { Text("在回忆页新建一场演出。日期和场馆可以稍后补上。添加素材后，长按副本可以将它移到片段。") }
            Section("交换文件") { Text("使用演出详情的分享入口发送文件。收到文件后，先存入「文件」，再从 NextTime 的导入入口选择它。") }
            Section("离线足迹") { Text("在线下到场的演出详情打开「线下看过」。足迹列表在没有网络时依然可用。") }
            Section("联系支持") {
                if let raw = Bundle.main.object(forInfoDictionaryKey: "NextTimeSupportURL") as? String, let url = webURL(raw) {
                    Link("打开支持网站", destination: url)
                        .accessibilityIdentifier("support-website")
                }
                Text("nexttime@solar42.cc").textSelection(.enabled)
                Text("请说明 NextTime 与 iOS 版本、操作步骤和遇到的问题。无需提供密码、验证码或完整私人资料库。").font(.footnote)
            }
        }.navigationTitle("使用帮助")
    }
}

private struct TrashView: View {
    let store: Store
    @State private var conflict: Deleted?
    @State private var permanent: Deleted?
    var body: some View {
        List {
            if store.journal.deleted.isEmpty { ContentUnavailableView("没有最近删除的记录", systemImage: "trash") }
            ForEach(store.journal.deleted.sorted { $0.date > $1.date }) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).font(.headline)
                    Text("保留至 \(item.expires.formatted(.dateTime.year().month().day()))").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("恢复") { restore(item) }.buttonStyle(.bordered)
                        Button("永久删除", role: .destructive) { permanent = item }.buttonStyle(.bordered)
                    }
                }
            }
        }.navigationTitle("最近删除")
        .confirmationDialog("保留当前记录并恢复副本？", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
            Button("恢复为副本") {
                if let conflict { restore(conflict, asCopy: true) }
                conflict = nil
            }
        }
        .confirmationDialog("永久删除后无法恢复", isPresented: Binding(get: { permanent != nil }, set: { if !$0 { permanent = nil } })) {
            Button("永久删除", role: .destructive) {
                guard let permanent else { return }
                if store.change({ $0.deleted.removeAll { $0.id == permanent.id } }) { store.maintenance() }
            }
        }
    }
    private func restore(_ item: Deleted, asCopy: Bool = false) {
        if item.event == nil && store.journal.loadEvent(item.parentID) == nil {
            store.error = "请先恢复这个片段或素材所在的回忆。"; return
        }
        var restored = false
        if store.change({ restored = $0.restore(item, asCopy: asCopy) }), !restored { conflict = item }
    }
}
