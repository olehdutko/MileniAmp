import AVFAudio
import AVFoundation
import Foundation
import PlayerDomain
import Testing
@testable import AudioKit

private let formats = [
    "silence.wav", "silence.aiff", "silence-aac.m4a", "silence-alac.m4a",
    "silence.flac", "silence.mp3"
]

private final class SlowStartGate: @unchecked Sendable {
    private let lock = NSLock()
    private let permit = DispatchSemaphore(value: 0)
    private var entered = false
    private var calls = 0

    var hasEntered: Bool { lock.withLock { entered } }
    func start(_ engine: AVAudioEngine) throws {
        let first = lock.withLock { () -> Bool in
            calls += 1
            entered = true
            return calls == 1
        }
        if first { permit.wait() }
        try engine.start()
    }
    func release() { permit.signal() }
}

@MainActor
@Suite(.serialized)
struct LocalPlaybackTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func switchingMatchedRateBackToMixerKeepsPlaying() async throws {
        guard let device = HALOutput.defaultDevice,
              HALOutput.supportsRate(44_100, device: device) else { return }
        let originalRate = HALOutput.nominalRate(device)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 132_300))
        buffer.frameLength = 132_300
        for channel in 0..<2 {
            buffer.floatChannelData?[channel].initialize(repeating: 0, count: 132_300)
        }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        do {
            let writer = try AVAudioFile(forWriting: url, settings: settings)
            try writer.write(from: buffer)
        }
        let track = QueueEntry(url: url)
        let backend = LocalAudioBackend()
        backend.setOutputMode(.matchSampleRate)
        let player = PlayerController(backend: backend)
        defer { player.perform { $0.stop() } }
        player.perform {
            $0.append([track])
            return $0.setVolume(0) + $0.open(track.id, autoplay: true)
        }
        try await waitUntil { backend.position > 0.025 }
        let before = backend.position
        player.switchOutput { backend.setOutputMode(.shared) }
        try await waitUntil { backend.position > before + 0.025 }
        try await Task.sleep(for: .milliseconds(450))
        #expect(backend.outputMode == .shared)
        #expect(HALOutput.nominalRate(device) == originalRate)
        #expect(player.state.failure == nil)
        #expect(player.state.phase == .playing)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func lateStartCannotReplaceNewTrack() async throws {
        let gate = SlowStartGate()
        let playback = LocalPlayback(engine: AVAudioEngine(), startEngine: { try gate.start($0) })
        let next = fixture("silence.flac")
        var startedURLs: [URL] = []
        playback.onStarted = { if let url = playback.url { startedURLs.append(url) } }
        defer { gate.release(); playback.unload() }
        try playback.open(fixture("silence.wav"))
        try playback.play()
        try await waitUntil { gate.hasEntered }
        try playback.open(next)
        try playback.play()
        gate.release()
        try await waitUntil { playback.position > 0.02 }
        #expect(playback.url == next)
        #expect(startedURLs == [next])
    }

    @Test(arguments: ["pause", "stop", "seek", "track", "output"])
    func slowStartCancellationDoesNotPlayStaleAudio(_ action: String) async throws {
        let gate = SlowStartGate()
        let engine = AVAudioEngine()
        let playback = LocalPlayback(engine: engine, startEngine: { try gate.start($0) })
        var started = 0
        playback.onStarted = { started += 1 }
        try playback.open(fixture("silence.wav"))
        try playback.play()
        defer { gate.release(); playback.unload() }
        try await waitUntil { gate.hasEntered }
        #expect(playback.isStarting)
        switch action {
        case "pause": playback.pause()
        case "stop": playback.stop()
        case "seek":
            try playback.seek(to: 0.2)
            playback.stop()
        case "track":
            try playback.open(fixture("silence.flac"))
            playback.stop()
        case "output":
            LocalAudioBackend(playback: playback).setOutputMode(.exclusive)
        default: break
        }
        gate.release()
        try await waitUntil { !playback.isStarting }
        #expect(started == 0)
        #expect(!engine.isRunning)
    }

    @Test func cueSliceClampsSeekingAndContinuesToFileEnd() throws {
        let playback = LocalPlayback()
        let url = fixture("silence.wav")
        try playback.open(url, cueTrack: CueTrack(index: 1, startFrame: 6, endFrame: 18))
        #expect(abs(playback.duration - 0.16) < 0.001)
        try playback.seek(to: 3)
        #expect(playback.position == playback.duration)
        try playback.open(url, cueTrack: CueTrack(index: 2, startFrame: 18, endFrame: nil))
        #expect(abs(playback.duration - 0.26) < 0.001)
        #expect(playback.position == 0)
        #expect(throws: LocalPlayback.PlaybackError.unsupportedAudio) {
            try playback.open(url, cueTrack: CueTrack(index: 3, startFrame: 75, endFrame: nil))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func cueSegmentsAdvanceWithinTheSameFile() async throws {
        let playback = LocalPlayback()
        let player = PlayerController(backend: LocalAudioBackend(playback: playback))
        defer { player.perform { $0.stop() } }
        let url = fixture("silence.wav")
        let first = QueueEntry(url: url, cueTrack: CueTrack(index: 1, startFrame: 0, endFrame: 15))
        let second = QueueEntry(url: url, cueTrack: CueTrack(index: 2, startFrame: 15, endFrame: nil))
        player.perform {
            $0.append([first, second])
            return $0.setVolume(0) + $0.open(first.id, autoplay: true)
        }
        try await waitUntil { playback.hasFollowing }
        try await waitUntil { player.state.active?.id == second.id }
        #expect(abs((player.state.active?.duration ?? 0) - 0.3) < 0.001)
        #expect(player.state.phase == .playing)
        try await waitUntil { player.state.phase == .stopped }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func airPlayPlayerUsesCueBoundsAndReturnsToLocalEngine() async throws {
        let engine = AVAudioEngine()
        let playback = LocalPlayback(engine: engine)
        let backend = LocalAudioBackend(playback: playback)
        defer { playback.unload() }
        try playback.open(fixture("silence.wav"), cueTrack: CueTrack(index: 2, startFrame: 9, endFrame: 32))
        playback.setVolume(0)
        try playback.seek(to: 0.06)
        backend.setAirPlayEnabled(true)
        #expect(playback.position == 0.06)
        let item = try #require(backend.airPlayPlayer.currentItem)
        #expect(abs(item.forwardPlaybackEndTime.seconds - 32.0 / 75) < 0.001)
        try playback.play()
        try await waitUntil { playback.position > 0.08 }
        playback.pause()
        let pausedAt = playback.position
        #expect(backend.airPlayPlayer.currentTime().seconds >= 0.20)
        #expect(!engine.isRunning)
        backend.setAirPlayEnabled(false)
        #expect(backend.airPlayPlayer.currentItem == nil)
        #expect(playback.position == pausedAt)
        #expect(playback.state == .paused)
        try playback.play()
        try await waitUntil { engine.isRunning }
        try await waitUntil { playback.state == .finished }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func airPlayPlayerAdvancesQueueAtCueBoundary() async throws {
        let playback = LocalPlayback()
        let backend = LocalAudioBackend(playback: playback)
        let player = PlayerController(backend: backend)
        defer { player.perform { $0.stop() } }
        let url = fixture("silence.wav")
        let first = QueueEntry(url: url, cueTrack: CueTrack(index: 1, startFrame: 6, endFrame: 19))
        let second = QueueEntry(url: url, cueTrack: CueTrack(index: 2, startFrame: 19, endFrame: nil))
        backend.setAirPlayEnabled(true)
        player.perform {
            $0.append([first, second])
            return $0.setVolume(0) + $0.open(first.id, autoplay: true)
        }
        try await waitUntil { player.state.active?.id == second.id }
        #expect(player.state.phase == .playing)
        try await waitUntil { player.state.phase == .stopped }
        #expect(backend.airPlayPlayer.currentItem == nil)
    }

    @Test(arguments: formats)
    func opensAndDecodesFixture(_ name: String) throws {
        let url = fixture(name)
        let playback = LocalPlayback()
        try playback.open(url)
        #expect(playback.state == .ready)
        #expect(abs(playback.duration - 0.5) < 0.1)
        #expect(playback.position == 0)

        let file = try AVAudioFile(forReading: url)
        let info = try #require(playback.fileInfo)
        #expect(info.sampleRate == file.processingFormat.sampleRate)
        #expect(info.channelCount == file.processingFormat.channelCount)
        if name == "silence.wav" { #expect(info.bitRate.map { $0 > 0 } == true) }
        playback.unload()
        #expect(playback.fileInfo == nil)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
        try file.read(into: pcm)
        #expect(pcm.frameLength == 1024)
    }

    @Test
    func invalidOpenPreservesCurrentFile() throws {
        let playback = LocalPlayback()
        let url = fixture("silence.wav")
        try playback.open(url)
        let invalidURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data("invalid wave header".utf8).write(to: invalidURL)
        defer { try? FileManager.default.removeItem(at: invalidURL) }
        #expect(throws: (any Error).self) { try playback.open(invalidURL) }
        #expect(playback.url == url)
        #expect(playback.state == .ready)
    }

    @Test
    func seekClampsAndStopResetsWithoutAnAudioDevice() throws {
        let playback = LocalPlayback()
        try playback.open(fixture("silence.wav"))
        try playback.seek(to: 10)
        #expect(playback.position == playback.duration)
        try playback.seek(to: .nan)
        #expect(playback.position == playback.duration)
        try playback.seek(to: -10)
        #expect(playback.position == 0)
        try playback.seek(to: 0.2)
        #expect(playback.position == 0.2)
        #expect(playback.state == .ready)
        playback.stop()
        #expect(playback.position == 0)
        #expect(playback.state == .stopped)
    }

    @Test
    func compatibleSegmentsRenderWithAtMostOneFrameAtTheBoundary() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let length: AVAudioFrameCount = 4_800
        let files = try [Float(0.25), -0.25].enumerated().map { index, value in
            let url = folder.appendingPathComponent("\(index).wav")
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length))
            buffer.frameLength = length
            let channels = try #require(buffer.floatChannelData)
            for channel in 0..<Int(format.channelCount) {
                channels[channel].initialize(repeating: value, count: Int(length))
            }
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let writer = try AVAudioFile(forWriting: url, settings: settings)
            try writer.write(from: buffer)
            return url
        }

        func render(gain: Float, volume: Double) throws -> [Float] {
            let engine = AVAudioEngine()
            let playback = LocalPlayback(engine: engine)
            defer { playback.stop() }
            try playback.open(files[0])
            playback.setInputGain(gain)
            playback.setVolume(volume)
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            try engine.start()
            try playback.play()
            #expect(playback.enqueueFollowing(files[1]))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
            var samples: [Float] = []
            for _ in 0..<22 {
                let status = try engine.renderOffline(512, to: buffer)
                if status == .success, let channel = buffer.floatChannelData?[0] {
                    samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                }
            }
            return samples
        }

        let samples = try render(gain: 0, volume: 1)
        let peak = try #require(samples.max())
        let withGain = try #require(render(gain: 6.0206, volume: 1).max())
        let withBoth = try #require(render(gain: 6.0206, volume: 0.25).max())
        #expect(abs(withGain / peak - 2) < 0.001)
        #expect(abs(withBoth / withGain - 0.25) < 0.001)
        let positive = try #require(samples.lastIndex { $0 > 0.1 })
        let negative = try #require(samples.dropFirst(positive + 1).firstIndex { $0 < -0.1 })
        #expect(negative - positive <= 2)
        #expect(samples.filter { $0 > 0.1 }.count == Int(length))
        #expect(samples.filter { $0 < -0.1 }.count == Int(length))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func compatibleTrackPromotionKeepsTheEngineRunningAndResetsPosition() async throws {
        let engine = AVAudioEngine()
        let playback = LocalPlayback(engine: engine)
        let player = PlayerController(backend: LocalAudioBackend(playback: playback))
        defer { player.perform { $0.stop() } }
        let track = fixture("silence.wav")
        let tracks = (0..<3).map { _ in QueueEntry(url: track) }
        player.perform {
            $0.append(tracks)
            return $0.open(tracks[0].id, autoplay: true) + $0.setVolume(0)
        }
        try await waitUntil { playback.hasFollowing }
        try await waitUntil { player.state.active?.id == tracks[1].id }
        #expect(engine.isRunning)
        #expect(playback.hasFollowing)
        #expect(player.state.phase == .playing)
        #expect(playback.position < 0.35)
        try await waitUntil { player.state.active?.id == tracks[2].id }
        #expect(engine.isRunning)
        try await waitUntil { player.state.phase == .stopped }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func removingScheduledSuccessorDoesNotPlayIt() async throws {
        let playback = LocalPlayback()
        let player = PlayerController(backend: LocalAudioBackend(playback: playback))
        defer { player.perform { $0.stop() } }
        let tracks = (0..<3).map { _ in QueueEntry(url: fixture("silence.wav")) }
        var played = Set<UUID>()
        player.onChange = {
            if let id = player.state.active?.id { played.insert(id) }
        }
        defer { player.onChange = nil }
        player.perform {
            $0.append(tracks)
            return $0.setVolume(0) + $0.open(tracks[0].id, autoplay: true)
        }
        try await waitUntil { playback.position > 0.025 }
        player.perform { $0.remove([tracks[1].id]); return [] }
        #expect(playback.hasFollowing)
        try await waitUntil { player.state.phase == .stopped }
        #expect(played == [tracks[0].id, tracks[2].id])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func devicePlaybackPauseSeekStopAndCompletion() async throws {
        let playback = LocalPlayback()
        defer { playback.stop() }
        try playback.open(fixture("silence.wav"))
        try playback.play()
        try await waitUntil { playback.position > 0.02 }
        let settings = try #require(EqualizerSettings(preamp: 6, gains: Array(repeating: -2, count: 10)))
        let beforeEQ = playback.position
        playback.setEqualizer(settings, enabled: true)
        playback.setEqualizer(settings, enabled: false)
        playback.setEqualizer(playback.eqSettings, enabled: true)
        #expect(playback.isEQEnabled)
        #expect(playback.eqSettings == settings)
        #expect(playback.state == .playing)
        #expect(playback.position >= beforeEQ)
        playback.pause()
        let pausedAt = playback.position
        try await Task.sleep(for: .milliseconds(40))
        #expect(playback.state == .paused)
        #expect(playback.position == pausedAt)
        try playback.seek(to: 0.15)
        #expect(playback.position == 0.15)
        #expect(playback.state == .paused)
        try playback.play()
        try await waitUntil { playback.position > 0.17 }
        playback.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(playback.position == 0)
        #expect(playback.state == .stopped)

        for name in formats {
            try playback.open(fixture(name))
            try playback.play()
            try await waitUntil { playback.state == .finished }
            #expect(playback.position == playback.duration)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func routerAdvancesRealAudioAndStopsAtQueueEnd() async throws {
        let player = PlayerController(backend: LocalAudioBackend())
        defer { player.perform { $0.stop() } }
        let first = QueueEntry(url: fixture("silence.wav"))
        let second = QueueEntry(url: fixture("silence.flac"))
        player.perform {
            $0.append([first, second])
            return $0.open(first.id, autoplay: true)
        }
        #expect(player.state.phase == .playing)
        try await waitUntil { player.state.active?.id == second.id }
        #expect(player.state.phase == .playing)
        try await waitUntil { player.state.phase == .stopped }
        #expect(player.state.active?.id == second.id)
        #expect(player.state.position == 0)
        #expect(player.state.entries.count == 2)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func visualizationUsesLiveTapAndDisablingDoesNotStopPlayback() async throws {
        let playback = LocalPlayback()
        defer { playback.stop() }
        try playback.open(fixture("silence.wav"))
        try playback.play()
        playback.setVisualizationMode(.spectrum)
        var frame: [Float]?
        try await waitUntil {
            if frame == nil { frame = playback.takeVisualization() }
            return frame != nil
        }
        #expect(frame == Array(repeating: 0, count: AudioVisualization.bandCount))
        playback.setVisualizationMode(.off)
        #expect(playback.takeVisualization() == nil)
        #expect(playback.state == .playing)
        playback.pause()
        playback.setVisualizationMode(.waveform)
        #expect(playback.takeVisualization() == nil)
        try playback.seek(to: 0.1)
        #expect(playback.takeVisualization() == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETROAMP_TEST_AUDIO_OUTPUT"] == "1"))
    func configurationChangeAndSleepKeepPositionAndNeverStartAfterStop() async throws {
        let engine = AVAudioEngine()
        let playback = LocalPlayback(engine: engine)
        let backend = LocalAudioBackend(playback: playback)
        let player = PlayerController(backend: backend)
        defer { player.perform { $0.stop() } }
        let first = QueueEntry(url: fixture("silence.wav"))
        let next = QueueEntry(url: fixture("silence.flac"))
        player.perform {
            $0.append([first, next])
            return $0.open(first.id, autoplay: true)
        }
        try await waitUntil { playback.position > 0.03 }
        let measured = playback.position

        // Simulate the documented AVAudioEngine notification after the engine stops.
        engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        try await waitUntil { player.state.failure == .outputInterrupted }
        #expect(player.state.phase == .paused)
        #expect(playback.state == .outputInterrupted)
        #expect(player.state.position >= measured)
        #expect(player.state.active?.id == first.id)
        try await Task.sleep(for: .milliseconds(550))
        #expect(player.state.phase == .paused)
        #expect(!engine.isRunning)

        let interruptedAt = player.state.position
        player.perform { $0.play() }
        try await waitUntil { playback.position > interruptedAt + 0.02 }
        #expect(player.state.phase == .playing)

        backend.prepareForSleep()
        #expect(player.state.phase == .paused)
        #expect(player.state.position > interruptedAt)
        #expect(!engine.isRunning)

        player.perform { $0.stop() }
        backend.prepareForSleep()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        try await Task.sleep(for: .milliseconds(550))
        #expect(player.state.phase == .stopped)
        #expect(player.state.position == 0)
        #expect(player.state.active?.id == first.id)
        #expect(playback.state == .empty)
        #expect(!engine.isRunning)
    }

    private func fixture(_ name: String) -> URL {
        Bundle.module.bundleURL.appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }
}
