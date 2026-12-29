import AVFAudio
import Foundation
import Network
import OSLog
import PlayerDomain
import SwiftCast

@MainActor
public final class GoogleCastOutput {
    public struct Device: Sendable, Identifiable {
        fileprivate let device: CastDevice
        public var id: String { device.id }
        public var name: String { device.name }
        var modelName: String? { device.modelName }
        var isAirScreen: Bool { modelName?.localizedCaseInsensitiveContains("AirScreen") == true }
    }

    public enum DiscoveryEvent: Sendable {
        case devices([Device]), unavailable
    }

    public enum Failure: Error {
        case network, media
    }

    public static func discover() -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            let browser = Task {
                for await result in CastDiscovery.events() {
                    switch result {
                    case let .devices(devices):
                        continuation.yield(.devices(devices.filter { !$0.isGroup }.map(Device.init)))
                    case .waiting, .failed:
                        continuation.yield(.unavailable)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in browser.cancel() }
        }
    }

    public let device: Device
    public var onEvent: ((Player.Event) -> Void)?
    private let client: CastClient
    private let media: MediaController
    private let local: NWEndpoint.Host
    private let peer: NWEndpoint.Host
    private var command: Task<Void, Never>?
    private var updates: Task<Void, Never>?
    private var statusPoll: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var server: CastFileServer?
    private var prepared: CastTrack?
    private static let log = Logger(subsystem: "org.mileniamp.cast", category: "playback")
    private var mediaDescription: MediaInformation?
    private var lastRequestedMediaURL: URL?
    private var sessionID: Int?
    private var lastPosition: TimeInterval = 0
    private var lastTimestamp = ContinuousClock.now
    private var playbackRate: Double = 0
    private var deferredSeek: TimeInterval?
    private var awaitingInitialPlay = false
    private var volume: Double = 1

    public var position: TimeInterval {
        let elapsed = lastTimestamp.duration(to: .now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return min(prepared?.duration ?? 0, lastPosition + playbackRate * seconds)
    }

    private init(device: Device, client: CastClient, media: MediaController,
                 local: NWEndpoint.Host, peer: NWEndpoint.Host) {
        self.device = device
        self.client = client
        self.media = media
        self.local = local
        self.peer = peer
        updates = Task { [weak self] in
            for await status in await media.statusUpdates() {
                guard let self else { return }
                self.receive(status)
            }
            guard let self, !Task.isCancelled, self.sessionID != nil else { return }
            let position = self.position
            self.clearMedia()
            self.onEvent?(.interrupted(self.generation, position))
        }
    }

    public static func connect(to device: Device) async throws -> GoogleCastOutput {
        let (local, peer, port) = try await endpoints(for: device.device.endpoint)
        try Task.checkCancellation()
        var configuration = CastClient.Configuration()
        configuration.requestTimeout = .seconds(5)
        let sender = "sender-" + UUID().uuidString
        let client = CastClient(host: peer.debugDescription, port: port.rawValue, senderID: sender,
                                configuration: configuration)
        do {
            try await client.connect()
            let media: MediaController
            if device.isAirScreen {
                let receiver = try await client.receiver.launch(.defaultMediaReceiver)
                media = try await client.mediaController(for: receiver)
            } else {
                media = try await client.launchMediaReceiver()
            }
            try Task.checkCancellation()
            return GoogleCastOutput(device: device, client: client, media: media, local: local, peer: peer)
        } catch {
            await client.disconnect()
            throw error
        }
    }

    static func endpoints(for endpoint: NWEndpoint) async throws -> (NWEndpoint.Host, NWEndpoint.Host, NWEndpoint.Port) {
        let parameters = NWParameters.tcp
        // Cast receivers fetch an HTTP URL on the same IPv4 LAN as the control connection.
        if let options = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            options.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        defer { connection.cancel() }
        let stream = AsyncStream<NWConnection.State> { continuation in
            connection.stateUpdateHandler = { continuation.yield($0) }
            connection.start(queue: .global(qos: .userInitiated))
        }
        return try await withThrowingTaskGroup(of: (NWEndpoint.Host, NWEndpoint.Host, NWEndpoint.Port).self) { group in
            group.addTask {
                for await state in stream {
                    switch state {
                    case .ready:
                        guard let path = connection.currentPath,
                              case let .hostPort(local, _) = path.localEndpoint,
                              case let .hostPort(peer, port) = path.remoteEndpoint,
                              case .ipv4 = local, case .ipv4 = peer else { throw Failure.network }
                        return (local, peer, port)
                    case let .failed(error): throw error
                    case .cancelled: throw CancellationError()
                    default: continue
                    }
                }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(6))
                throw Failure.network
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw Failure.network }
            return result
        }
    }

