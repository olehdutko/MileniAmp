import PlayerDomain
import Testing

@Test func playlistTooltipKeepsReadableFieldsAndOmitsServiceTags() {
    let rows = PlaylistMetadataPresentation.rows(from: [
        "title": "Letter to the Unborn",
        "artist": "Lamb of God",
        "album": "New American Gospel",
        "genre": "Metal",
        "track number": "4",
        "duration": "2 min, 56 sec",
        "comments": "  ",
        "com.apple.itunes.artists": "Lamb of God",
        "com.apple.itunes.asin": "B000EQ47MM",
        "com.apple.itunes.cdtoc": String(repeating: "E+96+5638+", count: 40),
        "com.apple.itunes.musicbrainz album id": "eac5f641-5302-4f78-8d20-326d1269a6f9"
    ])

    #expect(rows.map(\.key) == ["artist", "album", "title", "track number", "genre", "duration"])
    #expect(rows.map(\.value) == [
        "Lamb of God", "New American Gospel", "Letter to the Unborn", "4", "Metal", "2 min, 56 sec"
    ])
}
