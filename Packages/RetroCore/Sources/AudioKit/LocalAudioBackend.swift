import AVFoundation
import Foundation
import PlayerDomain

@MainActor
public final class LocalAudioBackend: PlaybackBackend {
    public var position: TimeInterval {
        googleCast?.position ?? (usesExclusiveOutput ? exclusive.position : playback.position)
    }
    public var onEvent: ((Player.Event) -> Void)?

    public private(set) var googleCast: GoogleCastOutput?
    private var playbackVolume: Float = 1
    private let exclusive = ExclusivePlayback()
    private var rateLease: SampleRateLease?
    private var settlingRateLease: SampleRateLease?
    private var rebuildAfterRateRestore = false
    public private(set) var outputMode = LocalOutputMode.shared
    public var bypassesLocalProcessing: Bool { usesExclusiveOutput }

    public var canMatchLoadedTrackRate: Bool {
        guard let rate = fileInfo?.sampleRate, let device = HALOutput.defaultDevice else { return false }
        return HALOutput.supportsRate(rate, device: device)
    }

    private var usesExclusiveOutput: Bool {
        outputMode == .exclusive && googleCast == nil && !playback.airPlayEnabled
    }

    public func setOutputMode(_ mode: LocalOutputMode) {
        guard mode != outputMode else { return }
        if googleCast == nil, !playback.airPlayEnabled {
            let leavingMatchedRate = outputMode == .matchSampleRate && mode != .matchSampleRate
            releaseCurrentFile()
            releaseRateLease()
            if leavingMatchedRate {
                if playback.isStarting { rebuildAfterRateRestore = true }
                else { playback.rebuildEngineForRateChange() }
            }
        }
        outputMode = mode
    }

    public func outputDeviceDidChange() {
        exclusive.interrupt()
        playback.interruptOutput()
        releaseRateLease()
    }

    public func setGoogleCast(_ output: GoogleCastOutput?) {
        guard output !== googleCast else { return }
        if let previous = googleCast {
            previous.onEvent = nil
            previous.disconnect()
        }
        googleCast = output
        guard let output else { return }
        releaseCurrentFile()
        releaseRateLease()
        playback.setAirPlayEnabled(false)
        output.onEvent = { [weak self] event in self?.onEvent?(event) }
        output.apply(.volume(playbackVolume), generation: generation)
    }

    public var airPlayPlayer: AVPlayer { playback.airPlayPlayer }
    public var airPlayEnabled: Bool { playback.airPlayEnabled }

    public func setAirPlayEnabled(_ enabled: Bool) {
        guard enabled != playback.airPlayEnabled else { return }
        if outputMode != .shared {
            releaseCurrentFile()
        }
        if enabled { releaseRateLease() }
        playback.setAirPlayEnabled(enabled)
        following = nil
        attemptedFollowingID = nil
    }

