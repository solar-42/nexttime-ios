import Foundation

/// Catalog downloads never include a private journal, user identity or arbitrary request URL.
public enum CatalogMirror {
    private static let root = URL(string: "https://fddm.pyln.fun/catalog/")!
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func update(from current: Catalog?) async throws -> Catalog? {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await update(from: current) { path, limit in
            // Paths are exact matches against locally generated, versioned names before any request.
            let url = root.appendingPathComponent(path)
            var request = URLRequest(url: url)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
                  http.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
            var data = Data()
            data.reserveCapacity(limit)
            for try await byte in bytes {
                guard data.count < limit else { throw ArchiveError.damaged }
                data.append(byte)
            }
            return data
        }
    }

    static func update(from current: Catalog?, read: @Sendable (String, Int) async throws -> Data) async throws -> Catalog? {
        let pointer = try await read("latest.json", 65536)
        let channel = try JSONDecoder().decode(CatalogChannel.self, from: pointer)
        try channel.validate()
        if let current {
            guard current.dataset == "fddm", let installed = current.version else { throw ArchiveError.unsupported }
            guard channel.releaseVersion >= installed else { throw ArchiveError.invalid("服务器版本较旧，已保留本机资料。") }
            if installed == channel.releaseVersion { return nil }
        }
        let release = try channel.release(await read(channel.manifest.path, channel.manifest.bytes))
        if let current, let delta = release.delta(current) {
            do {
                let patch = try await read(delta.path, delta.bytes)
                try Task.checkCancellation()
                return try release.catalog(patch, base: current)
            } catch is CancellationError { throw CancellationError() }
            catch let error as URLError where error.code == .cancelled { throw error }
            catch { /* An incomplete patch cannot replace the local copy. Retry with the full release. */ }
        }
        try Task.checkCancellation()
        let snapshot = try await read(release.snapshot.path, release.snapshot.bytes)
        try Task.checkCancellation()
        return try release.catalog(snapshot)
    }
}

public extension CatalogMirror {
    static func seed(in bundle: Bundle) throws -> Catalog? {
        guard let channelURL = bundle.url(forResource: "fddm-seed-channel", withExtension: "bin") else { return nil }
        let pointer = try Data(contentsOf: channelURL)
        guard NextTimeArchive.hash(pointer) == "528d7c76aea2689c97a56ac96ff71c5711d2a2a82ec9fac551a579ec0508b4e1",
              let manifest = bundle.url(forResource: "fddm-seed-manifest", withExtension: "bin"),
              let snapshot = bundle.url(forResource: "fddm-seed-snapshot", withExtension: "bin") else { throw ArchiveError.damaged }
        let channel = try JSONDecoder().decode(CatalogChannel.self, from: pointer)
        let release = try channel.release(Data(contentsOf: manifest))
        return try release.catalog(Data(contentsOf: snapshot))
    }
}
