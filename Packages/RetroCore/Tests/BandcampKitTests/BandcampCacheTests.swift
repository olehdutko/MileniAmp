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
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        XCTAssertEqual(url.pathExtension, "mp3")
        XCTAssertFalse(url.lastPathComponent.contains(".."))
        let again = try await cache.file(for: song, using: makeClient(transport))
        XCTAssertEqual(again, url)
        XCTAssertEqual(transport.downloads, 1, "second request must be served from the cache")
    }

    func testDownloadURLUsesDownloadEndpointOverHTTPS() async throws {
        let transport = FakeTransport(responses: [], download: Data([1]))
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        _ = try await cache.file(for: BandcampSong(id: "s1", title: "T", suffix: "flac"), using: makeClient(transport))
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url?.scheme, "https")
        XCTAssertEqual(request.url?.path, "/api/subsonic/rest/download")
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

    func testFailedDownloadLeavesNoPartialFile() async throws {
        let transport = FakeTransport(responses: [], download: nil)
        let cache = BandcampCache(directory: directory, byteLimit: 1_000)
        do {
            _ = try await cache.file(for: BandcampSong(id: "bad", title: "T", suffix: "mp3"), using: makeClient(transport))
            XCTFail("expected failure")
        } catch {}
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        XCTAssertTrue(contents.isEmpty)
    }
}
