import AVFAudio
import AVFoundation
import AudioToolbox
import Foundation
import PlayerDomain

private final class EngineStarter: @unchecked Sendable {
    let engine: AVAudioEngine
    let start: @Sendable (AVAudioEngine) throws -> Void

    init(engine: AVAudioEngine, start: @escaping @Sendable (AVAudioEngine) throws -> Void) {
        self.engine = engine
        self.start = start
    }

    func run() throws { try start(engine) }
}

@MainActor
public final class LocalPlayback {
    public enum State: String {
        case empty, ready, playing, paused, stopped, finished, outputInterrupted
    }

    public struct FileInfo: Equatable, Sendable {
        public let sampleRate: Double
        public let channelCount: UInt32
        public let bitRate: UInt32?
    }

    public enum PlaybackError: Error {
        case unsupportedAudio
        case outputUnavailable
    }

    var onEnd: (() -> Void)?
    var onOutputInterrupted: ((TimeInterval) -> Void)?
    var onStartFailed: (() -> Void)?
    var onStarted: (() -> Void)?
    var onStartSettled: (() -> Void)?
    var isStarting: Bool { startPending }

    public private(set) var state: State = .empty
    public private(set) var url: URL?
    public private(set) var fileInfo: FileInfo?
    public private(set) var duration: TimeInterval = 0

    public var position: TimeInterval {
        guard state == .playing else { return storedPosition }
        if airPlayEnabled {
            guard !airPlaySeeking else { return storedPosition }
            let seconds = airPlayPlayer.currentTime().seconds - fileStartTime
            if seconds.isFinite { storedPosition = max(storedPosition, min(duration, seconds)) }
        } else {
            storedPosition = renderPosition
        }
        return storedPosition
    }

