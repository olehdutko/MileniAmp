import Foundation
import PlayerDomain
import Testing

private let source = URL(fileURLWithPath: "/fixtures/lists/list.m3u8")

@Test func m3u8BOMRelativePathsAndNetworkDiagnostics() throws {
    let data = Data("\u{FEFF}#EXTM3U\r\n#EXTINF:42,Перший\r\n../music/a.wav\r\nmissing.wav\r\nhttps://example.invalid/radio\r\n".utf8)
    let result = try PlaylistFile.parse(data, from: source, format: .m3u8)
    #expect(result.map { $0.url?.path } == ["/fixtures/music/a.wav", "/fixtures/lists/missing.wav", nil])
    #expect(result[0].title == "Перший")
    #expect(result[0].duration == 42)
    #expect(result[1].duration == nil)
}

@Test func m3uUsesExplicitLegacyEncoding() throws {
    let bytes = try #require("пісня.wav\n".data(using: .windowsCP1251))
    #expect(throws: PlaylistFile.ReadError.invalidEncoding) {
        try PlaylistFile.parse(bytes, from: source, format: .m3u8, legacyEncoding: .windowsCP1251)
    }
    let result = try PlaylistFile.parse(bytes, from: source, format: .m3u, legacyEncoding: .windowsCP1251)
    #expect(result.first?.path == "пісня.wav")
}

@Test(arguments: [PlaylistFile.Format.m3u8, .pls])
func playlistRoundTripPreservesDuplicatesAndEscapesNewlines(_ format: PlaylistFile.Format) throws {
    let first = QueueEntry(url: URL(fileURLWithPath: "/fixtures/#one\ntrack.wav"),
                           title: "Перший\nFile3=unexpected.wav", duration: 12)
    let second = QueueEntry(url: first.url)
    let data = try PlaylistFile.export([first, second], format: format)
    let records = try PlaylistFile.parse(data, from: source, format: format)
    #expect(records.map { $0.url } == [first.url, second.url])
    #expect(records.map { $0.duration } == [12, nil])
    #expect(records[0].title == "Перший File3=unexpected.wav")
}

@Test func plsRejectsUnboundedIndicesAndKeepsOrderAndUnknownLengths() throws {
    let text = "[playlist]\nnumberofentries=2\nFILE2=second.wav\nLength2=-1\nFile1=first.wav\nLength1=5\n"
    let result = try PlaylistFile.parse(Data(text.utf8), from: source, format: .pls)
    #expect(result.map(\.path) == ["first.wav", "second.wav"])
    #expect(result.map(\.duration) == [5, nil])
    #expect(throws: PlaylistFile.ReadError.limitExceeded) {
        try PlaylistFile.parse(Data("File10001=bad.wav".utf8), from: source, format: .pls)
    }
    #expect(throws: PlaylistFile.ReadError.malformed) {
        try PlaylistFile.parse(Data("File1=a.wav\nFile1=b.wav".utf8), from: source, format: .pls)
    }
}

@Test(arguments: [PlaylistFile.Format.m3u, .m3u8, .pls])
func parsingAnAlreadyCancelledPlaylistStopsImmediately(_ format: PlaylistFile.Format) async {
    let content = format == .pls ? "[playlist]\nFile1=track.wav" : "#EXTM3U\ntrack.wav"
    let source = URL(fileURLWithPath: "/fixtures/playlist." + format.rawValue)
    let task = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try PlaylistFile.parse(Data(content.utf8), from: source, format: format)
    }
    await #expect(throws: CancellationError.self) {
        try await task.value
    }
}