    func apply(_ effect: Player.Effect, generation: UInt64) {
        self.generation = generation
        let previous = command
        if case .volume(let value) = effect { volume = Double(value) }
        if case .stop = effect {
            previous?.cancel()
            clearMedia()
        } else if case .load = effect {
            previous?.cancel()
            clearMedia()
        }
        let level = volume
        command = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            do {
                try await self.perform(effect, volume: level)
            } catch {
                guard !Task.isCancelled, generation == self.generation else { return }
                Self.log.error("Cast playback command failed: \(String(describing: type(of: error)), privacy: .public)")
                switch effect {
                case .load, .play:
                    self.onEvent?(.failed(generation, .castMediaUnavailable))
                case .seek:
                    self.onEvent?(.failed(generation, .outputUnavailable))
                default:
                    self.onEvent?(.interrupted(generation, self.position))
                }
            }
        }
    }

    private func perform(_ effect: Player.Effect, volume: Double) async throws {
        switch effect {
        case let .load(entry, ticket):
            let preparation = Task.detached(priority: .userInitiated) { try CastTrack(entry: entry) }
            let track = try await withTaskCancellationHandler {
                try await preparation.value
            } onCancel: {
                preparation.cancel()
            }
            try Task.checkCancellation()
            let server = try CastFileServer(access: track.access, contentType: track.contentType, host: local, peer: peer)
            prepared = track
            self.server = server
            let url = try await server.start()
            try Task.checkCancellation()
            mediaDescription = MediaInformation(url: url, contentType: track.contentType,
                                                metadata: .musicTrack(title: entry.title ?? entry.url.deletingPathExtension().lastPathComponent),
                                                duration: track.duration)
            onEvent?(.loaded(ticket, track.duration))
        case let .seek(seconds, ticket):
            if sessionID != nil {
                let status = try await media.seek(to: seconds, resumeState: .playbackPause)
                try Task.checkCancellation()
                receive(status)
            }
            lastPosition = seconds
            lastTimestamp = .now
            playbackRate = 0
            onEvent?(.sought(ticket, seconds))
        case .play:
            if sessionID != nil {
                let status = try await media.play()
                try Task.checkCancellation()
                receive(status)
            } else {
                guard let description = mediaDescription else { throw Failure.media }
                let airScreen = device.isAirScreen
                deferredSeek = airScreen && lastPosition > 0 ? lastPosition : nil
                awaitingInitialPlay = true
                lastRequestedMediaURL = description.contentURL
                startStatusPoll()
                Self.log.notice("Sending track to Cast receiver")
                let start = !airScreen && lastPosition > 0 ? lastPosition : nil
                let status = try await media.load(description, autoplay: false, startTime: start)
                try Task.checkCancellation()
                guard status.idleReason != .error else { throw Failure.media }
                Self.log.notice("Cast receiver accepted the track: \(status.playerState.rawValue, privacy: .public)")
                receive(status)
            }
        case .pause:
            awaitingInitialPlay = false
            if sessionID != nil {
                let status = try await media.pause()
                try Task.checkCancellation()
                receive(status)
            }
        case .stop:
            if let url = lastRequestedMediaURL, await media.status?.media?.contentId == url.absoluteString {
                _ = try? await media.stop()
            }
            lastRequestedMediaURL = nil
        case .volume:
            if sessionID != nil { _ = try? await media.setStreamVolume(volume) }
        case .balance: break
        }
    }

    private func startStatusPoll() {
        statusPoll?.cancel()
        statusPoll = Task { [weak self, media] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                let status = try? await media.refreshStatus()
                guard let self, !Task.isCancelled, self.lastRequestedMediaURL != nil else { return }
                self.receive(status)
            }
        }
    }

    private func receive(_ status: MediaStatus?) {
        guard let status, let description = mediaDescription,
              lastRequestedMediaURL == description.contentURL else { return }
        if let content = status.media {
            guard content.contentId == description.contentId || content.contentURL == description.contentURL else { return }
            if status.playerState == .idle, status.idleReason == nil { return }
            sessionID = status.mediaSessionId
        } else {
            guard status.mediaSessionId == sessionID else { return }
        }
        if awaitingInitialPlay, status.playerState == .paused || status.playerState == .playing {
            startInitialPlayback(status: status, url: description.contentURL)
        }
        if status.playerState == .playing, let target = deferredSeek {
            deferredSeek = nil
            let media = self.media
            Task { [weak self] in
                let reply = try? await media.seek(to: target, resumeState: .playbackStart)
                self?.receive(reply)
            }
        }
        if (playbackRate > 0) != (status.playerState == .playing) || status.idleReason != nil {
            Self.log.notice("Cast media state: \(status.playerState.rawValue, privacy: .public)")
        }
        let previousPosition = position
        if let time = status.currentTime, time.isFinite { lastPosition = max(0, time) }
        else { lastPosition = previousPosition }
        lastTimestamp = .now
        playbackRate = status.playerState == .playing ? (status.playbackRate ?? 1) : 0
        switch status.idleReason {
        case .finished:
            self.sessionID = nil
            onEvent?(.ended(generation))
        case .error:
            self.sessionID = nil
            Self.log.error("Cast receiver could not play the audio stream")
            onEvent?(.failed(generation, .castMediaUnavailable))
        case .interrupted:
            self.sessionID = nil
            onEvent?(.interrupted(generation, position))
        default: break
        }
    }

    private func startInitialPlayback(status: MediaStatus, url: URL?) {
        awaitingInitialPlay = false
        let previous = command
        let expectedSession = status.mediaSessionId
        let shouldSetVolume = !device.isAirScreen || status.supportedMediaCommands?.contains(.streamVolume) == true
        command = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled,
                  self.sessionID == expectedSession, self.mediaDescription?.contentURL == url else { return }
            // A receiver can preserve the previous track's stream volume, including zero.
            if shouldSetVolume {
                _ = try? await self.media.setStreamVolume(self.volume)
            }
            guard status.playerState == .paused, !Task.isCancelled,
                  self.sessionID == expectedSession, self.mediaDescription?.contentURL == url else { return }
            let reply = try? await self.media.play()
            if !Task.isCancelled { self.receive(reply) }
        }
    }

    private func clearMedia() {
        statusPoll?.cancel()
        statusPoll = nil
        sessionID = nil
        deferredSeek = nil
        awaitingInitialPlay = false
        mediaDescription = nil
        server?.stop()
        server = nil
        prepared = nil
        lastPosition = 0
        playbackRate = 0
    }

    public func disconnect() {
        let previous = command
        previous?.cancel()
        command = nil
        updates?.cancel()
        updates = nil
        let requested = lastRequestedMediaURL
        lastRequestedMediaURL = nil
        clearMedia()
        Task { [media, client] in
            await previous?.value
            if let requested, await media.status?.media?.contentId == requested.absoluteString {
                _ = try? await media.stop()
            }
            await client.disconnect()
        }
    }
}

