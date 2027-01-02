import CryptoKit
import Foundation

/// Bounded on-disk cache of tracks the user explicitly chose to play from their own collection.
/// Layout: `<Album> [hash]/<NN> <Title>.<ext>`, so the playlist shows readable names and groups by album.
public actor BandcampCache {
    public static let defaultByteLimit: Int64 = 2 * 1_024 * 1_024 * 1_024

    public nonisolated let directory: URL
    private let byteLimit: Int64
    private var inFlight: [URL: Task<URL, Error>] = [:]

    public init(directory: URL, byteLimit: Int64 = BandcampCache.defaultByteLimit) {
        self.directory = directory
        self.byteLimit = byteLimit
    }

    public func location(for song: BandcampSong) -> URL {
        Self.location(for: song, in: directory)
    }

    public func file(for song: BandcampSong, using client: SubsonicClient) async throws -> URL {
        let destination = location(for: song)
        if FileManager.default.fileExists(atPath: destination.path) {
            if Self.isErrorPayload(destination) {
                try? FileManager.default.removeItem(at: destination)
            } else {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
                return destination
            }
        }
        if let running = inFlight[destination] { return try await running.value }
        let task = Task<URL, Error> {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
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
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for entry in entries { try FileManager.default.removeItem(at: entry) }
    }

    public func size() -> Int64 {
        cachedFiles().reduce(0) { $0 + $1.size }
    }

    // MARK: - Naming

    nonisolated static func location(for song: BandcampSong, in directory: URL) -> URL {
        let albumKey = song.albumId ?? song.album ?? song.id
        let hash = SHA256.hash(data: Data(albumKey.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
        let folder = "\(sanitized(song.album ?? "Bandcamp")) [\(hash)]"
        let disc = (song.discNumber ?? 1) > 1 ? "\(song.discNumber ?? 1)-" : ""
        let number = song.track.map { String(format: "%@%02d ", disc, $0) } ?? ""
        let name = number + sanitized(song.title)
        return directory.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("\(name).\(song.fileExtension)")
    }

    /// Server-supplied text reduced to a single safe path component.
    nonisolated static func sanitized(_ text: String) -> String {
        let blocked = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var cleaned = String(text.unicodeScalars.map { blocked.contains($0) ? "_" : Character($0) })
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.count > 80 { cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    /// Detects an error document that an older build stored in place of audio.
    nonisolated static func isErrorPayload(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 9)) ?? Data()
        return head == Data(#"{"error":"#.utf8)
    }

    // MARK: - Eviction

    private func cachedFiles() -> [(url: URL, size: Int64, modified: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return [] }
        var files: [(URL, Int64, Date)] = []
        for case let url as URL in walker where url.pathExtension != "part" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            files.append((url, Int64(size), values.contentModificationDate ?? .distantPast))
        }
        return files
    }

    private func evict(keeping keep: URL) {
        var files = cachedFiles()
        var total = files.reduce(0) { $0 + $1.size }
        files.sort { $0.modified < $1.modified }
        for file in files where total > byteLimit && file.url != keep {
            guard (try? FileManager.default.removeItem(at: file.url)) != nil else { continue }
            total -= file.size
            let folder = file.url.deletingLastPathComponent()
            if folder != directory, (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }
}
