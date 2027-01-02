import XCTest
@testable import BandcampKit

final class BandcampCacheTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("bc-cache-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeClient(_ transport: FakeTransport) -> SubsonicClient {
        SubsonicClient(credentials: .init(username: "fan", password: "pw"), transport: transport, saltProvider: { "s" })
    }

    func testDownloadWritesFileWithHashedNameAndReusesIt() async throws {
        let transport = FakeTransport(responses: [], download: Data("AUDIO".utf8))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        let song = BandcampSong(id: "../../etc/passwd", title: "T", suffix: "mp3")
        let url = try await cache.file(for: song, using: makeClient(transport))
        XCTAssertEqual(try Data(contentsOf: url), Data("AUDIO".utf8))
        XCTAssertTrue(url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/"),
                      "a hostile song id must never leave the cache directory")
        XCTAssertEqual(url.pathExtension, "mp3")
        XCTAssertFalse(url.path.contains(".."))
        let again = try await cache.file(for: song, using: makeClient(transport))
        XCTAssertEqual(again, url)
        XCTAssertEqual(transport.downloads, 1, "second request must be served from the cache")
    }

    func testDownloadURLUsesStreamEndpointOverHTTPS() async throws {
        let transport = FakeTransport(responses: [], download: Data([1]))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        _ = try await cache.file(for: BandcampSong(id: "s1", title: "T", suffix: "flac"), using: makeClient(transport))
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url?.scheme, "https")
        XCTAssertEqual(request.url?.path, "/api/subsonic/rest/stream")
    }

    func testEvictsOldestFilesBeyondByteLimit() async throws {
        let transport = FakeTransport(responses: [], download: Data(repeating: 7, count: 40))
        let cache = BandcampCache(directory: directory, byteLimit: 100)
        var urls: [URL] = []
        for index in 0..<3 {
            let url = try await cache.file(for: BandcampSong(id: "s\(index)", title: "T", suffix: "mp3"),
                                           using: makeClient(transport))
            // Distinct modification times give a deterministic eviction order.
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1_000 + index))],
                                                  ofItemAtPath: url.path)
            urls.append(url)
        }
        // 4 × 40 B exceeds the 100 B limit: the oldest file must be evicted, never the one just downloaded.
        let newest = try await cache.file(for: BandcampSong(id: "s3", title: "T", suffix: "mp3"), using: makeClient(transport))
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newest.path))
    }

    func testClearRemovesOnlyCacheContents() async throws {
        let transport = FakeTransport(responses: [], download: Data([1, 2]))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        let url = try await cache.file(for: BandcampSong(id: "x", title: "T", suffix: "mp3"), using: makeClient(transport))
        try await cache.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path), "directory itself is kept")
    }

    func testFileNamesAreReadableAndGroupedByAlbum() async throws {
        let transport = FakeTransport(responses: [], download: Data("AUDIO".utf8))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        let first = try await cache.file(for: BandcampSong(id: "t:1", title: "Al'entrada / Del Temps", album: "Gryphon",
                                                           albumId: "a:9", track: 1, suffix: "mp3"), using: makeClient(transport))
        let second = try await cache.file(for: BandcampSong(id: "t:2", title: "Second", album: "Gryphon",
                                                            albumId: "a:9", track: 2, suffix: "mp3"), using: makeClient(transport))
        XCTAssertEqual(first.lastPathComponent, "01 Al'entrada _ Del Temps.mp3")
        XCTAssertEqual(second.lastPathComponent, "02 Second.mp3")
        XCTAssertEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent(),
                       "tracks of one album share a folder so the playlist groups them")
        XCTAssertTrue(first.deletingLastPathComponent().lastPathComponent.hasPrefix("Gryphon"))
    }

    func testCachedErrorPayloadIsDiscardedAndDownloadedAgain() async throws {
        let transport = FakeTransport(responses: [], download: Data("REALAUDIO".utf8))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        let song = BandcampSong(id: "t:1", title: "Song", album: "Album", albumId: "a:1", track: 1, suffix: "mp3")
        let target = await cache.location(for: song)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"error":true,"error_message":"bad version"}"#.utf8).write(to: target)
        let url = try await cache.file(for: song, using: makeClient(transport))
        XCTAssertEqual(try Data(contentsOf: url), Data("REALAUDIO".utf8))
        XCTAssertEqual(transport.downloads, 1)
    }

    func testFailedDownloadLeavesNoPartialFile() async throws {
        let transport = FakeTransport(responses: [], download: nil)
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        do {
            _ = try await cache.file(for: BandcampSong(id: "bad", title: "T", suffix: "mp3"), using: makeClient(transport))
            XCTFail("expected failure")
        } catch {}
        let files = FileManager.default.enumerator(atPath: directory.path)?.allObjects as? [String] ?? []
        XCTAssertTrue(files.allSatisfy { !$0.hasSuffix(".part") }, "partial files must not survive a failed download")
    }
}
