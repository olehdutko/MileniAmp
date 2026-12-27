import AVFAudio
import AudioToolbox
import Foundation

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

    public private(set) var state: State = .empty
    public private(set) var url: URL?
    public private(set) var fileInfo: FileInfo?
    public private(set) var duration: TimeInterval = 0

    public var position: TimeInterval {
        guard state == .playing else { return storedPosition }
        storedPosition = renderPosition
        return storedPosition
    }

    private var renderPosition: TimeInterval {
        guard let renderTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: renderTime),
              playerTime.sampleRate > 0 else { return storedPosition }
        let elapsed = max(0, Double(playerTime.sampleTime) / playerTime.sampleRate)
        return max(storedPosition, min(duration, anchor + elapsed))
    }

    private let engine: AVAudioEngine
    private let node = AVAudioPlayerNode()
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
    private var anchor: TimeInterval = 0
    private var storedPosition: TimeInterval = 0
    private var generation: UInt64 = 0
    private var scheduled = false

    public convenience init() {
        self.init(engine: AVAudioEngine())
    }

    init(engine: AVAudioEngine) {
        self.engine = engine
        engine.attach(node)
        engine.attach(equalizer)
        engine.attach(trackMixer)
        EqualizerSettings.configure(equalizer)
        equalizer.bypass = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(engineConfigurationChanged),
            name: .AVAudioEngineConfigurationChange, object: engine
        )
    }

    public func open(_ url: URL) throws {
        guard url.isFileURL else { throw PlaybackError.unsupportedAudio }
        let candidate = try AVAudioFile(forReading: url)
        let format = candidate.processingFormat
        let length = candidate.length
        guard length > 0, length <= Int64(UInt32.max),
              format.sampleRate.isFinite, format.sampleRate > 0,
              format.channelCount > 0 else {
            throw PlaybackError.unsupportedAudio
        }

        cancelSegment()
        engine.stop()
        file = candidate
        fileInfo = FileInfo(sampleRate: format.sampleRate, channelCount: format.channelCount,
                            bitRate: Self.readBitRate(url: url))
        frameLength = length
        duration = Double(length) / format.sampleRate
        self.url = url
        reconnect(format)
        storedPosition = 0
        state = .ready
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
        guard let file, state != .playing else { return }
        if !engine.isRunning {
            reconnect(file.processingFormat)
            do {
                try engine.start()
            } catch {
                throw PlaybackError.outputUnavailable
            }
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
    }

    public func pause() {
        guard state == .playing else { return }
        storedPosition = position
        pcm?.setCapture(false)
        node.pause()
        state = .paused
    }

    public func stop() {
        guard file != nil else { return }
        cancelSegment()
        engine.stop()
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
        state = .empty
    }

    public func seek(to seconds: TimeInterval) throws {
        guard file != nil, seconds.isFinite else { return }
        let wasPlaying = state == .playing
        cancelSegment()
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

    public func setVolume(_ volume: Double) {
        guard volume.isFinite else { return }
        trackMixer.outputVolume = Float(min(max(volume, 0), 1))
    }

    func setBalance(_ value: Float) {
        trackMixer.pan = value
    }

    public func setEqualizer(_ settings: EqualizerSettings, enabled: Bool) {
        eqSettings = settings
        isEQEnabled = enabled
        applyEqualizer()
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
        engine.disconnectNodeOutput(equalizer)
        engine.disconnectNodeOutput(trackMixer)
        engine.connect(node, to: equalizer, format: format)
        engine.connect(equalizer, to: trackMixer, format: format)
        engine.connect(trackMixer, to: engine.mainMixerNode, format: nil)
        applyEqualizer()
        hasConnection = true
        _ = meter?.take()
        updateTap()
    }

    private func updateTap() {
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
        generation &+= 1
        pcm?.setCapture(false)
        scheduled = false
        node.stop()
    }

    private func schedule(from seconds: TimeInterval, in file: AVAudioFile) {
        let rate = file.processingFormat.sampleRate
        let startFrame = min(Int64(seconds * rate), frameLength - 1)
        anchor = Double(startFrame) / rate
        storedPosition = anchor
        let ticket = generation
        scheduled = true
        node.scheduleSegment(
            file, startingFrame: startFrame, frameCount: UInt32(frameLength - startFrame),
            at: nil, completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket,
                      (self.state == .playing || self.state == .paused), self.engine.isRunning else { return }
                self.cancelSegment()
                self.engine.stop()
                self.storedPosition = self.duration
                self.state = .finished
                self.onEnd?()
            }
        }
    }

    func interruptOutput() {
        guard state == .playing || state == .paused else { return }
        let interruptedAt = position
        cancelSegment()
        engine.stop()
        state = .outputInterrupted
        onOutputInterrupted?(interruptedAt)
    }

    @objc nonisolated private func engineConfigurationChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.engine.isRunning else { return }
            self.interruptOutput()
        }
    }
}
