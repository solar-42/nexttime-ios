import Foundation
import Observation

/// Owns the security scope from delivery until the preview has been dismissed.
/// The caller's file is read-only and is never removed or changed.
public final class IncomingArchiveRequest: Identifiable, Sendable {
    public let id = UUID()
    public let url: URL
    private let scoped: Bool

    fileprivate init(url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }

    public func read(staging: URL) throws -> VerifiedArchive {
        var coordinationError: NSError?
        var result: Result<VerifiedArchive, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { local in
            result = Result {
                let values = try local.resourceValues(forKeys: [.isRegularFileKey])
                guard values.isRegularFile == true else { throw ArchiveError.invalid("请选择 .nexttime 文件，而不是文件夹。") }
                return try NextTimeArchive.read(local, staging: staging)
            }
        }
        if let result { return try result.get() }
        throw coordinationError ?? ArchiveError.invalid("无法打开文件。若文件存于云端，请在「文件」中先下载到本机。") as NSError
    }
}

/// Lives above the loaded-store view so a cold-launch file is not dropped.
@MainActor @Observable public final class IncomingArchives {
    public private(set) var requests: [IncomingArchiveRequest] = []
    public init() {}

    public func receive(_ url: URL) throws {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil,
              url.pathExtension.lowercased() == "nexttime" else {
            throw ArchiveError.invalid("仅支持本机 .nexttime 文件，不支持通过网址导入。")
        }
        guard !requests.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        guard requests.count < 8 else { throw ArchiveError.invalid("待处理文件较多，请完成当前导入后再发送。") }
        requests.append(IncomingArchiveRequest(url: url))
    }

    public func finish(_ id: UUID) {
        guard requests.first?.id == id else { return }
        requests.removeFirst()
    }

    public func removeAll() { requests.removeAll() }
}
