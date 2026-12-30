import AudioToolbox
import CoreAudio
import Foundation

public enum LocalOutputMode: String, Codable, CaseIterable, Sendable {
    case shared, matchSampleRate, exclusive
}

enum DeviceOutputError: Error {
    case unavailable, occupied, unsupportedRate, unsupportedPCM
}

enum HALOutput {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var defaultDevice: AudioDeviceID? {
        let device = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, initial: AudioDeviceID(0))
        return device == 0 ? nil : device
    }

    static func get<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, initial: T) -> T? {
        var address = address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) { buffer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, buffer.baseAddress!)
        }
        return status == noErr && size == UInt32(MemoryLayout<T>.size) ? value : nil
    }

    static func list<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, initial: T,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [T] {
        var address = address(selector, scope: scope)
        var size: UInt32 = 0
        let stride = UInt32(MemoryLayout<T>.stride)
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size > 0, size % stride == 0, size <= 65_536 else { return [] }
        var values = [T](repeating: initial, count: Int(size / stride))
        let status = values.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, buffer.baseAddress!)
        }
        return status == noErr ? Array(values.prefix(Int(size / stride))) : []
    }

    @discardableResult
    static func set<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        var address = address(selector)
        return withUnsafeBytes(of: value) { bytes in
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(bytes.count), bytes.baseAddress!) == noErr
        }
    }

    static func wait(_ condition: () -> Bool) -> Bool {
        for _ in 0..<30 {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return condition()
    }

    static func nominalRate(_ device: AudioDeviceID) -> Double? {
        get(device, kAudioDevicePropertyNominalSampleRate, initial: 0.0)
    }

    static func supportsRate(_ rate: Double, device: AudioDeviceID) -> Bool {
        guard rate.isFinite, rate > 0 else { return false }
        if nominalRate(device) == rate { return true }
        return list(device, kAudioDevicePropertyAvailableNominalSampleRates, initial: AudioValueRange())
            .contains { $0.mMinimum <= rate && rate <= $0.mMaximum }
    }
}

final class SampleRateLease {
    let device: AudioDeviceID
    private let original: Double
    private var lastApplied: Double?

    init(device: AudioDeviceID) throws {
        guard let original = HALOutput.nominalRate(device), original.isFinite, original > 0 else {
            throw DeviceOutputError.unavailable
        }
        self.device = device
        self.original = original
    }

    @discardableResult
    func match(_ rate: Double) throws -> Bool {
        guard rate.isFinite, rate > 0 else { throw DeviceOutputError.unsupportedRate }
        if HALOutput.nominalRate(device) == rate { return false }
        guard HALOutput.supportsRate(rate, device: device),
              HALOutput.set(device, kAudioDevicePropertyNominalSampleRate, rate) else {
            throw DeviceOutputError.unsupportedRate
        }
        lastApplied = rate
        guard HALOutput.wait({ HALOutput.nominalRate(device) == rate }) else {
            throw DeviceOutputError.unsupportedRate
        }
        return true
    }

    deinit {
        if let lastApplied, lastApplied != original, HALOutput.nominalRate(device) == lastApplied {
            HALOutput.set(device, kAudioDevicePropertyNominalSampleRate, original)
        }
    }
}

struct DirectPCMLayout {
    let channels: UInt32
    let sampleBytes: UInt32
    let rightShift: UInt32
    let bitDepth: UInt32

    init?(virtual: AudioStreamBasicDescription, physical: AudioStreamBasicDescription, sourceBits: UInt32,
          sampleRate: Double, channels: UInt32) {
        guard channels > 0, channels <= 2,
              Self.valid(virtual, sampleRate: sampleRate, channels: channels),
              Self.valid(physical, sampleRate: sampleRate, channels: channels),
              physical.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0,
              physical.mBitsPerChannel >= sourceBits else { return nil }

        let bytes = virtual.mBytesPerFrame / channels
        let representation: AudioFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsAlignedHigh |
            kAudioFormatFlagIsPacked | kAudioFormatFlagIsFloat
        guard virtual.mFormatFlags & representation == physical.mFormatFlags & representation,
              virtual.mBytesPerFrame == physical.mBytesPerFrame,
              virtual.mBitsPerChannel == physical.mBitsPerChannel else { return nil }
        self.channels = channels
        sampleBytes = bytes
        bitDepth = physical.mBitsPerChannel
        rightShift = virtual.mFormatFlags & kAudioFormatFlagIsAlignedHigh == 0
            ? 32 - virtual.mBitsPerChannel : 32 - bytes * 8
    }

