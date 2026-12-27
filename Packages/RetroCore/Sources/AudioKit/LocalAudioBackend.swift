import Foundation
import PlayerDomain

@MainActor
public final class LocalAudioBackend: PlaybackBackend {
    public var position: TimeInterval { playback.position }
    public var onEvent: ((Player.Event) -> Void)?

    public var fileInfo: LocalPlayback.FileInfo? { playback.fileInfo }

    public var eqSettings: EqualizerSettings { playback.eqSettings }
    public var isEQEnabled: Bool { playback.isEQEnabled }
    public var availableEQBands: [Bool] { playback.availableEQBands }

    public func setEqualizer(_ settings: EqualizerSettings, enabled: Bool) {
        playback.setEqualizer(settings, enabled: enabled)
    }

    public func takePeak() -> Float { playback.takePeak() }

    public func setPeakMeterVisible(_ visible: Bool) { playback.setPeakMeterVisible(visible) }

    public func setVisualizationMode(_ mode: VisualizationMode) { playback.setVisualizationMode(mode) }

    public func takeVisualization() -> [Float]? { playback.takeVisualization() }

    private let playback: LocalPlayback
    private var currentAccess: LocalFileAccess?
    private var generation: UInt64 = 0

    public convenience init() {
        self.init(playback: LocalPlayback())
    }

    init(playback: LocalPlayback) {
        self.playback = playback
        playback.onEnd = { [weak self] in
            guard let self else { return }
            self.onEvent?(.ended(self.generation))
        }
        playback.onOutputInterrupted = { [weak self] seconds in
            guard let self else { return }
            self.onEvent?(.interrupted(self.generation, seconds))
        }
    }

    public func prepareForSleep() {
        playback.interruptOutput()
    }

    public func apply(_ effect: Player.Effect, generation: UInt64) -> Player.Event? {
        self.generation = generation
        switch effect {
        case let .load(entry, ticket):
            releaseCurrentFile()
            do {
                let access = try entry.openPlaybackAccess()
                try playback.open(access.url)
                currentAccess = access
                return .loaded(ticket, playback.duration)
            } catch {
                return .failed(ticket, .fileUnavailable)
            }
        case let .seek(seconds, ticket):
            playback.pause()
            do {
                try playback.seek(to: seconds)
                return .sought(ticket, playback.position)
            } catch {
                return .failed(ticket, .outputUnavailable)
            }
        case .play:
            do {
                try playback.play()
            } catch {
                return .failed(generation, .outputUnavailable)
            }
        case .pause:
            playback.pause()
        case .stop:
            releaseCurrentFile()
        case let .volume(value):
            playback.setVolume(Double(value))
        case let .balance(value):
            playback.setBalance(value)
        }
        return nil
    }

    private func releaseCurrentFile() {
        playback.unload()
        currentAccess = nil
    }
}
