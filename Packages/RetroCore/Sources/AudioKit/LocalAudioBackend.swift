import AVFoundation
import Foundation
import PlayerDomain

@MainActor
public final class LocalAudioBackend: PlaybackBackend {
    public var position: TimeInterval { googleCast?.position ?? playback.position }
    public var onEvent: ((Player.Event) -> Void)?

    public private(set) var googleCast: GoogleCastOutput?
    private var playbackVolume: Float = 1

    public func setGoogleCast(_ output: GoogleCastOutput?) {
        guard output !== googleCast else { return }
        if let previous = googleCast {
            previous.onEvent = nil
            previous.disconnect()
        }
        googleCast = output
        guard let output else { return }
        releaseCurrentFile()
        playback.setAirPlayEnabled(false)
        output.onEvent = { [weak self] event in self?.onEvent?(event) }
        output.apply(.volume(playbackVolume), generation: generation)
    }

    public var airPlayPlayer: AVPlayer { playback.airPlayPlayer }
    public var airPlayEnabled: Bool { playback.airPlayEnabled }

    public func setAirPlayEnabled(_ enabled: Bool) {
        guard enabled != playback.airPlayEnabled else { return }
        playback.setAirPlayEnabled(enabled)
        following = nil
        attemptedFollowingID = nil
    }

    public var fileInfo: LocalPlayback.FileInfo? { playback.fileInfo }

    public var eqSettings: EqualizerSettings { playback.eqSettings }
    public var isEQEnabled: Bool { playback.isEQEnabled }
    public var availableEQBands: [Bool] { playback.availableEQBands }

    public private(set) var manualEQSettings = EqualizerSettings.flat
    public private(set) var genrePreset: GenreEQPreset?
    public private(set) var inputGain: Float = 0
    public var automaticGenreEQ = true {
        didSet { if automaticGenreEQ != oldValue { applyEqualizer(enabled: isEQEnabled) } }
    }

    public func setEqualizer(_ settings: EqualizerSettings, enabled: Bool) {
        manualEQSettings = settings
        applyEqualizer(enabled: enabled)
    }

    public func setGenrePreset(_ preset: GenreEQPreset?) {
        guard genrePreset != preset else { return }
        genrePreset = preset
        if automaticGenreEQ { applyEqualizer(enabled: isEQEnabled) }
    }

    public func setInputGain(_ decibels: Float) {
        guard decibels.isFinite else { return }
        inputGain = min(max(decibels, -12), 12)
        playback.setInputGain(inputGain)
    }

    private func applyEqualizer(enabled: Bool) {
        let automatic = automaticGenreEQ ? genrePreset?.settings : nil
        playback.setEqualizer(automatic ?? manualEQSettings, enabled: enabled)
    }

    public func takePeak() -> Float { playback.takePeak() }

    public func setPeakMeterVisible(_ visible: Bool) { playback.setPeakMeterVisible(visible) }

    public func setVisualizationMode(_ mode: VisualizationMode) { playback.setVisualizationMode(mode) }

    public func takeVisualization() -> [Float]? { playback.takeVisualization() }

    private let playback: LocalPlayback
    private var currentAccess: LocalFileAccess?
    private var following: (id: UUID, access: LocalFileAccess)?
    private var attemptedFollowingID: UUID?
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
        if case let .volume(value) = effect {
            playbackVolume = value
            playback.setVolume(Double(value))
        }
        if let googleCast {
            googleCast.apply(effect, generation: generation)
            return nil
        }
        switch effect {
        case let .load(entry, ticket):
            if let following, following.id == entry.id, playback.adoptFollowing() {
                currentAccess = following.access
                self.following = nil
                attemptedFollowingID = nil
                return .loaded(ticket, playback.duration)
            }
            releaseCurrentFile()
            do {
                let access = try entry.openPlaybackAccess()
                try playback.open(access.url, cueTrack: entry.cueTrack)
                currentAccess = access
                return .loaded(ticket, playback.duration)
            } catch {
                return .failed(ticket, .fileUnavailable)
            }
        case let .seek(seconds, ticket):
            playback.pause()
            do {
                try playback.seek(to: seconds)
                following = nil
                attemptedFollowingID = nil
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
        case .volume: break
        case let .balance(value):
            playback.setBalance(value)
        }
        return nil
    }

    public func prepareFollowing(_ entry: QueueEntry?) {
        guard googleCast == nil else { return }
        if let following, following.id != entry?.id || !playback.hasFollowing {
            playback.discardFollowing()
            self.following = nil
            attemptedFollowingID = nil
        }
        guard let entry else { attemptedFollowingID = nil; return }
        guard playback.state == .playing, entry.id != attemptedFollowingID else { return }
        attemptedFollowingID = entry.id
        guard let access = try? entry.openPlaybackAccess(), playback.enqueueFollowing(access.url, cueTrack: entry.cueTrack) else { return }
        following = (entry.id, access)
    }

    private func releaseCurrentFile() {
        playback.unload()
        currentAccess = nil
        following = nil
        attemptedFollowingID = nil
    }
}