    static func valid(_ format: AudioStreamBasicDescription, sampleRate: Double, channels: UInt32) -> Bool {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate == sampleRate,
              format.mChannelsPerFrame == channels, format.mFramesPerPacket == 1,
              format.mBytesPerFrame % channels == 0, format.mBytesPerPacket == format.mBytesPerFrame,
              format.mFormatFlags & (kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsNonInterleaved) == 0 else {
            return false
        }
        let bytes = format.mBytesPerFrame / channels
        return (2...4).contains(bytes) && (16...bytes * 8).contains(format.mBitsPerChannel)
    }

    static func same(_ a: AudioStreamBasicDescription, _ b: AudioStreamBasicDescription) -> Bool {
        a.mFormatID == b.mFormatID && a.mSampleRate == b.mSampleRate &&
        a.mFormatFlags == b.mFormatFlags && a.mBitsPerChannel == b.mBitsPerChannel &&
        a.mChannelsPerFrame == b.mChannelsPerFrame && a.mBytesPerFrame == b.mBytesPerFrame &&
        a.mBytesPerPacket == b.mBytesPerPacket && a.mFramesPerPacket == b.mFramesPerPacket
    }
}

final class ExclusiveDeviceLease {
    static func supportsPCM(device: AudioDeviceID, sampleRate: Double, channels: UInt32, bits: UInt32) -> Bool {
        guard HALOutput.supportsRate(sampleRate, device: device) else { return false }
        let streams = HALOutput.list(device, kAudioDevicePropertyStreams, initial: AudioStreamID(0),
                                     scope: kAudioDevicePropertyScopeOutput)
        guard streams.count == 1, let stream = streams.first else { return false }
        let physical = HALOutput.get(stream, kAudioStreamPropertyPhysicalFormat,
                                     initial: AudioStreamBasicDescription())
        let virtual = HALOutput.get(stream, kAudioStreamPropertyVirtualFormat,
                                    initial: AudioStreamBasicDescription())
        if let physical, let virtual,
           DirectPCMLayout(virtual: virtual, physical: physical, sourceBits: bits,
                           sampleRate: sampleRate, channels: channels) != nil { return true }
        if let physical,
           DirectPCMLayout(virtual: physical, physical: physical, sourceBits: bits,
                           sampleRate: sampleRate, channels: channels) != nil { return true }
        let choices = HALOutput.list(stream, kAudioStreamPropertyAvailablePhysicalFormats,
                                     initial: AudioStreamRangedDescription())
        return choices.contains { choice in
            guard choice.mSampleRateRange.mMinimum <= sampleRate,
                  sampleRate <= choice.mSampleRateRange.mMaximum else { return false }
            var candidate = choice.mFormat
            candidate.mSampleRate = sampleRate
            return DirectPCMLayout(virtual: candidate, physical: candidate, sourceBits: bits,
                                   sampleRate: sampleRate, channels: channels) != nil
        }
    }

    let device: AudioDeviceID
    private(set) var stream: AudioStreamID = 0
    private var rate: SampleRateLease?
    private var originalPhysical: AudioStreamBasicDescription?
    private var originalVirtual: AudioStreamBasicDescription?
    private var activePhysical: AudioStreamBasicDescription?
    private var activeVirtual: AudioStreamBasicDescription?
    private var ownsDevice = false

    init(device: AudioDeviceID) throws {
        self.device = device
        let owner = HALOutput.get(device, kAudioDevicePropertyHogMode, initial: pid_t(-1))
        guard let owner else { throw DeviceOutputError.unavailable }
        guard owner == -1 else { throw DeviceOutputError.occupied }
        guard HALOutput.set(device, kAudioDevicePropertyHogMode, getpid()),
              HALOutput.get(device, kAudioDevicePropertyHogMode, initial: pid_t(-1)) == getpid() else {
            throw DeviceOutputError.occupied
        }
        ownsDevice = true
    }

