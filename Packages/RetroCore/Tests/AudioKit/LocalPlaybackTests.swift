import AVFAudio
import Foundation
import PlayerDomain
import Testing
@testable import AudioKit

private let formats = [
    "silence.wav", "silence.aiff", "silence-aac.m4a", "silence-alac.m4a",
    "silence.flac", "silence.mp3"
]

@MainActor
@Suite(.serialized)
struct LocalPlaybackTests {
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
