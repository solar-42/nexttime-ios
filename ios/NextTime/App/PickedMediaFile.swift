import Foundation
#if os(iOS)
import CoreTransferable
import UniformTypeIdentifiers
#endif

#if os(iOS)
struct PickedMediaFile: Transferable {
    var url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in try owned(received.file) }
        FileRepresentation(importedContentType: .image) { received in try owned(received.file) }
    }
    static func owned(_ source: URL) throws -> Self {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picker-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(source.lastPathComponent)
        do { try FileManager.default.copyItem(at: source, to: url); return Self(url: url) }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
}
#endif