    private var renderPosition: TimeInterval {
        guard let renderTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: renderTime),
              playerTime.sampleRate > 0 else { return storedPosition }
        let elapsed = max(0, Double(playerTime.sampleTime - sampleOrigin) / playerTime.sampleRate)
        return max(storedPosition, min(duration, anchor + elapsed))
    }

    private var engine: AVAudioEngine
    private let startEngine: @Sendable (AVAudioEngine) throws -> Void
    private var startPending = false
    private var startTicket: UInt64 = 0
    private var wantsPlayback = false
    private var needsReconnect = false
    private var needsRebuild = false
    private(set) lazy var airPlayPlayer = AVPlayer()
    private(set) var airPlayEnabled = false
    private var airPlaySeeking = false
    private var airPlaySeekTicket: UInt64 = 0
    private var fileStartTime: TimeInterval {
        guard let file else { return 0 }
        return Double(fileStartFrame) / file.processingFormat.sampleRate
    }
    private let node = AVAudioPlayerNode()
    private let gainStage = AVAudioUnitEQ(numberOfBands: 1)
    private let equalizer = AVAudioUnitEQ(numberOfBands: EqualizerSettings.frequencies.count)
    private let trackMixer = AVAudioMixerNode()
    private let meter = PeakMeter()
    private let pcm = PCMBuffer()
    private var analyzer: AudioVisualization?
    private var visualMode = VisualizationMode.off
    private var hasTap = false
    private var hasConnection = false
    private var observesPeak = false

    public private(set) var eqSettings = EqualizerSettings.flat
    public private(set) var isEQEnabled = false
    public var availableEQBands: [Bool] {
        guard let file else { return EqualizerSettings.frequencies.map { _ in true } }
        return EqualizerSettings.availableBands(at: file.processingFormat.sampleRate)
    }
    private var file: AVAudioFile?
    private var frameLength: AVAudioFramePosition = 0
    private var fileStartFrame: AVAudioFramePosition = 0
    private var anchor: TimeInterval = 0
    private var sampleOrigin: AVAudioFramePosition = 0
    private var segmentEnd: AVAudioFramePosition = 0
    private struct Following {
        let file: AVAudioFile
        let url: URL
        let startsAt: AVAudioFramePosition
        let range: Range<AVAudioFramePosition>
    }
    private var following: Following?
    private var reachedBoundary = false
    var hasFollowing: Bool { following != nil }
    private var storedPosition: TimeInterval = 0
    private var generation: UInt64 = 0
    private var scheduled = false

    public convenience init() {
        self.init(engine: AVAudioEngine())
    }

    init(engine: AVAudioEngine, startEngine: @escaping @Sendable (AVAudioEngine) throws -> Void = { try $0.start() }) {
        self.engine = engine
        self.startEngine = startEngine
        gainStage.bands[0].bypass = true
        EqualizerSettings.configure(equalizer)
        equalizer.bypass = true
        attachEngineGraph()
    }

    private func attachEngineGraph() {
        for node in [node, gainStage, equalizer, trackMixer] as [AVAudioNode] {
            engine.attach(node)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(engineConfigurationChanged),
            name: .AVAudioEngineConfigurationChange, object: engine
        )
    }

    func rebuildEngineForRateChange() {
        if startPending {
            invalidatePendingStart()
            needsRebuild = true
            needsReconnect = true
            return
        }
        // The old output unit can still receive HAL's asynchronous reconfiguration.
        let previous = engine
        NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: previous)
        cancelSegment()
        previous.stop()
        if hasTap {
            trackMixer.removeTap(onBus: 0)
            hasTap = false
        }
        for node in [node, gainStage, equalizer, trackMixer] as [AVAudioNode] {
            previous.detach(node)
        }
        hasConnection = false
        engine = AVAudioEngine()
        attachEngineGraph()
    }

    public func open(_ url: URL, cueTrack: CueTrack? = nil) throws {
        guard url.isFileURL else { throw PlaybackError.unsupportedAudio }
        let candidate = try AVAudioFile(forReading: url)
        let format = candidate.processingFormat
        guard let range = Self.playableFrames(in: candidate, cueTrack: cueTrack) else {
            throw PlaybackError.unsupportedAudio
        }

        if startPending {
            invalidatePendingStart()
            clearScheduledState()
            needsReconnect = true
        } else {
            cancelSegment()
            engine.stop()
        }
        describe(candidate, url: url, range: range)
        if airPlayEnabled { prepareAirPlayItem() }
        else if !startPending { reconnect(format) }
        storedPosition = 0
        state = .ready
    }

    nonisolated static func playableFrames(in file: AVAudioFile, cueTrack: CueTrack?) -> Range<AVAudioFramePosition>? {
        let length = file.length
        let rate = file.processingFormat.sampleRate
        guard length > 0, length <= Int64(UInt32.max), rate.isFinite, rate > 0,
              file.processingFormat.channelCount > 0 else { return nil }
        guard let cueTrack else { return 0..<length }
        guard cueTrack.isValid else { return nil }
        func pcmFrame(_ cueFrame: Int64) -> AVAudioFramePosition {
            Int64(min(Double(length), (Double(cueFrame) * (rate / 75)).rounded()))
        }
        let start = pcmFrame(cueTrack.startFrame)
        let end = cueTrack.endFrame.map(pcmFrame) ?? length
        return start < end ? start..<end : nil
    }

    private func describe(_ file: AVAudioFile, url: URL, range: Range<AVAudioFramePosition>) {
        self.file = file
        self.url = url
        fileStartFrame = range.lowerBound
        frameLength = range.upperBound - range.lowerBound
        let format = file.processingFormat
        duration = Double(frameLength) / format.sampleRate
        fileInfo = FileInfo(sampleRate: format.sampleRate, channelCount: format.channelCount,
                            bitRate: Self.readBitRate(url: url))
    }

    private static func readBitRate(url: URL) -> UInt32? {
        var audioFile: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &audioFile) == noErr, let audioFile else { return nil }
        defer { AudioFileClose(audioFile) }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioFileGetProperty(audioFile, kAudioFilePropertyBitRate, &size, &value) == noErr,
              size == MemoryLayout<UInt32>.size, value > 0 else { return nil }
        return value
    }

    public func play() throws {
        guard let file, state != .playing || startPending else { return }
        if startPending {
            wantsPlayback = true
            state = .playing
            return
        }
        if airPlayEnabled {
            if airPlayPlayer.currentItem == nil { prepareAirPlayItem() }
            if storedPosition >= duration { storedPosition = 0 }
            state = .playing
            if airPlaySeeking { return }
            if airPlayPlayer.currentItem?.status == .failed {
                state = .outputInterrupted
                throw PlaybackError.outputUnavailable
            }
            seekAirPlay(to: storedPosition)
            return
        }
        if !engine.isRunning {
            reconnect(file.processingFormat)
            wantsPlayback = true
            state = .playing
            startPending = true
            startTicket &+= 1
            let ticket = startTicket
            let starter = EngineStarter(engine: engine, start: startEngine)
            Task.detached(priority: .userInitiated) { [weak self] in
                let started = (try? starter.run()) != nil
                await self?.finishStart(ticket: ticket, started: started)
            }
            return
        }
        if storedPosition >= duration {
            cancelSegment()
            storedPosition = 0
        }
        if !scheduled {
            schedule(from: storedPosition, in: file)
        }
        pcm?.setCapture(visualMode != .off)
        node.play()
        state = .playing
        onStarted?()
    }

    private func finishStart(ticket: UInt64, started: Bool) {
        guard startPending else { return }
        startPending = false
        if ticket != startTicket {
            engine.stop()
            if needsRebuild {
                needsRebuild = false
                rebuildEngineForRateChange()
            }
            if needsReconnect, let file, !airPlayEnabled {
                reconnect(file.processingFormat)
            }
            needsReconnect = false
            if wantsPlayback {
                state = .paused
                do { try play() }
                catch { startFailed() }
            }
            onStartSettled?()
            return
        }
        if !started {
            startFailed()
        } else {
            guard wantsPlayback, let file, !airPlayEnabled else {
                engine.stop()
                onStartSettled?()
                return
            }
            if storedPosition >= duration { storedPosition = 0 }
            updateTap()
            if !scheduled { schedule(from: storedPosition, in: file) }
            pcm?.setCapture(visualMode != .off)
            node.play()
            state = .playing
            onStarted?()
        }
        onStartSettled?()
    }

    private func startFailed() {
        wantsPlayback = false
        state = .outputInterrupted
        onStartFailed?()
    }

    private func invalidatePendingStart() {
        guard startPending else { return }
        startTicket &+= 1
        wantsPlayback = false
    }

    private func clearScheduledState() {
        generation &+= 1
        pcm?.setCapture(false)
        scheduled = false
        following = nil
        reachedBoundary = false
        sampleOrigin = 0
    }

    public func pause() {
        guard state == .playing else { return }
        if startPending {
            invalidatePendingStart()
            state = .paused
            return
        }
        storedPosition = position
        pcm?.setCapture(false)
        if airPlayEnabled { airPlayPlayer.pause() } else { node.pause() }
        state = .paused
    }

    public func stop() {
        guard file != nil else { return }
        if startPending {
            invalidatePendingStart()
            clearScheduledState()
        } else {
            cancelSegment()
            engine.stop()
        }
        if airPlayEnabled { clearAirPlayItem() }
        storedPosition = 0
        state = .stopped
    }

    func unload() {
        stop()
        file = nil
        fileInfo = nil
        url = nil
        duration = 0
        frameLength = 0
        fileStartFrame = 0
        state = .empty
    }

    public func seek(to seconds: TimeInterval) throws {
        guard file != nil, seconds.isFinite else { return }
        let wasPlaying = state == .playing
        if airPlayEnabled {
            storedPosition = min(max(seconds, 0), duration)
            if storedPosition == duration, wasPlaying { state = .finished }
            if state == .finished, storedPosition < duration { state = .paused }
            if airPlayPlayer.currentItem == nil { prepareAirPlayItem() }
            seekAirPlay(to: storedPosition)
            return
        }
        if startPending {
            invalidatePendingStart()
            clearScheduledState()
        } else { cancelSegment() }
        storedPosition = min(max(seconds, 0), duration)
        if storedPosition == duration {
            if wasPlaying { state = .finished }
            return
        }
        if wasPlaying || state == .finished {
            state = .paused
        }
        if wasPlaying { try play() }
    }

    public func setInputGain(_ decibels: Float) {
        guard decibels.isFinite else { return }
        gainStage.globalGain = min(max(decibels, -12), 12)
    }

    public func setVolume(_ volume: Double) {
        guard volume.isFinite else { return }
        trackMixer.outputVolume = Float(min(max(volume, 0), 1))
        if airPlayEnabled { airPlayPlayer.volume = trackMixer.outputVolume }
    }

    func setBalance(_ value: Float) {
        trackMixer.pan = value
    }

    public func setEqualizer(_ settings: EqualizerSettings, enabled: Bool) {
        eqSettings = settings
        isEQEnabled = enabled
        applyEqualizer()
    }

    func setAirPlayEnabled(_ enabled: Bool) {
        guard enabled != airPlayEnabled else { return }
        let wasPlaying = state == .playing
        storedPosition = position
        if startPending {
            invalidatePendingStart()
            clearScheduledState()
        } else {
            cancelSegment()
            engine.stop()
        }
        airPlayEnabled = enabled
        if enabled {
            airPlayPlayer.volume = trackMixer.outputVolume
            prepareAirPlayItem()
        } else {
            clearAirPlayItem()
        }
        guard wasPlaying else { return }
        state = .paused
        do { try play() }
        catch {
            state = .outputInterrupted
            onOutputInterrupted?(storedPosition)
        }
    }

    private func prepareAirPlayItem() {
        clearAirPlayItem()
        guard let url else { return }
        let item = AVPlayerItem(url: url)
        item.forwardPlaybackEndTime = CMTime(seconds: fileStartTime + duration, preferredTimescale: 75_000)
        NotificationCenter.default.addObserver(self, selector: #selector(airPlayItemEnded(_:)),
                                               name: AVPlayerItem.didPlayToEndTimeNotification, object: item)
        NotificationCenter.default.addObserver(self, selector: #selector(airPlayItemFailed(_:)),
                                               name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        airPlayPlayer.replaceCurrentItem(with: item)
    }

    private func clearAirPlayItem() {
        airPlayPlayer.pause()
        airPlaySeekTicket &+= 1
        airPlaySeeking = false
        if let item = airPlayPlayer.currentItem {
            item.cancelPendingSeeks()
            NotificationCenter.default.removeObserver(self, name: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            NotificationCenter.default.removeObserver(self, name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            airPlayPlayer.replaceCurrentItem(with: nil)
        }
    }

    private func seekAirPlay(to seconds: TimeInterval) {
        guard let item = airPlayPlayer.currentItem else { return }
        airPlayPlayer.pause()
        airPlaySeekTicket &+= 1
        let ticket = airPlaySeekTicket
        airPlaySeeking = true
        item.cancelPendingSeeks()
        let time = CMTime(seconds: fileStartTime + seconds, preferredTimescale: 75_000)
        airPlayPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.airPlaySeekTicket == ticket else { return }
                self.airPlaySeeking = false
                guard self.state == .playing else { return }
                if finished { self.airPlayPlayer.play() }
                else { self.interruptOutput() }
            }
        }
    }

    @objc nonisolated private func airPlayItemEnded(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem else { return }
        let identity = ObjectIdentifier(item)
        Task { @MainActor [weak self] in
            guard let self, let current = self.airPlayPlayer.currentItem, ObjectIdentifier(current) == identity,
                  self.airPlayEnabled, !self.airPlaySeeking, self.state == .playing else { return }
            self.storedPosition = self.duration
            self.state = .finished
            self.onEnd?()
        }
    }

    @objc nonisolated private func airPlayItemFailed(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem else { return }
        let identity = ObjectIdentifier(item)
        Task { @MainActor [weak self] in
            guard let self, let current = self.airPlayPlayer.currentItem, ObjectIdentifier(current) == identity,
                  self.airPlayEnabled else { return }
            self.interruptOutput()
        }
    }

    public func takePeak() -> Float { meter?.take() ?? 0 }

    func setPeakMeterVisible(_ visible: Bool) {
        guard observesPeak != visible else { return }
        observesPeak = visible
        _ = meter?.take()
        updateTap()
    }

    func setVisualizationMode(_ mode: VisualizationMode) {
        guard visualMode != mode else { return }
        visualMode = mode
        analyzer = mode == .off ? nil : analyzer ?? AudioVisualization()
        pcm?.setCapture(mode != .off && state == .playing)
        updateTap()
    }

    func takeVisualization() -> [Float]? {
        guard let pcm else { return nil }
        return analyzer?.frame(from: pcm, mode: visualMode)
    }

    private func applyEqualizer() {
        eqSettings.apply(to: equalizer, enabled: isEQEnabled,
                         sampleRate: file?.processingFormat.sampleRate ?? 48_000)
    }

    private func reconnect(_ format: AVAudioFormat) {
        if hasTap {
            trackMixer.removeTap(onBus: 0)
            hasTap = false
        }
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(gainStage)
        engine.disconnectNodeOutput(equalizer)
        engine.disconnectNodeOutput(trackMixer)
        engine.connect(node, to: gainStage, format: format)
        engine.connect(gainStage, to: equalizer, format: format)
        engine.connect(equalizer, to: trackMixer, format: format)
        engine.connect(trackMixer, to: engine.mainMixerNode, format: nil)
        applyEqualizer()
        hasConnection = true
        _ = meter?.take()
        updateTap()
    }

    private func updateTap() {
        guard !startPending else { return }
        guard hasConnection else { return }
        let needsTap = (observesPeak && meter != nil) || (visualMode != .off && pcm != nil)
        guard needsTap != hasTap else { return }
        if needsTap {
            let meter = self.meter
            let pcm = self.pcm
            trackMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable buffer, _ in
                meter?.record(buffer)
                pcm?.write(buffer)
            }
        } else {
            trackMixer.removeTap(onBus: 0)
        }
        hasTap = needsTap
    }

    private func cancelSegment() {
        clearScheduledState()
        node.stop()
    }

    private func schedule(from seconds: TimeInterval, in file: AVAudioFile) {
        let rate = file.processingFormat.sampleRate
        let startFrame = min(Int64(seconds * rate), frameLength - 1)
        anchor = Double(startFrame) / rate
        storedPosition = anchor
        sampleOrigin = 0
        segmentEnd = frameLength - startFrame
        scheduled = true
        schedule(file, from: fileStartFrame + startFrame, count: segmentEnd, origin: sampleOrigin)
    }

    private func schedule(_ file: AVAudioFile, from startFrame: AVAudioFramePosition,
                          count: AVAudioFramePosition, origin: AVAudioFramePosition) {
        let ticket = generation
        node.scheduleSegment(file, startingFrame: startFrame, frameCount: UInt32(count),
                             at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                self?.finishSegment(ticket: ticket, origin: origin)
            }
        }
    }

    private func finishSegment(ticket: UInt64, origin: AVAudioFramePosition) {
        guard generation == ticket, sampleOrigin == origin,
              state == .playing || state == .paused, engine.isRunning else { return }
        let notified = following != nil && state == .playing
        if notified {
            reachedBoundary = true
            onEnd?()
            if !reachedBoundary || ticket != generation { return }
        }
        cancelSegment()
        engine.stop()
        storedPosition = duration
        state = .finished
        if !notified { onEnd?() }
    }

    func enqueueFollowing(_ url: URL, cueTrack: CueTrack? = nil) -> Bool {
        guard state == .playing, scheduled, following == nil, let file,
              let candidate = try? AVAudioFile(forReading: url),
              candidate.processingFormat.isEqual(file.processingFormat),
              let range = Self.playableFrames(in: candidate, cueTrack: cueTrack) else { return false }
        following = Following(file: candidate, url: url, startsAt: segmentEnd, range: range)
        schedule(candidate, from: range.lowerBound, count: range.upperBound - range.lowerBound, origin: segmentEnd)
        return true
    }

    func adoptFollowing() -> Bool {
        guard reachedBoundary, let following else { return false }
        self.following = nil
        reachedBoundary = false
        describe(following.file, url: following.url, range: following.range)
        sampleOrigin = following.startsAt
        segmentEnd = sampleOrigin + frameLength
        storedPosition = 0
        anchor = 0
        return true
    }

    func discardFollowing() {
        guard following != nil else { return }
        let at = position
        let wasPlaying = state == .playing
        if wasPlaying { pause() }
        try? seek(to: at)
        if wasPlaying {
            do { try play() }
            catch {
                state = .outputInterrupted
                onOutputInterrupted?(storedPosition)
            }
        }
    }

    func interruptOutput() {
        guard state == .playing || state == .paused else { return }
        let interruptedAt = position
        if airPlayEnabled { clearAirPlayItem() }
        if startPending {
            invalidatePendingStart()
            clearScheduledState()
        } else {
            cancelSegment()
            engine.stop()
        }
        state = .outputInterrupted
        onOutputInterrupted?(interruptedAt)
    }

    @objc nonisolated private func engineConfigurationChanged(_ notification: Notification) {
        guard let changed = notification.object as? AVAudioEngine else { return }
        let identity = ObjectIdentifier(changed)
        Task { @MainActor [weak self] in
            guard let self, ObjectIdentifier(self.engine) == identity,
                  !self.airPlayEnabled, !self.startPending, !self.engine.isRunning else { return }
            self.interruptOutput()
        }
    }
}
