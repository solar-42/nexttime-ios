import Foundation

/// Erases only NextTime-owned data inside an explicitly supplied app container.
/// The marker survives failures so startup can finish the reset before reading old data.
public struct LocalDataReset: Sendable {
    public let container: URL
    public var root: URL { container.appendingPathComponent("Library/Application Support/NextTime") }
    private var marker: URL { container.appendingPathComponent("Library/.nexttime-reset-pending") }
    private var files: FileManager { .default }
    public var isPending: Bool { files.fileExists(atPath: marker.path) }

    public init(container: URL) { self.container = container.standardizedFileURL.resolvingSymlinksInPath() }

    public func begin(confirmation: String) throws {
        guard confirmation == "重置" else { throw ArchiveError.invalid("请输入“重置”以确认删除。") }
        try validatePaths()
        try files.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("NextTime local reset v1".utf8).write(to: marker, options: .atomic)
    }

    public func eraseAndCreateEmptyJournal() throws -> Journal {
        guard isPending else { throw ArchiveError.invalid("尚未确认重置，未删除任何资料。") }
        try validatePaths()
        try removeIfPresent(root)
        for path in ["Documents", "Library/Caches", "tmp"] {
            let directory = container.appendingPathComponent(path)
            guard files.fileExists(atPath: directory.path) else { continue }
            // removeItem unlinks child symlinks; it does not follow their targets.
            for child in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try removeIfPresent(child)
            }
        }
        for path in ["", "PhotoJobs", "Blobs", "Archives", "Work"] {
            try files.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let fresh = Journal()
        try JSONEncoder().encode(fresh).write(to: root.appendingPathComponent("Journal.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return fresh
    }

    /// Call only after preferences and in-memory state have also been reset.
    public func finish() throws {
        try validatePaths()
        if isPending { try files.removeItem(at: marker) }
    }

    private func removeIfPresent(_ url: URL) throws {
        do { try files.removeItem(at: url) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            // System frameworks may remove their own temporary files after enumeration.
            // A missing descendant is NOT proof that removal of its parent completed.
            // Fail closed (retain the marker) unless the requested target itself is gone.
            if (try? files.attributesOfItem(atPath: url.path)) != nil { throw error }
            do { _ = try files.attributesOfItem(atPath: url.path) }
            catch let check as NSError where check.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(check.code) { return }
            throw error
        }
    }

    private func validatePaths() throws {
        guard container.isFileURL, container.path != "/" else {
            throw ArchiveError.invalid("NextTime 应用数据目录无效，已停止重置。")
        }
        for path in ["", "Library", "Library/Application Support", "Library/Application Support/NextTime", "Documents", "Library/Caches", "tmp"] {
            let url = container.appendingPathComponent(path)
            do {
                let attributes = try files.attributesOfItem(atPath: url.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw ArchiveError.invalid("数据目录异常（\(path)），已停止重置；请勿修改 App 的存储目录。")
                }
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                continue
            }
        }
    }
}
