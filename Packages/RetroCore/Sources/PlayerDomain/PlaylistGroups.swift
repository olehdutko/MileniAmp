import Foundation

public enum PlaylistGroups {
    /// Number adjacent runs without reordering the underlying queue.
    public static func indices(for urls: [URL], album: (URL) -> String?) -> [Int] {
        indices(for: urls, url: { $0 }, album: album)
    }

    public static func indices<Entry>(for entries: [Entry], url: (Entry) -> URL, album: (Entry) -> String?) -> [Int] {
        var folder: URL?
        var knownAlbum: String?
        var group = -1
        return entries.map { entry in
            let nextFolder = url(entry).deletingLastPathComponent().standardizedFileURL
            let nextAlbum = album(entry).flatMap { raw -> String? in
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            }
            if folder != nextFolder {
                group += 1
                folder = nextFolder
                knownAlbum = nil
            } else if let nextAlbum, let knownAlbum, nextAlbum != knownAlbum {
                group += 1
            }
            if let nextAlbum { knownAlbum = nextAlbum }
            return group
        }
    }
}
