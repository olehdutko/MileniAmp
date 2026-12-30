import AudioMeter
import AVFAudio
import AudioToolbox
import CoreAudio
import Foundation
import PlayerDomain

struct ExclusivePCMSource: @unchecked Sendable {
    // Only the render session's producer queue reads or seeks this decoder.
    fileprivate let file: AVAudioFile
    let range: Range<AVAudioFramePosition>
    let bits: UInt32
    let sampleRate: Double
    let channels: UInt32
    var duration: TimeInterval { Double(range.count) / sampleRate }

    init(url: URL, cue: CueTrack?) throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt32, interleaved: true)
        let format = file.fileFormat.streamDescription.pointee
        let bits = try Self.precision(format, url: url)
        guard (1...2).contains(format.mChannelsPerFrame),
              let range = LocalPlayback.playableFrames(in: file, cueTrack: cue) else {
            throw DeviceOutputError.unsupportedPCM
        }
        self.file = file
        self.range = range
        self.bits = bits
        sampleRate = format.mSampleRate
        channels = format.mChannelsPerFrame
    }

    private static func precision(_ format: AudioStreamBasicDescription, url: URL) throws -> UInt32 {
        var bits = format.mBitsPerChannel
        switch format.mFormatID {
        case kAudioFormatLinearPCM:
            guard format.mFormatFlags & kAudioFormatFlagIsFloat == 0 else { throw DeviceOutputError.unsupportedPCM }
        case kAudioFormatAppleLossless:
            switch format.mFormatFlags {
            case kAppleLosslessFormatFlag_16BitSourceData: bits = 16
            case kAppleLosslessFormatFlag_20BitSourceData: bits = 20
            case kAppleLosslessFormatFlag_24BitSourceData: bits = 24
            case kAppleLosslessFormatFlag_32BitSourceData: bits = 32
            default: break
            }
        case kAudioFormatFLAC:
            if bits == 0 {
                let input = try FileHandle(forReadingFrom: url)
                defer { try? input.close() }
                // The first mandatory FLAC metadata block is STREAMINFO.
                if let prefix = try input.read(upToCount: 22), prefix.count == 22,
                   prefix.prefix(4).elementsEqual([0x66, 0x4c, 0x61, 0x43]),
                   prefix[4] & 0x7f == 0, prefix[5] == 0, prefix[6] == 0, prefix[7] == 34 {
                    bits = UInt32(prefix[20] & 1) * 16 + UInt32(prefix[21] >> 4) + 1
                }
            }
        default: throw DeviceOutputError.unsupportedPCM
        }
        guard (8...32).contains(bits) else { throw DeviceOutputError.unsupportedPCM }
        return bits
    }
}

@MainActor
final class ExclusivePlayback {
    private var source: ExclusivePCMSource?
    private var following: ExclusivePCMSource?
    private var render: DirectRenderSession?
    private var timer: Timer?
    private var startOffset = 0
    private var segmentOrigin: UInt64 = 0
    private var boundary: UInt64 = 0
    private var boundaryReady = false
    private var drainStarted: ContinuousClock.Instant?
    private var checks = 0
    private var storedPosition: TimeInterval = 0
    var onEnd: (() -> Void)?
    var onInterrupted: ((TimeInterval) -> Void)?
    var duration: TimeInterval { source?.duration ?? 0 }
    var isPlaying: Bool { render != nil }
    var hasFollowing: Bool { following != nil }
    var fileInfo: LocalPlayback.FileInfo? {
        source.map { .init(sampleRate: $0.sampleRate, channelCount: $0.channels, bitRate: nil) }
    }

    var position: TimeInterval {
        guard let render, let source else { return storedPosition }
        let absolute = max(segmentOrigin, min(boundary, render.framesRead))
        return min(duration, Double(startOffset + Int(absolute - segmentOrigin)) / source.sampleRate)
    }

    func open(_ url: URL, cue: CueTrack?) throws {
        let candidate = try ExclusivePCMSource(url: url, cue: cue)
        deactivate()
        source = candidate
        storedPosition = 0
    }

