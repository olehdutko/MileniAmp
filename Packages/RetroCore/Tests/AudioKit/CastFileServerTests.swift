import AVFAudio
import Foundation
import Network
import PlayerDomain
import Testing
@testable import AudioKit

@MainActor
struct CastFileServerTests {
    @Test func servesOnlyTheSelectedResourceAndSupportsRangeRequests() async throws {
        let file = try #require(Bundle.module.url(forResource: "silence", withExtension: "wav", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: file)
        let address = NWEndpoint.Host.ipv4(try #require(IPv4Address("127.0.0.1")))
        let server = try CastFileServer(access: LocalFileAccess(selectedURL: file), contentType: "audio/wav",
                                        host: address, peer: .name("127.0.0.1", nil))
        defer { server.stop() }
        let url = try await server.start()
        let portNumber = try #require(url.port)
        let port = try #require(NWEndpoint.Port(rawValue: UInt16(portNumber)))
        let (local, peer, resolvedPort) = try await GoogleCastOutput.endpoints(for: .hostPort(host: address, port: port))
        #expect(local == address)
        #expect(peer == address)
        #expect(resolvedPort == port)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("bytes=3-21", forHTTPHeaderField: "Range")
        let (body, response) = try await session.data(for: request)
        let partial = try #require(response as? HTTPURLResponse)
        #expect(partial.statusCode == 206)
        #expect(partial.value(forHTTPHeaderField: "Content-Range") == "bytes 3-21/\(data.count)")
        #expect(body == data.subdata(in: 3..<22))

        request.httpMethod = "HEAD"
        let (empty, headResponse) = try await session.data(for: request)
        #expect(empty.isEmpty)
        #expect((headResponse as? HTTPURLResponse)?.statusCode == 206)

        let (_, otherResponse) = try await session.data(from: url.deletingLastPathComponent())
        #expect((otherResponse as? HTTPURLResponse)?.statusCode == 404)
    }

    @Test func castsOnlyTheSelectedCueSegment() throws {
        let file = try #require(Bundle.module.url(forResource: "silence", withExtension: "wav", subdirectory: "Fixtures"))
        let entry = QueueEntry(url: file, cueTrack: CueTrack(index: 2, startFrame: 6, endFrame: 18))
        let track = try CastTrack(entry: entry)
        #expect(track.access.url != file)
        #expect(track.contentType == "audio/mp4")
        let exported = try AVAudioFile(forReading: track.access.url)
        #expect(abs(Double(exported.length) / exported.processingFormat.sampleRate - 0.16) < 0.001)
    }

    @Test func parsesOpenAndSuffixRangesWithoutOverflow() {
        #expect(CastByteRange.parse("bytes=-3", length: 10) == 7..<10)
        #expect(CastByteRange.parse("bytes=8-", length: 10) == 8..<10)
        #expect(CastByteRange.parse("bytes=7-18446744073709551615", length: 10) == 7..<10)
        #expect(CastByteRange.parse("bytes=0-2,4-5", length: 10) == nil)
        #expect(CastByteRange.parse("bytes=10-", length: 10) == nil)
    }
}
