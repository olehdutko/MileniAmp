import Foundation
import Network
import OSLog
import PlayerDomain

@MainActor
final class CastFileServer {
    enum Failure: Error { case noAddress, unavailableFile }

    private let queue = DispatchQueue(label: "MileniAmp.CastMedia")
    private let listener: NWListener
    private static let log = Logger(subsystem: "org.mileniamp.cast", category: "media-server")
    private let peer: Data
    private var isServing = false
    private let host: NWEndpoint.Host
    private let resource: CastFileResource
    private var clients: [ObjectIdentifier: NWConnection] = [:]

    init(access: LocalFileAccess, contentType: String, host: NWEndpoint.Host, peer: NWEndpoint.Host) throws {
        let values = try access.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let length = values.fileSize, length > 0 else {
            throw Failure.unavailableFile
        }
        guard let peer = Self.ipv4Bytes(peer) else { throw Failure.noAddress }
        self.host = host
        self.peer = peer
        resource = CastFileResource(access: access, contentType: contentType, length: UInt64(length))
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: host, port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor in
                        self?.listenerChanged(state, continuation: continuation)
                    }
                }
                listener.start(queue: queue)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
    }

    private func listenerChanged(_ state: NWListener.State, continuation: CheckedContinuation<URL, any Error>) {
        guard listener.stateUpdateHandler != nil else { return }
        switch state {
        case .ready:
            listener.stateUpdateHandler = nil
            if let port = listener.port, let url = resource.url(host: host, port: port) {
                isServing = true
                continuation.resume(returning: url)
            } else {
                continuation.resume(throwing: Failure.noAddress)
            }
        case let .failed(error), let .waiting(error):
            listener.stateUpdateHandler = nil
            continuation.resume(throwing: error)
        case .cancelled:
            listener.stateUpdateHandler = nil
            continuation.resume(throwing: CancellationError())
        default: break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard clients.count < 8, isServing else {
            connection.cancel()
            return
        }
        guard case let .hostPort(host, _) = connection.endpoint, Self.ipv4Bytes(host) == peer else {
            Self.log.notice("Rejected audio request from a different peer")
            connection.cancel()
            return
        }
        Self.log.info("Accepted audio request from the Cast receiver")
        let id = ObjectIdentifier(connection)
        clients[id] = connection
        let resource = self.resource
        let queue = self.queue
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            switch state {
            case .ready:
                resource.receive(connection)
                queue.asyncAfter(deadline: .now() + 300) { [weak connection] in connection?.cancel() }
            case .failed, .cancelled:
                Task { @MainActor in self?.clients.removeValue(forKey: id) }
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private static func ipv4Bytes(_ host: NWEndpoint.Host) -> Data? {
        switch host {
        case let .ipv4(address): address.rawValue
        case let .name(name, _): IPv4Address(name)?.rawValue
        case .ipv6: nil
        @unknown default: nil
        }
    }

    func stop() {
        isServing = false
        listener.cancel()
        for connection in clients.values { connection.cancel() }
        clients.removeAll()
    }
}

private struct CastFileResource: Sendable {
    private static let log = Logger(subsystem: "org.mileniamp.cast", category: "media-http")
    let access: LocalFileAccess
    let contentType: String
    let length: UInt64
    let path: String

    init(access: LocalFileAccess, contentType: String, length: UInt64) {
        self.access = access
        self.contentType = contentType
        self.length = length
        let suffix = access.url.pathExtension.lowercased()
        let name = suffix.isEmpty ? "audio" : "audio." + suffix
        path = "/" + UUID().uuidString + "/" + UUID().uuidString + "/" + name
    }

    func url(host: NWEndpoint.Host, port: NWEndpoint.Port) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        switch host {
        case let .ipv4(address): components.host = address.debugDescription
        case let .ipv6(address): components.host = "[" + address.debugDescription + "]"
        default: return nil
        }
        components.port = Int(port.rawValue)
        components.path = path
        return components.url
    }

    func receive(_ connection: NWConnection, header: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, complete, error in
            guard error == nil, let data, header.count + data.count <= 16_384 else {
                connection.cancel()
                return
            }
            let request = header + data
            if let end = request.range(of: Data([13, 10, 13, 10])) {
                respond(to: String(decoding: request[..<end.lowerBound], as: UTF8.self), on: connection)
            } else if complete {
                connection.cancel()
            } else {
                receive(connection, header: request)
            }
        }
    }

    private func respond(to header: String, on connection: NWConnection) {
        let lines = header.components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        guard request.count == 3, request[1] == path else {
            send("404 Not Found", on: connection)
            return
        }
        guard request[0] == "GET" || request[0] == "HEAD" || request[0] == "OPTIONS" else {
            send("405 Method Not Allowed", on: connection)
            return
        }
        if request[0] == "OPTIONS" {
            send("204 No Content", on: connection)
            return
        }
        let rangeHeader = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
        let range = rangeHeader.flatMap { CastByteRange.parse(String($0.dropFirst(6)), length: length) }
        if rangeHeader != nil, range == nil {
            send("416 Range Not Satisfiable", headers: "Content-Range: bytes */\(length)\r\n", on: connection)
            return
        }
        let bytes = range ?? 0..<length
        var headers = "Content-Type: \(contentType)\r\nAccept-Ranges: bytes\r\n"
        if range != nil {
            headers += "Content-Range: bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(length)\r\n"
        }
        let status = range == nil ? "200 OK" : "206 Partial Content"
        let count = bytes.upperBound - bytes.lowerBound
        guard request[0] == "GET" else {
            send(status, headers: headers, count: count, on: connection)
            return
        }
        guard let file = try? FileHandle(forReadingFrom: access.url) else {
            send("404 Not Found", on: connection)
            return
        }
        do { try file.seek(toOffset: bytes.lowerBound) }
        catch { connection.cancel(); return }
        send(status, headers: headers, count: count, on: connection) {
            stream(file, remaining: count, on: connection)
        }
    }

    private func send(_ status: String, headers: String = "", count: UInt64 = 0, on connection: NWConnection,
                      body: (@Sendable () -> Void)? = nil) {
        let response = "HTTP/1.1 \(status)\r\n" + headers
            + "Content-Length: \(count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
            + "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: Range\r\n"
            + "Access-Control-Allow-Methods: GET, HEAD, OPTIONS\r\nAccess-Control-Allow-Private-Network: true\r\n"
            + "Access-Control-Expose-Headers: Content-Range, Accept-Ranges\r\n\r\n"
        Self.log.notice("Cast HTTP response: \(status, privacy: .public), \(count, privacy: .public) bytes")
        let context: NWConnection.ContentContext = body == nil ? .finalMessage : .defaultMessage
        connection.send(content: Data(response.utf8), contentContext: context, isComplete: true,
                        completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
            else if let body { body() }
            else { waitForPeerToClose(connection) }
        })
    }

    private func stream(_ file: FileHandle, remaining: UInt64, on connection: NWConnection) {
        guard remaining > 0,
              let bytes = try? file.read(upToCount: Int(min(remaining, 65_536))), !bytes.isEmpty else {
            connection.cancel()
            return
        }
        let rest = remaining - UInt64(bytes.count)
        let context: NWConnection.ContentContext = rest == 0 ? .finalMessage : .defaultMessage
        connection.send(content: bytes, contentContext: context, isComplete: true, completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
            else if rest > 0 { stream(file, remaining: rest, on: connection) }
            else { waitForPeerToClose(connection) }
        })
    }

    private func waitForPeerToClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in connection.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak connection] in connection?.cancel() }
    }
}

enum CastByteRange {
    static func parse(_ header: String, length: UInt64) -> Range<UInt64>? {
        let value = header.trimmingCharacters(in: .whitespaces)
        guard length > 0, value.hasPrefix("bytes=") else { return nil }
        let parts = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty, let suffix = UInt64(parts[1]), suffix > 0 {
            return (length - min(length, suffix))..<length
        }
        guard let start = UInt64(parts[0]), start < length else { return nil }
        if parts[1].isEmpty { return start..<length }
        guard let last = UInt64(parts[1]), last >= start else { return nil }
        return start..<(min(last, length - 1) + 1)
    }
}
