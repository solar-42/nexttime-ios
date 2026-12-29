import Foundation

/// Restore from verified staging files on the same volume. Only links created by
/// this invocation belong to the transaction; existing local copies are never replaced.
public struct LibraryFiles {
    private var links: [URL: URL] = [:]
    public init() {}

    public mutating func add(_ source: URL, at destination: URL) throws {
        if let previous = links[destination], previous != source { throw ArchiveError.damaged }
        links[destination] = source
    }

    public func commit(_ save: () throws -> Void) throws {
        let fm = FileManager.default
        var created = [URL](), directories = Set<URL>()
        do {
            for (destination, source) in links {
                if fm.fileExists(atPath: destination.path) { continue }
                let folder = destination.deletingLastPathComponent()
                if !fm.fileExists(atPath: folder.path) {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true); directories.insert(folder)
                }
                try fm.linkItem(at: source, to: destination); created.append(destination)
            }
            try save()
        } catch {
            for file in created { try? fm.removeItem(at: file) }
            for folder in directories where (try? fm.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                try? fm.removeItem(at: folder)
            }
            throw error
        }
    }
}
