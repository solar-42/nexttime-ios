import SwiftUI
import NextTimeReleaseCore
import UniformTypeIdentifiers

@main struct NextTimeApp: App {
    @State private var store = Store()
    @State private var incoming = IncomingArchives()
    @AppStorage(JournalAppearance.key) private var appearance: JournalAppearance = .system
    @AppStorage(JournalPalette.key) private var palette: JournalPalette = .moss
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.loaded {
                    RootView(store: store, incoming: incoming)
                        .task { await store.refreshCatalog() }
                        .id(store.resetGeneration)
                }
                else if let problem = store.startupError {
                    ContentUnavailableView {
                        Label("打开本地回忆失败", systemImage: "exclamationmark.circle")
                    } description: { Text(problem) } actions: { Button("重试") { Task { await store.open() } } }
                } else { ProgressView(store.resetting ? "正在完成上次重置…" : "正在打开回忆") }
            }
            .environment(\.journalPalette, palette)
            .tint(palette.accent)
            .preferredColorScheme(appearance.colorScheme)
            .task { await store.open() }
            .onOpenURL { url in
                guard !store.resetting, store.startupError == nil else { return }
                do { try incoming.receive(url) }
                catch { store.error = error.localizedDescription }
            }
            .onChange(of: phase) { _, phase in if phase == .active, store.loaded {
                store.maintenance()
                Task { await store.refreshCatalog() }
            } }
        }
    }
}

private struct RootView: View {
    @Bindable var store: Store
    let incoming: IncomingArchives
    @State private var choosingFile = false
    @State private var reading = false
    @State private var verified: VerifiedArchive?
    @State private var activeRequestID: UUID?
    @State private var activeStaging: URL?
    @State private var presentationGate = ImportPresentationGate()

    var body: some View {
        TabView {
            NavigationStack { MemoriesView(store: store, importFile: pick) }
                .tabItem { Label("回忆", systemImage: "book.closed") }
            NavigationStack { FootprintsView(store: store) }
                .tabItem { Label("足迹", systemImage: "map") }
            NavigationStack { CatalogView(store: store, importFile: pick) }
                .tabItem { Label("演出", systemImage: "calendar") }
            NavigationStack { SettingsView(store: store, incoming: incoming, importFile: pick) }
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .disabled(store.resetting)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.nexttime]) { result in
            switch result {
            case .success(let url):
                guard !store.resetting else { return }
                do { try incoming.receive(url) }
                catch { store.error = error.localizedDescription }
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .overlay {
            if reading {
                ProgressView("正在校验文件…")
                    .padding(24).background(.regularMaterial, in: .rect(cornerRadius: 18))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.15))
            }
        }
        .background(ImportPresentationAnchor(gate: presentationGate).allowsHitTesting(false))
        .task(id: incoming.requests.first?.id) {
            guard let request = incoming.requests.first else { return }
            // Wait for startup, foreground activation and any editor/share sheet to finish.
            // A second file never replaces a preview or discards an unsaved editor.
            while choosingFile || store.error != nil || presentationGate.isBusy {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
            }
            guard !Task.isCancelled, !store.resetting else { return }
            await read(request)
        }
        .sheet(item: $verified, onDismiss: finishPreview) { archive in
            ImportPreview(store: store, archive: archive)
        }
        .alert("操作提示", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }

    private func pick() { if !reading && incoming.requests.isEmpty { choosingFile = true } }

    private func read(_ request: IncomingArchiveRequest) async {
        guard store.beginFileOperation() else { return }
        let generation = store.resetGeneration
        var holdsLease = true
        defer { if holdsLease { store.endFileOperation() } }
        reading = true
        activeRequestID = request.id
        let stage = store.work.appendingPathComponent(newID())
        defer { reading = false }
        do {
            let archive = try await Task.detached(priority: .userInitiated) {
                try request.read(staging: stage)
            }.value
            store.endFileOperation(); holdsLease = false
            // A sheet may have opened while validation was running. Never replace it.
            while !Task.isCancelled && generation == store.resetGeneration && !store.resetting && presentationGate.isBusy {
                try await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, generation == store.resetGeneration, !store.resetting else {
                if generation == store.resetGeneration && !store.resetting { try? FileManager.default.removeItem(at: stage) }
                activeRequestID = nil
                return
            }
            activeStaging = stage
            verified = archive
        } catch {
            if generation == store.resetGeneration && !store.resetting { try? FileManager.default.removeItem(at: stage) }
            guard !Task.isCancelled, generation == store.resetGeneration, !store.resetting else { return }
            store.error = error is ArchiveError ? error.localizedDescription : "无法读取所选文件。若文件存于云端，请先在「文件」中下载到本机。\n\(error.localizedDescription)"
            activeRequestID = nil
            incoming.finish(request.id)
        }
    }

    private func finishPreview() {
        if let activeStaging { try? FileManager.default.removeItem(at: activeStaging) }
        activeStaging = nil
        if let activeRequestID { incoming.finish(activeRequestID) }
        activeRequestID = nil
    }
}

extension UTType {
    static let nexttime = UTType(exportedAs: "cc.solar42.nexttime.archive", conformingTo: .data)
}
extension VerifiedArchive: @retroactive Identifiable { public var id: URL { staging } }

func webURL(_ value: String) -> URL? {
    guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host != nil,
          url.user == nil, url.password == nil else { return nil }
    return url
}

func eventSubtitle(_ fields: Fields) -> String {
    [fields.date, [fields.city, fields.venue].filter { !$0.isEmpty }.joined(separator: " · ")].filter { !$0.isEmpty }.joined(separator: "  ")
}
