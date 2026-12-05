import Foundation

public enum BannerPage: String, CaseIterable, Identifiable, Sendable {
    case memories, footprints, catalog
    public var id: Self { self }
    public var title: String {
        switch self { case .memories: "回忆"; case .footprints: "足迹"; case .catalog: "演出" }
    }
}

/// Local presentation preferences, deliberately separate from Journal and .nexttime exports.
public struct BannerStorage: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    private func file(_ page: BannerPage) -> URL { directory.appendingPathComponent(page.rawValue + ".jpg") }
    public func load(_ page: BannerPage) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file(page).path) else { return nil }
        return try Data(contentsOf: file(page))
    }
    public func save(_ data: Data, for page: BannerPage) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(page), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    public func remove(_ page: BannerPage) throws {
        guard FileManager.default.fileExists(atPath: file(page).path) else { return }
        try FileManager.default.removeItem(at: file(page))
    }
}
