import Foundation
import PlayerDomain
import Testing

@Test func cueUsesIndex01AndResetsAtEachFile() throws {
    let source = URL(fileURLWithPath: "/music/Album.cue")
    let data = Data("""
        REM GENRE "Atmospheric Black Metal"
        PERFORMER "Artist"
        TITLE "Album"
        FILE "Disc 1.flac" WAVE
          TRACK 01 AUDIO
            TITLE "Opening"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Middle"
            PERFORMER "Guest"
            INDEX 00 01:11:00
            INDEX 01 01:12:25
        FILE "Disc 2.wav" WAVE
          TRACK 03 AUDIO
            TITLE "Final"
            INDEX 01 00:00:00
        """.utf8)
    let entries = try PlaylistFile.parse(data, from: source, format: .cue)
    #expect(entries.allSatisfy { $0.cueTrack?.genre == "Atmospheric Black Metal" })
    #expect(entries.map(\.title) == ["Opening", "Middle", "Final"])
    #expect(entries.map { $0.url?.path } == ["/music/Disc 1.flac", "/music/Disc 1.flac", "/music/Disc 2.wav"])
    #expect(entries.map { $0.cueTrack?.startFrame } == [0, 5425, 0])
    #expect(entries.map { $0.cueTrack?.endFrame } == [5425, nil, nil])
    #expect(entries.allSatisfy { $0.cueTrack?.albumPerformer == "Artist" })
    #expect(entries.map { $0.cueTrack?.performer } == ["Artist", "Guest", "Artist"])
    #expect(entries.map { $0.cueTrack?.album } == ["Album", "Album", "Album"])
}

@Test func cueRejectsInvalidOrOverlappingIndexesAndDoesNotResolveRemoteFiles() throws {
    let source = URL(fileURLWithPath: "/music/Cue.cue")
    let prefix = "FILE \"https://example.test/file.flac\" WAVE\nTRACK 01 AUDIO\n"
    let remote = try PlaylistFile.parse(Data((prefix + "INDEX 01 00:00:00").utf8), from: source, format: .cue)
    #expect(remote.first?.url == nil)
    for body in ["INDEX 01 00:00:75", "INDEX 00 00:00:00",
                 "INDEX 01 00:01:00\nTRACK 02 AUDIO\nINDEX 01 00:00:00"] {
        #expect(throws: PlaylistFile.ReadError.malformed) {
            try PlaylistFile.parse(Data((prefix + body).utf8), from: source, format: .cue)
        }
    }
}

@Test func cueOnlyResolvesTheNamedSibling() throws {
    let cue = URL(fileURLWithPath: "/music/Album/Album.cue")
    for (path, expected) in [
        ("Album.flac", "/music/Album/Album.flac"),
        ("./Album.flac", "/music/Album/Album.flac"),
        ("../Other.flac", nil),
        ("Disc/Other.flac", nil),
        ("/tmp/Album.flac", nil)
    ] as [(String, String?)] {
        let data = Data("FILE \"\(path)\" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00".utf8)
        let tracks = try PlaylistFile.parse(data, from: cue, format: .cue)
        #expect(tracks.first?.url?.path == expected)
    }
}