final class CastTrack: Sendable {
    let access: LocalFileAccess
    let contentType: String
    let duration: TimeInterval
    private let temporary: URL?

    init(entry: QueueEntry) throws {
        let source = try entry.openPlaybackAccess()
        let input = try AVAudioFile(forReading: source.url)
        guard let range = LocalPlayback.playableFrames(in: input, cueTrack: entry.cueTrack) else {
            throw GoogleCastOutput.Failure.media
        }
        let format = input.processingFormat
        duration = Double(range.count) / format.sampleRate
        let supported: [String: String] = [
            "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac",
            "flac": "audio/flac", "wav": "audio/wav", "ogg": "audio/ogg", "opus": "audio/ogg"
        ]
        if entry.cueTrack == nil, input.fileFormat.streamDescription.pointee.mFormatID != kAudioFormatAppleLossless,
           let mime = supported[source.url.pathExtension.lowercased()] {
            access = source
            contentType = mime
            temporary = nil
            return
        }

        guard format.channelCount > 0, format.channelCount <= 2,
              range.count <= (Int(UInt32.max) - 4_096) / (Int(format.channelCount) * 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
            throw GoogleCastOutput.Failure.media
        }
        let encodeAAC = [8_000.0, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
            .contains(format.sampleRate)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(encodeAAC ? "m4a" : "wav")
        do {
            var settings: [String: Any] = [
                AVFormatIDKey: encodeAAC ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount
            ]
            if encodeAAC { settings[AVEncoderBitRateKey] = 192_000 }
            else { settings[AVLinearPCMBitDepthKey] = 16 }
            let output = try AVAudioFile(forWriting: url, settings: settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            input.framePosition = range.lowerBound
            while input.framePosition < range.upperBound {
                try Task.checkCancellation()
                let remaining = range.upperBound - input.framePosition
                try input.read(into: buffer, frameCount: AVAudioFrameCount(min(remaining, Int64(buffer.frameCapacity))))
                guard buffer.frameLength > 0 else { throw GoogleCastOutput.Failure.media }
                try output.write(from: buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        access = LocalFileAccess(selectedURL: url)
        contentType = encodeAAC ? "audio/mp4" : "audio/wav"
        temporary = url
    }

    deinit {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }
}
