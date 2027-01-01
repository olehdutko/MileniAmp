import Foundation

/// The playlist tooltip shows musical information, not format-specific service tags.
public enum PlaylistMetadataPresentation {
    private static let orderedKeys = [
        "artist", "album", "title", "album artist", "track number", "disc number",
        "genre", "date", "year", "composer", "comments", "duration",
        "approximate duration in seconds", "copyright"
    ]

    public static func rows(from details: [String: String]) -> [(key: String, value: String)] {
        orderedKeys.compactMap { key in
            guard let value = details[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return (key, value)
        }
    }
}
