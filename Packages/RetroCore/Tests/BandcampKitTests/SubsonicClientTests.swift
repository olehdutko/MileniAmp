import XCTest
@testable import BandcampKit

final class SubsonicClientTests: XCTestCase {
    private func client(_ transport: FakeTransport, salt: String = "abc123") -> SubsonicClient {
        SubsonicClient(credentials: .init(username: "fan", password: "sesame"),
                       transport: transport, saltProvider: { salt })
    }

    func testTokenAuthenticationMatchesSubsonicSpec() async throws {
        // Subsonic docs example: md5("sesame" + "c19b2d") == "26719a1196d2a940705a59634eb18eab"
        let transport = FakeTransport(responses: [.json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)])
        try await client(transport, salt: "c19b2d").ping()
        let query = try XCTUnwrap(transport.requests.first?.url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        })
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        XCTAssertEqual(value("u"), "fan")
        XCTAssertEqual(value("t"), "26719a1196d2a940705a59634eb18eab")
        XCTAssertEqual(value("s"), "c19b2d")
        XCTAssertEqual(value("f"), "json")
        XCTAssertNil(value("p"), "plain password must never be sent with token auth")
        XCTAssertEqual(transport.requests.first?.url?.host, "bandcamp.com")
        XCTAssertEqual(transport.requests.first?.url?.path, "/api/subsonic/rest/ping")
    }

    func testRejectsNonHTTPSServer() async {
        let transport = FakeTransport(responses: [])
        let insecure = SubsonicClient(baseURL: URL(string: "http://bandcamp.com/api/subsonic")!,
                                      credentials: .init(username: "u", password: "p"), transport: transport)
        do {
            try await insecure.ping()
            XCTFail("expected insecureServer")
        } catch {
            XCTAssertEqual(error as? SubsonicError, .insecureServer)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFallsBackToEncodedPasswordOnlyWhenTokenAuthUnsupported() async throws {
        let transport = FakeTransport(responses: [
            .json(#"{"subsonic-response":{"status":"failed","error":{"code":41,"message":"token auth not supported"}}}"#),
            .json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)
        ])
        try await client(transport).ping()
        XCTAssertEqual(transport.requests.count, 2)
        let second = URLComponents(url: try XCTUnwrap(transport.requests[1].url), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(second?.first { $0.name == "p" }?.value, "enc:" + Data("sesame".utf8).map { String(format: "%02x", $0) }.joined())
        XCTAssertNil(second?.first { $0.name == "t" })
    }

    func testWrongCredentialsMapToAuthenticationFailed() async {
        let transport = FakeTransport(responses: [
            .json(#"{"subsonic-response":{"status":"failed","error":{"code":40,"message":"Wrong username or password"}}}"#)
        ])
        do {
            try await client(transport).ping()
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? SubsonicError, .authenticationFailed)
        }
    }

    func testParsesAlbumPageAndPaginationParameters() async throws {
        let body = #"""
        {"subsonic-response":{"status":"ok","albumList2":{"album":[
          {"id":"a1","name":"First","artist":"Band","songCount":2,"coverArt":"c1"},
          {"id":"a2","name":"Second","songCount":0}
        ]}}}
        """#
        let transport = FakeTransport(responses: [.json(body)])
        let albums = try await client(transport).albums(offset: 20, size: 10)
        XCTAssertEqual(albums.map(\.id), ["a1", "a2"])
        XCTAssertEqual(albums[0].artist, "Band")
        XCTAssertNil(albums[1].artist)
        let items = URLComponents(url: try XCTUnwrap(transport.requests[0].url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "type" }?.value, "alphabeticalByName")
        XCTAssertEqual(items.first { $0.name == "offset" }?.value, "20")
        XCTAssertEqual(items.first { $0.name == "size" }?.value, "10")
    }

    func testEmptyCollectionParsesAsEmptyList() async throws {
        let transport = FakeTransport(responses: [.json(#"{"subsonic-response":{"status":"ok","albumList2":{}}}"#)])
        let albums = try await client(transport).albums(offset: 0, size: 50)
        XCTAssertTrue(albums.isEmpty)
    }

    func testParsesAlbumSongsInTrackOrder() async throws {
        let body = #"""
        {"subsonic-response":{"status":"ok","album":{"id":"a1","name":"First","song":[
          {"id":"s2","title":"Two","track":2,"duration":61,"suffix":"flac","artist":"Band","album":"First"},
          {"id":"s1","title":"One","track":1,"suffix":"mp3"}
        ]}}}
        """#
        let transport = FakeTransport(responses: [.json(body)])
        let songs = try await client(transport).songs(inAlbum: "a1")
        XCTAssertEqual(songs.map(\.id), ["s1", "s2"])
        XCTAssertEqual(songs[1].duration, 61)
        XCTAssertEqual(songs[1].fileExtension, "flac")
    }

    func testSearchReturnsAlbumsAndSongs() async throws {
        let body = #"""
        {"subsonic-response":{"status":"ok","searchResult3":{
          "album":[{"id":"a1","name":"Hit","songCount":1}],
          "song":[{"id":"s9","title":"Hit Single","suffix":"mp3"}]}}}
        """#
        let transport = FakeTransport(responses: [.json(body)])
        let result = try await client(transport).search("hit")
        XCTAssertEqual(result.albums.map(\.id), ["a1"])
        XCTAssertEqual(result.songs.map(\.id), ["s9"])
    }

    func testMalformedResponseThrowsInvalidResponse() async {
        let transport = FakeTransport(responses: [.json("<html>nope</html>")])
        do {
            _ = try await client(transport).albums(offset: 0, size: 5)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? SubsonicError, .invalidResponse)
        }
    }

    func testHTTPErrorStatusIsReported() async {
        let transport = FakeTransport(responses: [.status(503)])
        do {
            try await client(transport).ping()
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? SubsonicError, .http(503))
        }
    }

    func testUnsafeFileExtensionIsDropped() {
        XCTAssertEqual(BandcampSong(id: "1", title: "t", suffix: "../../evil").fileExtension, "audio")
        XCTAssertEqual(BandcampSong(id: "1", title: "t", suffix: nil).fileExtension, "audio")
        XCTAssertEqual(BandcampSong(id: "1", title: "t", suffix: "M4A").fileExtension, "m4a")
    }
}

final class URLSessionTransportTests: XCTestCase {
    final class StubProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var contentType = "audio/mpeg"
        nonisolated(unsafe) static var body = Data()
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": Self.contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func transport() -> URLSessionTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSessionTransport(session: URLSession(configuration: configuration))
    }

    func testJSONBodyWithStatus200IsRejectedAsNotAudio() async {
        StubProtocol.contentType = "application/json; charset=UTF-8"
        StubProtocol.body = Data(#"{"error":true,"error_message":"bad version"}"#.utf8)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("bc-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: destination) }
        do {
            try await transport().download(for: URLRequest(url: URL(string: "https://bandcamp.com/x")!), to: destination)
            XCTFail("expected rejection")
        } catch {
            XCTAssertEqual(error as? SubsonicError, .invalidResponse)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testAudioBodyIsStored() async throws {
        StubProtocol.contentType = "audio/mpeg"
        StubProtocol.body = Data([0xFF, 0xFB, 0x90, 0x44])
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("bc-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: destination) }
        try await transport().download(for: URLRequest(url: URL(string: "https://bandcamp.com/x")!), to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), Data([0xFF, 0xFB, 0x90, 0x44]))
    }
}
