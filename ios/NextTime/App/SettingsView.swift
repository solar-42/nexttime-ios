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
            Section {
                NavigationLink { personalization } label: {
                    HStack(spacing: 14) {
                        IdentityAvatar(avatar: store.journal.authorAvatar ?? AuthorAvatar(), size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.journal.authorName).font(.headline)
                            Text("个人观演日记 · 本机保存").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { TicketTape().offset(y: -13) }
                }
            }.journalRow()
            Section {
                NavigationLink { CatalogSettings(store: store) } label: {
                    LabeledContent {
                        if let version = store.journal.officialCatalog?.version { Text("r\(version)") }
                    } label: { SettingsLabel("演出资料更新", "arrow.triangle.2.circlepath", .green) }
                }
                Button(action: importFile) { SettingsLabel("导入 .nexttime 文件", "square.and.arrow.down", .blue) }
                NavigationLink { CatalogGuide() } label: { SettingsLabel("制作歌手演出档案", "pencil", .red) }
            } footer: {
                Text("公共演出资料来自 fddm，来源与许可见「演出资料更新」。回忆与素材保存在本机。")
            }.journalRow()
            Section {
                NavigationLink { MediaLibraryView(store: store) } label: { SettingsLabel("媒体库", "photo.stack", .orange) }
                NavigationLink { ReceivedList(store: store) } label: { SettingsLabel("收到的回忆", "tray", .teal) }
                NavigationLink { TrashView(store: store) } label: {
                    LabeledContent {
                        if !store.journal.deleted.isEmpty { Text(store.journal.deleted.count.formatted()) }
                    } label: { SettingsLabel("最近删除", "trash", .gray) }
                }
            }.journalRow()
            Section {
                Picker(selection: $appearance) {
                    ForEach(JournalAppearance.allCases) { Text($0.title).tag($0) }
                } label: { SettingsLabel("外观", "circle.lefthalf.filled", .purple) }
                NavigationLink { themePicker } label: {
                    LabeledContent {
                        HStack(spacing: 5) {
                            ForEach(JournalPalette.allCases) { color in
                                Circle().fill(color.accent).frame(width: 14, height: 14)
                            }
                        }.accessibilityLabel(palette.title)
                    } label: { SettingsLabel("主题色", "paintpalette", .green) }
                }
                NavigationLink { personalization } label: { SettingsLabel("页面横幅与头像", "photo.on.rectangle", .pink) }
            }.journalRow()
            Section {
                NavigationLink { help } label: { SettingsLabel("隐私与帮助", "questionmark", .gray) }
                NavigationLink { about } label: {
                    LabeledContent { Text(AppRelease.version) } label: { SettingsLabel("关于 NextTime", "info", .indigo) }
                }
            }.journalRow()
            Section {
                Button(role: .destructive) { showingReset = true } label: {
                    Text("重置应用").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("reset-app-entry")
            } footer: {
                Text("仅清除 NextTime 应用内的数据。此操作不可撤销，也不会放入“最近删除”。建议先分享导出需要保留的回忆。")
            }.journalRow()
        }
        .listSectionSpacing(16)
        .contentMargins(.top, 8, for: .scrollContent)
        .journalList()
        .journalTabTitle("设置")
        .sheet(isPresented: $showingReset) { ResetApplicationView(store: store, incoming: incoming) }
    }

    private var personalization: some View {
        Form {
            SharingIdentitySection(store: store)
            BannerSettingsSection(store: store)
        }.journalList().navigationTitle("页面横幅与头像").navigationBarTitleDisplayMode(.inline)
    }

    private var themePicker: some View {
        List(JournalPalette.allCases) { color in
            Button { palette = color } label: {
                HStack(spacing: 14) {
                    Circle().fill(color.accent).frame(width: 28, height: 28)
                    Text(color.title).foregroundStyle(JournalPalette.ink)
                    Spacer()
                    if palette == color { Image(systemName: "checkmark").foregroundStyle(color.accent) }
                }.padding(12).background(color.paper, in: .rect(cornerRadius: 12))
            }.accessibilityAddTraits(palette == color ? .isSelected : []).journalRow()
        }.journalList().navigationTitle("主题色").navigationBarTitleDisplayMode(.inline)
    }

    private var help: some View {
        Form {
            Section {
                NavigationLink("隐私政策") { PrivacyView() }
                NavigationLink("使用帮助") { SupportView() }
                if let raw = Bundle.main.object(forInfoDictionaryKey: "NextTimeSupportURL") as? String, let url = webURL(raw) {
                    Link("联系支持", destination: url)
                }
            }
        }.journalList().navigationTitle("隐私与帮助").navigationBarTitleDisplayMode(.inline)
    }

    private func aboutImage(_ name: String) -> Image {
        if let original = UIImage(named: "Private" + name) {
            return Image(uiImage: original)
        }
        return Image(name)
    }

    private var about: some View {
        Form {
            Section("关于 NextTime") {
                HStack(spacing: 12) {
                    aboutImage("NextTimeBrand").resizable().scaledToFit()
                        .frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NextTime").font(.headline)
                        Text("个人观演日记").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("版本", value: AppRelease.displayVersion)
                    .accessibilityIdentifier("app-version")
                NavigationLink("本次更新") { ReleaseNotesView() }
            }
            Section("开发者") {
                Link(destination: URL(string: "https://space.bilibili.com/3493139880872318")!) {
                    HStack(spacing: 12) {
                        aboutImage("Solar42Avatar").resizable().scaledToFill()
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

        }.journalList().navigationTitle("关于 NextTime").navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsLabel: View {
    let title: String, icon: String
    let color: Color

    init(_ title: String, _ icon: String, _ color: Color) {
        self.title = title; self.icon = icon; self.color = color
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(.primary)
        } icon: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white).frame(width: 28, height: 28)
                .background(color.gradient, in: .rect(cornerRadius: 7))
        }
    }
}

private struct CatalogSettings: View {
    let store: Store
    @State private var confirmingRollback = false

    var body: some View {
        List {
            Section {
                if let catalog = store.journal.officialCatalog, let version = catalog.version {
                    LabeledContent("本机版本", value: "fddm · r\(version)")
                    if let summary = catalog.releaseSummary { Text(summary).font(.subheadline) }
                } else { Text("尚未安装公共演出资料") }
                if let checked = store.journal.library.checked {
                    LabeledContent("上次检查", value: checked.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("自动更新", isOn: Binding(get: { store.journal.library.autoSync }, set: { enabled in
                    if store.change({ $0.library.autoSync = enabled }), enabled { Task { await store.refreshCatalog() } }
                }))
                if store.checkingCatalog {
                    HStack { ProgressView(); Text("正在检查演出资料…") }
                } else {
                    Button("检查更新") { Task { await store.refreshCatalog(manual: true) } }
                    if let status = store.catalogStatus { Text(status).font(.footnote).foregroundStyle(.secondary) }
                }
            } footer: {
                Text("自动更新开启时，打开 App 会检查新版本，检查成功后 24 小时内不再自动检查。离线时仍可使用本机资料。更新不会上传你的回忆或替换手动导入的档案。")
            }
            if let previous = store.journal.library.previous?.version {
                Section {
                    Button("恢复到 r\(previous)") { confirmingRollback = true }.disabled(store.checkingCatalog)
                } footer: { Text("只恢复公共演出资料，保留回忆与收藏。恢复后会关闭自动更新。") }
            }
            Section("资料来源") {
                Text("演出资料整理自《房东的猫演出现场记录等资料全集》。感谢主要维护者蛋黄猫、Ray，以及共同整理、核对和分享资料的歌迷。")
                Link("solar-42 / fddm · 资料与致谢", destination: URL(string: "https://github.com/solar-42/fddm#特别致谢")!)
                Text("fddm.pyln.fun 原样提供公共资料，NextTime 在本机整理展示。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("使用许可") {
                Text("CC BY 4.0 仅适用于 fddm 贡献者有权授权的原创整理成果。原表、视频等第三方内容仍按各自的许可使用。")
                Link("fddm 数据使用说明", destination: URL(string: "https://github.com/solar-42/fddm/blob/main/DATA_POLICY.md")!)
                Link("知识共享署名 4.0 国际（CC BY 4.0）", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
        }
        .navigationTitle("演出资料更新")
        .confirmationDialog("恢复上一版公共演出资料？", isPresented: $confirmingRollback, titleVisibility: .visible) {
            Button("恢复并关闭自动更新") { store.rollbackCatalog() }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Section("完整政策与联系") {
                Text("以下说明可离线阅读。完整隐私政策更新于 2026 年 12 月 28 日，可主动打开网站查看。")
                if let raw = Bundle.main.object(forInfoDictionaryKey: "NextTimePrivacyPolicyURL") as? String, let url = webURL(raw) {
                    Link("查看完整隐私政策（网站）", destination: url)
                        .accessibilityIdentifier("privacy-policy-website")
                }
                Text("隐私问题：nexttime@solar42.cc").textSelection(.enabled)
            }
            Section("本机保存") { Text("NextTime 将你的回忆和你导入的档案保存于设备。不需要注册账号。照片和视频仅在你选中后读取，并在 App 内生成回看副本，相册原件不受影响。") }
            Section("设置与数据处理") { Text("昵称、头像、页面横幅和外观偏好保存在本 App 中。图片裁剪与文件校验在本机完成，不会因导入而自动抓取文件中的网址。当前版本没有应用自建云同步、广告或行为分析；开发者无法远程读取你的本机回忆。系统照片或文件服务可能联网取回尚未保存在本机的原件。") }
            Section("导入与分享") { Text("NextTime 读取你在「文件」选中的资料。文件服务可能需要联网取回你选中的文件。只有你主动分享时，内容才会交给系统分享面板和你选择的目的地。") }
            Section("从分享菜单和剪贴板添加") { Text("只在你分享或点按粘贴后读取内容。在本机保存 B 站链接和标题，匹配演出时不会访问 B 站或下载视频。照片和视频的拍摄日期仅用于本机分组和推荐演出。") }
            Section("公共演出资料") { Text("自动更新默认开启。检查更新或下载资料时，App 会访问 fddm.pyln.fun。请求可能包含本机公共资料版本，不会上传回忆、收藏、照片或视频。你可以在设置的「演出资料更新」中关闭自动更新。") }
            Section("地图和外部链接") { Text("你打开足迹或演出地图时，Apple 地图可能联网加载底图。场馆图钉取自设备已有记录。NextTime 不读取你的设备定位。你点开的外部链接由系统交给浏览器或相应 App。") }
            Section("删除") { Text("删除本人回忆、片段和素材副本后，内容通常在最近删除保留 30 天。你也可以提前永久删除。设置中的“重置应用”仅清除 NextTime 应用内的数据（包括最近删除）并恢复默认设置，无法撤销；不会删除系统相册原件、其他应用的数据或 App 外的文件。") }
            Section("备份与联系支持") { Text("请自行导出并验证重要回忆。头像、横幅与外观设置不包含在回忆文件中；系统设备备份由你的系统设置决定。你主动发送支持邮件后，我们会收到发件地址、正文和附件，仅用于回复和处理请求；不再需要时删除或去标识化，依法需保留的除外，你可通过支持邮箱提出删除请求。支持网站与公共演出资料由阿里云服务器提供，访问时可能产生必要的技术日志。仅打开本页不会访问网站或发送邮件。") }
        }.navigationTitle("隐私政策")
    }
}

private struct CatalogGuide: View {
    var body: some View {
        List {
            Section("1. 整理演出表格") {
                Text("每场演出写一行，列出歌手、演出名称、日期、城市和场馆。同一天有两场时，分别写上场次或开演时间。也可以附上歌单和来源链接。")
                Text("只提供你有权使用的资料。把个人备忘、联系方式和票务订单等隐私信息从表格中移除。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("2. 请 AI 智能体制作") {
                Text("把表格和下面的要求交给 WorkBuddy、Codex 等智能体。长按可复制。")
                Text("请阅读 https://github.com/solar-42/fddm 的文件规范和打包工具，从表格中提取演出信息。保留同日不同场次，不要猜测缺失信息。请生成仅包含公开演出资料的 .nexttime 文件，用仓库工具校验后提供下载，并列出需要我核对的内容。")
                    .textSelection(.enabled)
                Link("查看 fddm 文件规范和示例", destination: URL(string: "https://github.com/solar-42/fddm")!)
            }
            Section("3. 导入 NextTime") {
                Text("下载并存入「文件」，在「设置」中轻点「导入 .nexttime 文件」。先核对预览，再确认导入。导入演出档案不会自动标记你去过这些现场。")
            }
        }.navigationTitle("制作歌手演出档案").navigationBarTitleDisplayMode(.inline)
    }
}

private struct SupportView: View {
    var body: some View {
        List {
            Section("开始记录") { Text("在回忆页新建一场演出。日期和场馆可以稍后补上。添加素材后，长按副本可以将它移到片段。") }
            Section("整理照片和链接") { Text("在回忆页点 +，从相册或文件选取素材，或粘贴 B 站分享文字。也可以从其他 App 的分享菜单选择 NextTime。能唯一匹配的完整视频链接会加入回忆，短链和照片请到「待整理」中选场。关联不代表到场。") }
            Section("交换文件") {
                Text("分享单场演出或几个片段，请用演出详情的分享入口。收到文件后，先存入「文件」，再从 NextTime 导入。")
                Text("在回忆页点右上角的更多按钮，选择多条或导出全部回忆。「全选当前结果」会保留先前的勾选；导出全部不受筛选限制。")
                Text("分享前请核对照片、视频和个人备忘。即使关闭备忘，片段文字和链接仍会保留。收到的回忆默认不导出。文件没有加密，请妥善保管。")
            }
            Section("换机恢复") {
                Text("在旧手机上导出全部回忆，点「导出并分享」，将文件存到新手机能访问的位置。请先整理未关联的素材，它们不在备份内。")
                Text("在新手机上用 NextTime 1.1.0 或更高版本导入文件，选择「恢复我的备份」并确认来源。已有回忆不会被覆盖。检查文字、照片和视频能否打开后，再清理旧手机。")
            }
            NavigationLink("制作歌手演出档案") { CatalogGuide() }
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
        if item.intake == nil && item.event == nil && store.journal.loadEvent(item.parentID) == nil {
            store.error = "请先恢复这个片段或素材所在的回忆。"; return
        }
        var restored = false
        if store.change({ restored = $0.restore(item, asCopy: asCopy) }), !restored {
            if item.intake != nil { store.error = "这项素材已在回忆或待整理中，无需重复恢复。" }
            else { conflict = item }
        }
    }
}
