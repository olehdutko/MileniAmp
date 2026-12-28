import Foundation
import PlayerDomain
import Testing

@Test func playlistGroupsFollowAdjacentFoldersAndAlbumTags() {
    let paths = ["A/01.wav", "A/02.wav", "A/03.wav", "A/04.wav", "B/01.wav", "B/02.wav", "A/05.wav"]
    let urls = paths.map { URL(fileURLWithPath: "/fixtures/" + $0) }
    let tags: [String: String] = [
        "A/01.wav": "Été", "A/02.wav": " ete ", "A/04.wav": "Winter",
        "B/01.wav": "Winter", "A/05.wav": "Winter"
    ]
    let indices = PlaylistGroups.indices(for: urls) { url in
        let key = url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
        return tags[key]
    }
    #expect(indices == [0, 0, 0, 1, 2, 2, 3])
    #expect(PlaylistGroups.indices(for: urls.reversed()) { _ in nil } == [0, 1, 1, 2, 2, 2, 2])
    #expect(PlaylistGroups.indices(for: []) { _ in nil }.isEmpty)
}
