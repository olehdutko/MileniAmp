import Foundation
@testable import BandcampKit

final class FakeTransport: BandcampTransport, @unchecked Sendable {
    enum Response {
        case json(String)
        case status(Int)
    }

    private struct State {
        var queue: [Response]
        var requests: [URLRequest] = []
        var downloads = 0
    }

    private let state: NSLock = NSLock()
    private var storage: State
    private let downloadData: Data?

    init(responses: [Response], download: Data? = nil) {
        storage = State(queue: responses)
        downloadData = download
    }

    var requests: [URLRequest] { state.withLock { storage.requests } }
    var downloads: Int { state.withLock { storage.downloads } }

    func data(for request: URLRequest) async throws -> (Data, Int) {
        let next: Response? = state.withLock {
            storage.requests.append(request)
            return storage.queue.isEmpty ? nil : storage.queue.removeFirst()
        }
        switch next {
        case .none: throw URLError(.cannotConnectToHost)
        case let .json(text): return (Data(text.utf8), 200)
        case let .status(code): return (Data(), code)
        }
    }

    func download(for request: URLRequest, to destination: URL) async throws {
        state.withLock {
            storage.requests.append(request)
            storage.downloads += 1
        }
        guard let downloadData else { throw URLError(.networkConnectionLost) }
        try downloadData.write(to: destination)
    }
}