    func configure(sampleRate: Double, channels: UInt32, bits: UInt32) throws -> DirectPCMLayout {
        let streams = HALOutput.list(device, kAudioDevicePropertyStreams, initial: AudioStreamID(0),
                                     scope: kAudioDevicePropertyScopeOutput)
        guard streams.count == 1, let streamID = streams.first else { throw DeviceOutputError.unsupportedPCM }
        stream = streamID
        originalPhysical = read(kAudioStreamPropertyPhysicalFormat)
        originalVirtual = read(kAudioStreamPropertyVirtualFormat)
        let rate = try SampleRateLease(device: device)
        self.rate = rate
        try rate.match(sampleRate)

        guard let physical = read(kAudioStreamPropertyPhysicalFormat),
              let virtual = read(kAudioStreamPropertyVirtualFormat) else { throw DeviceOutputError.unavailable }
        if let layout = DirectPCMLayout(virtual: virtual, physical: physical, sourceBits: bits,
                                        sampleRate: sampleRate, channels: channels) {
            activePhysical = physical
            activeVirtual = virtual
            return layout
        }

        if let layout = DirectPCMLayout(virtual: physical, physical: physical, sourceBits: bits,
                                        sampleRate: sampleRate, channels: channels),
           HALOutput.set(stream, kAudioStreamPropertyVirtualFormat, physical),
           HALOutput.wait({
               self.read(kAudioStreamPropertyVirtualFormat).map { DirectPCMLayout.same($0, physical) } == true
           }) {
            activePhysical = physical
            activeVirtual = physical
            return layout
        }

        let choices = HALOutput.list(stream, kAudioStreamPropertyAvailablePhysicalFormats,
                                     initial: AudioStreamRangedDescription())
        for choice in choices where choice.mSampleRateRange.mMinimum <= sampleRate &&
                                     sampleRate <= choice.mSampleRateRange.mMaximum {
            var candidate = choice.mFormat
            candidate.mSampleRate = sampleRate
            guard DirectPCMLayout(virtual: candidate, physical: candidate, sourceBits: bits,
                                  sampleRate: sampleRate, channels: channels) != nil,
                  HALOutput.set(stream, kAudioStreamPropertyPhysicalFormat, candidate),
                  HALOutput.wait({
                      self.read(kAudioStreamPropertyPhysicalFormat).map { DirectPCMLayout.same($0, candidate) } == true
                  }) else { continue }
            if let virtual = read(kAudioStreamPropertyVirtualFormat),
               let layout = DirectPCMLayout(virtual: virtual, physical: candidate, sourceBits: bits,
                                            sampleRate: sampleRate, channels: channels) {
                activePhysical = candidate
                activeVirtual = virtual
                return layout
            }
            if HALOutput.set(stream, kAudioStreamPropertyVirtualFormat, candidate),
               HALOutput.wait({
                   self.read(kAudioStreamPropertyVirtualFormat).map { DirectPCMLayout.same($0, candidate) } == true
               }), let layout = DirectPCMLayout(virtual: candidate, physical: candidate, sourceBits: bits,
                                                sampleRate: sampleRate, channels: channels) {
                activePhysical = candidate
                activeVirtual = candidate
                return layout
            }
        }
        throw DeviceOutputError.unsupportedPCM
    }

    var isIntact: Bool {
        guard let activePhysical, let activeVirtual,
              let physical = read(kAudioStreamPropertyPhysicalFormat),
              let virtual = read(kAudioStreamPropertyVirtualFormat) else { return false }
        return HALOutput.get(device, kAudioDevicePropertyHogMode, initial: pid_t(-1)) == getpid() &&
            HALOutput.nominalRate(device) == activePhysical.mSampleRate &&
            DirectPCMLayout.same(physical, activePhysical) && DirectPCMLayout.same(virtual, activeVirtual)
    }

    private func read(_ selector: AudioObjectPropertySelector) -> AudioStreamBasicDescription? {
        HALOutput.get(stream, selector, initial: AudioStreamBasicDescription())
    }

    deinit {
        guard ownsDevice, HALOutput.get(device, kAudioDevicePropertyHogMode, initial: pid_t(-1)) == getpid() else {
            return
        }
        if let originalPhysical, read(kAudioStreamPropertyPhysicalFormat).map({
            !DirectPCMLayout.same($0, originalPhysical)
        }) == true {
            HALOutput.set(stream, kAudioStreamPropertyPhysicalFormat, originalPhysical)
        }
        if let originalVirtual, read(kAudioStreamPropertyVirtualFormat).map({
            !DirectPCMLayout.same($0, originalVirtual)
        }) == true {
            HALOutput.set(stream, kAudioStreamPropertyVirtualFormat, originalVirtual)
        }
        rate = nil
        if HALOutput.get(device, kAudioDevicePropertyHogMode, initial: pid_t(-1)) == getpid() {
            HALOutput.set(device, kAudioDevicePropertyHogMode, pid_t(-1))
        }
    }
}
