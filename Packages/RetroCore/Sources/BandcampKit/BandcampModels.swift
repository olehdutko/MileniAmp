import Foundation

public struct SubsonicCredentials: Codable, Equatable, Sendable {
    public var username: String
    public var password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public struct BandcampAlbum: Identifiable, Equatable, Sendable, Decodable {
    public let id: String
    public let name: String
    public let artist: String?
    public let songCount: Int?
    public let coverArt: String?

    public init(id: String, name: String, artist: String? = nil, songCount: Int? = nil, coverArt: String? = nil) {
        self.id = id
        self.name = name
        self.artist = artist
        self.songCount = songCount
        self.coverArt = coverArt
    }
}

public struct BandcampSong: Identifiable, Equatable, Sendable, Decodable {
    public let id: String
    public let title: String
    public let artist: String?
    public let album: String?
    public let albumId: String?
    public let track: Int?
    public let discNumber: Int?
    public let duration: TimeInterval?
    public let suffix: String?

    public init(id: String, title: String, artist: String? = nil, album: String? = nil, albumId: String? = nil,
                track: Int? = nil,
                discNumber: Int? = nil, duration: TimeInterval? = nil, suffix: String? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.albumId = albumId
        self.track = track
        self.discNumber = discNumber
        self.duration = duration
        self.suffix = suffix
    }

    /// Server-supplied suffix reduced to a short alphanumeric token, so it can never shape a path.
    public var fileExtension: String {
        let value = (suffix ?? "").lowercased()
        let valid = (1...5).contains(value.count) && value.unicodeScalars.allSatisfy {
            ("a"..."z").contains(Character($0)) || ("0"..."9").contains(Character($0))
        }
        return valid ? value : "audio"
    }
}

public struct BandcampSearchResult: Equatable, Sendable {
    public let albums: [BandcampAlbum]
    public let songs: [BandcampSong]
}
