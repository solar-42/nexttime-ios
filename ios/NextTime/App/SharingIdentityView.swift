import PhotosUI
import SwiftUI
import NextTimeReleaseCore

struct SharingIdentitySection: View {
    let store: Store
    @State private var name = ""
    @State private var avatar = AuthorAvatar()
    @State private var photo: PhotosPickerItem?
    @State private var choosingEmoji = false
    @State private var loading = false
    @State private var message = ""
    @State private var problem: String?

    var body: some View {
        Section {
            HStack(spacing: 16) {
                IdentityAvatar(avatar: avatar)
                VStack(alignment: .leading, spacing: 6) {
                    Text("我的昵称").font(.caption).foregroundStyle(.secondary)
                    TextField("听歌的人", text: $name)
                        .accessibilityLabel("我的昵称")
                        .textInputAutocapitalization(.never)
                        .onChange(of: name) { _, _ in message = "" }
                }
            }.padding(.vertical, 6)
            Button("选取 emoji") { choosingEmoji = true }.disabled(loading)
            PhotosPicker(selection: $photo, matching: .images) {
                Text("选取照片")
            }.disabled(loading)
            if loading { ProgressView("正在读取图片…") }
            Button("保存署名") {
                if store.change({ $0.updateSharingIdentity(name: name, avatar: avatar) }) {
                    name = store.journal.authorName
                    message = "已保存到本机"
                }
            }.disabled(loading)
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("分享署名") } footer: {
            Text("昵称最多 20 个字，留空使用「听歌的人」。昵称随回忆文件分享；头像仅保存在本机，不写入 .nexttime 文件。")
        }
        .onAppear {
            name = store.journal.authorName
            avatar = store.journal.authorAvatar ?? AuthorAvatar()
        }
        .task(id: photo) {
            guard let selected = photo else { return }
            guard store.beginFileOperation() else { return }
            loading = true; message = ""
            defer { loading = false; store.endFileOperation() }
            do {
                guard let data = try await selected.loadTransferable(type: Data.self) else {
                    throw AvatarImageError.unreadable
                }
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try AvatarImage.prepare(data)
                }.value
                try Task.checkCancellation()
                avatar.image = prepared
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            photo = nil
        }
        .sheet(isPresented: $choosingEmoji) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 58))], spacing: 14) {
                        ForEach(AvatarEmoji.options, id: \.0) { emoji, label in
                            Button {
                                avatar = AuthorAvatar(emoji: emoji)
                                message = ""; choosingEmoji = false
                            } label: {
                                Text(emoji).font(.system(size: 32))
                                    .frame(maxWidth: .infinity, minHeight: 58)
                                    .background(avatar.image == nil && avatar.emoji == emoji ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 14))
                            }
                            .accessibilityLabel(label)
                            .accessibilityAddTraits(avatar.image == nil && avatar.emoji == emoji ? .isSelected : [])
                        }
                    }.padding(20)
                }
                .navigationTitle("选择 emoji").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { choosingEmoji = false } } }
            }.presentationDetents([.medium, .large])
        }
        .alert("无法设置头像", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

}

struct IdentityAvatar: View {
    let avatar: AuthorAvatar
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let data = avatar.image, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(avatar.emoji).font(.system(size: size * 0.56)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.accentColor.opacity(0.09))
            }
        }.frame(width: size, height: size).clipShape(Circle())
            .accessibilityLabel(avatar.image == nil ? "头像：\(avatar.emoji)" : "已选择的照片头像")
    }
}

private enum AvatarEmoji {
    static let options = [("🌿", "一片绿叶"), ("🌙", "一弯月亮"), ("🌷", "一朵花"), ("🎧", "听歌的人"),
        ("🐱", "小猫"), ("😺", "笑脸猫"), ("😽", "亲亲猫"), ("🐈", "散步猫"),
        ("😊", "微笑"), ("🥰", "喜爱"), ("😎", "酷酷"), ("🤗", "拥抱"),
        ("🐶", "小狗"), ("🐰", "兔子"), ("🐼", "熊猫"), ("🦊", "狐狸"),
        ("🐻", "小熊"), ("🐧", "企鹅"), ("🦋", "蝴蝶"), ("🌻", "向日葵"),
        ("🍀", "幸运草"), ("⭐", "星星"), ("🌈", "彩虹"), ("🎵", "音符"), ("❤️", "爱心")]
}
