import AudioMeter
import AudioToolbox
import Foundation
import PlayerDomain
import Testing
@testable import AudioKit

@Test func directPCMJoinsTwoTracksWithExactBytesAcrossRingWrap() throws {
    let pcm = try #require(RetroDirectCreate(4, 1, 3, 8))
    defer { RetroDirectDestroy(pcm) }
    let first = [Int32(bitPattern: 0x12_3456_00), Int32(bitPattern: 0x80_0000_00), -256]
    let second = [Int32(bitPattern: 0x7f_ffff_00), 0, 256]
    #expect(first.withUnsafeBufferPointer { RetroDirectWrite(pcm, $0.baseAddress, $0.count) } == 3)

    var head = [UInt8](repeating: 0, count: 6)
    #expect(head.withUnsafeMutableBytes { RetroDirectRead(pcm, $0.baseAddress, 2) } == 2)
    #expect(head == [0x56, 0x34, 0x12, 0, 0, 0x80])
    #expect(second.withUnsafeBufferPointer { RetroDirectWrite(pcm, $0.baseAddress, $0.count) } == 3)

    var boundary = [UInt8](repeating: 0, count: 12)
    #expect(boundary.withUnsafeMutableBytes { RetroDirectRead(pcm, $0.baseAddress, 4) } == 4)
    #expect(boundary == [0xff, 0xff, 0xff, 0xff, 0xff, 0x7f, 0, 0, 0, 1, 0, 0])
    #expect(RetroDirectFramesRead(pcm) == 6)
}

@Test func directPCMRequiresExactRateChannelsAndSufficientPrecision() throws {
    let format = AudioStreamBasicDescription(mSampleRate: 96_000, mFormatID: kAudioFormatLinearPCM,
                                             mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                             mBytesPerPacket: 6, mFramesPerPacket: 1, mBytesPerFrame: 6,
                                             mChannelsPerFrame: 2, mBitsPerChannel: 24, mReserved: 0)
    let layout = try #require(DirectPCMLayout(virtual: format, physical: format, sourceBits: 24,
                                              sampleRate: 96_000, channels: 2))
    #expect(layout.sampleBytes == 3)
    #expect(layout.rightShift == 8)
    #expect(DirectPCMLayout(virtual: format, physical: format, sourceBits: 32, sampleRate: 96_000, channels: 2) == nil)
    #expect(DirectPCMLayout(virtual: format, physical: format, sourceBits: 24, sampleRate: 48_000, channels: 2) == nil)
    #expect(DirectPCMLayout(virtual: format, physical: format, sourceBits: 24, sampleRate: 96_000, channels: 1) == nil)
    var different = format
    different.mFormatFlags = kAudioFormatFlagIsFloat
    #expect(DirectPCMLayout(virtual: different, physical: format, sourceBits: 24, sampleRate: 96_000, channels: 2) == nil)
}

@Test func exclusiveDecodePreservesLosslessPrecisionAndCueBounds() throws {
    for fixture in ["silence.wav", "silence.flac", "silence-alac.m4a"] {
        let url = Bundle.module.bundleURL.appendingPathComponent("Fixtures").appendingPathComponent(fixture)
        let file = try ExclusivePCMSource(url: url, cue: CueTrack(index: 1, startFrame: 6, endFrame: 18))
        #expect(file.bits >= 16)
        #expect(abs(file.duration - 0.16) < 0.001)
        #expect(file.range.lowerBound > 0)
    }

    let lossy = Bundle.module.bundleURL.appendingPathComponent("Fixtures/silence.mp3")
    #expect(throws: DeviceOutputError.unsupportedPCM) { try ExclusivePCMSource(url: lossy, cue: nil) }
}
