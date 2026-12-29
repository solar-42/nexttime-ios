import NextTimeReleaseCore
import SwiftUI

struct ExportRequest: Identifiable {
    let id = UUID()
    let selection: LibrarySelection
    var all: Bool { if case .all = selection { return true }; return false }
}

struct LibraryExportView: View {
    let store: Store, request: ExportRequest
    @Environment(\.dismiss) private var dismiss
    @State private var options = LibraryOptions()
    @State private var name: String
    @State private var package: LibraryPackage?
    @State private var previewOptions: LibraryOptions?
    @State private var preparing = false
    @State private var percent = 0
    @State private var error: String?
    @State private var retry = 0
    @State private var shared: SharedFiles?
    @State private var operation: Task<Void, Never>?
    @State private var snapshot: Journal

    init(store: Store, request: ExportRequest) {
        self.store = store; self.request = request; _snapshot = State(initialValue: store.journal)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        _name = State(initialValue: (request.all ? "NextTime全部回忆-" : "NextTime回忆-") + formatter.string(from: .now))
    }

    private var fileName: String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.lowercased().hasSuffix(".nexttime") { base.removeLast(9) }
        return safeName(base) + ".nexttime"
    }
    private var receivedOnly: Bool { request.all && snapshot.events.isEmpty && !options.received }
    private var preview: LibraryPackage? { previewOptions == options ? package : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if receivedOnly {
                        Text("你还没有自己的回忆。如需导出朋友的分享，请打开「包含收到的回忆」。")
                    } else if let preview {
                        LabeledContent("回忆", value: "\(preview.count) 条")
                        LabeledContent("素材（去重后）", value: "\(preview.mediaCount) 项")
                        LabeledContent("预计大小", value: ByteCountFormatter.string(fromByteCount: preview.bytes, countStyle: .file))
                    } else if error == nil { ProgressView("正在核对回忆和素材…") }
                } footer: {
                    if request.all { Text("包含全部回忆，不受搜索或筛选条件限制。") }
                    if let preview, preview.standaloneCount > 0 {
                        Text("其中 \(preview.standaloneCount) 场来自没有发布版本的手动档案。保留演出资料，恢复后需重新关联原档案。")
                    }
                }
                Section("文件名") {
                    HStack {
                        TextField("文件名", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Text(".nexttime").foregroundStyle(.secondary)
                    }
                    if name + ".nexttime" != fileName { Text("将保存为 \(fileName)").font(.footnote) }
                }
                Section {
                    Toggle("包含照片和视频", isOn: $options.media)
                    Toggle("包含个人备忘", isOn: $options.notes)
                    Toggle("包含收到的回忆", isOn: $options.received)
                        .disabled(!snapshot.received.contains { request.selection.includes($0.localEventID) })
                } footer: {
                    VStack(alignment: .leading, spacing: 5) {
                        if options.received {
                            Text(request.all ? "收到的回忆会保留原作者和来源，包括未关联的回忆。" : "只包含与所选场次关联的回忆，保留原作者和来源。")
                        }
                        Text("关闭个人备忘仍会保留片段文字和链接。文件不含头像、本人昵称、横幅、偏好、最近删除和待整理队列。")
                        Text("这是回忆备份，不是整机备份。请用 NextTime 1.1.0 或更高版本打开。文件未加密，请只分享给信任的人。")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red); Button("重试") { if preview == nil { retry += 1 } else { share() } } }
                }
            }
            .task(id: options) { await calculate() }
            .id(retry)
            .disabled(preparing)
            .safeAreaInset(edge: .bottom) {
                Group {
                    if preparing {
                        HStack(spacing: 16) {
                            ProgressView("正在生成文件… \(percent)%", value: Double(percent), total: 100).monospacedDigit()
                            Button("取消生成") { operation?.cancel() }
                        }
                    } else {
                        Button("导出并分享", systemImage: "square.and.arrow.up", action: share)
                            .buttonStyle(JournalActionStyle(prominent: true))
                            .disabled(preview == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding().background(.bar)
            }
            .navigationTitle(request.all ? "导出全部回忆" : "导出回忆").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(preparing) } }
        }
        .interactiveDismissDisabled(preparing)
        .sheet(item: $shared) { package in
            SystemShare(urls: package.items).onDisappear { try? FileManager.default.removeItem(at: package.directory) }
        }
    }

    private func calculate() async {
        let options = options, selection = request.selection, journal = snapshot
        error = nil; package = nil
        guard !receivedOnly else { return }
        do {
            try await Task.sleep(for: .milliseconds(150))
            let job = Task.detached(priority: .userInitiated) { try journal.libraryPackage(selection: selection, options: options) }
            let plan = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            previewOptions = options; package = plan
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func share() {
        guard let plan = preview, !preparing, store.beginFileOperation() else { return }
        preparing = true; percent = 0; error = nil
        let directory = store.work.appendingPathComponent(newID()), file = directory.appendingPathComponent(fileName)
        let urls = store.exportURLs(selection: request.selection, options: options)
        operation = Task {
            defer { preparing = false; store.endFileOperation(); operation = nil }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let job = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    try plan.write(to: file, progress: { value in
                        Task { @MainActor in percent = max(percent, value) }
                    }) { digest in
                        guard let url = urls[digest], FileManager.default.fileExists(atPath: url.path) else {
                            throw ArchiveError.invalid("部分素材副本缺失。请检查素材，或关闭照片和视频后重试。")
                        }
                        return url
                    }
                }
                try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                try Task.checkCancellation()
                guard store.change({ $0.knownExports = Array(Set($0.knownExports).union(plan.memoryIDs)).sorted() }) else {
                    throw ArchiveError.invalid("无法保存导出记录，请检查设备存储后重试。")
                }
                shared = SharedFiles(directory: directory, items: [file])
            } catch {
                try? FileManager.default.removeItem(at: directory)
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
