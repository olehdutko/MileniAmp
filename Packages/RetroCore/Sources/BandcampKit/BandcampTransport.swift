import Foundation

/// Network seam so the client and cache are testable without a live Bandcamp account.
public protocol BandcampTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, Int)
    func download(for request: URLRequest, to destination: URL) async throws
}

/// Ephemeral session: no cookies, no credential storage, no URL cache.
public struct URLSessionTransport: BandcampTransport {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    public func data(for request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SubsonicError.invalidResponse }
        return (data, http.statusCode)
    }

    public func download(for request: URLRequest, to destination: URL) async throws {
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse else { throw SubsonicError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw SubsonicError.http(http.statusCode) }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}