    public var fileInfo: LocalPlayback.FileInfo? { usesExclusiveOutput ? exclusive.fileInfo : playback.fileInfo }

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
    private var deferredPlayGeneration: UInt64?
    private var requestedFollowing: QueueEntry?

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
        exclusive.onEnd = playback.onEnd
        exclusive.onInterrupted = playback.onOutputInterrupted
        playback.onStartFailed = { [weak self] in
            guard let self else { return }
            self.releaseRateLease()
            self.onEvent?(.failed(self.generation, .outputUnavailable))
        }
        playback.onStarted = { [weak self] in
            guard let self else { return }
            self.prepareFollowing(self.requestedFollowing)
        }
        playback.onStartSettled = { [weak self] in
            guard let self, !self.playback.isStarting else { return }
            self.settlingRateLease = nil
            if self.rebuildAfterRateRestore {
                self.rebuildAfterRateRestore = false
                self.playback.rebuildEngineForRateChange()
            }
            guard
                  let ticket = self.deferredPlayGeneration, ticket == self.generation else { return }
            self.deferredPlayGeneration = nil
            if let event = self.apply(.play, generation: ticket) { self.onEvent?(event) }
            self.prepareFollowing(self.requestedFollowing)
        }
    }

    public func prepareForSleep() {
        exclusive.interrupt()
        playback.interruptOutput()
        releaseRateLease()
    }

    public func apply(_ effect: Player.Effect, generation: UInt64) -> Player.Event? {
        self.generation = generation
        switch effect {
        case .load, .pause, .stop, .seek:
            deferredPlayGeneration = nil
        default: break
        }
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
            if let following, following.id == entry.id,
               (usesExclusiveOutput ? exclusive.adoptFollowing() : playback.adoptFollowing()) {
                currentAccess = following.access
                self.following = nil
                attemptedFollowingID = nil
                return .loaded(ticket, usesExclusiveOutput ? exclusive.duration : playback.duration)
            }
            releaseCurrentFile()
            do {
                let access = try entry.openPlaybackAccess()
                if usesExclusiveOutput { try exclusive.open(access.url, cue: entry.cueTrack) }
                else { try playback.open(access.url, cueTrack: entry.cueTrack) }
                currentAccess = access
                return .loaded(ticket, usesExclusiveOutput ? exclusive.duration : playback.duration)
            } catch DeviceOutputError.unsupportedPCM {
                return .failed(ticket, .exclusiveTrackUnavailable)
            } catch {
                return .failed(ticket, .fileUnavailable)
            }
        case let .seek(seconds, ticket):
            do {
                if usesExclusiveOutput { exclusive.seek(to: seconds) }
                else {
                    playback.pause()
                    try playback.seek(to: seconds)
                }
                following = nil
                attemptedFollowingID = nil
                return .sought(ticket, position)
            } catch {
                return .failed(ticket, .outputUnavailable)
            }
        case .play:
            if playback.isStarting && (usesExclusiveOutput || outputMode == .matchSampleRate ||
                                       rebuildAfterRateRestore) {
                deferredPlayGeneration = generation
                return nil
            }
            do {
                if usesExclusiveOutput {
                    try exclusive.play()
                } else {
                    if outputMode == .matchSampleRate, !playback.airPlayEnabled, let rate = playback.fileInfo?.sampleRate {
                        guard let device = HALOutput.defaultDevice else { throw DeviceOutputError.unsupportedRate }
                        if rateLease?.device != device { rateLease = try SampleRateLease(device: device) }
                        if try rateLease?.match(rate) == true {
                            playback.rebuildEngineForRateChange()
                        }
                    }
                    try playback.play()
                }
            } catch DeviceOutputError.unsupportedRate {
                releaseRateLease()
                return .failed(generation, .sampleRateUnavailable)
            } catch DeviceOutputError.unsupportedPCM {
                return .failed(generation, .exclusiveFormatUnavailable)
            } catch {
                releaseRateLease()
                return .failed(generation, usesExclusiveOutput ? .exclusiveDeviceUnavailable : .outputUnavailable)
            }
        case .pause:
            if usesExclusiveOutput { exclusive.pause() }
            else { playback.pause() }
        case .stop:
            releaseCurrentFile()
            releaseRateLease()
        case .volume: break
        case let .balance(value):
            playback.setBalance(value)
        }
        return nil
    }

    public func prepareFollowing(_ entry: QueueEntry?) {
        requestedFollowing = entry
        guard googleCast == nil else { return }
        if playback.isStarting && !usesExclusiveOutput { return }
        let hasFollowing = usesExclusiveOutput ? exclusive.hasFollowing : playback.hasFollowing
        if let following, following.id != entry?.id || !hasFollowing {
            if usesExclusiveOutput { exclusive.discardFollowing() }
            else { playback.discardFollowing() }
            self.following = nil
            attemptedFollowingID = nil
        }
        guard let entry else { attemptedFollowingID = nil; return }
        let playing = usesExclusiveOutput ? exclusive.isPlaying : playback.state == .playing
        guard playing, entry.id != attemptedFollowingID else { return }
        attemptedFollowingID = entry.id
        guard let access = try? entry.openPlaybackAccess() else { return }
        let queued = usesExclusiveOutput ? exclusive.enqueueFollowing(access.url, cue: entry.cueTrack)
            : playback.enqueueFollowing(access.url, cueTrack: entry.cueTrack)
        guard queued else { return }
        following = (entry.id, access)
    }

    private func releaseCurrentFile() {
        exclusive.unload()
        playback.unload()
        currentAccess = nil
        following = nil
        attemptedFollowingID = nil
    }

    private func releaseRateLease() {
        if playback.isStarting, let rateLease { settlingRateLease = rateLease }
        rateLease = nil
    }
}
