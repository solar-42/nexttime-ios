import Foundation

/// Also compiled into the extension. No access to the journal, cookies or network.
public struct VideoLink: Codable, Sendable {
    public let url: String, title: String
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![a-zA-Z0-9_:/?=&.%-])https?://(?:(?:(?:www|m)\.)?bilibili\.com/video/BV[a-zA-Z0-9]{10}|b23\.tv/[a-zA-Z0-9_-]{1,128})/?(?:\?[^\s。，、！？】<>]*)?(?=$|[\s。，、！？】<>）)\]#])"#)

    public static func parse(_ text: String) -> Self? {
        guard text.utf8.count <= 8192, text.components(separatedBy: "://").count == 2 else { return nil }
        guard let hit = pattern.firstMatch(in:text, range:NSRange(text.startIndex..., in:text)),
              let range = Range(hit.range, in:text), let parts = URLComponents(string:String(text[range])) else { return nil }
        let path = parts.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        var url = (parts.host == "b23.tv" ? "https://b23.tv/" : "https://www.bilibili.com/") + path
        let pages = parts.queryItems?.filter { $0.name == "p" } ?? []
        if !pages.isEmpty {
            guard pages.count == 1, let page = pages[0].value.flatMap(Int.init), page > 0 else { return nil }
            if page > 1 { url += "?p=\(page)" }
        }
        let prefix = String(text[..<range.lowerBound])
        return Self(url: url, title: shareTitle(prefix) ?? fallbackTitle)
    }

    static let fallbackTitle = "B 站视频"

    // Only read the share caption, never a bracketed value inside the URL or its query.
    private static func shareTitle(_ caption: String, explicitTitle: Bool = false) -> String? {
        guard caption.utf8.count <= 8192, !caption.contains("://") else { return nil }
        var title = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = title.range(of: #"\s*[-–—_]\s*哔哩哔哩(?:_bilibili)?$"#, options: .regularExpression)
        if let suffix {
            title.removeSubrange(suffix)
        } else if !explicitTitle && !title.hasPrefix("【") {
            return nil
        }
        guard !title.contains(where: \.isNewline) else { return nil }
        // Remove only the outer share wrapper. The video itself may contain several 【tags】.
        if title.hasPrefix("【") {
            var depth = 0
            for i in title.indices {
                if title[i] == "【" { depth += 1 }
                if title[i] == "】" { depth -= 1 }
                guard depth == 0 else { continue }
                let tail = title[title.index(after: i)...]
                // Without a platform suffix, do not append a free-form note after the caption.
                let separateNote = suffix == nil && !explicitTitle && tail.first?.isWhitespace == true && !tail.contains("【")
                if tail.isEmpty || separateNote {
                    title = String(title[title.startIndex..<i].dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                break
            }
            guard depth == 0 else { return nil }
        }
        guard !title.isEmpty, title.count <= 180 else { return nil }
        return title
    }

    /// iOS can deliver the title and URL separately, or repeat a URL in multiple representations.
    public static func shared(_ values: [String], titles: [String] = []) -> Self? {
        let sources = values.filter { $0.contains("://") }
        let links = sources.compactMap(parse)
        guard let link = links.first, links.count == sources.count, links.allSatisfy({ $0.url == link.url }) else { return nil }
        let candidates = links.map(\.title).filter { $0 != fallbackTitle }
            + values.compactMap { shareTitle($0) }
            + titles.compactMap { shareTitle($0, explicitTitle: true) }
        return Self(url: link.url, title: candidates.max { $0.count < $1.count } ?? fallbackTitle)
    }
}

public struct ShareInbox: Sendable {
    public struct Receipt: Codable, Sendable {
        public let id: UUID, created: Date, link: VideoLink
    }
    public static var shared: Self? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.cc.solar42.nexttime").map(Self.init)
    }
    private let folder: URL
    public init(container: URL) { folder = container.appendingPathComponent("SharedLinks", isDirectory:true) }
    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
    public func save(_ link: VideoLink) throws {
        let receipt = Receipt(id:UUID(), created:Date(), link:link)
        try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:true)
        #if os(macOS)
        // Command-line Core tests must also work while the Mac is locked.
        let protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication
        #else
        let protection: Data.WritingOptions = .completeFileProtection
        #endif
        try JSONEncoder().encode(receipt).write(to: file(receipt.id), options: [.atomic, protection])
    }
    public func pending() throws -> [Receipt] {
        guard FileManager.default.fileExists(atPath:folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at:folder, includingPropertiesForKeys:nil, options:.skipsHiddenFiles)
        var results = [Receipt]()
        for url in files where url.pathExtension == "json" {
            guard let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) else { continue }
            let data = try Data(contentsOf:file(id))
            guard data.count <= 16384, let receipt = try? JSONDecoder().decode(Receipt.self, from:data), receipt.id == id,
                  receipt.link.title.count <= 180, VideoLink.parse(receipt.link.url)?.url == receipt.link.url else { continue }
            results.append(receipt)
        }
        return results.sorted { $0.created < $1.created }
    }
    public func acknowledge(_ receipt: Receipt) throws { try FileManager.default.removeItem(at:file(receipt.id)) }
    public func reset() throws {
        if FileManager.default.fileExists(atPath:folder.path) { try FileManager.default.removeItem(at:folder) }
    }
}