    func play() throws {
        guard render == nil, let source else { return }
        guard let device = HALOutput.defaultDevice else { throw DeviceOutputError.unavailable }
        guard ExclusiveDeviceLease.supportsPCM(device: device, sampleRate: source.sampleRate,
                                               channels: source.channels, bits: source.bits) else {
            throw DeviceOutputError.unsupportedPCM
        }
        if storedPosition >= duration { storedPosition = 0 }
        startOffset = min(source.range.count - 1, Int(storedPosition * source.sampleRate))
        segmentOrigin = 0
        boundary = UInt64(source.range.count - startOffset)
        let session = try DirectRenderSession(device: device, source: source, offset: startOffset)
        try session.start()
        render = session
        checks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func pause() {
        storedPosition = position
        deactivate()
    }

    func unload() {
        deactivate()
        storedPosition = 0
        source = nil
    }

    func seek(to seconds: TimeInterval) {
        pause()
        if seconds.isFinite { storedPosition = min(duration, max(0, seconds)) }
    }

    func enqueueFollowing(_ url: URL, cue: CueTrack?) -> Bool {
        guard let render, let source, following == nil,
              let next = try? ExclusivePCMSource(url: url, cue: cue),
              next.sampleRate == source.sampleRate, next.channels == source.channels, next.bits <= render.outputBitDepth else {
            return false
        }
        render.enqueue(next)
        following = next
        return true
    }

    func adoptFollowing() -> Bool {
        guard boundaryReady, let following else { return false }
        self.following = nil
        source = following
        segmentOrigin = boundary
        boundary += UInt64(following.range.count)
        startOffset = 0
        boundaryReady = false
        drainStarted = nil
        return true
    }

    func discardFollowing() {
        guard following != nil else { return }
        let resume = isPlaying
        pause()
        guard resume else { return }
        do { try play() }
        catch { onInterrupted?(storedPosition) }
    }

    func interrupt() {
        guard isPlaying else { return }
        pause()
        onInterrupted?(storedPosition)
    }

    private func deactivate() {
        timer?.invalidate()
        timer = nil
        render?.stop()
        render = nil
        following = nil
        boundaryReady = false
        drainStarted = nil
    }

    private func tick() {
        guard let render else { return }
        checks += 1
        if render.failed || (checks % 20 == 0 && !render.isIntact) {
            interrupt()
            return
        }
        guard render.framesRead >= boundary else { return }
        if following != nil, !boundaryReady {
            boundaryReady = true
            onEnd?()
            if self.render !== render || !boundaryReady { return }
        }
        guard let started = drainStarted else {
            drainStarted = .now
            return
        }
        // Wait for the last hardware-owned buffer before handing off the device.
        guard started.duration(to: .now) >= render.drainDelay else { return }
        storedPosition = duration
        let alreadyNotified = boundaryReady
        deactivate()
        if !alreadyNotified { onEnd?() }
    }
}

private final class DirectRenderSession: @unchecked Sendable {
    let outputBitDepth: UInt32
    let drainDelay: Duration
    private var lease: ExclusiveDeviceLease?
    private let pcm: OpaquePointer
    private let queue = DispatchQueue(label: "MileniAmp.DirectPCM", qos: .userInitiated)
    private let producerKey = DispatchSpecificKey<UInt8>()
    private let health = NSLock()
    private var decodeFailed = false
    // The producer queue owns the cursors, decoder and scratch buffer.
    private var current: ExclusivePCMSource?
    private var next: ExclusivePCMSource?
    private var cursor: AVAudioFramePosition
    private let buffer: AVAudioPCMBuffer
    private var feeder: DispatchSourceTimer?

    init(device: AudioDeviceID, source: ExclusivePCMSource, offset: Int) throws {
        let lease = try ExclusiveDeviceLease(device: device)
        let layout = try lease.configure(sampleRate: source.sampleRate, channels: source.channels, bits: source.bits)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source.file.processingFormat, frameCapacity: 4096),
              let pcm = RetroDirectCreate(65536, layout.channels, layout.sampleBytes, layout.rightShift) else {
            throw DeviceOutputError.unavailable
        }
        self.lease = lease
        self.pcm = pcm
        self.buffer = buffer
        outputBitDepth = layout.bitDepth
        current = source
        cursor = source.range.lowerBound + AVAudioFramePosition(offset)
        let bufferFrames = HALOutput.get(device, kAudioDevicePropertyBufferFrameSize, initial: UInt32(0)) ?? 512
        let latency = HALOutput.get(device, kAudioDevicePropertyLatency, initial: UInt32(0)) ?? 0
        drainDelay = .seconds(max(0.04, Double(bufferFrames) * 2 / source.sampleRate +
                                  Double(latency) / source.sampleRate))
        queue.setSpecific(key: producerKey, value: 1)
    }

    func start() throws {
        guard let device = lease?.device else { throw DeviceOutputError.unavailable }
        queue.sync { fill() }
        guard !failed, RetroDirectSpace(pcm) < 65536 else { throw DeviceOutputError.unavailable }
        guard RetroDirectStart(pcm, device) == noErr else { throw DeviceOutputError.unavailable }
        let feeder = DispatchSource.makeTimerSource(queue: queue)
        feeder.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(2))
        feeder.setEventHandler { [weak self] in self?.fill() }
        self.feeder = feeder
        feeder.resume()
    }

    var framesRead: UInt64 { RetroDirectFramesRead(pcm) }
    var failed: Bool { health.withLock { decodeFailed } || RetroDirectFormatMismatch(pcm) }
    var isIntact: Bool { lease?.isIntact ?? false }

    func enqueue(_ source: ExclusivePCMSource) {
        queue.async { [weak self] in
            guard let self else { return }
            self.next = source
            self.fill()
        }
    }

    private func fill() {
        do {
            while RetroDirectSpace(pcm) > 0 {
                if let current, cursor >= current.range.upperBound { self.current = nil }
                if current == nil, let next {
                    self.current = next
                    self.next = nil
                    cursor = next.range.lowerBound
                }
                guard let current else { return }
                let count = min(Int(current.range.upperBound - cursor),
                                min(Int(buffer.frameCapacity), RetroDirectSpace(pcm)))
                if current.file.framePosition != cursor { current.file.framePosition = cursor }
                try current.file.read(into: buffer, frameCount: AVAudioFrameCount(count))
                guard buffer.frameLength > 0, let samples = buffer.int32ChannelData?[0],
                      RetroDirectWrite(pcm, samples, Int(buffer.frameLength)) == Int(buffer.frameLength) else {
                    throw DeviceOutputError.unavailable
                }
                cursor += AVAudioFramePosition(buffer.frameLength)
            }
        } catch {
            health.withLock { decodeFailed = true }
        }
    }

    func stop() {
        feeder?.cancel()
        feeder = nil
        RetroDirectStop(pcm)
        if DispatchQueue.getSpecific(key: producerKey) == nil {
            queue.sync { clearProducer() }
        } else {
            clearProducer()
        }
        lease = nil
    }

    private func clearProducer() {
        current = nil
        next = nil
    }

    deinit {
        stop()
        RetroDirectDestroy(pcm)
    }
}
