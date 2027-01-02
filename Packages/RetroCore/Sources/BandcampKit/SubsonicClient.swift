import CryptoKit
import Foundation

public enum SubsonicError: Error, Equatable, Sendable {
    case insecureServer
    case authenticationFailed
    case invalidResponse
    case http(Int)
    case server(code: Int, message: String)
}

/// Minimal OpenSubsonic client for the Bandcamp fan collection (read-only).
public struct SubsonicClient: Sendable {
    public static let bandcampServer = URL(string: "https://bandcamp.com/api/subsonic")!
    private static let apiVersion = "1.16.1"
    private static let clientName = "MileniAmp"

    private let baseURL: URL
    private let credentials: SubsonicCredentials
    private let transport: any BandcampTransport
    private let saltProvider: @Sendable () -> String

    public init(baseURL: URL = SubsonicClient.bandcampServer, credentials: SubsonicCredentials,
                transport: any BandcampTransport = URLSessionTransport(),
                saltProvider: @escaping @Sendable () -> String = SubsonicClient.randomSalt) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.transport = transport
        self.saltProvider = saltProvider
    }

    public static func randomSalt() -> String {
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    public func ping() async throws {
        _ = try await call("ping")
    }

    public func albums(offset: Int, size: Int) async throws -> [BandcampAlbum] {
        let root = try await call("getAlbumList2", [
            .init(name: "type", value: "alphabeticalByName"),
            .init(name: "offset", value: String(max(0, offset))),
            .init(name: "size", value: String(max(1, min(500, size))))
        ])
        return try root.decode(AlbumListPayload.self, key: "albumList2").album ?? []
    }

    public func songs(inAlbum id: String) async throws -> [BandcampSong] {
        let root = try await call("getAlbum", [.init(name: "id", value: id)])
        let songs = try root.decode(AlbumPayload.self, key: "album").song ?? []
        return songs.enumerated().sorted { lhs, rhs in
            let left = (lhs.element.discNumber ?? 1, lhs.element.track ?? Int.max, lhs.offset)
            let right = (rhs.element.discNumber ?? 1, rhs.element.track ?? Int.max, rhs.offset)
            return left < right
        }.map(\.element)
    }

    public func search(_ query: String) async throws -> BandcampSearchResult {
        let root = try await call("search3", [
            .init(name: "query", value: query),
            .init(name: "artistCount", value: "0"),
            .init(name: "albumCount", value: "50"),
            .init(name: "songCount", value: "100")
        ])
        let payload = try root.decode(SearchPayload.self, key: "searchResult3")
        return BandcampSearchResult(albums: payload.album ?? [], songs: payload.song ?? [])
    }

    /// Bandcamp's beta does not implement `download` (it answers HTTP 200 + "bad version"); `stream` works.
    public func download(_ song: BandcampSong, to destination: URL) async throws {
        let request = try makeRequest("stream", [.init(name: "id", value: song.id), .init(name: "format", value: "raw")],
                                      tokenAuth: true)
        try await transport.download(for: request, to: destination)
    }

    // MARK: - Request plumbing

    private func call(_ endpoint: String, _ items: [URLQueryItem] = []) async throws -> Envelope {
        do {
            return try await perform(endpoint, items, tokenAuth: true)
        } catch SubsonicError.server(code: 41, _) {
            // Server cannot verify salted tokens; retry once with the hex-encoded password (HTTPS only).
            return try await perform(endpoint, items, tokenAuth: false)
        }
    }

    private func perform(_ endpoint: String, _ items: [URLQueryItem], tokenAuth: Bool) async throws -> Envelope {
        let request = try makeRequest(endpoint, items, tokenAuth: tokenAuth)
        let (data, status) = try await transport.data(for: request)
        guard (200..<300).contains(status) else { throw SubsonicError.http(status) }
        guard let envelope = try? JSONDecoder().decode(ResponseEnvelope.self, from: data) else {
            throw SubsonicError.invalidResponse
        }
        let root = envelope.response
        guard root.status == "ok" else {
            if let error = root.error {
                if error.code == 40 { throw SubsonicError.authenticationFailed }
                throw SubsonicError.server(code: error.code, message: error.message ?? "")
            }
            throw SubsonicError.invalidResponse
        }
        return Envelope(data: data)
    }

    private func makeRequest(_ endpoint: String, _ items: [URLQueryItem], tokenAuth: Bool) throws -> URLRequest {
        guard baseURL.scheme?.lowercased() == "https" else { throw SubsonicError.insecureServer }
        var components = URLComponents(url: baseURL.appendingPathComponent("rest/\(endpoint)"),
                                       resolvingAgainstBaseURL: false)
        var query: [URLQueryItem] = [.init(name: "u", value: credentials.username)]
        if tokenAuth {
            let salt = saltProvider()
            let digest = Insecure.MD5.hash(data: Data((credentials.password + salt).utf8))
            query.append(.init(name: "t", value: digest.map { String(format: "%02x", $0) }.joined()))
            query.append(.init(name: "s", value: salt))
        } else {
            query.append(.init(name: "p", value: "enc:" + Data(credentials.password.utf8).map { String(format: "%02x", $0) }.joined()))
        }
        query += [.init(name: "v", value: Self.apiVersion), .init(name: "c", value: Self.clientName),
                  .init(name: "f", value: "json")] + items
        components?.queryItems = query
        // URLComponents leaves "+" literal, which servers decode as a space.
        let encodedQuery = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        guard let url = components?.url else { throw SubsonicError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("MileniAmp", forHTTPHeaderField: "User-Agent")
        return request
    }
}

// MARK: - Wire format

private struct ResponseEnvelope: Decodable {
    struct Root: Decodable {
        struct Failure: Decodable { let code: Int; let message: String? }
        let status: String
        let error: Failure?
    }
    let response: Root
    enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
}

private struct AlbumListPayload: Decodable { let album: [BandcampAlbum]? }
private struct AlbumPayload: Decodable { let song: [BandcampSong]? }
private struct SearchPayload: Decodable { let album: [BandcampAlbum]?; let song: [BandcampSong]? }

private struct Envelope {
    let data: Data

    func decode<Payload: Decodable>(_ type: Payload.Type, key: String) throws -> Payload {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = object["subsonic-response"] as? [String: Any] else { throw SubsonicError.invalidResponse }
        // A collection without entries may omit the payload key entirely.
        let value = root[key] ?? [String: Any]()
        guard JSONSerialization.isValidJSONObject(value),
              let bytes = try? JSONSerialization.data(withJSONObject: value),
              let payload = try? JSONDecoder().decode(type, from: bytes) else { throw SubsonicError.invalidResponse }
        return payload
    }
}
