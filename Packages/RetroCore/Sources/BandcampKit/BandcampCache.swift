import CryptoKit
import Foundation

/// Bounded on-disk cache of tracks the user explicitly chose to play from their own collection.
public actor BandcampCache {
    public static let defaultByteLimit: Int64 = 2 * 1_024 * 1_024 * 1_024

    public nonisolated let directory: URL
    private let byteLimit: Int64
    private var inFlight: [URL: Task<URL, Error>] = [:]

    public init(directory: URL, byteLimit: Int64 = BandcampCache.defaultByteLimit) {
        self.directory = directory
        self.byteLimit = byteLimit
    }

    public func file(for song: BandcampSong, using client: SubsonicClient) async throws -> URL {
        let destination = directory.appendingPathComponent(Self.fileName(for: song))
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
            return destination
        }
        if let running = inFlight[destination] { return try await running.value }
        let directory = directory
        let task = Task<URL, Error> {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let partial = destination.appendingPathExtension("part")
            do {
                try await client.download(song, to: partial)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: partial, to: destination)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
            return destination
        }
        inFlight[destination] = task
        defer { inFlight[destination] = nil }
        let url = try await task.value
        evict(keeping: url)
        return url
    }

    public func clear() throws {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files { try FileManager.default.removeItem(at: file) }
    }

    public func size() -> Int64 {
        cachedFiles().reduce(0) { $0 + $1.size }
    }

    nonisolated static func fileName(for song: BandcampSong) -> String {
        let digest = SHA256.hash(data: Data(song.id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(digest).\(song.fileExtension)"
    }

    private func cachedFiles() -> [(url: URL, size: Int64, modified: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.filter { $0.pathExtension != "part" }.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), let size = values.fileSize else { return nil }
            return (url, Int64(size), values.contentModificationDate ?? .distantPast)
        }
    }

    private func evict(keeping keep: URL) {
        var files = cachedFiles()
        var total = files.reduce(0) { $0 + $1.size }
        files.sort { $0.modified < $1.modified }
        for file in files where total > byteLimit && file.url != keep {
            if (try? FileManager.default.removeItem(at: file.url)) != nil { total -= file.size }
        }
    }
}
